import Foundation

/// One editor tab. All tabs are saved on every change and restored at launch.
struct Tab: Codable, Identifiable, Equatable {
    var id = UUID()
    var code: String
    var language: Language
    /// A name the user gave the tab (double-click it). Older saved tabs don't have one.
    var customTitle: String?

    /// The custom name, or like VS Code's untitled tabs: the first line of code, or "Untitled".
    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        let line = code.split(separator: "\n").lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        guard !line.isEmpty else { return "Untitled" }
        return line.count > 24 ? line.prefix(24) + "…" : line
    }
}

@MainActor
final class PlaygroundModel: ObservableObject {
    @Published var autoRun: Bool {
        didSet { UserDefaults.standard.set(autoRun, forKey: "autoRun") }
    }
    @Published private(set) var tabs: [Tab] {
        didSet { saveTabs() }
    }
    @Published private(set) var activeTabID: UUID {
        didSet { UserDefaults.standard.set(activeTabID.uuidString, forKey: "activeTab") }
    }

    var activeTab: Tab { tabs.first { $0.id == activeTabID } ?? tabs[0] }
    private var activeIndex: Int { tabs.firstIndex { $0.id == activeTabID } ?? 0 }

    var code: String { activeTab.code }

    var language: Language {
        get { activeTab.language }
        set {
            guard newValue != language else { return }
            tabs[activeIndex].language = newValue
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
    /// Whether the settings popover is open (the gear button or ⌘,).
    @Published var showsSettings = false
    /// The tab whose name is being edited in the tab bar, if any.
    @Published var renamingTabID: UUID?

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
        autoRun = defaults.object(forKey: "autoRun") as? Bool ?? true
        let saved = defaults.data(forKey: "tabs").flatMap { try? JSONDecoder().decode([Tab].self, from: $0) } ?? []
        // Before tabs existed there was a single editor saved under "code" and "language".
        let tabs = saved.isEmpty
            ? [Tab(code: defaults.string(forKey: "code") ?? Self.example,
                   language: defaults.string(forKey: "language").flatMap(Language.init(rawValue:)) ?? .javascript)]
            : saved
        self.tabs = tabs
        let active = defaults.string(forKey: "activeTab").flatMap(UUID.init(uuidString:))
        activeTabID = tabs.contains { $0.id == active } ? active! : tabs[0].id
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
        tabs[activeIndex].code = newCode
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

    // MARK: Tabs

    func selectTab(_ id: UUID) {
        guard id != activeTabID, tabs.contains(where: { $0.id == id }) else { return }
        activate(id)
    }

    private func activate(_ id: UUID) {
        activeTabID = id
        // Each tab shows its own results: run the newly selected one.
        output = []
        unplacedError = nil
        diagnostics = []
        outputVersion += 1
        check()
        run()
    }

    func newTab() {
        let tab = Tab(code: "", language: language)
        tabs.insert(tab, at: activeIndex + 1)
        selectTab(tab.id)
    }

    func closeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs.count == 1 {
            // Always keep one tab: closing the last one leaves an empty editor.
            let tab = Tab(code: "", language: language)
            tabs = [tab]
            activate(tab.id)
            return
        }
        let wasActive = id == activeTabID
        tabs.remove(at: index)
        if wasActive { activate(tabs[min(index, tabs.count - 1)].id) }
    }

    /// Renames a tab; an empty name goes back to the automatic title.
    func renameTab(_ id: UUID, to name: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tabs[index].customTitle = trimmed.isEmpty ? nil : trimmed
    }

    func selectNeighborTab(_ offset: Int) {
        let index = (activeIndex + offset + tabs.count) % tabs.count
        selectTab(tabs[index].id)
    }

    private func saveTabs() {
        if let data = try? JSONEncoder().encode(tabs) { UserDefaults.standard.set(data, forKey: "tabs") }
    }

    /// Empties the results pane for the current tab. Type errors stay, since they describe the code.
    func clearOutput() {
        output = []
        unplacedError = nil
        pending = []
        outputVersion += 1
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
