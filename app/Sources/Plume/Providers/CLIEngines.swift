import Foundation

/// Claude Code in print mode, with every tool, MCP server, skill and setting turned off: it only writes text.
struct ClaudeEngine: RewriteEngine {
    let path: String

    /// Asks Claude Code which models this account can use (the list its `/model` picker shows) and the default
    /// effort of each. Uses the same control requests as the Agent SDK; no prompt is sent, so it costs nothing.
    /// Returns an empty list if Claude Code is too old or doesn't answer in time. Blocking.
    static func availableModels(path: String) -> [ModelOption] {
        let args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                    "--tools", "", "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence"]
        var reader = ClaudeModelReader()
        // An older version may list its models but not answer the follow-ups; the list is still good.
        Shell.converse(path, args, send: ClaudeModelReader.firstRequest) { reader.consume($0) }
        return reader.models
    }

    /// Reads the model list out of the `initialize` reply's payload.
    static func parseModels(_ payload: [String: Any]) -> [ModelOption] {
        guard let list = payload["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { m in
            guard let value = m["value"] as? String, !value.isEmpty else { return nil }
            var name = (m["displayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? value
            // Descriptions read "Opus 5.6 · For complex work": the full name, then what it's for.
            let description = (m["description"] as? String ?? "").components(separatedBy: " · ")
            let fullName = description.count > 1 ? description[0] : ""
            let efforts = (m["supportedEffortLevels"] as? [String]).map(Effort.levels)
            if value == "default" { return ModelOption(id: "", name: "Default", note: fullName, efforts: efforts) }
            if fullName.hasPrefix(name + " ") { name = fullName }
            return ModelOption(id: value, name: name, note: description.dropFirst().joined(separator: " · "),
                               isOlder: !isAlias(value), efforts: efforts)
        }
    }

    /// Short names like "sonnet" that always point at the newest version, as opposed to pinned IDs.
    static func isAlias(_ id: String) -> Bool { !id.hasPrefix("claude-") }

    static func arguments(system: String, model: String, effort: Effort? = nil) -> [String] {
        var args = ["-p",
                    "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--tools", "",
                    "--no-session-persistence",
                    "--setting-sources", "",
                    "--strict-mcp-config",
                    "--disable-slash-commands",
                    "--system-prompt", system]
        if !model.isEmpty { args += ["--model", model] }
        if let effort { args += ["--effort", effort.id] }
        return args
    }

    func run(system: String, prompt: String, model: String, effort: Effort?) -> AsyncThrowingStream<String, Error> {
        let lines = Shell.lines(path, Self.arguments(system: system, model: model, effort: effort), stdin: prompt)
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

/// Asks Claude Code for its models, then selects each one in turn to read its default effort.
/// One question at a time: Claude Code may answer several out of order.
struct ClaudeModelReader {
    static let firstRequest = request("models", ["subtype": "initialize"])
    private(set) var models: [ModelOption] = []
    private var index = 0

    /// Takes one output line and returns what to do next.
    mutating func consume(_ line: String) -> Shell.Reply {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "control_response",
              let response = obj["response"] as? [String: Any],
              let id = response["request_id"] as? String
        else { return .wait }
        let payload = response["response"] as? [String: Any] ?? [:]
        switch id {
        case "plume-models":
            models = ClaudeEngine.parseModels(payload)
        case "plume-select":
            guard response["subtype"] as? String == "success" else { index += 1; break }
            return .send(Self.request("settings", ["subtype": "get_settings"]))
        case "plume-settings":
            guard let applied = payload["applied"] as? [String: Any] else { return .done }
            models[index].defaultEffort = (applied["effort"] as? String).map(Effort.init)
            index += 1
        default:
            return .wait
        }
        guard index < models.count else { return .done }
        let model = models[index].id
        return .send(Self.request("select", ["subtype": "set_model", "model": model.isEmpty ? "default" : model]))
    }

    private static func request(_ id: String, _ body: [String: String]) -> String {
        let object: [String: Any] = ["type": "control_request", "request_id": "plume-" + id, "request": body]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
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

    /// Asks Codex which models this account can use and what its config picks by default (`codex app-server`).
    /// Returns an empty list if Codex is too old or doesn't answer in time. Blocking.
    static func availableModels(path: String) -> [ModelOption] {
        let requests = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"plume","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"model/list","params":{}}"#,
            #"{"id":3,"method":"config/read","params":{"includeLayers":false}}"#,
        ].joined(separator: "\n") + "\n"
        var list: [String: Any]?
        var config: [String: Any]?
        Shell.converse(path, ["app-server"], send: requests) { line in
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = obj["id"] as? Int
            else { return .wait }
            let result = obj["result"] as? [String: Any] ?? [:]
            if id == 2 { list = result }
            if id == 3 { config = result["config"] as? [String: Any] ?? [:] }
            return list != nil && config != nil ? .done : .wait
        }
        return parseModels(list ?? [:], config: config ?? [:])
    }

    /// Turns the `model/list` and `config/read` results into options, starting with the default.
    static func parseModels(_ result: [String: Any], config: [String: Any]) -> [ModelOption] {
        guard let list = result["data"] as? [[String: Any]] else { return [] }
        var preferred: String?
        let options = list.compactMap { m -> ModelOption? in
            guard m["hidden"] as? Bool != true,
                  let id = nonEmpty(m["model"]) ?? nonEmpty(m["id"])
            else { return nil }
            if m["isDefault"] as? Bool == true { preferred = id }
            let efforts = (m["supportedReasoningEfforts"] as? [[String: Any]])
                .map { Effort.levels($0.compactMap { $0["reasoningEffort"] as? String }) }
            return ModelOption(id: id, name: displayName(nonEmpty(m["displayName"]) ?? id),
                               note: nonEmpty(m["description"]) ?? "", efforts: efforts,
                               defaultEffort: nonEmpty(m["defaultReasoningEffort"]).map(Effort.init))
        }
        guard !options.isEmpty else { return [] }
        // The user's config.toml wins over what Codex recommends, for the model and for every model's effort.
        let current = nonEmpty(config["model"]) ?? preferred
        let match = options.first { $0.id == current }
        let base = ModelOption(id: "", name: "Default", note: match?.name ?? current ?? "",
                               efforts: match?.efforts, defaultEffort: match?.defaultEffort)
        let configured = nonEmpty(config["model_reasoning_effort"]).map(Effort.init)
        return ModelOption.markOlder([base] + options).map { o in
            var o = o
            if let configured { o.defaultEffort = configured }
            return o
        }
    }

    /// Codex writes "GPT-6.2-Sol" and "GPT-6.1 Terra"; use the second form for all.
    private static func displayName(_ name: String) -> String {
        name.replacing(#/^(GPT-\d+(?:\.\d+)*)-/#) { "\($0.1) " }
    }

    /// The signed-in account's email and plan, as Codex reports them (`account/read`). Both nil when signed in with
    /// an API key. Plume never opens Codex's sign-in file: it holds access tokens. Blocking.
    static func account(path: String) -> (email: String?, plan: String?) {
        let requests = [
            #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"plume","version":"1.0"}}}"#,
            #"{"method":"initialized"}"#,
            #"{"id":2,"method":"account/read","params":{"refreshToken":false}}"#,
        ].joined(separator: "\n") + "\n"
        let asked = Shell.ask(path, ["app-server"], send: requests, timeout: 10, answer: parseAccount)
        return (asked?.email, asked?.plan)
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

    private static func nonEmpty(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func arguments(model: String, effort: Effort? = nil, outputFile: String) -> [String] {
        var args = ["exec", "--skip-git-repo-check", "--ephemeral", "--sandbox", "read-only",
                    "--json", "--output-last-message", outputFile]
        if let effort { args += ["-c", "model_reasoning_effort=\"\(effort.id)\""] }
        if !model.isEmpty { args += ["--model", model] }
        args.append("-")
        return args
    }

    func run(system: String, prompt: String, model: String, effort: Effort?) -> AsyncThrowingStream<String, Error> {
        let outFile = Env.workDirectory.appendingPathComponent("codex-\(UUID().uuidString).txt")
        let full = system + "\n\nDon't run any commands or read any files: just reply with the text.\n\n" + prompt
        let lines = Shell.lines(path, Self.arguments(model: model, effort: effort, outputFile: outFile.path), stdin: full)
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
