import AppKit

/// A borderless, non-activating window in VS Code's widget style. It floats as a
/// child of the editor's window and never takes focus, so typing keeps going to the editor.
class PopupPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hasShadow = true
        backgroundColor = .clear
        isOpaque = false
        let frame = NSView()
        frame.wantsLayer = true
        frame.layer?.borderWidth = 1
        frame.layer?.cornerRadius = 4
        frame.layer?.masksToBounds = true
        contentView = frame
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Shows the panel just below (or above) `anchor`, a rect in screen coordinates,
    /// switching sides when the preferred one would run off the screen.
    func show(size: NSSize, below anchor: NSRect, preferAbove: Bool = false, parent: NSWindow?) {
        let screen = parent?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        let belowY = anchor.minY - size.height - 2
        let aboveY = anchor.maxY + 2
        var y = preferAbove ? aboveY : belowY
        if preferAbove, y + size.height > screen.maxY { y = belowY }
        if !preferAbove, y < screen.minY { y = aboveY }
        let x = min(max(anchor.minX, screen.minX), screen.maxX - size.width)
        // Colors are read on every show, so they follow theme changes.
        contentView?.layer?.backgroundColor = Theme.widgetBackground.cgColor
        contentView?.layer?.borderColor = Theme.widgetBorder.cgColor
        appearance = NSAppearance(named: Theme.isDark ? .darkAqua : .aqua)
        setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        if let parent, self.parent !== parent {
            self.parent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
        }
        orderFront(nil)
    }

    func hide() {
        guard isVisible else { return }
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}

/// Hover information: errors at the mouse plus the hovered symbol's type.
final class HoverPanel: PopupPanel {
    private let label = NSTextField(wrappingLabelWithString: "")
    private static let maxWidth: CGFloat = 520
    private static let padding: CGFloat = 8

    override init() {
        super.init()
        label.isSelectable = false
        label.drawsBackground = false
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView!.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: contentView!.leadingAnchor, constant: Self.padding),
            label.trailingAnchor.constraint(equalTo: contentView!.trailingAnchor, constant: -Self.padding),
            label.topAnchor.constraint(equalTo: contentView!.topAnchor, constant: Self.padding - 2),
        ])
    }

    /// `problems` are error messages with their TypeScript codes; `signature` is quick info.
    func show(problems: [Diagnostic], signature: String?, typescript: Bool, at anchor: NSRect, parent: NSWindow?) {
        let text = NSMutableAttributedString()
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Theme.fontSize), .foregroundColor: Theme.chromeText]
        let faint: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: Theme.fontSize), .foregroundColor: Theme.inactiveIcon]
        for (i, problem) in problems.enumerated() {
            if i > 0 { text.append(NSAttributedString(string: "\n", attributes: body)) }
            text.append(NSAttributedString(string: problem.text, attributes: body))
            if problem.code > 0 { text.append(NSAttributedString(string: "  ts(\(problem.code))", attributes: faint)) }
        }
        if let signature {
            if text.length > 0 { text.append(NSAttributedString(string: "\n\n", attributes: body)) }
            // The first line is code (the type); anything after a blank line is JSDoc text.
            let parts = signature.components(separatedBy: "\n\n")
            let code = NSTextStorage(string: parts[0], attributes: [.font: Theme.font, .foregroundColor: Theme.text])
            Highlighter.highlight(code, in: NSRange(location: 0, length: code.length), typescript: true)
            text.append(code)
            if parts.count > 1 {
                text.append(NSAttributedString(string: "\n\n", attributes: body))
                text.append(Self.markdown(parts.dropFirst().joined(separator: "\n\n"), attributes: body))
            }
        }
        guard text.length > 0 else { return hide() }
        label.attributedStringValue = text
        let bounds = text.boundingRect(with: NSSize(width: Self.maxWidth, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
        label.preferredMaxLayoutWidth = ceil(bounds.width) + 4
        let size = NSSize(width: ceil(bounds.width) + 4 + Self.padding * 2, height: ceil(bounds.height) + Self.padding * 2)
        show(size: size, below: anchor, preferAbove: true, parent: parent)
    }

    /// JSDoc comments are Markdown: show bold as bold, `code` in the editor font and links in the link color.
    private static func markdown(_ source: String, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return NSAttributedString(string: source, attributes: attributes)
        }
        let result = NSMutableAttributedString(string: String(parsed.characters), attributes: attributes)
        var location = 0
        for run in parsed.runs {
            let length = (String(parsed[run.range].characters) as NSString).length
            let range = NSRange(location: location, length: length)
            if let intent = run.inlinePresentationIntent {
                if intent.contains(.code) { result.addAttribute(.font, value: Theme.font, range: range) }
                if intent.contains(.stronglyEmphasized) { result.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: Theme.fontSize), range: range) }
            }
            if run.link != nil { result.addAttribute(.foregroundColor, value: Theme.widgetHighlight, range: range) }
            location += length
        }
        return result
    }
}

/// The suggestion list. The editor drives it: it filters, moves the selection
/// and accepts, while this only displays and reports clicks.
final class CompletionPanel: PopupPanel, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private(set) var items: [Completion] = []
    private var typed = ""
    var onAccept: (Completion) -> Void = { _ in }

    static var rowHeight: CGFloat { Theme.lineHeight + 4 }
    static let width: CGFloat = 380
    static let maxRows = 10

    override init() {
        super.init()
        let column = NSTableColumn(identifier: .init("item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.frame = contentView!.bounds
        scroll.autoresizingMask = [.width, .height]
        contentView!.addSubview(scroll)
    }

    var selectedItem: Completion? { table.selectedRow >= 0 && table.selectedRow < items.count ? items[table.selectedRow] : nil }

    func show(_ items: [Completion], typed: String, at anchor: NSRect, parent: NSWindow?) {
        let previous = selectedItem
        self.items = items
        self.typed = typed
        table.rowHeight = Self.rowHeight
        table.reloadData()
        let row = previous.flatMap { old in items.firstIndex { $0.name == old.name } } ?? 0
        select(row)
        let height = CGFloat(min(items.count, Self.maxRows)) * Self.rowHeight + 2
        show(size: NSSize(width: Self.width, height: height), below: anchor, parent: parent)
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        select((table.selectedRow + delta + items.count) % items.count)
    }

    private func select(_ row: Int) {
        guard row < items.count else { return }
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
        table.enumerateAvailableRowViews { view, _ in view.needsDisplay = true }
    }

    @objc private func clicked() {
        if let item = selectedItem { onAccept(item) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { CompletionRowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let (symbol, color) = Self.icon(for: item.kind)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: item.kind) ?? NSImage())
        icon.contentTintColor = color
        icon.symbolConfiguration = .init(pointSize: 11, weight: .regular)

        // Highlight the typed characters in the name, as VS Code does.
        let name = NSMutableAttributedString(string: item.name, attributes: [.font: Theme.font, .foregroundColor: Theme.chromeText])
        for range in Self.matchedRanges(of: typed, in: item.name) {
            name.addAttributes([.foregroundColor: Theme.widgetHighlight, .font: Theme.boldFont], range: range)
        }
        let label = NSTextField(labelWithAttributedString: name)
        label.lineBreakMode = .byTruncatingTail
        let kind = NSTextField(labelWithString: item.kind)
        kind.font = .systemFont(ofSize: 11)
        kind.textColor = Theme.inactiveIcon
        kind.setContentCompressionResistancePriority(.required, for: .horizontal)

        let stack = NSStackView(views: [icon, label, NSView(), kind])
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 0, right: 8)
        stack.setHuggingPriority(.defaultLow, for: .horizontal)
        return stack
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        table.enumerateAvailableRowViews { view, _ in view.needsDisplay = true }
    }

    /// Where the typed characters appear in `name`: a prefix, or else in order (fuzzy).
    static func matchedRanges(of typed: String, in name: String) -> [NSRange] {
        guard !typed.isEmpty else { return [] }
        let n = name as NSString
        if n.lowercased.hasPrefix(typed.lowercased()) { return [NSRange(location: 0, length: (typed as NSString).length)] }
        var ranges: [NSRange] = []
        var index = 0
        for unit in typed.lowercased().utf16 {
            while index < n.length, String(utf16CodeUnits: [n.character(at: index)], count: 1).lowercased().utf16.first != unit { index += 1 }
            guard index < n.length else { return [] }
            ranges.append(NSRange(location: index, length: 1))
            index += 1
        }
        return ranges
    }

    /// VS Code's symbol icon colors.
    private static func icon(for kind: String) -> (String, NSColor) {
        let purple = NSColor(hex: 0xB180D7), blue = NSColor(hex: 0x75BEFF), orange = NSColor(hex: 0xEE9D28)
        switch kind {
        case "method", "function", "local function", "constructor", "construct": return ("cube", purple)
        case "property", "getter", "setter", "accessor": return ("wrench", blue)
        case "var", "let", "const", "local var", "parameter", "using", "await using": return ("x.square", blue)
        case "class", "local class": return ("c.square", orange)
        case "interface": return ("i.square", blue)
        case "type", "type parameter", "primitive type", "alias": return ("t.square", blue)
        case "enum": return ("e.square", orange)
        case "enum member": return ("e.square", blue)
        case "module", "external module name": return ("curlybraces", Theme.chromeText)
        case "keyword": return ("k.square", Theme.chromeText)
        case "string": return ("textformat", Theme.chromeText)
        default: return ("square", Theme.chromeText)
        }
    }
}

/// Draws the selected suggestion with VS Code's list selection color.
private final class CompletionRowView: NSTableRowView {
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {
        Theme.widgetSelection.setFill()
        bounds.fill()
    }
    override var isEmphasized: Bool { get { true } set {} }
    override func draw(_ dirtyRect: NSRect) {
        if isSelected { drawSelection(in: dirtyRect) }
    }
}
