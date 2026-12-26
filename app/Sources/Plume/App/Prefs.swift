import Foundation

/// UserDefaults keys. Everything Plume remembers lives here (no files, no accounts).
enum Prefs {
    static let hasOnboarded = "hasOnboarded"
    /// Set before Plume restarts itself during setup, so setup reopens at the same step.
    static let resumeOnboarding = "onboarding.resume"
    /// Show the feather in the menu bar. Off = Plume keeps running, hidden; reopen it from Spotlight.
    static let showMenuBarIcon = "showMenuBarIcon"
    /// Temporarily ignore the global shortcuts.
    static let pauseShortcuts = "pauseShortcuts"
    static let rephraseShortcut = "shortcut.rephrase"
    static let grammarShortcut = "shortcut.grammar"

    static let defaultProvider = "provider.default"
    /// Used when the default provider fails (offline, signed out, rate-limited). Empty = none.
    static let fallbackProvider = "provider.fallback"
    static let localBaseURL = "provider.local.baseURL"
    static let localKind = "provider.local.kind"
    static let localPort = "provider.local.port"
    static func model(_ id: ProviderID) -> String { "provider.\(id.rawValue).model" }
    /// Empty = the default effort.
    static func effort(_ id: ProviderID) -> String { "provider.\(id.rawValue).effort" }
    static func cliPath(_ id: ProviderID) -> String { "provider.\(id.rawValue).path" }

    /// "My voice": added to every rewrite.
    static let voice = "voice"
    static let styles = "styles"
    /// The user's login-shell PATH, cached so the first rewrite after launch is fast.
    static let loginPath = "env.loginPath"

    static let autoCheckUpdates = "autoCheckUpdates"
    static let autoInstallUpdates = "autoInstallUpdates"
    static let lastUpdateCheck = "lastUpdateCheck"

    static func bool(_ key: String, default value: Bool = true) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    static func string(_ key: String, default value: String = "") -> String {
        UserDefaults.standard.string(forKey: key) ?? value
    }

    /// Demo mode (screenshots) never writes anything.
    static func set(_ value: Any?, _ key: String) {
        guard !Demo.isOn else { return }
        UserDefaults.standard.set(value, forKey: key)
    }
}
