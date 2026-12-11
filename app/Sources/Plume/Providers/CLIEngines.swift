import Foundation

/// Claude Code in print mode, with every tool, MCP server, skill and setting turned off: it only writes text.
struct ClaudeEngine: RewriteEngine {
    let path: String

    static let models = [
        ModelOption(id: "haiku", name: "Haiku", note: "fastest"),
        ModelOption(id: "sonnet", name: "Sonnet", note: "balanced"),
        ModelOption(id: "opus", name: "Opus", note: "best"),
    ]

    /// Asks Claude Code which models this account can use: the list its `/model` picker shows.
    /// Uses the same `initialize` request as the Agent SDK; no prompt is sent, so it costs nothing.
    /// Returns an empty list if Claude Code is too old or doesn't answer in time. Blocking.
    static func availableModels(path: String) -> [ModelOption] {
        let args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                    "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence"]
        let request = #"{"type":"control_request","request_id":"plume-models","request":{"subtype":"initialize"}}"# + "\n"
        return Shell.ask(path, args, send: request, answer: parseModelList) ?? []
    }

    /// Reads the reply to the `initialize` request. nil for any other line.
    static func parseModelList(_ line: String) -> [ModelOption]? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "control_response",
              let response = obj["response"] as? [String: Any],
              response["request_id"] as? String == "plume-models"
        else { return nil }
        guard let list = (response["response"] as? [String: Any])?["models"] as? [[String: Any]] else { return [] }
        let notes = Dictionary(uniqueKeysWithValues: models.map { ($0.id, $0.note) })
        return list.compactMap { m in
            guard let value = m["value"] as? String, !value.isEmpty else { return nil }
            let name = (m["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? value
            // "default" is whatever the user picked in Claude Code; Plume expresses that by passing no --model.
            if value == "default" { return ModelOption(id: "", name: "Default", note: "from your Claude Code settings") }
            return ModelOption(id: value, name: name, note: notes[value] ?? "")
        }
    }

    /// Short names like "sonnet" that always point at the newest version, as opposed to pinned IDs.
    static func isAlias(_ id: String) -> Bool { !id.hasPrefix("claude-") }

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

    /// Asks Codex which models this account can use, through `codex app-server`'s `model/list`.
    /// Returns an empty list if Codex is too old or doesn't answer in time. Blocking.
    static func availableModels(path: String) -> [ModelOption] {
        let requests = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"plume","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"model/list","params":{}}"#,
        ].joined(separator: "\n") + "\n"
        return Shell.ask(path, ["app-server"], send: requests, answer: parseModelList) ?? []
    }

    /// Reads the `model/list` reply (request id 2). nil for any other line.
    static func parseModelList(_ line: String) -> [ModelOption]? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["id"] as? Int) == 2
        else { return nil }
        guard let result = obj["result"] as? [String: Any],
              let list = result["data"] as? [[String: Any]]
        else { return [] }
        return list.compactMap { m in
            guard m["hidden"] as? Bool != true,
                  let id = (m["model"] as? String) ?? (m["id"] as? String), !id.isEmpty
            else { return nil }
            let name = (m["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
            return ModelOption(id: id, name: name, note: m["isDefault"] as? Bool == true ? "Codex default" : "")
        }
    }

    /// The signed-in account's email and plan. Asks `codex app-server` (`account/read`) first, then falls
    /// back to the sign-in file Codex keeps. Both nil when signed in with an API key. Blocking.
    static func account(path: String) -> (email: String?, plan: String?) {
        let requests = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"plume","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"account/read","params":{"refreshToken":false}}"#,
        ].joined(separator: "\n") + "\n"
        let asked = Shell.ask(path, ["app-server"], send: requests, timeout: 10, answer: parseAccount)
        if let asked, asked.email != nil { return (asked.email, asked.plan) }
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? Shell.expand("~/.codex")
        if let data = FileManager.default.contents(atPath: home + "/auth.json"), let saved = parseAuthFile(data) {
            return (saved.email, asked?.plan ?? saved.plan)
        }
        return (nil, asked?.plan)
    }

    struct Account: Equatable {
        var email: String?
        var plan: String?
    }

    /// Reads the `account/read` reply (request id 2). nil for any other line.
    static func parseAccount(_ line: String) -> Account? {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["id"] as? Int) == 2
        else { return nil }
        let account = (obj["result"] as? [String: Any])?["account"] as? [String: Any]
        return Account(email: nonEmpty(account?["email"]), plan: nonEmpty(account?["planType"]))
    }

    /// Reads the email and plan out of Codex's `auth.json` (they are claims of the ChatGPT ID token).
    static func parseAuthFile(_ data: Data) -> Account? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = (obj["tokens"] as? [String: Any])?["id_token"] as? String
        else { return nil }
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let decoded = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any]
        else { return nil }
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        let profile = claims["https://api.openai.com/profile"] as? [String: Any]
        let account = Account(email: nonEmpty(claims["email"]) ?? nonEmpty(profile?["email"]),
                              plan: nonEmpty(auth?["chatgpt_plan_type"]))
        return account.email == nil && account.plan == nil ? nil : account
    }

    private static func nonEmpty(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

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
