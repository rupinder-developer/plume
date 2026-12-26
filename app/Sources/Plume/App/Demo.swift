import AppKit
import SwiftUI

/// `Plume --demo --demo-screen <name>` shows one screen with sample data and changes nothing on disk.
/// Used to make the website screenshots (scripts/screenshots.sh).
enum Demo {
    static let isOn = CommandLine.arguments.contains("--demo")

    static var screen: String {
        guard let i = CommandLine.arguments.firstIndex(of: "--demo-screen"), i + 1 < CommandLine.arguments.count else { return "panel" }
        return CommandLine.arguments[i + 1]
    }

    static let original = "hey so i looked into it, the issue is the token not refreshing when app is in background, i will fix it today probably and push the pr"

    @MainActor
    static func show() {
        ProviderStore.shared.applyDemo()
        StyleStore.shared.replaceAll(Style.builtIns + [
            Style(id: "jira", name: "Jira comment", instruction: "Clear and structured, with bullet points for steps and a short summary first."),
        ], voice: "Concise and friendly. No emojis. Keep ticket IDs, code and names exactly as written.")

        switch screen {
        case "onboarding-provider":
            Windows.showOnboarding(step: .provider)
        case "onboarding-setup":
            Navigation.shared.setupProvider = .codex
            Windows.showOnboarding(step: .setup)
        case "setup-local":
            ProviderStore.shared.demoSetStatus(.notInstalled, for: .local)
            Navigation.shared.setupProvider = .local
            Windows.showOnboarding(step: .setup)
        case "onboarding-access":
            Windows.showOnboarding(step: .accessibility)
        case "onboarding-done":
            Windows.showOnboarding(step: .done)
        case "menu":
            Windows.showDemo(title: "Menu", size: NSSize(width: 300, height: 10), view: MenuBarView())
        case "settings-general":
            Windows.showSettings(tab: .general)
        case "settings-providers":
            Windows.showSettings(tab: .providers)
        case "settings-styles":
            Windows.showSettings(tab: .styles)
        case "settings-updates":
            Updater.shared.applyDemo(AppRelease(version: "1.1.0",
                                                notes: "- Ollama models are found automatically\n- Faster first reply with Claude",
                                                zipURL: URL(string: "https://example.com")!, pageURL: URL(string: "https://example.com")!))
            Windows.showSettings(tab: .updates)
        case "panel-refine":
            let s = RewriteSession(original: original, targetApp: nil, styleID: "professional")
            s.applyDemo(versions: [
                .init(text: "Hey! I looked into it. The token isn't refreshing when the app is in the background. I'll push a fix today and share the PR.", request: nil, styleID: "rephrase"),
                .init(text: "Hi team, I've found the cause: the auth token isn't refreshing while the app is in the background. I'm working on a fix now.", request: "make it more formal, it's for my manager", styleID: "rephrase"),
                .init(text: "Hi team, I've found the cause: the auth token isn't refreshing while the app is in the background. I'm working on a fix, and the PR will be ready for review by 5 PM today.", request: "mention it'll be in review by 5pm", styleID: "rephrase"),
            ])
            PanelController.shared.present(s, near: nil, demo: true)
        case "panel-streaming":
            let s = RewriteSession(original: original, targetApp: nil, styleID: "rephrase")
            s.applyDemo(versions: [], streaming: "Hey! I looked into it. The token isn't refreshing when the app is in the")
            PanelController.shared.present(s, near: nil, demo: true)
        default: // "panel"
            let s = RewriteSession(original: original, targetApp: nil, styleID: "rephrase")
            s.applyDemo(versions: [
                .init(text: "Hey! I looked into it. The issue is that the token isn't refreshing when the app is in the background. I'll push a fix today and share the PR.", request: nil, styleID: "rephrase"),
            ])
            PanelController.shared.present(s, near: nil, demo: true)
        }
    }
}

/// `Plume --rewrite "text" [--style rephrase] [--provider claude|codex|local|apple] [--model haiku] [--effort low]`
/// prints the rewrite and exits. `Plume --status` prints what each provider looks like on this Mac.
/// Handy for bug reports and for testing providers without the UI.
enum CLI {
    static let isOn = ["--rewrite", "--status", "--where"].contains { CommandLine.arguments.contains($0) }

    static func value(_ flag: String) -> String? {
        guard let i = CommandLine.arguments.firstIndex(of: flag), i + 1 < CommandLine.arguments.count else { return nil }
        return CommandLine.arguments[i + 1]
    }

    /// Returns true when the app was started as a command.
    static func handle() -> Bool {
        guard isOn else { return false }
        Task { @MainActor in
            Env.refreshFromLoginShell()
            let store = ProviderStore.shared
            await store.refreshAll()
            if CommandLine.arguments.contains("--where") {
                // Prints what the shortcut would see in the frontmost app (for debugging panel placement).
                let c = await Selection.capture()
                print("app: \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "-")")
                print("text: \(c?.text.prefix(60) ?? "-")")
                print("bounds: \(c?.bounds.map { "\($0)" } ?? "none (panel would open at the mouse)")")
                exit(0)
            }
            if CommandLine.arguments.contains("--status") {
                print("PATH: \(Env.path)")
                print("Accessibility: \(Selection.isTrusted ? "allowed" : "not allowed") (AXIsProcessTrusted=\(AXIsProcessTrusted()))")
                for id in ProviderID.allCases {
                    let v = store.versions[id].map { " v\($0)" } ?? ""
                    print("\(id.rawValue): \(store.status(id).label)\(v) - \(store.status(id).detail)")
                    guard store.status(id).isReady else { continue }
                    for m in store.modelOptions(for: id) {
                        let efforts = store.effortLevels(for: id, model: m.id).map(\.id).joined(separator: ", ")
                        print("  \(m.id == store.model(for: id) ? "*" : "-") \(m.name)\(m.note.isEmpty ? "" : " · \(m.note)")\(m.isOlder ? " (older)" : "")\(m.defaultEffort.map { " default \($0.id)" } ?? "")\(efforts.isEmpty ? "" : " [\(efforts)]")")
                    }
                }
                exit(0)
            }
            let text = value("--rewrite") ?? ""
            let provider = value("--provider").flatMap(ProviderID.init(rawValue:)) ?? store.defaultProvider
            let model = value("--model") ?? store.model(for: provider)
            let effort = store.usableEffort(value("--effort").map(Effort.init) ?? store.effort(for: provider), for: provider, model: model)
            let style = StyleStore.shared.style(value("--style") ?? "rephrase")
            let start = Date()
            do {
                let engine = try store.engine(for: provider)
                var out = ""
                var first: TimeInterval?
                for try await chunk in engine.run(system: Prompt.system(voice: StyleStore.shared.voice),
                                                  prompt: Prompt.initial(text: text, style: style), model: model, effort: effort) {
                    if first == nil { first = Date().timeIntervalSince(start) }
                    out = Prompt.clean(chunk, original: text)
                }
                print(out)
                FileHandle.standardError.write(Data(String(format: "[%@ %@ effort=%@] first text %.1fs, done %.1fs\n",
                                                           provider.rawValue, model, effort?.id ?? "default", first ?? 0, Date().timeIntervalSince(start)).utf8))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        return true
    }
}
