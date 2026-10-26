import AppKit

/// VS Code's default "Dark Modern" theme, with its "Dark+" syntax colors.
/// Shared by the editor, the results pane and the window chrome.
enum Theme {
    /// VS Code's default editor font on macOS, one point above its default size.
    static let fontSize: CGFloat = 13
    static let font = NSFont(name: "Menlo", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
    static let boldFont = NSFont(name: "Menlo-Bold", size: fontSize) ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .bold)
    /// VS Code's line height for a 13 pt font (1.5 × the size, rounded).
    static let lineHeight: CGFloat = 20

    // Chrome
    static let editorBackground = NSColor(hex: 0x1F1F1F)
    static let outputBackground = NSColor(hex: 0x181818)
    static let sidebarBackground = NSColor(hex: 0x181818)
    static let border = NSColor(hex: 0x2B2B2B)
    static let gutterBackground = editorBackground
    static let gutterText = NSColor(hex: 0x6E7681)
    static let gutterActiveText = NSColor(hex: 0xCCCCCC)
    static let currentLine = NSColor(hex: 0x282828)
    static let chromeText = NSColor(hex: 0xCCCCCC)
    static let inactiveIcon = NSColor(hex: 0x868686)
    static let accent = NSColor(hex: 0x0078D4)
    static let text = NSColor(hex: 0xD4D4D4)
    static let caret = NSColor(hex: 0xAEAFAD)
    static let selection = NSColor(hex: 0x264F78)

    // Popups (hover info and suggestions)
    static let widgetBackground = NSColor(hex: 0x202020)
    static let widgetBorder = NSColor(hex: 0x454545)
    static let widgetSelection = NSColor(hex: 0x04395E)
    static let widgetHighlight = NSColor(hex: 0x2AAAFF)

    // Syntax (Dark+)
    static let comment = NSColor(hex: 0x6A9955)
    static let string = NSColor(hex: 0xCE9178)
    static let controlKeyword = NSColor(hex: 0xC586C0)
    static let keyword = NSColor(hex: 0x569CD6)
    static let type = NSColor(hex: 0x4EC9B0)
    static let number = NSColor(hex: 0xB5CEA8)
    static let function = NSColor(hex: 0xDCDCAA)
    static let variable = NSColor(hex: 0x9CDCFE)

    // Output
    static let log = NSColor(hex: 0xCCCCCC)
    static let warn = NSColor(hex: 0xCCA700)
    static let error = NSColor(hex: 0xF14C4C)
    static let run = NSColor(hex: 0x89D185)

    static let paragraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }()

    static var baseAttributes: [NSAttributedString.Key: Any] {
        [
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

/// Regex-based highlighting that follows how VS Code's Dark+ colors JavaScript and TypeScript.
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

    private static let colors: [Int: NSColor] = [
        1: Theme.comment, 2: Theme.string, 3: Theme.controlKeyword, 4: Theme.keyword, 5: Theme.type,
        6: Theme.number, 7: Theme.function, 8: Theme.type, 9: Theme.variable,
    ]

    static func highlight(_ storage: NSTextStorage, in range: NSRange, typescript: Bool = false) {
        let regex = typescript ? typeScriptRegex : javaScriptRegex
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
