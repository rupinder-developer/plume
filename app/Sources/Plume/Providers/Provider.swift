import Foundation

enum ProviderID: String, CaseIterable, Codable, Identifiable {
    case claude, codex, local, apple

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex CLI"
        case .local: "Local model"
        case .apple: "Apple Intelligence"
        }
    }

    /// Short name for the panel header ("Claude · Haiku").
    var shortName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .local: "Local"
        case .apple: "Apple"
        }
    }

    var tagline: String {
        switch self {
        case .claude: "Uses your Claude plan"
        case .codex: "Uses your ChatGPT plan"
        case .local: "Ollama or LM Studio, offline"
        case .apple: "On-device, private, free"
        }
    }

    var cliName: String? {
        switch self {
        case .claude: "claude"
        case .codex: "codex"
        default: nil
        }
    }
}

enum ProviderStatus: Equatable {
    case checking
    case ready(String)
    case notInstalled
    case signedOut(String)
    case unavailable(String)

    var isReady: Bool { if case .ready = self { true } else { false } }

    var label: String {
        switch self {
        case .checking: "Checking…"
        case .ready: "Ready"
        case .notInstalled: "Not installed"
        case .signedOut: "Needs sign-in"
        case .unavailable: "Not available"
        }
    }

    var detail: String {
        switch self {
        case .checking: "Looking for it on this Mac…"
        case .ready(let s), .signedOut(let s), .unavailable(let s): s
        case .notInstalled: "Not found on this Mac"
        }
    }
}

/// A model a CLI reports. Nothing here is built into Plume, so new models show up as soon as the CLI knows them.
struct ModelOption: Identifiable, Hashable {
    /// What is passed to the CLI; empty = the CLI's own default.
    let id: String
    let name: String
    /// The CLI's description. For the default: the name of the model it stands for.
    var note = ""
    /// A superseded or pinned version: kept out of the short menus, listed under "More models" in Settings.
    var isOlder = false
    /// Effort levels the CLI reports for this model; nil when it didn't say.
    var efforts: [Effort]?
    /// What the CLI uses when no effort is chosen; nil when it didn't say.
    var defaultEffort: Effort?

    /// "Default · Opus 5.6", "Haiku 5.5".
    var title: String { id.isEmpty && !note.isEmpty ? "\(name) · \(note)" : name }

    /// `title` plus a one-word hint: "Haiku 5.5 · fastest".
    var menuTitle: String {
        guard !id.isEmpty, let hint else { return title }
        return "\(name) · \(hint)"
    }

    /// One word for what the model is good at, picked from the CLI's own description, so it also works for models
    /// released after this version of Plume. nil when the description doesn't say.
    var hint: String? {
        let text = note.lowercased()
        if text.contains("legacy") || text.contains("previous generation") { return nil }
        let words = [("toughest", "strongest"), ("most capable", "strongest"), ("fastest", "fastest"),
                     ("affordable", "light"), ("efficient", "efficient"), ("fast", "fast"),
                     ("complex", "strong"), ("everyday", "everyday")]
        return words.first { text.contains($0.0) }?.1
    }

    /// Marks all but the newest version of each family ("gpt-6.2-sol", "gpt-6.1-sol"…) as older.
    static func markOlder(_ options: [ModelOption]) -> [ModelOption] {
        func parts(_ id: String) -> (version: String, family: String)? {
            guard let m = id.wholeMatch(of: #/([a-z]+)-(\d+(?:\.\d+)*)-([a-z]+)/#) else { return nil }
            return (String(m.2), "\(m.1)-\(m.3)")
        }
        var newest: [String: String] = [:]
        for case let p? in options.map({ parts($0.id) }) {
            if let best = newest[p.family], !AppVersion.isNewer(p.version, than: best) { continue }
            newest[p.family] = p.version
        }
        return options.map { o in
            var o = o
            if let p = parts(o.id), newest[p.family] != p.version { o.isOlder = true }
            return o
        }
    }
}

/// How long a model thinks before it answers. The levels come from the CLI; nil (no effort) means its default.
struct Effort: Hashable, Identifiable {
    let id: String
    init(_ id: String) { self.id = id }

    var name: String { id == "xhigh" ? "Extra high" : id.prefix(1).uppercased() + id.dropFirst() }

    /// Agent modes that keep working or start helpers; they make no sense for a rewrite.
    private static let agentModes: Set = ["ultra", "persistent"]

    static func levels(_ raw: [String]) -> [Effort] {
        raw.filter { !$0.isEmpty && !agentModes.contains($0) }.map(Effort.init)
    }

    /// Offered for custom model IDs, which no CLI describes.
    static let common = levels(["low", "medium", "high"])
}

/// Something that can rewrite text. `run` yields the full text so far each time more arrives.
protocol RewriteEngine {
    func run(system: String, prompt: String, model: String, effort: Effort?) -> AsyncThrowingStream<String, Error>
}

struct ProviderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// Install and sign-in steps shown during setup.
struct SetupCommand: Hashable {
    let title: String
    let command: String
    let note: String?
}

extension ProviderID {
    var installCommands: [SetupCommand] {
        switch self {
        case .claude:
            [SetupCommand(title: "Install Claude Code", command: "curl -fsSL https://claude.ai/install.sh | bash",
                          note: "Anthropic's installer. With Node.js you can also run: npm install -g @anthropic-ai/claude-code")]
        case .codex:
            [SetupCommand(title: "Install Codex CLI", command: "brew install codex",
                          note: "With Node.js you can also run: npm install -g @openai/codex")]
        case .local, .apple:
            []
        }
    }

    var signInCommand: SetupCommand? {
        switch self {
        case .claude: SetupCommand(title: "Sign in to Claude", command: "claude auth login", note: "Opens your browser. Use your Claude account.")
        case .codex: SetupCommand(title: "Sign in with ChatGPT", command: "codex login", note: "Opens your browser. Use your ChatGPT account.")
        default: nil
        }
    }

    /// A model that runs comfortably on this Mac's memory.
    static var suggestedLocalModel: String {
        ProcessInfo.processInfo.physicalMemory >= 16 * 1_073_741_824 ? "gemma3:4b" : "llama3.2:3b"
    }
}
