import Foundation

/// Claude Code in print mode, with every tool, MCP server, skill and setting turned off: it only writes text.
struct ClaudeEngine: RewriteEngine {
    let path: String

    static let models = [
        ModelOption(id: "haiku", name: "Haiku", note: "fastest"),
        ModelOption(id: "sonnet", name: "Sonnet", note: "balanced"),
        ModelOption(id: "opus", name: "Opus", note: "best"),
    ]

    static func arguments(system: String, model: String) -> [String] {
        var args = ["-p",
                    "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--tools", "",
                    "--no-session-persistence",
                    "--setting-sources", "",
                    "--strict-mcp-config",
                    "--disable-slash-commands",
                    "--system-prompt", system]
        if !model.isEmpty { args += ["--model", model] }
        return args
    }

    func run(system: String, prompt: String, model: String) -> AsyncThrowingStream<String, Error> {
        let lines = Shell.lines(path, Self.arguments(system: system, model: model), stdin: prompt)
        return AsyncThrowingStream { continuation in
            let task = Task {
                var parser = ClaudeStreamParser()
                do {
                    for try await line in lines {
                        if let text = try parser.consume(line) { continuation.yield(text) }
                    }
                    if parser.text.isEmpty { throw ProviderError("Claude didn't return any text.") }
                    continuation.finish()
                } catch let error as ProcessError {
                    continuation.finish(throwing: ProviderError(Self.friendly(error.message, fallback: error.localizedDescription)))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func friendly(_ message: String, fallback: String) -> String {
        let m = message.lowercased()
        if m.contains("login") || m.contains("log in") || m.contains("api key") || m.contains("auth") {
            return "Claude Code isn't signed in. Run `claude auth login` in Terminal, or open Settings → Providers."
        }
        return fallback
    }
}

/// Reads Claude Code's `stream-json` output: text deltas while it writes, then a final result line.
struct ClaudeStreamParser {
    private(set) var text = ""

    /// Returns the full text so far when the line added to it.
    mutating func consume(_ line: String) throws -> String? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String
        else { return nil }
        switch type {
        case "stream_event":
            guard let event = obj["event"] as? [String: Any],
                  event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let piece = delta["text"] as? String
            else { return nil }
            text += piece
            return text
        case "result":
            if obj["is_error"] as? Bool == true {
                let message = (obj["result"] as? String) ?? "Claude Code reported an error."
                throw ProviderError(ClaudeEngine.friendly(message, fallback: message))
            }
            if let result = obj["result"] as? String, !result.isEmpty, result != text {
                text = result
                return text
            }
            return nil
        default:
            return nil
        }
    }
}

/// Codex CLI's non-interactive mode, read-only and without saving a session.
struct CodexEngine: RewriteEngine {
    let path: String

    static let models = [
        ModelOption(id: "", name: "Default", note: "from your Codex config"),
    ]

    static func arguments(model: String, outputFile: String) -> [String] {
        var args = ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "read-only",
                    "--json", "--output-last-message", outputFile,
                    "-c", "model_reasoning_effort=\"low\""]
        if !model.isEmpty { args += ["--model", model] }
        args.append("-")
        return args
    }

    func run(system: String, prompt: String, model: String) -> AsyncThrowingStream<String, Error> {
        let outFile = Env.workDirectory.appendingPathComponent("codex-\(UUID().uuidString).txt")
        let full = system + "\n\nDon't run any commands or read any files: just reply with the text.\n\n" + prompt
        let lines = Shell.lines(path, Self.arguments(model: model, outputFile: outFile.path), stdin: full)
        return AsyncThrowingStream { continuation in
            let task = Task {
                defer { try? FileManager.default.removeItem(at: outFile) }
                var parser = CodexStreamParser()
                do {
                    for try await line in lines {
                        if let text = try parser.consume(line) { continuation.yield(text) }
                    }
                    if parser.text.isEmpty,
                       let final = try? String(contentsOf: outFile, encoding: .utf8), !final.isEmpty {
                        continuation.yield(final)
                    } else if parser.text.isEmpty {
                        throw ProviderError("Codex didn't return any text.")
                    }
                    continuation.finish()
                } catch let error as ProcessError {
                    let m = error.message.lowercased()
                    let message = m.contains("login") || m.contains("auth") || m.contains("401")
                        ? CodexStreamParser.signedOutMessage
                        : error.localizedDescription
                    continuation.finish(throwing: ProviderError(message))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Reads `codex exec --json` events. Agent messages arrive whole (or as deltas in newer versions).
struct CodexStreamParser {
    static let signedOutMessage = "Codex isn't signed in. Run `codex login` in Terminal, or open Settings → Providers."
    private(set) var text = ""

    mutating func consume(_ line: String) throws -> String? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        let type = obj["type"] as? String ?? ""
        if type == "error" || type == "turn.failed" {
            let error = obj["error"] as? [String: Any]
            let message = (error?["message"] as? String) ?? (obj["message"] as? String) ?? "Codex reported an error."
            if message.contains("401") || message.localizedCaseInsensitiveContains("unauthorized") {
                throw ProviderError(Self.signedOutMessage)
            }
            // Codex retries dropped connections on its own and reports each attempt; only the final failure counts.
            if message.hasPrefix("Reconnecting") && type == "error" { return nil }
            throw ProviderError(message)
        }
        if let item = obj["item"] as? [String: Any], item["type"] as? String == "agent_message",
           let t = item["text"] as? String, !t.isEmpty {
            text = t
            return text
        }
        if type.hasSuffix("agent_message_delta") || type.hasSuffix("agent_message.delta"),
           let delta = (obj["delta"] as? String) ?? (obj["text"] as? String) {
            text += delta
            return text
        }
        return nil
    }
}
