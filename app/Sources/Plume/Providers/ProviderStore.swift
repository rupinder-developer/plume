import Foundation
import Observation

/// Knows which providers are installed and signed in, which model each one uses, and which is the default.
@MainActor @Observable
final class ProviderStore {
    static let shared = ProviderStore()

    private(set) var statuses: [ProviderID: ProviderStatus] = Dictionary(uniqueKeysWithValues: ProviderID.allCases.map { ($0, .checking) })
    private(set) var paths: [ProviderID: String] = [:]
    private(set) var versions: [ProviderID: String] = [:]
    private(set) var localModels: [String] = []
    /// Models each CLI reports for this account; empty until it answers.
    private var cliModels: [ProviderID: [ModelOption]] = [:]

    var defaultProvider: ProviderID {
        didSet { Prefs.set(defaultProvider.rawValue, Prefs.defaultProvider) }
    }
    /// nil = no fallback.
    var fallbackProvider: ProviderID? {
        didSet { Prefs.set(fallbackProvider?.rawValue ?? "", Prefs.fallbackProvider) }
    }
    var localKind: LocalServerKind {
        didSet {
            Prefs.set(localKind.rawValue, Prefs.localKind)
            if oldValue != localKind { localPort = localKind.defaultPort }
        }
    }
    var localPort: Int {
        didSet { Prefs.set(localPort, Prefs.localPort) }
    }
    /// Full address, used when the server is "Custom".
    var localCustomURL: String {
        didSet { Prefs.set(localCustomURL, Prefs.localBaseURL) }
    }

    var localBaseURL: String {
        localKind == .custom ? localCustomURL : "http://localhost:\(localPort)/v1"
    }

    /// Install/start/download commands for the chosen local server and port.
    var localSetupCommands: [SetupCommand] {
        let model = ProviderID.suggestedLocalModel
        switch localKind {
        case .ollama:
            let start = localPort == LocalServerKind.ollama.defaultPort
                ? SetupCommand(title: "Start Ollama in the background", command: "brew services start ollama", note: nil)
                : SetupCommand(title: "Start Ollama on port \(localPort)", command: "OLLAMA_HOST=127.0.0.1:\(localPort) ollama serve", note: "Keep this Terminal window open while you use Plume.")
            return [
                SetupCommand(title: "Install Ollama", command: "brew install ollama", note: "Or download it from ollama.com."),
                start,
                SetupCommand(title: "Download a small model", command: "ollama pull \(model)", note: "About 2–3 GB. Any model you've pulled shows up in Plume."),
            ]
        case .lmstudio:
            return [
                SetupCommand(title: "Install LM Studio", command: "brew install --cask lm-studio", note: "Or download it from lmstudio.ai. Open it once and download a model, e.g. Llama 3.2 3B."),
                SetupCommand(title: "Start its server on port \(localPort)", command: "lms server start --port \(localPort)", note: "Or in LM Studio: Developer → Start Server."),
            ]
        case .custom:
            return []
        }
    }
    private var models: [ProviderID: String] = [:]
    private var efforts: [ProviderID: Effort] = [:]
    private var pathOverrides: [ProviderID: String] = [:]

    /// Set in demo mode so screenshots never depend on what's installed.
    var demoOverride = false

    private init() {
        defaultProvider = ProviderID(rawValue: Prefs.string(Prefs.defaultProvider)) ?? .claude
        fallbackProvider = ProviderID(rawValue: Prefs.string(Prefs.fallbackProvider))
        let kind = LocalServerKind(rawValue: Prefs.string(Prefs.localKind)) ?? .ollama
        localKind = kind
        localPort = (UserDefaults.standard.object(forKey: Prefs.localPort) as? Int) ?? kind.defaultPort
        localCustomURL = Prefs.string(Prefs.localBaseURL, default: "http://localhost:8080/v1")
        for id in ProviderID.allCases {
            models[id] = UserDefaults.standard.string(forKey: Prefs.model(id))
            efforts[id] = Effort.levels([Prefs.string(Prefs.effort(id))]).first
            let p = Prefs.string(Prefs.cliPath(id))
            if !p.isEmpty { pathOverrides[id] = p }
        }
    }

    func status(_ id: ProviderID) -> ProviderStatus { statuses[id] ?? .checking }

    var readyProviders: [ProviderID] { ProviderID.allCases.filter { status($0).isReady } }

    // MARK: Models

    func model(for id: ProviderID) -> String {
        if let m = models[id] { return m }
        return id == .local ? localModels.first ?? "" : ""
    }

    func setModel(_ model: String, for id: ProviderID) {
        models[id] = model
        Prefs.set(model, Prefs.model(id))
    }

    func modelOptions(for id: ProviderID) -> [ModelOption] {
        switch id {
        case .claude, .codex:
            // Until the CLI answers, only its default is certain to work.
            return cliModels[id] ?? [ModelOption(id: "", name: "Default")]
        case .apple: return [ModelOption(id: "", name: "On-device", note: "offline")]
        case .local: return localModels.map { ModelOption(id: $0, name: $0, note: "") }
        }
    }

    /// The options for quick model menus: the current models, plus the one in use if it's older or a custom ID.
    func menuOptions(for id: ProviderID, including current: String? = nil) -> [ModelOption] {
        let all = modelOptions(for: id)
        var options = all.filter { !$0.isOlder }
        guard id.cliName != nil else { return options }
        for m in [model(for: id), current ?? ""] where !options.contains(where: { $0.id == m }) {
            if let older = all.first(where: { $0.id == m }) { options.append(older) }
            else if !m.isEmpty { options.append(ModelOption(id: m, name: m)) }
        }
        return options
    }

    /// The providers worth listing in a menu: those that work, plus the one in use.
    func menuProviders(including current: ProviderID) -> [ProviderID] {
        ProviderID.allCases.filter { status($0).isReady || $0 == current }
    }

    // MARK: Effort

    /// The effort chosen for a provider; nil = default.
    func effort(for id: ProviderID) -> Effort? { efforts[id] }

    func setEffort(_ effort: Effort?, for id: ProviderID) {
        efforts[id] = effort
        Prefs.set(effort?.id ?? "", Prefs.effort(id))
    }

    /// The effort levels to offer for a model. Empty when it has none, or the CLI didn't say.
    func effortLevels(for id: ProviderID, model: String) -> [Effort] {
        guard id.cliName != nil else { return [] }
        guard let option = modelOptions(for: id).first(where: { $0.id == model }) else { return Effort.common }
        // The default can stand for a model the list doesn't describe.
        if option.efforts == nil, model.isEmpty, cliModels[id] != nil { return Effort.common }
        return option.efforts ?? []
    }

    /// The effort to run with: the chosen one, unless this model is known not to support it.
    func usableEffort(_ effort: Effort?, for id: ProviderID, model: String) -> Effort? {
        guard let effort, id.cliName != nil else { return nil }
        // Before the CLI has answered there's nothing to check against: trust the saved choice.
        guard cliModels[id] != nil else { return effort }
        return effortLevels(for: id, model: model).contains(effort) ? effort : nil
    }

    /// What the CLI uses for this model when no effort is chosen; nil if it didn't say.
    func defaultEffort(for id: ProviderID, model: String) -> Effort? {
        modelOptions(for: id).first { $0.id == model }?.defaultEffort
    }

    /// "High", or "Default · Medium" when nothing is chosen.
    func effortTitle(_ effort: Effort?, for id: ProviderID, model: String) -> String {
        if let effort { return effort.name }
        return defaultEffort(for: id, model: model).map { "Default · \($0.name)" } ?? "Default"
    }

    /// The model that will run: "Haiku 5.5", "qwen3:4b". For a default, the model it stands for when known.
    func modelName(_ model: String, for id: ProviderID) -> String {
        if let option = modelOptions(for: id).first(where: { $0.id == model }) { return model.isEmpty && !option.note.isEmpty && id != .apple ? option.note : option.name }
        return model.isEmpty ? (id == .apple ? "On-device" : "Default") : model
    }

    // MARK: Paths

    func pathOverride(_ id: ProviderID) -> String { pathOverrides[id] ?? "" }

    func setPathOverride(_ path: String, for id: ProviderID) {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        pathOverrides[id] = trimmed.isEmpty ? nil : trimmed
        Prefs.set(trimmed, Prefs.cliPath(id))
    }

    private func executable(_ id: ProviderID) -> String? {
        if let o = pathOverrides[id] {
            let p = Shell.expand(o)
            return FileManager.default.isExecutableFile(atPath: p) ? p : nil
        }
        return id.cliName.flatMap(Env.which)
    }

    // MARK: Engines

    func engine(for id: ProviderID) throws -> RewriteEngine {
        switch id {
        case .claude:
            guard let p = paths[.claude] ?? executable(.claude) else { throw ProviderError("Claude Code isn't installed. Set it up in Settings → Providers.") }
            return ClaudeEngine(path: p)
        case .codex:
            guard let p = paths[.codex] ?? executable(.codex) else { throw ProviderError("Codex CLI isn't installed. Set it up in Settings → Providers.") }
            return CodexEngine(path: p)
        case .local:
            guard let url = URL(string: localBaseURL) else { throw ProviderError("The local server address isn't valid.") }
            return LocalEngine(baseURL: url)
        case .apple:
            return AppleEngine()
        }
    }

    // MARK: Detection

    private var refreshing: Set<ProviderID> = []

    private var lastFullRefresh = Date.distantPast

    /// Asks the CLIs again if it's been a while, so models released while Plume is running show up.
    func refreshIfStale() {
        guard Date().timeIntervalSince(lastFullRefresh) > 3600 else { return }
        lastFullRefresh = Date()
        Task { await refreshAll() }
    }

    func refreshAll() async {
        lastFullRefresh = Date()
        await withTaskGroup(of: Void.self) { group in
            for id in ProviderID.allCases { group.addTask { await self.refresh(id) } }
        }
    }

    func refresh(_ id: ProviderID) async {
        guard !demoOverride, !refreshing.contains(id) else { return }
        refreshing.insert(id)
        defer { refreshing.remove(id) }
        if statuses[id] == nil || statuses[id] == .notInstalled { statuses[id] = .checking }
        switch id {
        case .claude, .codex:
            let exe = executable(id)
            let result = await Task.detached { Self.checkCLI(id, path: exe) }.value
            paths[id] = exe
            versions[id] = result.version
            statuses[id] = result.status
            guard let exe, result.status.isReady else { cliModels[id] = nil; return }
            let found = await Task.detached {
                id == .claude ? ClaudeEngine.availableModels(path: exe) : CodexEngine.availableModels(path: exe)
            }.value
            // Keep the last good list if the CLI didn't answer this time.
            if !found.isEmpty { cliModels[id] = found }
        case .local:
            guard let url = URL(string: localBaseURL) else { statuses[id] = .unavailable("The address isn't valid."); return }
            do {
                let list = try await LocalEngine.models(baseURL: url)
                localModels = list
                if list.isEmpty {
                    statuses[id] = .unavailable("The server is running but has no models. Run: ollama pull \(ProviderID.suggestedLocalModel)")
                } else {
                    if models[.local].map({ !list.contains($0) }) ?? true { setModel(list[0], for: .local) }
                    statuses[id] = .ready("\(list.count) model\(list.count == 1 ? "" : "s") at \(url.host ?? ""):\(url.port ?? 0)")
                }
            } catch {
                localModels = []
                statuses[id] = .notInstalled
            }
        case .apple:
            statuses[id] = AppleEngine.availability
        }
    }

    /// Finds the CLI, its version, and whether it's signed in. Blocking.
    nonisolated static func checkCLI(_ id: ProviderID, path: String?) -> (status: ProviderStatus, version: String?) {
        guard let path else { return (.notInstalled, nil) }
        let versionOut = Shell.run(path, ["--version"], timeout: 15).out
        let version = versionOut.split(separator: " ").first { $0.first?.isNumber == true }.map(String.init)
            ?? versionOut.split(separator: " ").last.map(String.init)
        let shown = Shell.abbreviate(path)
        switch id {
        case .claude:
            let r = Shell.run(path, ["auth", "status", "--json"], timeout: 20)
            if let data = r.stdout.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let loggedIn = obj["loggedIn"] as? Bool {
                if loggedIn {
                    let account = Self.accountSummary(email: obj["email"] as? String, plan: obj["subscriptionType"] as? String)
                    return (.ready("\(shown) · \(account)"), version)
                }
                return (.signedOut("Installed at \(shown), not signed in"), version)
            }
            // Older versions without `auth status`: assume it works and let the first rewrite tell.
            return (r.ok ? .ready("\(shown) · signed in") : .ready(shown), version)
        case .codex:
            let r = Shell.run(path, ["login", "status"], timeout: 20)
            if r.ok {
                let account = CodexEngine.account(path: path)
                return (.ready("\(shown) · \(Self.accountSummary(email: account.email, plan: account.plan))"), version)
            }
            return (.signedOut("Installed at \(shown), not signed in"), version)
        default:
            return (.notInstalled, nil)
        }
    }

    /// "signed in as you@example.com · Pro plan", leaving out whatever the CLI didn't report.
    nonisolated static func accountSummary(email: String?, plan: String?) -> String {
        var text = "signed in"
        if let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty { text += " as \(email)" }
        if let plan = plan?.trimmingCharacters(in: .whitespacesAndNewlines), !plan.isEmpty {
            text += " · \(plan.replacingOccurrences(of: "_", with: " ").capitalized) plan"
        }
        return text
    }

    // MARK: Demo

    func demoSetStatus(_ status: ProviderStatus, for id: ProviderID) { statuses[id] = status }

    func applyDemo() {
        demoOverride = true
        statuses = [
            .claude: .ready("~/.local/bin/claude · signed in as you@example.com · Pro plan"),
            .codex: .notInstalled,
            .local: .ready("3 models at localhost:11434"),
            .apple: .ready("On-device model"),
        ]
        versions = [.claude: "2.1.332"]
        paths = [.claude: Shell.expand("~/.local/bin/claude")]
        localModels = ["gemma3:4b", "llama3.2:3b", "qwen3:4b"]
        let levels = Effort.levels(["low", "medium", "high", "xhigh", "max"])
        cliModels = [.claude: [("", "Default", "Opus"), ("haiku", "Haiku", "Fastest for quick answers"),
                               ("sonnet", "Sonnet", "Most efficient for simpler tasks"), ("opus", "Opus", "For complex work and everyday tasks")]
            .map { ModelOption(id: $0.0, name: $0.1, note: $0.2, efforts: levels, defaultEffort: Effort("medium")) }]
        models = [.claude: "haiku", .local: "gemma3:4b"]
        efforts = [:]
        defaultProvider = .claude
        fallbackProvider = .apple
    }
}
