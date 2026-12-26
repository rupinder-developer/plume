import AppKit
import Observation

/// One rewrite: the selected text, every version produced so far, and the request that's running.
@MainActor @Observable
final class RewriteSession {
    struct Version: Equatable {
        let text: String
        /// The follow-up that produced it; nil for a style (chip) run.
        let request: String?
        let styleID: String
    }

    enum Action: Equatable {
        case style(String)
        case followUp(String)
    }

    let original: String
    let targetApp: NSRunningApplication?

    private(set) var versions: [Version] = []
    private(set) var streamingText = ""
    private(set) var isRunning = false
    private(set) var error: String?
    /// Shown when the fallback provider answered instead of the default.
    private(set) var notice: String?
    private(set) var styleID: String
    private(set) var provider: ProviderID
    private(set) var model: String
    /// nil = default.
    private(set) var effort: Effort?
    var followUp = ""

    private var lastAction: Action
    private var task: Task<Void, Never>?

    init(original: String, targetApp: NSRunningApplication?, styleID: String) {
        self.original = original
        self.targetApp = targetApp
        self.styleID = styleID
        self.lastAction = .style(styleID)
        let store = ProviderStore.shared
        provider = store.defaultProvider
        model = store.model(for: store.defaultProvider)
        effort = store.effort(for: store.defaultProvider)
    }

    var current: String? { versions.last?.text }

    /// Follow-ups since the last style run, oldest first.
    var refinements: [String] {
        var out: [String] = []
        for v in versions.reversed() {
            guard let r = v.request else { break }
            out.insert(r, at: 0)
        }
        return out
    }

    var canUndo: Bool { versions.count > 1 && !isRunning }

    // MARK: Actions

    func run(style id: String) {
        styleID = id
        lastAction = .style(id)
        let style = StyleStore.shared.style(id)
        start(prompt: Prompt.initial(text: original, style: style), request: nil)
    }

    func refine(_ request: String) {
        let r = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty, let current else { return }
        followUp = ""
        lastAction = .followUp(r)
        start(prompt: Prompt.followUp(original: original, current: current, request: r), request: r)
    }

    func retry() {
        switch lastAction {
        case .style(let id): run(style: id)
        case .followUp(let r):
            if versions.last?.request == r { versions.removeLast() }
            refine(r)
        }
    }

    /// Switches model for this rewrite only and runs the last request again with it.
    func use(provider: ProviderID, model: String) {
        if provider != self.provider { effort = ProviderStore.shared.effort(for: provider) }
        self.provider = provider
        self.model = model
        retry()
    }

    /// Changes the effort for this rewrite only and runs the last request again with it.
    func use(effort: Effort?) {
        self.effort = effort
        retry()
    }

    func undo() {
        guard canUndo else { return }
        versions.removeLast()
        if let last = versions.last { styleID = last.styleID }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    // MARK: Running

    private func start(prompt: String, request: String?) {
        task?.cancel()
        error = nil
        notice = nil
        streamingText = ""
        isRunning = true
        let system = Prompt.system(voice: StyleStore.shared.voice)
        let style = styleID
        let original = self.original
        task = Task { [weak self] in
            guard let self else { return }
            let store = ProviderStore.shared
            var attempts: [(ProviderID, String, Effort?)] = [(provider, model, effort)]
            if let fb = store.fallbackProvider, fb != provider, store.status(fb).isReady {
                attempts.append((fb, store.model(for: fb), store.effort(for: fb)))
            }
            var lastError: Error?
            for (index, attempt) in attempts.enumerated() {
                do {
                    let engine = try store.engine(for: attempt.0)
                    var text = ""
                    for try await chunk in engine.run(system: system, prompt: prompt, model: attempt.1,
                                                      effort: store.usableEffort(attempt.2, for: attempt.0, model: attempt.1)) {
                        if Task.isCancelled { return }
                        text = Prompt.clean(chunk, original: original)
                        self.streamingText = text
                    }
                    if Task.isCancelled { return }
                    guard !text.isEmpty else { throw ProviderError("The model didn't return any text.") }
                    self.versions.append(Version(text: text, request: request, styleID: style))
                    if index > 0 {
                        self.notice = "\(attempt.0.name) answered because \(self.provider.name) failed: \(lastError?.localizedDescription ?? "")"
                    }
                    self.isRunning = false
                    return
                } catch {
                    if Task.isCancelled { return }
                    lastError = error
                }
            }
            self.error = lastError?.localizedDescription ?? "Something went wrong."
            self.isRunning = false
        }
    }

    // MARK: Demo

    func applyDemo(versions: [Version], streaming: String? = nil) {
        self.versions = versions
        if let last = versions.last { styleID = last.styleID }
        if let streaming {
            streamingText = streaming
            isRunning = true
        }
    }
}
