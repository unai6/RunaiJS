import AppKit

/// Line numbers for the editor. It sits beside the editor's scroll view rather than
/// being an NSRulerView, because on current macOS a ruler is drawn over the text.
final class LineNumberGutter: NSView {
    /// Room for four digits in the code font, plus padding.
    static var width: CGFloat {
        ceil(("0000" as NSString).size(withAttributes: [.font: Theme.font]).width) + 16
    }
    private weak var textView: NSTextView?

    init(textView: NSTextView) {
        self.textView = textView
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Theme.gutterBackground.setFill()
        bounds.fill()
        guard let textView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
              let clipView = textView.enclosingScrollView?.contentView else { return }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: Theme.font,
            .foregroundColor: Theme.gutterText,
        ]
        var active = attributes
        active[.foregroundColor] = Theme.gutterActiveText
        let text = textView.string as NSString
        let offset = textView.textContainerInset.height - clipView.bounds.origin.y
        // VS Code brightens the caret's line number.
        let caretLine = text.substring(to: min(textView.selectedRange().location, text.length)).reduce(1) { $1 == "\n" ? $0 + 1 : $0 }

        func draw(_ number: Int, atLineTop top: CGFloat) {
            let attributes = number == caretLine ? active : attributes
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: Self.width - size.width - 10, y: top + offset + (Theme.lineHeight - size.height) / 2),
                       withAttributes: attributes)
        }

        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: clipView.bounds, in: container)
        let visibleChars = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)

        var line = 1
        text.substring(to: visibleChars.location).forEach { if $0 == "\n" { line += 1 } }

        var index = visibleChars.location
        while index < min(NSMaxRange(visibleChars) + 1, text.length) {
            let lineRange = text.lineRange(for: NSRange(location: index, length: 0))
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: lineRange.location),
                                                          effectiveRange: nil)
            draw(line, atLineTop: fragment.minY)
            index = NSMaxRange(lineRange)
            line += 1
        }
        // The empty line after a trailing newline (or an empty document) has no characters.
        if !layoutManager.extraLineFragmentRect.isEmpty {
            draw(text.components(separatedBy: "\n").count, atLineTop: layoutManager.extraLineFragmentRect.minY)
        }
    }
}
