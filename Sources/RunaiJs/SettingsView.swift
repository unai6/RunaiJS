import SwiftUI

/// The settings popover from the gear in the sidebar: theme, code font and size.
/// Changes apply immediately and are saved.
struct SettingsView: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                label("Theme")
                VStack(spacing: 2) {
                    ForEach(ThemeName.allCases) { theme in
                        ThemeRow(theme: theme, isSelected: settings.theme == theme) { settings.theme = theme }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Code font")
                Picker("Code font", selection: family) {
                    ForEach(Settings.monospacedFamilies, id: \.self) { family in
                        Text(family).font(.custom(family, size: 12)).tag(family)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Font size")
                HStack(spacing: 10) {
                    Slider(value: $settings.fontSize, in: Settings.fontSizes, step: 1)
                    Stepper(value: $settings.fontSize, in: Settings.fontSizes, step: 1) {
                        Text("\(Int(settings.fontSize)) pt")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Reset to Defaults") {
                    settings.theme = .darkModern
                    settings.fontName = Settings.defaultFontName
                    settings.fontSize = Settings.defaultFontSize
                }
                .disabled(settings.theme == .darkModern && settings.fontName == Settings.defaultFontName
                          && settings.fontSize == Settings.defaultFontSize)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    /// The picker works with family names; the setting stores the regular face's PostScript name.
    private var family: Binding<String> {
        Binding(
            get: { NSFont(name: settings.fontName, size: 12)?.familyName ?? Settings.defaultFontName },
            set: { settings.fontName = Settings.regularFace(of: $0) ?? Settings.defaultFontName }
        )
    }
}

/// A theme with a strip of its background and syntax colors.
private struct ThemeRow: View {
    let theme: ThemeName
    let isSelected: Bool
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                swatch
                Text(theme.title)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.primary.opacity(isSelected ? 0.1 : hovering ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var swatch: some View {
        let palette = theme.palette
        return HStack(spacing: 3) {
            ForEach([palette.keyword, palette.string, palette.function, palette.type], id: \.self) { hex in
                Circle().fill(Color(nsColor: NSColor(hex: hex))).frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 18)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: NSColor(hex: palette.editorBackground))))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.primary.opacity(0.15)))
    }
}
