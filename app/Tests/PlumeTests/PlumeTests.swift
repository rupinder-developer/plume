import XCTest
@testable import Plume

final class DiffTests: XCTestCase {
    func testUnchanged() {
        XCTAssertTrue(Diff.isUnchanged("hello  world", "hello world\n"))
        XCTAssertFalse(Diff.isUnchanged("hello world", "Hello world"))
    }
}

final class PromptTests: XCTestCase {
    func testCleanStripsWrappers() {
        XCTAssertEqual(Prompt.clean("```\nHello there\n```"), "Hello there")
        XCTAssertEqual(Prompt.clean("```text\nHello there\n```"), "Hello there")
        XCTAssertEqual(Prompt.clean("\"Hello there\""), "Hello there")
        XCTAssertEqual(Prompt.clean("\"Hello\"", original: "\"hello\""), "\"Hello\"")
        XCTAssertEqual(Prompt.clean("<text>\nHi\n</text>"), "Hi")
        XCTAssertEqual(Prompt.clean("  Hi  \n"), "Hi")
    }

    func testThinkingIsHidden() {
        XCTAssertEqual(Prompt.stripThinking("<think>hmm</think>Hello"), "Hello")
        XCTAssertEqual(Prompt.stripThinking("<think>still thinking"), "")
    }

    func testFollowUpIncludesBothVersions() {
        let p = Prompt.followUp(original: "orig", current: "draft", request: "shorter")
        XCTAssertTrue(p.contains("<text>\norig\n</text>"))
        XCTAssertTrue(p.contains("<draft>\ndraft\n</draft>"))
        XCTAssertTrue(p.contains("Change request: shorter"))
    }

    func testVoiceIsAdded() {
        XCTAssertTrue(Prompt.system(voice: "No emojis").contains("No emojis"))
        XCTAssertFalse(Prompt.system(voice: " ").contains("preferred voice"))
    }
}

final class ParserTests: XCTestCase {
    func testClaudeStream() throws {
        var p = ClaudeStreamParser()
        XCTAssertNil(try p.consume(#"{"type":"system","subtype":"init"}"#))
        XCTAssertNil(try p.consume(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"x"}}}"#))
        XCTAssertEqual(try p.consume(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hel"}}}"#), "Hel")
        XCTAssertEqual(try p.consume(#"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"lo"}}}"#), "Hello")
        XCTAssertNil(try p.consume(#"{"type":"result","is_error":false,"result":"Hello"}"#))
        XCTAssertEqual(p.text, "Hello")
    }

    func testClaudeError() {
        var p = ClaudeStreamParser()
        XCTAssertThrowsError(try p.consume(#"{"type":"result","is_error":true,"result":"Invalid API key · Please run /login"}"#)) { error in
            XCTAssertTrue(error.localizedDescription.contains("claude auth login"))
        }
    }

    func testCodexEvents() throws {
        var p = CodexStreamParser()
        XCTAssertNil(try p.consume(#"{"type":"thread.started","thread_id":"1"}"#))
        XCTAssertNil(try p.consume(#"{"type":"error","message":"Reconnecting... 1/5 (stream disconnected)"}"#))
        XCTAssertEqual(try p.consume(#"{"type":"item.completed","item":{"id":"i","type":"agent_message","text":"Fixed text"}}"#), "Fixed text")
        var q = CodexStreamParser()
        XCTAssertThrowsError(try q.consume(#"{"type":"error","message":"Reconnecting... 2/5 (unexpected status 401 Unauthorized)"}"#))
    }

    func testSSE() {
        var p = SSEChatParser()
        XCTAssertEqual(p.consume(#"data: {"choices":[{"delta":{"content":"<think>a"}}]}"#), "")
        XCTAssertEqual(p.consume(#"data: {"choices":[{"delta":{"content":"</think>Hi"}}]}"#), "Hi")
        XCTAssertEqual(p.consume(#"data: {"choices":[{"delta":{"content":" there"}}]}"#), "Hi there")
        XCTAssertNil(p.consume("data: [DONE]"))
        XCTAssertTrue(p.done)
    }

    func testClaudeArgumentsDisableTools() {
        let args = ClaudeEngine.arguments(system: "S", model: "haiku")
        XCTAssertEqual(args[args.firstIndex(of: "--tools")! + 1], "")
        XCTAssertTrue(args.contains("--no-session-persistence"))
        XCTAssertEqual(args[args.firstIndex(of: "--model")! + 1], "haiku")
    }

    func testCodexArgumentsAreReadOnly() {
        let args = CodexEngine.arguments(model: "", outputFile: "/tmp/x")
        XCTAssertEqual(args[args.firstIndex(of: "--sandbox")! + 1], "read-only")
        XCTAssertFalse(args.contains("--model"))
        XCTAssertEqual(args.last, "-")
    }

    func testClaudeModelsComeFromClaudeWithDefaults() {
        var r = ClaudeModelReader()
        XCTAssertEqual(r.consume(#"{"type":"system","subtype":"init"}"#), .wait)
        let list = #"{"type":"control_response","response":{"subtype":"success","request_id":"plume-models","response":{"models":[{"value":"default","displayName":"Default (recommended)","description":"Opus 5.6 · For complex work"},{"value":"brandnew","displayName":"Brandnew","description":"Brandnew 1 · Just released","supportedEffortLevels":["low","turbo","ultra"]},{"value":"claude-opus-5","displayName":"Opus 5"}]}}}"#
        guard case .send(let select) = r.consume(list) else { return XCTFail("should select the first model") }
        XCTAssertTrue(select.contains(#""model":"default""#))
        guard case .send(let ask) = r.consume(#"{"type":"control_response","response":{"subtype":"success","request_id":"plume-select"}}"#) else { return XCTFail("should ask for settings") }
        XCTAssertTrue(ask.contains("get_settings"))
        guard case .send = r.consume(#"{"type":"control_response","response":{"subtype":"success","request_id":"plume-settings","response":{"applied":{"model":"x","effort":"medium"}}}}"#) else { return XCTFail("should go on to the next model") }
        XCTAssertEqual(r.models.map(\.id), ["", "brandnew", "claude-opus-5"])
        XCTAssertEqual(r.models.map(\.title), ["Default · Opus 5.6", "Brandnew 1", "Opus 5"])
        XCTAssertEqual(r.models.map(\.isOlder), [false, false, true])
        XCTAssertEqual(r.models[0].defaultEffort, Effort("medium"))
        XCTAssertEqual(r.models[1].efforts?.map(\.name), ["Low", "Turbo"])
        XCTAssertNil(r.models[2].efforts)
    }

    func testOldClaudeStillGivesItsList() {
        var r = ClaudeModelReader()
        _ = r.consume(#"{"type":"control_response","response":{"subtype":"success","request_id":"plume-models","response":{"models":[{"value":"sonnet","displayName":"Sonnet"}]}}}"#)
        XCTAssertEqual(r.consume(#"{"type":"control_response","response":{"subtype":"error","request_id":"plume-select","error":"no"}}"#), .done)
        XCTAssertEqual(r.models.map(\.id), ["sonnet"])
    }

    func testMenuHintsComeFromTheDescription() {
        func menu(_ note: String) -> String { ModelOption(id: "x", name: "X", note: note).menuTitle }
        XCTAssertEqual(menu("Fastest for quick answers"), "X · fastest")
        XCTAssertEqual(menu("Most efficient for simpler tasks"), "X · efficient")
        XCTAssertEqual(menu("For complex work and everyday tasks"), "X · strong")
        XCTAssertEqual(menu("Our most capable and intuitive model."), "X · strongest")
        XCTAssertEqual(menu("Fast, go-to model for coding and everyday work."), "X · fast")
        XCTAssertEqual(menu("Legacy fast model for simpler tasks."), "X")
        XCTAssertEqual(menu("Something new"), "X")
        XCTAssertEqual(ModelOption(id: "", name: "Default", note: "Opus 5.6").menuTitle, "Default · Opus 5.6")
    }

    func testEffortArguments() {
        let high = Effort("high")
        XCTAssertFalse(ClaudeEngine.arguments(system: "S", model: "haiku").contains("--effort"))
        let args = ClaudeEngine.arguments(system: "S", model: "haiku", effort: high)
        XCTAssertEqual(args[args.firstIndex(of: "--effort")! + 1], "high")
        XCTAssertFalse(CodexEngine.arguments(model: "", outputFile: "/tmp/x").contains { $0.hasPrefix("model_reasoning_effort") })
        XCTAssertTrue(CodexEngine.arguments(model: "", effort: high, outputFile: "/tmp/x").contains("model_reasoning_effort=\"high\""))
    }

    private func codexList() throws -> [String: Any] {
        let json = #"{"data":[{"model":"gpt-6.2-sol","displayName":"GPT-6.2-Sol","description":"Fast.","isDefault":true,"defaultReasoningEffort":"low","supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"high"},{"reasoningEffort":"persistent"}]},{"model":"gpt-6.10-sol","displayName":"GPT-6.10 Sol"},{"model":"gpt-6-luna","displayName":"","defaultReasoningEffort":"medium"},{"model":"c","hidden":true}]}"#
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    func testCodexModels() throws {
        let models = CodexEngine.parseModels(try codexList(), config: ["model": NSNull()])
        XCTAssertEqual(models.map(\.id), ["", "gpt-6.2-sol", "gpt-6.10-sol", "gpt-6-luna"])
        XCTAssertEqual(models.map(\.title), ["Default · GPT-6.2 Sol", "GPT-6.2 Sol", "GPT-6.10 Sol", "gpt-6-luna"])
        XCTAssertEqual(models.map(\.isOlder), [false, true, false, false])
        XCTAssertEqual(models[0].defaultEffort, Effort("low"))
        XCTAssertEqual(models[1].efforts?.map(\.id), ["low", "high"])
        XCTAssertEqual(CodexEngine.parseModels([:], config: [:]), [])
    }

    func testCodexConfigDecidesTheDefault() throws {
        let models = CodexEngine.parseModels(try codexList(), config: ["model": "my-model", "model_reasoning_effort": "high"])
        XCTAssertEqual(models[0].title, "Default · my-model")
        XCTAssertNil(models[0].efforts)
        XCTAssertEqual(models[3].defaultEffort, Effort("high"))
    }

    func testAccountSummary() {
        XCTAssertEqual(ProviderStore.accountSummary(email: "you@example.com", plan: "max"), "signed in as you@example.com · Max plan")
        XCTAssertEqual(ProviderStore.accountSummary(email: "you@example.com", plan: nil), "signed in as you@example.com")
        XCTAssertEqual(ProviderStore.accountSummary(email: nil, plan: "pro"), "signed in · Pro plan")
        XCTAssertEqual(ProviderStore.accountSummary(email: "", plan: ""), "signed in")
    }

    func testCodexAccount() {
        XCTAssertNil(CodexEngine.parseAccount(#"{"id":1,"result":{}}"#))
        let chatgpt = #"{"id":2,"result":{"account":{"type":"chatgpt","email":"you@example.com","planType":"plus"},"requiresOpenaiAuth":true}}"#
        XCTAssertEqual(CodexEngine.parseAccount(chatgpt), CodexEngine.Account(email: "you@example.com", plan: "plus"))
        let apiKey = #"{"id":2,"result":{"account":{"type":"apiKey"},"requiresOpenaiAuth":true}}"#
        XCTAssertEqual(CodexEngine.parseAccount(apiKey), CodexEngine.Account())
        XCTAssertEqual(CodexEngine.parseAccount(#"{"id":2,"error":{"message":"unknown method"}}"#), CodexEngine.Account())

    }
}

@MainActor
final class ProviderStoreTests: XCTestCase {
    private let store = ProviderStore.shared

    override func setUp() async throws { store.applyDemo() }

    override func tearDown() async throws {
        for id in ProviderID.allCases {
            UserDefaults.standard.removeObject(forKey: Prefs.model(id))
            UserDefaults.standard.removeObject(forKey: Prefs.effort(id))
        }
        UserDefaults.standard.removeObject(forKey: Prefs.defaultProvider)
        UserDefaults.standard.removeObject(forKey: Prefs.fallbackProvider)
    }

    func testEffortDefaultsAndSticksAcrossModels() {
        let high = Effort("high")
        XCTAssertNil(store.effort(for: .claude))
        XCTAssertEqual(store.effortTitle(nil, for: .claude, model: "haiku"), "Default · Medium")
        store.setEffort(high, for: .claude)
        store.setModel("sonnet", for: .claude)
        XCTAssertEqual(store.model(for: .claude), "sonnet")
        XCTAssertEqual(store.usableEffort(store.effort(for: .claude), for: .claude, model: "sonnet"), high)
        store.setEffort(nil, for: .claude)
        XCTAssertNil(store.usableEffort(store.effort(for: .claude), for: .claude, model: "sonnet"))
    }

    func testUnsupportedEffortFallsBackToDefault() {
        XCTAssertNil(store.usableEffort(Effort("minimal"), for: .claude, model: "haiku"))
        XCTAssertNil(store.usableEffort(Effort("max"), for: .claude, model: "claude-custom"))
        XCTAssertNil(store.usableEffort(Effort("low"), for: .local, model: "gemma3:4b"))
        XCTAssertTrue(store.effortLevels(for: .local, model: "gemma3:4b").isEmpty)
    }

    func testDefaultModelIsNamed() {
        store.setModel("", for: .claude)
        XCTAssertEqual(store.modelName("", for: .claude), "Opus")
        XCTAssertEqual(store.modelOptions(for: .codex).map(\.title), ["Default"])
        XCTAssertEqual(store.modelName("", for: .apple), "On-device")
    }

    func testMenusShowWorkingProvidersAndKeepCustomModel() {
        XCTAssertEqual(store.menuProviders(including: .claude), [.claude, .local, .apple])
        XCTAssertEqual(store.menuProviders(including: .codex), [.claude, .codex, .local, .apple])
        store.setModel("claude-custom", for: .claude)
        XCTAssertEqual(store.menuOptions(for: .claude).map(\.id), ["", "haiku", "sonnet", "opus", "claude-custom"])
    }
}

final class ShortcutTests: XCTestCase {
    func testDefaultDisplay() {
        XCTAssertEqual(Shortcut.rephraseDefault.modifierSymbols, ["⌥", "⌘"])
        XCTAssertTrue(Shortcut.rephraseDefault.display.hasPrefix("⌥⌘"))
    }

    func testCodable() throws {
        let s = Shortcut(keyCode: 15, modifiers: 2304)
        XCTAssertEqual(try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(s)), s)
    }
}

final class UpdaterTests: XCTestCase {
    func testVersionCompare() {
        XCTAssertTrue(AppVersion.isNewer("1.10.0", than: "1.9.2"))
        XCTAssertTrue(AppVersion.isNewer("v1.0.1", than: "1.0"))
        XCTAssertFalse(AppVersion.isNewer("1.0.0", than: "1.0"))
    }

    func testParseRelease() throws {
        let json = """
        {"tag_name":"v1.2.0","body":"Notes","html_url":"https://github.com/x/y/releases/tag/v1.2.0",
         "assets":[{"name":"Plume.dmg","browser_download_url":"https://x/Plume.dmg"},
                   {"name":"Plume-1.2.0.zip","browser_download_url":"https://x/Plume-1.2.0.zip"}]}
        """
        let r = try Updater.parseRelease(Data(json.utf8))
        XCTAssertEqual(r.version, "1.2.0")
        XCTAssertEqual(r.zipURL.lastPathComponent, "Plume-1.2.0.zip")
    }
}

final class EnvTests: XCTestCase {
    func testMergeAddsCommonDirsOnce() {
        let merged = Env.merge("/opt/homebrew/bin:/custom/bin").split(separator: ":")
        XCTAssertEqual(merged.first, "/opt/homebrew/bin")
        XCTAssertEqual(merged.filter { $0 == "/opt/homebrew/bin" }.count, 1)
        XCTAssertTrue(merged.contains("/custom/bin"))
    }
}
