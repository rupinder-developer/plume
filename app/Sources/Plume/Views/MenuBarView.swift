import SwiftUI

/// The menu under the feather in the menu bar.
struct MenuBarView: View {
    @State private var store = ProviderStore.shared
    @State private var updater = Updater.shared
    @AppStorage(Prefs.pauseShortcuts) private var pauseShortcuts = false
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SpectrumLine(flowing: false).padding(.horizontal, -6).padding(.top, -6).padding(.bottom, 4)
            HStack(spacing: 6) {
                Circle().fill(store.status(store.defaultProvider).isReady ? Theme.good : Theme.warn).frame(width: 6, height: 6)
                Text(statusText).font(.system(size: 11)).foregroundStyle(Theme.text3).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)

            if let release = updater.pendingRelease {
                MenuItem(title: updater.isReadyToInstall ? "Update to \(release.version) and relaunch" : "Update to \(release.version)",
                         icon: "arrow.down.circle.fill", highlight: true) {
                    Task { await updater.installNow() }
                }
            }
            Divider().padding(.vertical, 4)
            MenuItem(title: "Rephrase selection", shortcut: AppShortcuts.rephrase.display) { trigger(Style.rephrase.id) }
            MenuItem(title: "Fix grammar only", shortcut: AppShortcuts.grammar.display) { trigger(Style.grammar.id) }
            Divider().padding(.vertical, 4)

            let id = store.defaultProvider
            let model = store.model(for: id)
            Menu {
                ModelMenuItems(provider: id, model: model) {
                    store.defaultProvider = $0
                    store.setModel($1, for: $0)
                }
            } label: {
                SubmenuLabel(title: "Model", value: "\(id.shortName) · \(store.modelName(model, for: id))")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)

            if !store.effortLevels(for: id, model: model).isEmpty {
                let effort = store.usableEffort(store.effort(for: id), for: id, model: model)
                Menu {
                    EffortMenuItems(provider: id, model: model, effort: effort) { store.setEffort($0, for: id) }
                } label: {
                    SubmenuLabel(title: "Effort", value: store.effortTitle(effort, for: id, model: model))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
            }

            ToggleItem(title: "Pause shortcuts", isOn: $pauseShortcuts)
                .onChange(of: pauseShortcuts) { _, _ in AppShortcuts.registerAll() }
            ToggleItem(title: "Show icon in menu bar", isOn: Binding(get: { showMenuBarIcon }, set: { on in
                showMenuBarIcon = on
                if !on {
                    closeMenu()
                    DispatchQueue.main.async { Self.explainHiddenIcon() }
                }
            }))
            Divider().padding(.vertical, 4)
            MenuItem(title: "Settings…", shortcut: "⌘,") { closeMenu(); Windows.showSettings() }
            MenuItem(title: "Quit Plume completely", shortcut: "⌘Q") { AppDelegate.quitForReal() }
                .keyboardShortcut("q")
        }
        .padding(6)
        .frame(width: 300)
        .background(Color(white: 0.055))
        .onAppear { store.refreshIfStale() }
    }

    private var statusText: String {
        let id = store.defaultProvider
        let status = store.status(id)
        if Prefs.bool(Prefs.pauseShortcuts, default: false) { return "Paused" }
        guard status.isReady else { return "\(id.name): \(status.label.lowercased())" }
        return "Ready · \(id.name) · \(store.modelName(store.model(for: id), for: id))"
    }

    private func trigger(_ styleID: String) {
        closeMenu()
        // Give focus back to the app you were in, then read its selection.
        NSApp.hide(nil)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            await PanelController.shared.trigger(styleID: styleID)
        }
    }

    private func closeMenu() {
        StatusItemController.shared.closeMenu()
    }

    static func explainHiddenIcon() {
        let alert = NSAlert()
        alert.messageText = "Plume is still running"
        alert.informativeText = "Your shortcuts keep working. To see Settings again, open Plume from Spotlight or your Applications folder."
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

private struct MenuItem: View {
    let title: String
    var icon: String?
    var shortcut: String?
    var highlight = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 12)) }
                Text(title).font(.system(size: 13, weight: highlight ? .semibold : .regular))
                Spacer()
                if let shortcut { Text(shortcut).font(.system(size: 12)).foregroundStyle(hover ? Color.black.opacity(0.55) : Theme.text3) }
            }
            .foregroundStyle(hover ? .black : Theme.text)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 5).fill(hover ? Color.white : (highlight ? Theme.accentSoft : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct SubmenuLabel: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.text)
            Spacer()
            Text(value).font(.system(size: 12)).foregroundStyle(Theme.text3).lineLimit(1)
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.text3)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

private struct ToggleItem: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundStyle(Theme.text)
            Spacer()
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.monoSmall)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
    }
}
