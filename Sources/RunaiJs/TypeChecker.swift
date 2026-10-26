import Foundation
import JavaScriptCore

/// A problem the TypeScript compiler found in the editor's code.
struct Diagnostic: Equatable {
    var line: Int
    /// UTF-16 range in the code, the units NSString uses.
    var range: NSRange
    var text: String
    var code: Int
}

struct Completion: Equatable {
    var name: String
    /// TypeScript's ScriptElementKind, e.g. "method", "property", "keyword".
    var kind: String
}

/// Runs the TypeScript language service (checker.js) in one long-lived JSContext on
/// a private serial queue, so it can reuse the parsed standard library between checks.
/// Results arrive on the main queue.
final class TypeChecker: @unchecked Sendable {
    private let queue = DispatchQueue(label: "runaijs.typechecker", qos: .userInitiated)
    // Only touched on `queue`.
    private var context: JSContext?
    // Set from any thread.
    private let lock = NSLock()
    private var latestCheck = 0

    /// Loads TypeScript in the background so the first real check is quick.
    func warmUp() {
        queue.async { [self] in _ = service() }
    }

    /// Type-checks `code`. If another check is requested before this one starts,
    /// this one is skipped and `completion` is not called.
    func check(_ code: String, language: Language, completion: @escaping ([Diagnostic]) -> Void) {
        let ticket = lock.withLock { latestCheck += 1; return latestCheck }
        queue.async { [self] in
            guard ticket == lock.withLock({ latestCheck }), let service = service() else { return }
            let result = service.objectForKeyedSubscript("__check").call(withArguments: [code, language == .typescript])
            let diagnostics = (result?.toArray() as? [[String: Any]] ?? []).map { item in
                Diagnostic(
                    line: item["line"] as? Int ?? 0,
                    range: NSRange(location: item["start"] as? Int ?? 0, length: item["length"] as? Int ?? 1),
                    text: item["text"] as? String ?? "",
                    code: item["code"] as? Int ?? 0
                )
            }
            DispatchQueue.main.async { completion(diagnostics) }
        }
    }

    /// The type and documentation of the symbol at `position`, for hover info.
    func quickInfo(_ code: String, language: Language, at position: Int, completion: @escaping ((range: NSRange, text: String)?) -> Void) {
        queue.async { [self] in
            let result = service()?.objectForKeyedSubscript("__quickInfo").call(withArguments: [code, language == .typescript, position])
            let info = result?.toDictionary().flatMap { item -> (range: NSRange, text: String)? in
                guard let text = item["text"] as? String, !text.isEmpty else { return nil }
                return (NSRange(location: item["start"] as? Int ?? position, length: item["length"] as? Int ?? 0), text)
            }
            DispatchQueue.main.async { completion(info) }
        }
    }

    /// Completions at `position`, best first.
    func completions(_ code: String, language: Language, at position: Int, completion: @escaping ([Completion]) -> Void) {
        queue.async { [self] in
            let result = service()?.objectForKeyedSubscript("__completions").call(withArguments: [code, language == .typescript, position])
            let items = (result?.toArray() as? [[String: Any]] ?? []).map {
                Completion(name: $0["name"] as? String ?? "", kind: $0["kind"] as? String ?? "")
            }
            DispatchQueue.main.async { completion(items) }
        }
    }

    // MARK: - Setup

    private func service() -> JSContext? {
        if let context { return context }
        guard let context = JSContext(),
              let libsURL = Self.resourceURL("tslibs", "json"),
              let libs = try? String(contentsOf: libsURL, encoding: .utf8) else { return nil }
        context.exceptionHandler = { _, exception in
            FileHandle.standardError.write(Data("Type checker: \(exception?.toString() ?? "unknown error")\n".utf8))
        }
        context.evaluateScript(Self.script("typescript"), withSourceURL: URL(string: "file:///typescript.js"))
        context.setObject(context.evaluateScript("(" + libs + ")"), forKeyedSubscript: "__libs" as NSString)
        context.evaluateScript(Self.script("checker"), withSourceURL: URL(string: "file:///checker.js"))
        self.context = context
        return context
    }

    private static func script(_ name: String) -> String {
        guard let url = resourceURL(name, "js"), let source = try? String(contentsOf: url, encoding: .utf8) else {
            fatalError("Missing bundled script \(name).js")
        }
        return source
    }

    private static func resourceURL(_ name: String, _ ext: String) -> URL? {
        // Same lookup as Evaluator: the .app's Resources, or SwiftPM's bundle during `swift run`.
        Bundle.main.url(forResource: name, withExtension: ext) ?? Bundle.module.url(forResource: name, withExtension: ext)
    }
}
