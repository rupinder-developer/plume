import AppKit
import SwiftUI

@main
struct PlumeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // The menu bar icon is an AppKit status item (StatusItem.swift) and every window is AppKit too
        // (Windows.swift). SwiftUI needs one scene, so this one is never shown; it only provides the app menu.
        MenuBarExtra("Plume", isInserted: .constant(false)) { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { Windows.showSettings() }.keyboardShortcut(",")
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Windows.showSettings(tab: .updates)
                    Task { await Updater.shared.check() }
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by "Quit Plume completely", the only quit that really quits.
    private static var quitRequested = false

    @MainActor
    static func quitForReal() {
        quitRequested = true
        NSApp.terminate(nil)
    }

    /// Quits and opens Plume again (used after granting Accessibility, which macOS often applies only to a new process).
    @MainActor
    static func relaunch(resumeAt step: OnboardingStep? = nil) {
        if let step { Prefs.set(step.rawValue, Prefs.resumeOnboarding) }
        let pid = ProcessInfo.processInfo.processIdentifier
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\"",
                              "sh", String(pid), Bundle.main.bundleURL.path]
        try? relaunch.run()
        quitForReal()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.accessory)

        if CLI.handle() { return }
        if Demo.isOn {
            Task { @MainActor in Demo.show() }
            return
        }

        Task { @MainActor in
            StatusItemController.shared.start()
            Selection.startPreparingApps()
            AppShortcuts.registerAll()
            let store = ProviderStore.shared
            // A fast first check with the cached PATH, then again with the login shell's (it may have changed).
            await store.refreshAll()
            await Task.detached { Env.refreshFromLoginShell() }.value
            await store.refreshAll()
        }
        Task { @MainActor in
            let resume = UserDefaults.standard.object(forKey: Prefs.resumeOnboarding) as? Int
            Prefs.set(nil, Prefs.resumeOnboarding)
            if let resume, let step = OnboardingStep(rawValue: resume) {
                // Back from a restart during setup: skip ahead if the permission is now there.
                Windows.showOnboarding(step: step == .accessibility && Selection.isTrusted ? .done : step)
            } else if !Prefs.bool(Prefs.hasOnboarded, default: false) {
                Windows.showOnboarding(step: .provider)
            }
            // `Plume --update-now`: check, download and install straight away (for testing releases).
            if CommandLine.arguments.contains("--update-now") {
                let updater = Updater.shared
                await updater.check()
                print("Update check: \(updater.state)")
                if updater.pendingRelease != nil { await updater.installNow() }
                print("Update result: \(updater.state)")
            } else {
                Updater.shared.start()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// ⌘Q (or Quit from the Dock/Activity Monitor's polite quit) closes Plume's windows but keeps it running,
    /// so the shortcut keeps working. Only "Quit Plume completely", logout and shutdown really quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.quitRequested, !Self.isSystemQuit, !Demo.isOn, !CLI.isOn else { return .terminateNow }
        MainActor.assumeIsolated {
            Windows.closeAll()
            PanelController.shared.close()
        }
        return .terminateCancel
    }

    /// Log out, restart and shut down send a quit event with a reason; those must always quit.
    private static var isSystemQuit: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication
        else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    /// Opening Plume again (Spotlight, Finder, Dock) while it's running shows Settings, which is the way
    /// back when the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if Prefs.bool(Prefs.hasOnboarded, default: false) { Windows.showSettings() } else { Windows.showOnboarding() }
        }
        // false: we've shown our own window; SwiftUI must not open anything else.
        return false
    }
}
