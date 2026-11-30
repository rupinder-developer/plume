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

struct ModelOption: Identifiable, Hashable {
    let id: String
    let name: String
    let note: String
}

/// Something that can rewrite text. `run` yields the full text so far each time more arrives.
protocol RewriteEngine {
    func run(system: String, prompt: String, model: String) -> AsyncThrowingStream<String, Error>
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
