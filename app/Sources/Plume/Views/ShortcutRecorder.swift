import AppKit
import ServiceManagement
import SwiftUI

/// Registers Plume's two global shortcuts and re-registers them when they change or are paused.
@MainActor
enum AppShortcuts {
    static let rephraseID: UInt32 = 1
    static let grammarID: UInt32 = 2

    static var rephrase: Shortcut { Shortcut.load(Prefs.rephraseShortcut, default: .rephraseDefault) }
    static var grammar: Shortcut { Shortcut.load(Prefs.grammarShortcut, default: .grammarDefault) }

    static func registerAll() {
        HotkeyCenter.shared.unregisterAll()
        guard !Prefs.bool(Prefs.pauseShortcuts, default: false), !Demo.isOn else { return }
        HotkeyCenter.shared.register(id: rephraseID, rephrase) {
            Task { @MainActor in await PanelController.shared.trigger(styleID: Style.rephrase.id) }
        }
        HotkeyCenter.shared.register(id: grammarID, grammar) {
            Task { @MainActor in await PanelController.shared.trigger(styleID: Style.grammar.id) }
        }
    }

    static func suspend() { HotkeyCenter.shared.unregisterAll() }
}

/// Shows a shortcut as key caps; click, then press new keys to change it. Esc cancels.
struct ShortcutRecorder: View {
    let key: String
    let defaultValue: Shortcut
    var big = false

    @State private var shortcut: Shortcut = .rephraseDefault
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            HStack(spacing: big ? 8 : 4) {
                if recording {
                    Text("Press keys…")
                        .font(.system(size: big ? 15 : 12))
                        .foregroundStyle(Theme.text2)
                        .padding(.horizontal, big ? 18 : 8).padding(.vertical, big ? 10 : 3)
                        .background(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white))
                } else {
                    ForEach(Array(shortcut.keys.enumerated()), id: \.offset) { _, k in KeyCap(key: k, big: big) }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to change")
        .contextMenu {
            Button("Reset to \(defaultValue.display)") { save(defaultValue) }
        }
        .onAppear { shortcut = Shortcut.load(key, default: defaultValue) }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        AppShortcuts.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil } // Esc
            if let s = Shortcut(event: event) { save(s); return nil }
            NSSound.beep()
            return nil
        }
    }

    private func save(_ s: Shortcut) {
        shortcut = s
        s.save(key)
        stop()
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false }
        AppShortcuts.registerAll()
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        guard !Demo.isOn else { return }
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
