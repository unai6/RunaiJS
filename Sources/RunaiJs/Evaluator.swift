import CryptoKit
import Foundation
import JavaScriptCore

enum Language: String, CaseIterable {
    case javascript, typescript

    var title: String { self == .javascript ? "JavaScript" : "TypeScript" }
}

struct OutputEntry: Equatable {
    enum Kind: String { case result, log, warn, error }

    var line: Int
    var kind: Kind
    var text: String
}

/// Runs code in a fresh JavaScriptCore context per run, on a private serial queue.
/// Output arrives through `onOutput`, on the main queue, tagged with the run's id
/// so the caller can drop output from runs it has already replaced.
final class Evaluator: @unchecked Sendable {
    /// Synchronous code that runs longer than this is stopped (infinite loops).
    static let timeLimit: TimeInterval = 2
    /// How often JavaScriptCore checks whether running code should be stopped.
    static let checkInterval: TimeInterval = 0.1

    var onOutput: (_ run: Int, _ entry: OutputEntry) -> Void = { _, _ in }
    /// Whether the run still has work pending (timers or requests), on the main queue.
    var onActivity: (_ run: Int, _ busy: Bool) -> Void = { _, _ in }

    private let queue = DispatchQueue(label: "runaijs.evaluator")
    private let watchdog = Watchdog()
    // Everything below is only touched on `queue`.
    private var run = 0
    private var stopped = false
    private var context: JSContext?
    private var timers: [Int: JSValue] = [:]
    private var nextTimer = 0
    private var fetches: [Int: URLSessionTask] = [:]
    private var nextFetch = 0
    private var reported = 0
    private static let maxEntriesPerRun = 5000

    private static let acorn = loadResource("acorn")
    private static let sucrase = loadResource("sucrase")
    private static let webcompat = loadResource("webcompat")
    private static let prelude = loadResource("prelude")
    private static let web = loadResource("web")

    /// Starts a run and returns how long the synchronous part took. Async output
    /// (timers, promises, fetch) keeps arriving afterwards until the next run or `stop()`.
    func evaluate(_ source: String, language: Language = .javascript, run id: Int, completion: @escaping (_ duration: TimeInterval) -> Void) {
        // Interrupt a previous run that is still busy, so the new one doesn't wait for it.
        watchdog.stopRequested = true
        queue.async { [self] in
            watchdog.stopRequested = false
            run = id
            stopped = false
            timers.removeAll()
            cancelFetches()
            reported = 0
            context = makeContext()
            guard let context else { return }

            let start = Date()
            let instrumented = enterJS { context.objectForKeyedSubscript("__instrument").call(withArguments: [source, language == .typescript]) }
            if let error = instrumented?.objectForKeyedSubscript("error"), !error.isUndefined {
                let line = Int(instrumented?.objectForKeyedSubscript("line").toInt32() ?? 0)
                report(OutputEntry(line: line, kind: .error, text: error.toString()))
            } else if let code = instrumented?.objectForKeyedSubscript("code").toString() {
                enterJS { context.evaluateScript(code, withSourceURL: URL(string: "file:///main.js")) }
            }
            let duration = Date().timeIntervalSince(start)
            publishActivity()
            DispatchQueue.main.async { completion(duration) }
        }
    }

    /// Stops the current run: interrupts code that is executing right now and
    /// cancels its timers and pending requests. Output already shown stays.
    func stop() {
        watchdog.stopRequested = true
        queue.async { [self] in
            stopped = true
            timers.removeAll()
            cancelFetches()
            publishActivity()
        }
    }

    // MARK: - Context setup

    private func makeContext() -> JSContext? {
        guard let context = JSContext(virtualMachine: JSVirtualMachine()) else { return nil }
        setTimeLimit(on: context)

        context.exceptionHandler = { [weak self] _, exception in
            guard let self, let exception else { return }
            var text = exception.toString() ?? "Error"
            if text.contains("execution terminated") {
                // Stopped on purpose (Stop button or a newer run): nothing to report.
                if self.watchdog.stopRequested { return }
                text = "Stopped: ran longer than \(Int(Self.timeLimit)) s. Is there an infinite loop?"
            }
            let line = exception.objectForKeyedSubscript("line")
            self.report(OutputEntry(line: line?.isNumber == true ? Int(line!.toInt32()) : 0, kind: .error, text: text))
        }

        let native = JSValue(newObjectIn: context)!
        let report: @convention(block) (Int, String, String) -> Void = { [weak self] line, kind, text in
            self?.report(OutputEntry(line: line, kind: OutputEntry.Kind(rawValue: kind) ?? .log, text: text))
        }
        let now: @convention(block) () -> Double = { CFAbsoluteTimeGetCurrent() * 1000 }
        let setTimer: @convention(block) (JSValue, Double, Bool) -> Int = { [weak self] fn, ms, repeats in
            self?.addTimer(fn, ms: ms, repeats: repeats) ?? 0
        }
        let clearTimer: @convention(block) (Int) -> Void = { [weak self] timerID in
            self?.timers[timerID] = nil
            self?.publishActivity()
        }
        let fetch: @convention(block) (String, String, String, JSValue, JSValue) -> Int = { [weak self] url, method, headers, body, callback in
            self?.fetch(url: url, method: method, headersJSON: headers, body: body, callback: callback) ?? 0
        }
        let cancelFetch: @convention(block) (Int) -> Void = { [weak self] fetchID in
            self?.fetches.removeValue(forKey: fetchID)?.cancel()
            self?.publishActivity()
        }
        // Random and hashed bytes travel as base64 strings.
        let randomBytes: @convention(block) (Int) -> String = { count in
            var bytes = [UInt8](repeating: 0, count: max(count, 0))
            _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            return Data(bytes).base64EncodedString()
        }
        let digest: @convention(block) (String, String) -> String = { algorithm, base64 in
            let data = Data(base64Encoded: base64) ?? Data()
            switch algorithm {
            case "SHA-1": return Data(Insecure.SHA1.hash(data: data)).base64EncodedString()
            case "SHA-384": return Data(SHA384.hash(data: data)).base64EncodedString()
            case "SHA-512": return Data(SHA512.hash(data: data)).base64EncodedString()
            default: return Data(SHA256.hash(data: data)).base64EncodedString()
            }
        }
        native.setObject(report, forKeyedSubscript: "report" as NSString)
        native.setObject(now, forKeyedSubscript: "now" as NSString)
        native.setObject(setTimer, forKeyedSubscript: "setTimer" as NSString)
        native.setObject(clearTimer, forKeyedSubscript: "clearTimer" as NSString)
        native.setObject(fetch, forKeyedSubscript: "fetch" as NSString)
        native.setObject(cancelFetch, forKeyedSubscript: "cancelFetch" as NSString)
        native.setObject(randomBytes, forKeyedSubscript: "randomBytes" as NSString)
        native.setObject(digest, forKeyedSubscript: "digest" as NSString)
        context.setObject(native, forKeyedSubscript: "__native" as NSString)

        context.evaluateScript(Self.acorn, withSourceURL: URL(string: "file:///acorn.js"))
        context.evaluateScript(Self.sucrase, withSourceURL: URL(string: "file:///sucrase.js"))
        context.evaluateScript(Self.webcompat, withSourceURL: URL(string: "file:///webcompat.js"))
        context.evaluateScript(Self.prelude, withSourceURL: URL(string: "file:///prelude.js"))
        context.evaluateScript(Self.web, withSourceURL: URL(string: "file:///web.js"))
        return context
    }

    /// Every call into JavaScript goes through here so each one gets the full time limit.
    @discardableResult
    private func enterJS<T>(_ body: () -> T) -> T {
        watchdog.ticks = 0
        return body()
    }

    private func report(_ entry: OutputEntry) {
        guard !stopped else { return }
        reported += 1
        guard reported <= Self.maxEntriesPerRun else { return }
        let id = run
        let entry = reported == Self.maxEntriesPerRun
            ? OutputEntry(line: entry.line, kind: .warn, text: "Output limit reached (\(Self.maxEntriesPerRun) entries)")
            : entry
        DispatchQueue.main.async { [onOutput] in onOutput(id, entry) }
    }

    private func publishActivity() {
        let id = run
        let busy = !stopped && (!timers.isEmpty || !fetches.isEmpty)
        DispatchQueue.main.async { [onActivity] in onActivity(id, busy) }
    }

    // MARK: - Timers

    private func addTimer(_ fn: JSValue, ms: Double, repeats: Bool) -> Int {
        nextTimer += 1
        let timerID = nextTimer
        timers[timerID] = fn
        schedule(timerID, run: run, ms: ms, repeats: repeats)
        publishActivity()
        return timerID
    }

    private func schedule(_ timerID: Int, run id: Int, ms: Double, repeats: Bool) {
        queue.asyncAfter(deadline: .now() + max(ms, 0) / 1000) { [weak self] in
            guard let self, self.run == id, let fn = self.timers[timerID] else { return }
            if !repeats { self.timers[timerID] = nil }
            self.enterJS { fn.call(withArguments: []) }
            if repeats, self.timers[timerID] != nil {
                self.schedule(timerID, run: id, ms: ms, repeats: true)
            } else {
                self.publishActivity()
            }
        }
    }

    // MARK: - fetch

    /// Starts a request and returns its id, which `cancelFetch` takes. Bodies travel as base64.
    private func fetch(url: String, method: String, headersJSON: String, body: JSValue, callback: JSValue) -> Int {
        let id = run
        nextFetch += 1
        let fetchID = nextFetch
        // Hands the response (or error) back to JavaScript unless the request was
        // cancelled or the run was replaced or stopped.
        let deliver = { [weak self] (arguments: [Any]) in
            self?.queue.async {
                guard let self, self.run == id, !self.stopped, self.fetches.removeValue(forKey: fetchID) != nil else { return }
                self.enterJS { callback.call(withArguments: arguments) }
                self.publishActivity()
            }
        }
        // Only web requests: URLSession would otherwise read local files through file:// URLs.
        guard let requestURL = URL(string: url), ["http", "https"].contains(requestURL.scheme?.lowercased()) else {
            queue.async { [self] in
                _ = enterJS { callback.call(withArguments: ["only http and https URLs are supported (\(url))"]) }
            }
            return fetchID
        }
        var request = URLRequest(url: requestURL)
        request.httpMethod = method
        if let data = headersJSON.data(using: .utf8),
           let headers = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in headers { request.setValue("\(value)", forHTTPHeaderField: key) }
        }
        if body.isString { request.httpBody = Data(base64Encoded: body.toString()) }

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                deliver([error.localizedDescription])
                return
            }
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            var headers: [[String]] = []
            for (key, value) in http?.allHeaderFields ?? [:] {
                headers.append(["\(key)".lowercased(), "\(value)"])
            }
            let finalURL = response?.url?.absoluteString ?? url
            deliver([NSNull(), status, HTTPURLResponse.localizedString(forStatusCode: status), headers,
                     (data ?? Data()).base64EncodedString(), finalURL, finalURL != requestURL.absoluteString])
        }
        fetches[fetchID] = task
        task.resume()
        publishActivity()
        return fetchID
    }

    private func cancelFetches() {
        fetches.values.forEach { $0.cancel() }
        fetches.removeAll()
    }

    // MARK: - Helpers

    private static func loadResource(_ name: String) -> String {
        // Inside the .app bundle the scripts sit in Contents/Resources; during
        // `swift run` they live in SwiftPM's resource bundle.
        let url = Bundle.main.url(forResource: name, withExtension: "js")
            ?? Bundle.module.url(forResource: name, withExtension: "js")
        guard let url, let source = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("Missing bundled script \(name).js")
        }
        return source
    }

    /// JavaScriptCore can interrupt running scripts, but the switch for it
    /// (JSContextGroupSetExecutionTimeLimit) isn't in the public headers, so it
    /// is looked up at runtime. If it's ever missing, runs simply can't be interrupted.
    private typealias ShouldTerminate = @convention(c) (OpaquePointer?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetTimeLimit = @convention(c) (
        JSContextGroupRef, Double, ShouldTerminate?, UnsafeMutableRawPointer?
    ) -> Void

    private static let setTimeLimitFunction: SetTimeLimit? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "JSContextGroupSetExecutionTimeLimit") else {
            return nil
        }
        return unsafeBitCast(symbol, to: SetTimeLimit.self)
    }()

    /// Called by JavaScriptCore every `checkInterval` while a script is running.
    private static let shouldTerminate: ShouldTerminate = { context, info in
        guard let info else { return true }
        let watchdog = Unmanaged<Watchdog>.fromOpaque(info).takeUnretainedValue()
        watchdog.ticks += 1
        if watchdog.stopRequested || Double(watchdog.ticks) * checkInterval >= timeLimit { return true }
        // JavaScriptCore doesn't re-arm the check after we answer "keep going",
        // but setting the limit again from inside the callback does.
        if let context, let setTimeLimit = setTimeLimitFunction {
            setTimeLimit(JSContextGetGroup(context), checkInterval, shouldTerminate, info)
        }
        return false
    }

    private func setTimeLimit(on context: JSContext) {
        guard let setTimeLimit = Self.setTimeLimitFunction else { return }
        setTimeLimit(JSContextGetGroup(context.jsGlobalContextRef), Self.checkInterval,
                             Self.shouldTerminate, Unmanaged.passUnretained(watchdog).toOpaque())
    }
}

/// State shared with JavaScriptCore's watchdog callback. `stopRequested` is set
/// from the main thread; `ticks` is only touched on the evaluator's queue.
private final class Watchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var _stopRequested = false
    var ticks = 0

    var stopRequested: Bool {
        get { lock.withLock { _stopRequested } }
        set { lock.withLock { _stopRequested = newValue } }
    }
}
