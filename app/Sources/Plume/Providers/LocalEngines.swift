import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Which local server the user runs. Ollama and LM Studio only need a port; anything else takes a full address.
enum LocalServerKind: String, CaseIterable, Identifiable {
    case ollama, lmstudio, custom

    var id: String { rawValue }
    var name: String {
        switch self {
        case .ollama: "Ollama"
        case .lmstudio: "LM Studio"
        case .custom: "Custom"
        }
    }
    var defaultPort: Int {
        switch self {
        case .ollama: 11434
        case .lmstudio: 1234
        case .custom: 8080
        }
    }
}

/// Any OpenAI-compatible server on this Mac: Ollama (port 11434) or LM Studio (port 1234).
struct LocalEngine: RewriteEngine {
    let baseURL: URL


    func run(system: String, prompt: String, model: String, effort: Effort?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !model.isEmpty else { throw ProviderError("Choose a local model in Settings → Providers.") }
                    var request = URLRequest(url: baseURL.appendingPathComponent("chat/completions"))
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.timeoutInterval = 120
                    let body: [String: Any] = [
                        "model": model,
                        "stream": true,
                        "temperature": 0.3,
                        "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
                    ]
                    request.httpBody = try JSONSerialization.data(withJSONObject: body)
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else { throw ProviderError("No answer from \(baseURL.host ?? "the server").") }
                    guard http.statusCode == 200 else {
                        var detail = ""
                        for try await line in bytes.lines { detail += line; if detail.count > 400 { break } }
                        throw ProviderError("The local server answered \(http.statusCode). \(Self.errorMessage(detail))")
                    }
                    var parser = SSEChatParser()
                    for try await line in bytes.lines {
                        if let text = parser.consume(line) { continuation.yield(text) }
                        if parser.done { break }
                    }
                    continuation.finish()
                } catch let error as URLError where error.code == .cannotConnectToHost || error.code == .networkConnectionLost {
                    continuation.finish(throwing: ProviderError("Can't reach \(baseURL.absoluteString). Is Ollama or LM Studio running?"))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Lists the models the server has installed.
    static func models(baseURL: URL) async throws -> [String] {
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.timeoutInterval = 2.5
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProviderError("The server didn't list its models.") }
        struct Payload: Decodable { struct Model: Decodable { let id: String }; let data: [Model] }
        return try JSONDecoder().decode(Payload.self, from: data).data.map(\.id)
            .filter { !$0.contains("embed") }
            .sorted()
    }

    static func errorMessage(_ body: String) -> String {
        if let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let e = obj["error"] as? [String: Any], let m = e["message"] as? String { return m }
            if let m = obj["error"] as? String { return m }
        }
        return String(body.prefix(200))
    }
}

/// Reads an OpenAI-style server-sent event stream of chat deltas.
struct SSEChatParser {
    private(set) var raw = ""
    private(set) var done = false

    mutating func consume(_ line: String) -> String? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { done = true; return nil }
        guard let data = payload.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let piece = delta["content"] as? String, !piece.isEmpty
        else { return nil }
        raw += piece
        return Prompt.stripThinking(raw)
    }
}

/// Apple's on-device model (macOS 26+ with Apple Intelligence turned on).
struct AppleEngine: RewriteEngine {
    static var availability: ProviderStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .ready("On-device model")
            case .unavailable(.appleIntelligenceNotEnabled):
                return .unavailable("Turn on Apple Intelligence in System Settings.")
            case .unavailable(.deviceNotEligible):
                return .unavailable("This Mac doesn't support Apple Intelligence.")
            case .unavailable(.modelNotReady):
                return .unavailable("The model is still downloading. Try again in a few minutes.")
            case .unavailable:
                return .unavailable("Apple Intelligence isn't available right now.")
            }
        }
        #endif
        return .unavailable("Needs macOS 26 or later.")
    }

    func run(system: String, prompt: String, model: String, effort: Effort?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                let task = Task {
                    do {
                        let session = LanguageModelSession(instructions: system)
                        let stream = session.streamResponse(to: prompt, options: GenerationOptions(temperature: 0.3))
                        for try await snapshot in stream {
                            continuation.yield(snapshot.content)
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: ProviderError("Apple Intelligence couldn't rewrite this: \(error.localizedDescription)"))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
                return
            }
            #endif
            continuation.finish(throwing: ProviderError("Apple Intelligence needs macOS 26 or later."))
        }
    }
}
