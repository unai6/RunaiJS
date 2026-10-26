import AppKit

/// The current theme's colors and the code font, read from `Settings`.
/// Everything is computed, so views pick up changes when they restyle.
enum Theme {
    private static var palette: Palette { Settings.shared.theme.palette }
    private static func color(_ hex: KeyPath<Palette, UInt32>) -> NSColor { NSColor(hex: palette[keyPath: hex]) }

    static var isDark: Bool { palette.isDark }

    static var fontSize: CGFloat { Settings.shared.fontSize }
    static var font: NSFont {
        NSFont(name: Settings.shared.fontName, size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    }
    static var boldFont: NSFont { NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    /// VS Code's line height: 1.5 × the font size, rounded.
    static var lineHeight: CGFloat { (fontSize * 1.5).rounded() }

    // Chrome
    static var editorBackground: NSColor { color(\.editorBackground) }
    static var outputBackground: NSColor { color(\.outputBackground) }
    static var sidebarBackground: NSColor { color(\.sidebarBackground) }
    static var border: NSColor { color(\.border) }
    static var gutterBackground: NSColor { editorBackground }
    static var gutterText: NSColor { color(\.gutterText) }
    static var gutterActiveText: NSColor { color(\.gutterActiveText) }
    static var currentLine: NSColor { color(\.currentLine) }
    static var chromeText: NSColor { color(\.chromeText) }
    static var inactiveIcon: NSColor { color(\.inactiveIcon) }
    static var activeTabText: NSColor { color(\.activeTabText) }
    static var inactiveTabText: NSColor { color(\.inactiveTabText) }
    static var accent: NSColor { color(\.accent) }
    static var text: NSColor { color(\.text) }
    static var caret: NSColor { color(\.caret) }
    static var selection: NSColor { color(\.selection) }

    // Popups (hover info and suggestions)
    static var widgetBackground: NSColor { color(\.widgetBackground) }
    static var widgetBorder: NSColor { color(\.widgetBorder) }
    static var widgetSelection: NSColor { color(\.widgetSelection) }
    static var widgetHighlight: NSColor { color(\.widgetHighlight) }

    // Syntax
    static var comment: NSColor { color(\.comment) }
    static var string: NSColor { color(\.string) }
    static var controlKeyword: NSColor { color(\.controlKeyword) }
    static var keyword: NSColor { color(\.keyword) }
    static var type: NSColor { color(\.type) }
    static var number: NSColor { color(\.number) }
    static var function: NSColor { color(\.function) }
    static var variable: NSColor { color(\.variable) }

    // Output
    static var log: NSColor { color(\.log) }
    static var warn: NSColor { color(\.warn) }
    static var error: NSColor { color(\.error) }
    static var run: NSColor { color(\.run) }

    static var paragraph: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }

    static var baseAttributes: [NSAttributedString.Key: Any] {
        let font = font
        return [
            .font: font,
            .foregroundColor: text,
            .paragraphStyle: paragraph,
            // Center glyphs in the taller fixed line.
            .baselineOffset: (lineHeight - (font.ascender - font.descender)) / 2,
        ]
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// Regex-based highlighting that follows how VS Code themes color JavaScript and TypeScript.
enum Highlighter {
    private static let controlKeywords = "await|break|case|catch|continue|debugger|default|do|else|export|finally|for|from|if|import|return|switch|throw|try|while|with|yield"
    private static let keywords = "async|class|const|delete|extends|function|get|in|instanceof|let|new|of|set|static|super|this|typeof|var|void"
    private static let typeScriptKeywords = "abstract|accessor|as|asserts|declare|enum|implements|infer|interface|is|keyof|namespace|override|private|protected|public|readonly|satisfies|type|unique"
    private static let primitiveTypes = "any|bigint|boolean|never|number|object|string|symbol|unknown"

    // One left-to-right pass, so a `//` inside a string is never taken for a comment.
    // Groups: 1 comment, 2 string, 3 control keyword, 4 keyword or literal, 5 primitive type,
    // 6 number, 7 function name, 8 capitalized name (a class or type), 9 other identifier.
    private static func makeRegex(typescript: Bool) -> NSRegularExpression {
        try! NSRegularExpression(pattern: [
            #"(//[^\n]*|/\*[\s\S]*?(?:\*/|$))"#,
            #"("(?:\\.|[^"\\\n])*"?|'(?:\\.|[^'\\\n])*'?|`(?:\\[\s\S]|[^`\\])*`?)"#,
            #"(?<![\w$.])("# + controlKeywords + #")(?![\w$])"#,
            #"(?<![\w$.])("# + keywords + (typescript ? "|" + typeScriptKeywords : "") + #"|true|false|null|undefined|NaN|Infinity)(?![\w$])"#,
            #"(?<![\w$.])("# + (typescript ? primitiveTypes : "(?!)") + #")(?![\w$])"#,
            #"(?<![\w$])(0[xXbBoO][\da-fA-F_]+n?|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?n?|\.\d[\d_]*(?:[eE][+-]?\d+)?)(?![\w$])"#,
            #"([A-Za-z_$][\w$]*)(?=\s*(?:<[^<>()]*>)?\s*\()"#,
            #"(?<![\w$])([A-Z][\w$]*)"#,
            #"([A-Za-z_$][\w$]*)"#,
        ].joined(separator: "|"))
    }

    private static let javaScriptRegex = makeRegex(typescript: false)
    private static let typeScriptRegex = makeRegex(typescript: true)

    static func highlight(_ storage: NSTextStorage, in range: NSRange, typescript: Bool = false) {
        let regex = typescript ? typeScriptRegex : javaScriptRegex
        let colors: [Int: NSColor] = [
            1: Theme.comment, 2: Theme.string, 3: Theme.controlKeyword, 4: Theme.keyword, 5: Theme.type,
            6: Theme.number, 7: Theme.function, 8: Theme.type, 9: Theme.variable,
        ]
        regex.enumerateMatches(in: storage.string, range: range) { match, _, _ in
            guard let match else { return }
            for group in 1...9 where match.range(at: group).location != NSNotFound {
                storage.addAttribute(.foregroundColor, value: colors[group]!, range: match.range(at: group))
                return
            }
        }
    }

    /// Whether `location` is inside a string or comment, judging by the colors `highlight` applied.
    static func isInStringOrComment(_ storage: NSTextStorage, at location: Int) -> Bool {
        guard location > 0, location <= storage.length else { return false }
        let color = storage.attribute(.foregroundColor, at: location - 1, effectiveRange: nil) as? NSColor
        return color == Theme.string || color == Theme.comment
    }
}
