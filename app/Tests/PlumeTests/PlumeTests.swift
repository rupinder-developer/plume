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

    func testClaudeModelList() {
        XCTAssertNil(ClaudeEngine.parseModelList(#"{"type":"system","subtype":"init"}"#))
        XCTAssertNil(ClaudeEngine.parseModelList(#"{"type":"control_response","response":{"request_id":"other","response":{}}}"#))
        let line = #"{"type":"control_response","response":{"subtype":"success","request_id":"plume-models","response":{"models":[{"value":"default","displayName":"Default (recommended)"},{"value":"haiku","displayName":"Haiku 5.5"},{"value":"claude-opus-5","displayName":"Opus 5"}]}}}"#
        let models = ClaudeEngine.parseModelList(line)
        XCTAssertEqual(models?.map(\.id), ["", "haiku", "claude-opus-5"])
        XCTAssertEqual(models?.map(\.name), ["Default", "Haiku 5.5", "Opus 5"])
        XCTAssertEqual(models?[1].note, "fastest")
        XCTAssertTrue(ClaudeEngine.isAlias("sonnet"))
        XCTAssertFalse(ClaudeEngine.isAlias("claude-sonnet-5-5"))
    }

    func testCodexModelList() {
        XCTAssertNil(CodexEngine.parseModelList(#"{"id":1,"result":{}}"#))
        XCTAssertNil(CodexEngine.parseModelList(#"{"method":"remoteControl/status/changed","params":{}}"#))
        let line = #"{"id":2,"result":{"data":[{"id":"a","model":"model-a","displayName":"Model A","hidden":false,"isDefault":true},{"id":"b","model":"model-b","displayName":"","hidden":false,"isDefault":false},{"id":"c","model":"model-c","hidden":true}],"nextCursor":null}}"#
        let models = CodexEngine.parseModelList(line)
        XCTAssertEqual(models?.map(\.id), ["model-a", "model-b"])
        XCTAssertEqual(models?.map(\.name), ["Model A", "model-b"])
        XCTAssertEqual(models?.first?.note, "Codex default")
        XCTAssertEqual(CodexEngine.parseModelList(#"{"id":2,"error":{"message":"unknown method"}}"#), [])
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

        let claims = #"{"email":"you@example.com","https://api.openai.com/auth":{"chatgpt_plan_type":"pro"}}"#
        let payload = Data(claims.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let file = Data(#"{"OPENAI_API_KEY":null,"tokens":{"id_token":"e30.\#(payload).sig"}}"#.utf8)
        XCTAssertEqual(CodexEngine.parseAuthFile(file), CodexEngine.Account(email: "you@example.com", plan: "pro"))
        XCTAssertNil(CodexEngine.parseAuthFile(Data(#"{"OPENAI_API_KEY":"sk-x"}"#.utf8)))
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
