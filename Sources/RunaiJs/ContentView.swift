import SwiftUI

struct ContentView: View {
    @StateObject private var model = PlaygroundModel()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color(nsColor: Theme.border))
                .frame(width: 1)
            VStack(spacing: 0) {
                PlaygroundView(model: model)
                Rectangle()
                    .fill(Color(nsColor: Theme.border))
                    .frame(height: 1)
                statusBar
            }
        }
        .background(Color(nsColor: Theme.editorBackground))
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 44, height: 44)
                .help("RunaiJs")
                .padding(.top, 12)
                .padding(.bottom, 6)

            SidebarButton(title: "Run", systemImage: "play.fill", tint: Color(nsColor: Theme.run)) {
                model.run()
            }
            .keyboardShortcut("r", modifiers: .command)
            .help("Run (⌘R)")

            SidebarButton(title: "Stop", systemImage: "stop.fill", tint: Color(nsColor: Theme.error)) {
                model.stop()
            }
            .keyboardShortcut(".", modifiers: .command)
            .disabled(!model.isRunning)
            .help(model.isRunning ? "Stop the running code, timers and requests (⌘.)" : "Nothing is running")

            SidebarButton(title: "Auto", systemImage: "bolt.fill", tint: Color(nsColor: Theme.widgetHighlight), isOn: model.autoRun) {
                model.autoRun.toggle()
            }
            .help(model.autoRun ? "Auto-run is on: code runs as you type" : "Auto-run is off: press ⌘R to run")

            Spacer()
        }
        .frame(width: 68)
        .background(Color(nsColor: Theme.sidebarBackground))
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            // VS Code's problem counter.
            HStack(spacing: 3) {
                Image(systemName: "xmark.circle")
                Text("\(model.diagnostics.count)")
            }
            .foregroundStyle(Color(nsColor: model.diagnostics.isEmpty ? Theme.chromeText : Theme.error))
            .help(model.diagnostics.isEmpty ? "No problems" : "\(model.diagnostics.count) type or syntax errors")
            if model.isRunning {
                ProgressView().controlSize(.mini)
            }
            if let error = model.unplacedError {
                Text(error)
                    .foregroundStyle(Color(nsColor: Theme.error))
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text(model.isRunning && model.status.hasPrefix("Ran") ? "Running…" : model.status)
            }
            Spacer()
            Text(model.autoRun ? "Auto-run on" : "Auto-run off · ⌘R to run")
            Picker("Language", selection: $model.language) {
                ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.mini)
            .fixedSize()
            .help("Language of the code in the editor")
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(Color(nsColor: Theme.chromeText))
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(Color(nsColor: Theme.sidebarBackground))
    }
}

/// A square icon button with a caption, for the sidebar. `isOn` makes it a toggle.
private struct SidebarButton: View {
    let title: String
    let systemImage: String
    let tint: Color
    var isOn: Bool? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(highlighted ? tint.opacity(0.16) : Color.white.opacity(hovering && isEnabled ? 0.07 : 0))
                    )
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(iconColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var highlighted: Bool { isOn == true || (isOn == nil && isEnabled && hovering) }

    private var iconColor: Color {
        if !isEnabled { return Color(nsColor: Theme.gutterText) }
        if isOn == false { return Color(nsColor: Theme.inactiveIcon) }
        return tint
    }
}
