import AppKit
import Combine

/// Every color the app uses. One per theme; `Theme` reads the current one.
struct Palette {
    var isDark: Bool

    // Chrome
    var editorBackground: UInt32
    var outputBackground: UInt32
    var sidebarBackground: UInt32
    var border: UInt32
    var gutterText: UInt32
    var gutterActiveText: UInt32
    var currentLine: UInt32
    var chromeText: UInt32
    var inactiveIcon: UInt32
    var activeTabText: UInt32
    var inactiveTabText: UInt32
    var accent: UInt32
    var text: UInt32
    var caret: UInt32
    var selection: UInt32

    // Popups (hover info and suggestions)
    var widgetBackground: UInt32
    var widgetBorder: UInt32
    var widgetSelection: UInt32
    var widgetHighlight: UInt32

    // Syntax
    var comment: UInt32
    var string: UInt32
    var controlKeyword: UInt32
    var keyword: UInt32
    var type: UInt32
    var number: UInt32
    var function: UInt32
    var variable: UInt32

    // Output
    var log: UInt32
    var warn: UInt32
    var error: UInt32
    var run: UInt32
}

enum ThemeName: String, CaseIterable, Identifiable {
    case darkModern, darkPlus, lightModern, monokai, oneDarkPro

    var id: Self { self }

    var title: String {
        switch self {
        case .darkModern: "Dark Modern"
        case .darkPlus: "Dark+"
        case .lightModern: "Light Modern"
        case .monokai: "Monokai"
        case .oneDarkPro: "One Dark Pro"
        }
    }

    /// Colors from the VS Code themes of the same names.
    var palette: Palette {
        switch self {
        case .darkModern:
            Palette(isDark: true,
                    editorBackground: 0x1F1F1F, outputBackground: 0x181818, sidebarBackground: 0x181818, border: 0x2B2B2B,
                    gutterText: 0x6E7681, gutterActiveText: 0xCCCCCC, currentLine: 0x282828, chromeText: 0xCCCCCC,
                    inactiveIcon: 0x868686, activeTabText: 0xFFFFFF, inactiveTabText: 0x9D9D9D, accent: 0x0078D4,
                    text: 0xD4D4D4, caret: 0xAEAFAD, selection: 0x264F78,
                    widgetBackground: 0x202020, widgetBorder: 0x454545, widgetSelection: 0x04395E, widgetHighlight: 0x2AAAFF,
                    comment: 0x6A9955, string: 0xCE9178, controlKeyword: 0xC586C0, keyword: 0x569CD6, type: 0x4EC9B0,
                    number: 0xB5CEA8, function: 0xDCDCAA, variable: 0x9CDCFE,
                    log: 0xCCCCCC, warn: 0xCCA700, error: 0xF14C4C, run: 0x89D185)
        case .darkPlus:
            Palette(isDark: true,
                    editorBackground: 0x1E1E1E, outputBackground: 0x1E1E1E, sidebarBackground: 0x252526, border: 0x3C3C3C,
                    gutterText: 0x858585, gutterActiveText: 0xC6C6C6, currentLine: 0x282828, chromeText: 0xCCCCCC,
                    inactiveIcon: 0x858585, activeTabText: 0xFFFFFF, inactiveTabText: 0x969696, accent: 0x007ACC,
                    text: 0xD4D4D4, caret: 0xAEAFAD, selection: 0x264F78,
                    widgetBackground: 0x252526, widgetBorder: 0x454545, widgetSelection: 0x04395E, widgetHighlight: 0x18A3FF,
                    comment: 0x6A9955, string: 0xCE9178, controlKeyword: 0xC586C0, keyword: 0x569CD6, type: 0x4EC9B0,
                    number: 0xB5CEA8, function: 0xDCDCAA, variable: 0x9CDCFE,
                    log: 0xCCCCCC, warn: 0xCCA700, error: 0xF14C4C, run: 0x89D185)
        case .lightModern:
            Palette(isDark: false,
                    editorBackground: 0xFFFFFF, outputBackground: 0xF8F8F8, sidebarBackground: 0xF8F8F8, border: 0xE5E5E5,
                    gutterText: 0x6E7681, gutterActiveText: 0x171184, currentLine: 0xEEEEEE, chromeText: 0x3B3B3B,
                    inactiveIcon: 0x616161, activeTabText: 0x3B3B3B, inactiveTabText: 0x868686, accent: 0x005FB8,
                    text: 0x3B3B3B, caret: 0x000000, selection: 0xADD6FF,
                    widgetBackground: 0xF8F8F8, widgetBorder: 0xC8C8C8, widgetSelection: 0xD6EBFF, widgetHighlight: 0x0066BF,
                    comment: 0x008000, string: 0xA31515, controlKeyword: 0xAF00DB, keyword: 0x0000FF, type: 0x267F99,
                    number: 0x098658, function: 0x795E26, variable: 0x001080,
                    log: 0x3B3B3B, warn: 0xBF8803, error: 0xE51400, run: 0x388A34)
        case .monokai:
            Palette(isDark: true,
                    editorBackground: 0x272822, outputBackground: 0x1E1F1C, sidebarBackground: 0x1E1F1C, border: 0x414339,
                    gutterText: 0x90908A, gutterActiveText: 0xC2C2BF, currentLine: 0x3E3D32, chromeText: 0xCCCCCC,
                    inactiveIcon: 0x90908A, activeTabText: 0xFFFFFF, inactiveTabText: 0xCCCCC7, accent: 0xF92672,
                    text: 0xF8F8F2, caret: 0xF8F8F0, selection: 0x49483E,
                    widgetBackground: 0x1E1F1C, widgetBorder: 0x75715E, widgetSelection: 0x414339, widgetHighlight: 0xF92672,
                    comment: 0x88846F, string: 0xE6DB74, controlKeyword: 0xF92672, keyword: 0x66D9EF, type: 0xA6E22E,
                    number: 0xAE81FF, function: 0xA6E22E, variable: 0xF8F8F2,
                    log: 0xF8F8F2, warn: 0xE6DB74, error: 0xF92672, run: 0xA6E22E)
        case .oneDarkPro:
            Palette(isDark: true,
                    editorBackground: 0x282C34, outputBackground: 0x21252B, sidebarBackground: 0x21252B, border: 0x181A1F,
                    gutterText: 0x495162, gutterActiveText: 0xABB2BF, currentLine: 0x2C313C, chromeText: 0x9DA5B4,
                    inactiveIcon: 0x6B717D, activeTabText: 0xDCDCDC, inactiveTabText: 0x828997, accent: 0x528BFF,
                    text: 0xABB2BF, caret: 0x528BFF, selection: 0x3E4451,
                    widgetBackground: 0x21252B, widgetBorder: 0x3E4451, widgetSelection: 0x2C313A, widgetHighlight: 0x61AFEF,
                    comment: 0x7F848E, string: 0x98C379, controlKeyword: 0xC678DD, keyword: 0xC678DD, type: 0xE5C07B,
                    number: 0xD19A66, function: 0x61AFEF, variable: 0xE06C75,
                    log: 0xABB2BF, warn: 0xE5C07B, error: 0xE06C75, run: 0x98C379)
        }
    }
}

/// Font and theme, saved between launches. Changes are published, and `changes`
/// fires for the AppKit views (editor, results, popups) to restyle themselves.
final class Settings: ObservableObject {
    static let shared = Settings()
    static let fontSizes: ClosedRange<CGFloat> = 9...28
    static let defaultFontSize: CGFloat = 13
    static let defaultFontName = "Menlo"

    @Published var theme: ThemeName {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "theme") }
    }
    @Published var fontSize: CGFloat {
        didSet { UserDefaults.standard.set(Double(fontSize), forKey: "fontSize") }
    }
    @Published var fontName: String {
        didSet { UserDefaults.standard.set(fontName, forKey: "fontName") }
    }

    private init() {
        let defaults = UserDefaults.standard
        theme = defaults.string(forKey: "theme").flatMap(ThemeName.init(rawValue:)) ?? .darkModern
        let size = defaults.double(forKey: "fontSize")
        fontSize = size > 0 ? min(max(CGFloat(size), Self.fontSizes.lowerBound), Self.fontSizes.upperBound) : Self.defaultFontSize
        let name = defaults.string(forKey: "fontName") ?? Self.defaultFontName
        fontName = NSFont(name: name, size: 12) != nil ? name : Self.defaultFontName
    }

    /// Fires after any setting changes (on the next main-queue turn, once the new value is stored;
    /// unlike RunLoop.main this also fires while the font-size slider is being dragged).
    var changes: AnyPublisher<Void, Never> {
        objectWillChange.receive(on: DispatchQueue.main).map { _ in () }.eraseToAnyPublisher()
    }

    /// Installed fixed-width font families, for the font picker.
    static let monospacedFamilies: [String] = {
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.filter { family in
            guard let member = manager.availableMembers(ofFontFamily: family)?.first,
                  let name = member.first as? String,
                  let font = NSFont(name: name, size: 12) else { return false }
            return font.isFixedPitch && !family.hasPrefix(".")
        }
    }()

    /// The PostScript name of a family's regular face, which `fontName` stores.
    static func regularFace(of family: String) -> String? {
        NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12)?.fontName
    }
}
