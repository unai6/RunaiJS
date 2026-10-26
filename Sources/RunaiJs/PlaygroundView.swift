import AppKit
import Combine
import SwiftUI

/// The editor (left) and the results pane (right), side by side in a split view.
/// The results pane lists type errors first, then each run's output from the top,
/// in the order it was produced.
struct PlaygroundView: NSViewRepresentable {
    @ObservedObject var model: PlaygroundModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSSplitView { context.coordinator.splitView }

    func updateNSView(_ nsView: NSSplitView, context: Context) {
        context.coordinator.refreshOutput()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let splitView = ThemedSplitView()
        private let model: PlaygroundModel
        private let editor: EditorTextView
        private let editorScroll: NSScrollView
        private let output: NSTextView
        private let outputScroll: NSScrollView
        private var gutter: LineNumberGutter!
        // TextKit 1 text storage owns its layout manager, not the other way round, so keep them alive.
        private let editorStorage = NSTextStorage()
        private let outputStorage = NSTextStorage()
        private var shownVersion = -1
        private var shownDiagnostics: [Diagnostic]?
        private var shownLanguage: Language?
        private var shownTabID: UUID?
        private var gutterWidth: NSLayoutConstraint!
        private var settingsChange: AnyCancellable?

        private let hover = HoverPanel()
        private var hoverWork: DispatchWorkItem?
        private var hoverIndex: Int?

        private let suggestions = CompletionPanel()
        /// Where the word being completed starts, and TypeScript's list for that spot.
        private var completionStart: Int?
        private var completionItems: [Completion] = []
        /// Set by `shouldChangeTextIn` when the edit is a typed identifier character or a dot.
        private var typedTrigger = false
        private var accepting = false

        init(model: PlaygroundModel) {
            self.model = model
            let editor = EditorTextView(frame: .zero, textContainer: .unbounded(in: editorStorage))
            editor.configureForCode()
            (editorScroll, self.editor) = (Self.wrap(editor, background: Theme.editorBackground), editor)
            output = NSTextView(frame: .zero, textContainer: .unbounded(in: outputStorage))
            output.configureForCode()
            outputScroll = Self.wrap(output, background: Theme.outputBackground)
            super.init()

            editor.delegate = self
            editor.isEditable = true
            editor.allowsUndo = true
            editor.usesFindBar = true
            editor.isIncrementalSearchingEnabled = true
            editor.insertionPointColor = Theme.caret
            editor.string = model.code
            shownTabID = model.activeTabID
            editor.onHover = { [weak self] index in self?.hoverMoved(to: index) }
            editor.onRequestCompletions = { [weak self] in self?.updateSuggestions(force: true) }
            editor.onDismissPopups = { [weak self] in self?.hideSuggestions(); self?.hideHover() }
            highlightEditor()

            output.isEditable = false
            output.delegate = self
            // Problems are links (they jump to the code); keep their colors and show a hand cursor.
            output.linkTextAttributes = [.cursor: NSCursor.pointingHand]

            suggestions.onAccept = { [weak self] item in self?.accept(item) }

            gutter = LineNumberGutter(textView: editor)
            gutterWidth = gutter.widthAnchor.constraint(equalToConstant: LineNumberGutter.width)
            let editorPane = NSView()
            for view in [gutter!, editorScroll] as [NSView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                editorPane.addSubview(view)
            }
            NSLayoutConstraint.activate([
                gutter.leadingAnchor.constraint(equalTo: editorPane.leadingAnchor),
                gutter.topAnchor.constraint(equalTo: editorPane.topAnchor),
                gutter.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor),
                gutterWidth,
                editorScroll.leadingAnchor.constraint(equalTo: gutter.trailingAnchor),
                editorScroll.trailingAnchor.constraint(equalTo: editorPane.trailingAnchor),
                editorScroll.topAnchor.constraint(equalTo: editorPane.topAnchor),
                editorScroll.bottomAnchor.constraint(equalTo: editorPane.bottomAnchor),
            ])

            splitView.isVertical = true
            splitView.dividerStyle = .thin
            splitView.addArrangedSubview(editorPane)
            splitView.addArrangedSubview(outputScroll)
            splitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
            DispatchQueue.main.async { [splitView, editor] in
                splitView.setPosition(splitView.bounds.width * 0.55, ofDividerAt: 0)
                editor.window?.makeFirstResponder(editor)
            }

            editorScroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: editorScroll.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.gutter.needsDisplay = true
                    self?.hideSuggestions()
                    self?.hideHover()
                }
            }
            settingsChange = Settings.shared.changes.sink { [weak self] in self?.applySettings() }
            refreshOutput()
        }

        /// Restyles the AppKit views for the current theme and font.
        private func applySettings() {
            for (textView, scroll, background) in [(editor as NSTextView, editorScroll, Theme.editorBackground),
                                                   (output, outputScroll, Theme.outputBackground)] {
                textView.backgroundColor = background
                scroll.backgroundColor = background
                textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
                textView.typingAttributes = Theme.baseAttributes
                textView.defaultParagraphStyle = Theme.paragraph
            }
            editor.insertionPointColor = Theme.caret
            for scroll in [editorScroll, outputScroll] {
                scroll.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)  // scroller color
            }
            hideSuggestions()
            hideHover()
            highlightEditor()
            shownVersion = -1  // rebuild the results with the new colors and font
            refreshOutput()
            gutterWidth.constant = LineNumberGutter.width
            gutter.needsDisplay = true
            editor.needsDisplay = true
            splitView.needsDisplay = true
        }

        private static func wrap(_ textView: NSTextView, background: NSColor) -> NSScrollView {
            textView.backgroundColor = background
            let scrollView = NSScrollView()
            scrollView.documentView = textView
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = true
            scrollView.autohidesScrollers = true
            scrollView.scrollerStyle = .overlay
            scrollView.drawsBackground = true
            scrollView.backgroundColor = background
            scrollView.borderType = .noBorder
            scrollView.appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)  // scroller color
            return scrollView
        }

        // MARK: Editing

        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard textView === editor else { return true }
            typedTrigger = !accepting && replacementString.map { $0.count == 1 && ($0 == "." || $0.first!.isIdentifierCharacter) } ?? false
            return true
        }

        func textDidChange(_ notification: Notification) {
            highlightEditor()
            gutter.needsDisplay = true
            hideHover()
            model.codeChanged(editor.string)
            refreshOutput()
            if typedTrigger || suggestions.isVisible { updateSuggestions(force: false) }
            typedTrigger = false
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard (notification.object as? NSTextView) === editor else { return }
            editor.needsDisplay = true  // current-line highlight
            gutter?.needsDisplay = true  // active line number (nil while setting up)
            if suggestions.isVisible, !accepting {
                // Moving the caret out of the word closes the list.
                let cursor = editor.selectedRange()
                if cursor.length > 0 || completionStart.map({ cursor.location < $0 || cursor.location > wordEnd(from: $0) }) ?? true {
                    hideSuggestions()
                }
            }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard textView === editor else { return false }
            if suggestions.isVisible {
                switch selector {
                case #selector(NSResponder.moveDown(_:)):
                    suggestions.moveSelection(by: 1); return true
                case #selector(NSResponder.moveUp(_:)):
                    suggestions.moveSelection(by: -1); return true
                case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)):
                    suggestions.moveSelection(by: CompletionPanel.maxRows); return true
                case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)):
                    suggestions.moveSelection(by: -CompletionPanel.maxRows); return true
                case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                    if let item = suggestions.selectedItem { accept(item); return true }
                case #selector(NSResponder.cancelOperation(_:)):
                    hideSuggestions(); return true
                default:
                    break
                }
            }
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                textView.insertText("  ", replacementRange: textView.selectedRange())
                return true
            case #selector(NSResponder.insertNewline(_:)):
                // Keep the current indentation, and indent one more level after an opening bracket.
                let text = textView.string as NSString
                let cursor = textView.selectedRange().location
                let line = text.substring(with: text.lineRange(for: NSRange(location: cursor, length: 0)))
                var indent = String(line.prefix { $0 == " " || $0 == "\t" })
                if cursor > 0, "{[(".contains(text.substring(with: NSRange(location: cursor - 1, length: 1))) {
                    indent += "  "
                }
                textView.insertText("\n" + indent, replacementRange: textView.selectedRange())
                return true
            case #selector(NSTextView.complete(_:)):
                // ⌥Esc opens suggestions, like ⌃Space.
                updateSuggestions(force: true)
                return true
            default:
                return false
            }
        }

        private func highlightEditor() {
            guard let storage = editor.textStorage else { return }
            let all = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.setAttributes(Theme.baseAttributes, range: all)
            Highlighter.highlight(storage, in: all, typescript: model.language == .typescript)
            storage.endEditing()
        }

        // MARK: Suggestions

        private func wordEnd(from start: Int) -> Int {
            let text = editor.string as NSString
            var end = start
            while end < text.length, Character(UnicodeScalar(text.character(at: end)) ?? " ").isIdentifierCharacter { end += 1 }
            return end
        }

        /// Opens, refilters or closes the suggestion list for the word before the caret.
        /// `force` opens it even with nothing typed yet (⌃Space).
        private func updateSuggestions(force: Bool) {
            let text = editor.string as NSString
            let cursor = editor.selectedRange()
            guard cursor.length == 0, let storage = editor.textStorage else { return hideSuggestions() }
            var start = cursor.location
            while start > 0, Character(UnicodeScalar(text.character(at: start - 1)) ?? " ").isIdentifierCharacter { start -= 1 }
            let typed = text.substring(with: NSRange(location: start, length: cursor.location - start))
            let afterDot = start > 0 && text.character(at: start - 1) == UInt16(UInt8(ascii: "."))
            if typed.first?.isNumber == true
                || (!force && typed.isEmpty && !afterDot)
                || Highlighter.isInStringOrComment(storage, at: cursor.location) {
                return hideSuggestions()
            }
            if start == completionStart, !completionItems.isEmpty {
                return showSuggestions(typed: typed, start: start)
            }
            completionStart = start
            completionItems = []
            let code = editor.string
            model.checker.completions(code, language: model.language, at: cursor.location) { [weak self] items in
                guard let self, self.completionStart == start, self.editor.string.utf16.count >= start else { return }
                self.completionItems = items
                let now = self.editor.selectedRange().location
                guard now >= start else { return self.hideSuggestions() }
                let typedNow = (self.editor.string as NSString).substring(with: NSRange(location: start, length: now - start))
                self.showSuggestions(typed: typedNow, start: start)
            }
        }

        private func showSuggestions(typed: String, start: Int) {
            let lower = typed.lowercased()
            let prefixed = completionItems.filter { lower.isEmpty || $0.name.lowercased().hasPrefix(lower) }
            let fuzzy = lower.isEmpty ? [] : completionItems.filter {
                !$0.name.lowercased().hasPrefix(lower) && !CompletionPanel.matchedRanges(of: typed, in: $0.name).isEmpty
            }
            let matches = prefixed + fuzzy
            // Nothing to offer, or the only suggestion is exactly what's typed.
            if matches.isEmpty || (matches.count == 1 && matches[0].name == typed) { return hideSuggestions() }
            let anchor = editor.firstRect(forCharacterRange: NSRange(location: start, length: 0), actualRange: nil)
            hideHover()
            suggestions.show(matches, typed: typed, at: anchor.offsetBy(dx: -28, dy: 0), parent: editor.window)
        }

        private func accept(_ item: Completion) {
            guard let start = completionStart else { return }
            let cursor = editor.selectedRange().location
            accepting = true
            editor.insertText(item.name, replacementRange: NSRange(location: start, length: max(cursor - start, 0)))
            accepting = false
            hideSuggestions()
        }

        private func hideSuggestions() {
            completionStart = nil
            completionItems = []
            suggestions.hide()
        }

        // MARK: Hover

        private func hoverMoved(to index: Int?) {
            guard index != hoverIndex else { return }
            hoverIndex = index
            hoverWork?.cancel()
            hover.hide()
            guard let index, !suggestions.isVisible else { return }
            let work = DispatchWorkItem { [weak self] in self?.showHover(at: index) }
            hoverWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }

        private func showHover(at index: Int) {
            let code = editor.string
            let problems = model.diagnostics.filter { NSLocationInRange(index, $0.range) || $0.range.location == index }
            model.checker.quickInfo(code, language: model.language, at: index) { [weak self] info in
                guard let self, self.hoverIndex == index, self.editor.string == code else { return }
                let wordRange = info?.range ?? problems.first?.range ?? NSRange(location: index, length: 1)
                let anchor = self.editor.firstRect(forCharacterRange: wordRange, actualRange: nil)
                self.hover.show(problems: problems, signature: info?.text, typescript: self.model.language == .typescript,
                                at: anchor, parent: self.editor.window)
            }
        }

        private func hideHover() {
            hoverWork?.cancel()
            hoverIndex = nil
            hover.hide()
        }

        // MARK: Output

        func refreshOutput() {
            if model.activeTabID != shownTabID {
                // Another tab: show its code, with fresh undo history and the caret at the top.
                shownTabID = model.activeTabID
                hideSuggestions()
                hideHover()
                editor.string = model.code
                editor.undoManager?.removeAllActions()
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                editor.scroll(.zero)
                highlightEditor()
                gutter.needsDisplay = true
                editor.window?.makeFirstResponder(editor)
            }
            if model.language != shownLanguage {
                shownLanguage = model.language
                highlightEditor()
                hideSuggestions()
            }
            if model.diagnostics != editor.diagnostics {
                editor.diagnostics = model.diagnostics
            }
            guard model.outputVersion != shownVersion || model.diagnostics != shownDiagnostics else { return }
            shownVersion = model.outputVersion
            shownDiagnostics = model.diagnostics

            let result = NSMutableAttributedString()
            var colored: [(NSRange, NSColor?)] = []  // nil = syntax-highlight it as JS
            let code = model.code as NSString

            // Problems first, VS Code style: icon, message, ts(code), position. Each one links to its code.
            for problem in model.diagnostics {
                if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
                let location = min(problem.range.location, code.length)
                let column = location - code.lineRange(for: NSRange(location: location, length: 0)).location + 1
                let start = result.length
                result.append(NSAttributedString(string: "⊗ "))
                colored.append((NSRange(location: start, length: 1), Theme.error))
                let message = problem.text.replacingOccurrences(of: "\n", with: "\n  ")
                result.append(NSAttributedString(string: message))
                colored.append((NSRange(location: start + 2, length: (message as NSString).length), Theme.log))
                let detail = "  ts(\(problem.code)) [Ln \(problem.line), Col \(column)]"
                let detailStart = result.length
                result.append(NSAttributedString(string: detail))
                colored.append((NSRange(location: detailStart, length: (detail as NSString).length), Theme.inactiveIcon))
                result.addAttribute(.link, value: "runaijs://select/\(problem.range.location)/\(problem.range.length)",
                                    range: NSRange(location: start, length: result.length - start))
            }
            if !model.diagnostics.isEmpty, !model.output.isEmpty {
                result.append(NSAttributedString(string: "\n"))
            }

            for entry in model.output {
                if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
                let start = result.length
                result.append(NSAttributedString(string: entry.text))
                let range = NSRange(location: start, length: result.length - start)
                switch entry.kind {
                case .result: colored.append((range, nil))
                case .log: colored.append((range, Theme.log))
                case .warn: colored.append((range, Theme.warn))
                case .error: colored.append((range, Theme.error))
                }
            }
            result.addAttributes(Theme.baseAttributes, range: NSRange(location: 0, length: result.length))

            guard let storage = output.textStorage else { return }
            storage.beginEditing()
            storage.setAttributedString(result)
            for (range, color) in colored {
                if let color {
                    storage.addAttribute(.foregroundColor, value: color, range: range)
                } else {
                    Highlighter.highlight(storage, in: range)
                }
            }
            storage.endEditing()
        }

        /// Clicking a problem selects the code it refers to.
        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            guard let url = (link as? String).flatMap(URL.init(string:)), url.scheme == "runaijs" else { return false }
            let parts = url.pathComponents.compactMap(Int.init)
            guard parts.count == 2 else { return false }
            let length = (editor.string as NSString).length
            let location = min(parts[0], length)
            let range = NSRange(location: location, length: min(parts[1], length - location))
            editor.window?.makeFirstResponder(editor)
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
            return true
        }
    }
}

extension Character {
    var isIdentifierCharacter: Bool { isLetter || isNumber || self == "_" || self == "$" }
}

extension NSTextContainer {
    /// A TextKit 1 stack on `storage` with an unbounded container, i.e. no line wrapping.
    static func unbounded(in storage: NSTextStorage) -> NSTextContainer {
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        return container
    }
}

extension NSTextView {
    /// Settings shared by the editor and the results pane.
    func configureForCode() {
        let textView = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width, .height]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.drawsBackground = true
        textView.selectedTextAttributes = [.backgroundColor: Theme.selection]
        textView.typingAttributes = Theme.baseAttributes
        textView.defaultParagraphStyle = Theme.paragraph
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
    }
}

/// The code editor: draws error squiggles and the current-line box, and reports
/// hovering and the suggestion shortcut (⌃Space) to the coordinator.
final class EditorTextView: NSTextView {
    var diagnostics: [Diagnostic] = [] { didSet { needsDisplay = true } }
    var onHover: (Int?) -> Void = { _ in }
    var onRequestCompletions: () -> Void = {}
    var onDismissPopups: () -> Void = {}

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control, event.charactersIgnoringModifiers == " " {
            onRequestCompletions()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        onDismissPopups()
        super.mouseDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        onDismissPopups()
        return super.resignFirstResponder()
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onHover(characterIndex(under: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHover(nil)
    }

    /// The character directly under `point`, or nil over empty space.
    private func characterIndex(under point: NSPoint) -> Int? {
        guard let layoutManager, let textContainer else { return nil }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: inContainer, in: textContainer, fractionOfDistanceThroughGlyph: nil)
        guard glyph < layoutManager.numberOfGlyphs,
              layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(inContainer)
        else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        let character = (string as NSString).character(at: index)
        return character == 10 || character == 32 ? nil : index
    }

    // MARK: Drawing

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        // VS Code outlines the caret's line when nothing is selected.
        guard selectedRange().length == 0, let layoutManager else { return }
        let location = selectedRange().location
        let length = (string as NSString).length
        let line: NSRect
        if location >= length, !layoutManager.extraLineFragmentRect.isEmpty {
            line = layoutManager.extraLineFragmentRect  // the empty last line
        } else if length > 0 {
            line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(location, length - 1)),
                                                  effectiveRange: nil)
        } else {
            return
        }
        let box = NSRect(x: bounds.minX, y: line.minY + textContainerOrigin.y, width: bounds.width, height: line.height)
        Theme.currentLine.setStroke()
        let path = NSBezierPath(rect: box.insetBy(dx: 1, dy: 1))
        path.lineWidth = 2
        path.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let layoutManager, let textContainer, !diagnostics.isEmpty else { return }
        let length = (string as NSString).length
        Theme.error.setStroke()
        for diagnostic in diagnostics {
            let location = min(diagnostic.range.location, length)
            let range = NSRange(location: location, length: min(diagnostic.range.length, length - location))
            var rects: [NSRect] = []
            if range.length > 0 {
                let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                                                      in: textContainer) { rect, _ in rects.append(rect) }
            } else {
                // An error at the very end (e.g. "'}' expected"): mark a short stretch after the caret position.
                let caret = firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: nil)
                if let window {
                    let local = convert(window.convertFromScreen(caret), from: nil)
                    rects.append(NSRect(x: local.minX - textContainerOrigin.x, y: local.minY - textContainerOrigin.y, width: 8, height: local.height))
                }
            }
            for rect in rects {
                let r = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                guard r.intersects(dirtyRect.insetBy(dx: 0, dy: -4)) else { continue }
                squiggle(from: r.minX, to: max(r.maxX, r.minX + 6), baseline: r.maxY - 1.5)
            }
        }
    }

    private func squiggle(from start: CGFloat, to end: CGFloat, baseline y: CGFloat) {
        let path = NSBezierPath()
        path.lineWidth = 1
        var x = start
        path.move(to: NSPoint(x: x, y: y))
        var up = true
        while x < end {
            x += 2
            path.line(to: NSPoint(x: min(x, end), y: up ? y - 2 : y))
            up.toggle()
        }
        path.stroke()
    }
}

/// A split view whose divider uses VS Code's border color.
final class ThemedSplitView: NSSplitView {
    override var dividerColor: NSColor { Theme.border }
}
