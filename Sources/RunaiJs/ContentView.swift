import AppKit
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: PlaygroundModel
    /// Observed so the SwiftUI chrome redraws when the theme or font changes.
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(Color(nsColor: Theme.border))
                .frame(width: 1)
            VStack(spacing: 0) {
                TabBar(model: model)
                PlaygroundView(model: model)
                Rectangle()
                    .fill(Color(nsColor: Theme.border))
                    .frame(height: 1)
                statusBar
            }
        }
        .background(Color(nsColor: Theme.editorBackground))
        .preferredColorScheme(Theme.isDark ? .dark : .light)
    }

    // Keyboard shortcuts for these live in the menus (Main.swift).
    private var sidebar: some View {
        VStack(spacing: 14) {
            SidebarButton(title: "Run", systemImage: "play.fill", tint: Color(nsColor: Theme.run)) {
                model.run()
            }
            .help("Run (⌘R)")
            .padding(.top, 14)

            SidebarButton(title: "Stop", systemImage: "stop.fill", tint: Color(nsColor: Theme.error)) {
                model.stop()
            }
            .disabled(!model.isRunning)
            .help(model.isRunning ? "Stop the running code, timers and requests (⌘.)" : "Nothing is running")

            SidebarButton(title: "Auto", systemImage: "bolt.fill", tint: Color(nsColor: Theme.widgetHighlight), isOn: model.autoRun) {
                model.autoRun.toggle()
            }
            .help(model.autoRun ? "Auto-run is on: code runs as you type" : "Auto-run is off: press ⌘R to run")

            SidebarButton(title: "Clear", systemImage: "trash", tint: Color(nsColor: Theme.chromeText)) {
                model.clearOutput()
            }
            .help("Clear this tab's results (⌘K)")

            Spacer()

            SidebarButton(title: "Settings", systemImage: "gearshape", tint: Color(nsColor: Theme.chromeText),
                          isOn: model.showsSettings ? true : nil) {
                model.showsSettings.toggle()
            }
            .help("Theme and font (⌘,)")
            .popover(isPresented: $model.showsSettings, arrowEdge: .trailing) {
                SettingsView()
            }

            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .help("RunaiJs")
                .padding(.bottom, 12)
        }
        .frame(width: 68)
        .background(Color(nsColor: Theme.sidebarBackground))
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            // Only errors that can't be placed on a line show here; everything else is on the right.
            if let error = model.unplacedError {
                Text(error)
                    .foregroundStyle(Color(nsColor: Theme.error))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            HStack(spacing: 10) {
                if model.isRunning {
                    ProgressView().controlSize(.mini)
                }
                Text(model.isRunning && model.status.hasPrefix("Ran") ? "Running…" : model.status)
                    .help("How long the last run took")
                HStack(spacing: 2) {
                    Image(systemName: "xmark.circle")
                    Text("\(model.diagnostics.count)")
                }
                .foregroundStyle(Color(nsColor: model.diagnostics.isEmpty ? Theme.inactiveIcon : Theme.error))
                .help(model.diagnostics.isEmpty ? "No type or syntax errors" : "\(model.diagnostics.count) type or syntax errors")
                Text(model.autoRun ? "Auto-run on" : "Auto-run off · ⌘R to run")
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundStyle(Color(nsColor: Theme.inactiveIcon))
            Picker("Language", selection: $model.language) {
                ForEach(Language.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
            .help("Language of the code in this tab")
        }
        .foregroundStyle(Color(nsColor: Theme.chromeText))
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Color(nsColor: Theme.sidebarBackground))
    }
}

extension PlaygroundModel {
    /// Closes a tab, first asking when it has code, since closing deletes it.
    func requestCloseTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        if !tab.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let alert = NSAlert()
            alert.messageText = "Close “\(tab.title)”?"
            alert.informativeText = "Its code will be deleted. This can't be undone."
            alert.addButton(withTitle: "Close Tab")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        closeTab(id)
    }

    /// Closes every tab except `id`, first asking when any of them has code.
    func requestCloseOtherTabs(_ id: UUID) {
        let others = tabs.filter { $0.id != id }
        let withCode = others.filter { !$0.code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !withCode.isEmpty {
            let alert = NSAlert()
            alert.messageText = others.count == 1 ? "Close 1 other tab?" : "Close \(others.count) other tabs?"
            alert.informativeText = "Their code will be deleted. This can't be undone."
            alert.addButton(withTitle: "Close Tabs")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        selectTab(id)
        others.forEach { closeTab($0.id) }
    }
}

/// VS Code-style editor tabs: language badge, title from the first line, close button,
/// and "+" right after the last tab. Double-click or right-click the empty space for a new tab.
private struct TabBar: View {
    @ObservedObject var model: PlaygroundModel

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(model.tabs) { tab in
                            TabItem(tab: tab, isActive: tab.id == model.activeTabID,
                                    isRenaming: model.renamingTabID == tab.id,
                                    select: { model.selectTab(tab.id) },
                                    close: { model.requestCloseTab(tab.id) },
                                    startRenaming: { model.renamingTabID = tab.id },
                                    finishRenaming: { name in
                                        if let name { model.renameTab(tab.id, to: name) }
                                        model.renamingTabID = nil
                                    })
                                .id(tab.id)
                                .contextMenu {
                                    Button("New Tab", action: model.newTab)
                                    Divider()
                                    Button("Rename Tab…") { model.renamingTabID = tab.id }
                                    Button("Close Tab") { model.requestCloseTab(tab.id) }
                                    Button("Close Other Tabs") { model.requestCloseOtherTabs(tab.id) }
                                        .disabled(model.tabs.count == 1)
                                }
                        }
                        Button(action: model.newTab) {
                            Image(systemName: "plus")
                                .font(.system(size: 12))
                                .frame(width: 32, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(nsColor: Theme.inactiveIcon))
                        .help("New tab (⌘T)")
                        .id("new-tab")
                        // The rest of the bar.
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2, perform: model.newTab)
                            .contextMenu { Button("New Tab", action: model.newTab) }
                    }
                    .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .leading)
                }
                .onChange(of: model.activeTabID) { _, id in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
                }
            }
        }
        .frame(height: 35)
        .background(Color(nsColor: Theme.sidebarBackground))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color(nsColor: Theme.border)).frame(height: 1)
        }
    }
}

private struct TabItem: View {
    let tab: Tab
    let isActive: Bool
    let isRenaming: Bool
    let select: () -> Void
    let close: () -> Void
    let startRenaming: () -> Void
    /// The new name, or nil when renaming was cancelled.
    let finishRenaming: (String?) -> Void
    @State private var hovering = false
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(tab.language == .typescript ? "TS" : "JS")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(nsColor: tab.language == .typescript ? NSColor(hex: 0x3178C6) : NSColor(hex: 0xCBCB41)))
            if isRenaming {
                // Return saves, Esc cancels, clicking elsewhere saves. Empty goes back to the automatic title.
                TextField("Tab name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: Theme.activeTabText))
                    .frame(width: max(80, CGFloat(draft.count) * 7 + 12))
                    .focused($fieldFocused)
                    .onSubmit { finishRenaming(draft) }
                    .onExitCommand { finishRenaming(nil) }
                    .onChange(of: fieldFocused) { _, focused in
                        if !focused { finishRenaming(draft) }
                    }
                    .onAppear {
                        draft = tab.customTitle ?? tab.title
                        DispatchQueue.main.async { fieldFocused = true }
                    }
            } else {
                Text(tab.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .foregroundStyle(Color(nsColor: isActive ? Theme.activeTabText : Theme.inactiveTabText))
            }
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 16, height: 16)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(hovering ? 0.08 : 0)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(nsColor: Theme.chromeText))
            .opacity(isActive || hovering ? 1 : 0)
            .help("Close tab (⌘W)")
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 35)
        .background(Color(nsColor: isActive ? Theme.editorBackground : Theme.sidebarBackground))
        .overlay(alignment: .top) {
            if isActive { Rectangle().fill(Color(nsColor: Theme.accent)).frame(height: 1) }
        }
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color(nsColor: Theme.border)).frame(width: 1)
        }
        .overlay(alignment: .bottom) {
            // The active tab merges into the editor below it.
            if isActive { Rectangle().fill(Color(nsColor: Theme.editorBackground)).frame(height: 1) }
        }
        .contentShape(Rectangle())
        // Selecting doesn't wait to see whether a second click follows; the second one starts renaming.
        .simultaneousGesture(TapGesture().onEnded(select))
        .simultaneousGesture(TapGesture(count: 2).onEnded(startRenaming))
        .onHover { hovering = $0 }
        .help("\(tab.title) · double-click to rename")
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
