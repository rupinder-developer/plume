import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General", providers = "Providers", styles = "Styles", updates = "Updates"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .providers: "sparkles"
        case .styles: "textformat"
        case .updates: "arrow.down.circle"
        }
    }
}

enum OnboardingStep: Int, CaseIterable {
    case provider, setup, accessibility, done
}

@MainActor @Observable
final class Navigation {
    static let shared = Navigation()
    var settingsTab: SettingsTab = .general
    var onboardingStep: OnboardingStep = .provider
    var setupProvider: ProviderID = .claude
}

/// Plume's windows are plain AppKit windows hosting SwiftUI, so they can be opened from anywhere
/// (the shortcut, the menu, a relaunch from Spotlight) without a SwiftUI scene being on screen.
@MainActor
enum Windows {
    private static var settings: NSWindow?
    private static var onboarding: NSWindow?
    private static var demo: NSWindow?

    static func showSettings(tab: SettingsTab? = nil) {
        if let tab { Navigation.shared.settingsTab = tab }
        if settings == nil {
            settings = make(title: "Plume Settings", size: NSSize(width: 640, height: 600),
                            view: SettingsView().preferredColorScheme(.dark))
        }
        bringForward(settings!)
    }

    static func showOnboarding(step: OnboardingStep? = nil) {
        if let step { Navigation.shared.onboardingStep = step }
        if onboarding == nil {
            onboarding = make(title: "Welcome to Plume", size: NSSize(width: 540, height: 560),
                              view: OnboardingView().preferredColorScheme(.dark))
        }
        bringForward(onboarding!)
    }

    static func closeOnboarding() {
        onboarding?.close()
    }

    /// Used by demo mode for screenshots: one window showing any view.
    static func showDemo(title: String, size: NSSize, view: some View) {
        demo?.close()
        let w = make(title: title, size: size, view: view.preferredColorScheme(.dark))
        demo = w
        bringForward(w)
    }

    private static func make(title: String, size: NSSize, view: some View) -> NSWindow {
        let host = NSHostingController(rootView: view.frame(width: size.width).frame(minHeight: size.height, alignment: .top).background(Theme.bg))
        host.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .visible
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        return window
    }

    private static func bringForward(_ window: NSWindow) {
        // Screenshots (demo mode): show the window without taking focus from what you're doing.
        if Demo.isOn { window.orderFrontRegardless(); return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // Don't start with a text field focused.
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
    }

    static var anyVisible: Bool {
        [settings, onboarding, demo].contains { $0?.isVisible == true }
    }

    static func closeAll() {
        settings?.close()
        onboarding?.close()
        demo?.close()
    }
}
