import Foundation

@MainActor
final class PlaygroundModel: ObservableObject {
    @Published var autoRun: Bool {
        didSet { UserDefaults.standard.set(autoRun, forKey: "autoRun") }
    }
    @Published var language: Language {
        didSet {
            guard language != oldValue else { return }
            UserDefaults.standard.set(language.rawValue, forKey: "language")
            check()
            run()
        }
    }
    /// Output of the current run, in the order it was produced.
    @Published private(set) var output: [OutputEntry] = []
    @Published private(set) var outputVersion = 0
    @Published private(set) var status = ""
    /// Errors that can't be pinned to a line (rare), shown in the status bar.
    @Published private(set) var unplacedError: String?
    /// True while code is executing or timers / requests from the last run are pending.
    @Published private(set) var isRunning = false
    /// Type and syntax errors from TypeScript for the current code.
    @Published private(set) var diagnostics: [Diagnostic] = []

    private(set) var code: String

    private let evaluator = Evaluator()
    let checker = TypeChecker()
    private var checkDebounce: DispatchWorkItem?
    private var runID = 0
    private var pending: [OutputEntry] = []
    private var committed = true
    private var debounce: DispatchWorkItem?
    private var executing = false
    private var pendingWork = false
    private var stoppedRunID = 0

    init() {
        let defaults = UserDefaults.standard
        code = defaults.string(forKey: "code") ?? Self.example
        autoRun = defaults.object(forKey: "autoRun") as? Bool ?? true
        language = defaults.string(forKey: "language").flatMap(Language.init(rawValue:)) ?? .javascript
        evaluator.onOutput = { [weak self] run, entry in
            MainActor.assumeIsolated { self?.receive(entry, from: run) }
        }
        evaluator.onActivity = { [weak self] run, busy in
            MainActor.assumeIsolated {
                guard let self, run == self.runID else { return }
                self.pendingWork = busy
                self.updateRunning()
            }
        }
        checker.warmUp()
        check()
        run()
    }

    func codeChanged(_ newCode: String) {
        guard newCode != code else { return }
        code = newCode
        UserDefaults.standard.set(code, forKey: "code")
        checkDebounce?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.check() }
        checkDebounce = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: check)
        guard autoRun else { return }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.run() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func run() {
        debounce?.cancel()
        runID += 1
        let id = runID
        pending = []
        committed = false
        executing = true
        pendingWork = false
        updateRunning()
        evaluator.evaluate(code, language: language, run: id) { [weak self] duration in
            MainActor.assumeIsolated { self?.finished(id, duration: duration) }
        }
        // Keep showing the previous results until the new run has had a moment
        // to produce its own, so the output doesn't flash blank on every keystroke.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.commit(id) }
    }

    private func check() {
        let checked = code
        let language = language
        checker.check(checked, language: language) { [weak self] diagnostics in
            // Ranges only make sense for the code they were computed from.
            guard let self, self.code == checked, self.language == language else { return }
            if self.diagnostics != diagnostics { self.diagnostics = diagnostics }
        }
    }

    /// Stops the current run, including a loop that is still executing and any
    /// timers, intervals or requests it left pending.
    func stop() {
        guard isRunning else { return }
        debounce?.cancel()
        stoppedRunID = runID
        evaluator.stop()
        pendingWork = false
        updateRunning()
        status = "Stopped"
    }

    private func finished(_ id: Int, duration: TimeInterval) {
        guard id == runID else { return }
        commit(id)
        executing = false
        updateRunning()
        let ms = String(format: "%.1f ms", duration * 1000)
        status = id == stoppedRunID ? "Stopped after \(ms)" : "Ran in \(ms)"
    }

    private func updateRunning() {
        isRunning = runID != stoppedRunID && (executing || pendingWork)
    }

    private func commit(_ id: Int) {
        guard id == runID, !committed else { return }
        committed = true
        output = []
        unplacedError = nil
        pending.forEach(place)
        pending = []
        outputVersion += 1
    }

    private func receive(_ entry: OutputEntry, from run: Int) {
        guard run == runID else { return }
        if committed {
            place(entry)
            outputVersion += 1
        } else {
            pending.append(entry)
        }
    }

    private func place(_ entry: OutputEntry) {
        if entry.line > 0 {
            output.append(entry)
        } else if entry.kind == .error {
            unplacedError = entry.text
        }
    }

    static let example = """
    // Welcome to RunaiJs. Results appear next to each line as you type.
    const greet = (name) => `Hello, ${name}!`
    greet('world')

    const numbers = [1, 2, 3, 4, 5]
    numbers.map((n) => n * n)
    numbers.reduce((sum, n) => sum + n, 0)

    const user = { name: 'Ada', languages: ['js', 'swift'], active: true }
    user

    for (const n of numbers.slice(0, 3)) {
      console.log('n is', n)
    }

    new Map([['a', 1], ['b', 2]])
    new Set('hello')

    // Promises show their resolved value
    const wait = (ms) => new Promise((resolve) => setTimeout(() => resolve(`waited ${ms} ms`), ms))
    wait(500)

    // Top-level await works too
    const answer = await Promise.resolve(42)
    answer * 2

    Math.max(...numbers)
    typeof undefinedVariable
    JSON.parse('{"ok": true}')
    """
}
