import Combine
import SwiftUI

/// First launch: pick an AI, install/sign in if needed, allow Accessibility, learn the shortcut.
struct OnboardingView: View {
    @State private var nav = Navigation.shared
    @State private var store = ProviderStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // One gradient across the whole bar; each finished step reveals its part of it.
            ZStack {
                HStack(spacing: 6) {
                    ForEach(OnboardingStep.allCases, id: \.self) { _ in Capsule().fill(Theme.line).frame(height: 3) }
                }
                Spectrum.gradient
                    .frame(height: 3)
                    .mask {
                        HStack(spacing: 6) {
                            ForEach(OnboardingStep.allCases, id: \.self) { step in
                                Capsule().fill(step.rawValue <= nav.onboardingStep.rawValue ? Color.white : Color.clear).frame(height: 3)
                            }
                        }
                    }
            }
            .padding(.bottom, 22)

            switch nav.onboardingStep {
            case .provider: ProviderPickStep()
            case .setup: ProviderSetupView(provider: nav.setupProvider, onboarding: true)
            case .accessibility: AccessibilityStep()
            case .done: DoneStep()
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 40)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.bg)
    }
}

private struct StepTitle: View {
    let title: String
    let lead: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
            Text(lead).font(.system(size: 13)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
    }
}

// MARK: 1 · Provider

private struct ProviderPickStep: View {
    @State private var store = ProviderStore.shared
    @State private var nav = Navigation.shared
    @State private var selected: ProviderID = ProviderStore.shared.defaultProvider
    @State private var scanning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                PlumeLogo(size: 44)
                StepTitle(title: "Which AI should Plume use?", lead: "Use the AI you already pay for. You can change this any time.")
            }
            VStack(spacing: 8) {
                ForEach(ProviderID.allCases) { id in
                    ProviderChoice(id: id, selected: selected == id) { selected = id }
                }
            }
            Text(ProviderID.disclaimer).font(.system(size: 11)).foregroundStyle(Theme.text3)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
            Spacer(minLength: 16)
            HStack {
                Button(scanning ? "Checking…" : "Check again") {
                    Task { scanning = true; Env.refreshFromLoginShell(); await store.refreshAll(); scanning = false }
                }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.text3)
                Spacer()
                Button("Continue") {
                    store.defaultProvider = selected
                    if store.status(selected).isReady {
                        nav.onboardingStep = Selection.isTrusted ? .done : .accessibility
                    } else {
                        nav.setupProvider = selected
                        nav.onboardingStep = .setup
                    }
                }
                .buttonStyle(.primary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if !store.status(selected).isReady, let firstReady = store.readyProviders.first { selected = firstReady }
        }
        .onChange(of: store.readyProviders) { _, ready in
            if !store.status(selected).isReady, let first = ready.first { selected = first }
        }
    }
}

private struct ProviderChoice: View {
    let id: ProviderID
    let selected: Bool
    let action: () -> Void
    @State private var store = ProviderStore.shared

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ProviderIcon(id: id, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(id.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(1)
                }
                Spacer()
                store.status(id).pill
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Theme.accentSoft : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Color.white : Theme.line, lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var subtitle: String {
        let status = store.status(id)
        if case .ready(let detail) = status {
            if let v = store.versions[id] { return "v\(v) · " + detail.components(separatedBy: " · ").dropFirst().joined(separator: " · ") }
            return detail
        }
        return id.tagline
    }
}

// MARK: 2 · Setup

/// Install and sign-in steps for one provider. Polls until it's ready. Also used from Settings.
struct ProviderSetupView: View {
    let provider: ProviderID
    var onboarding = false
    @State private var store = ProviderStore.shared
    @State private var nav = Navigation.shared
    @State private var test: TestState = .idle
    @State private var poller: Task<Void, Never>?

    enum TestState: Equatable { case idle, running, passed(String), failed(String) }

    private var status: ProviderStatus { store.status(provider) }
    private var installed: Bool {
        switch status { case .ready, .signedOut: true; default: false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ProviderIcon(id: provider, size: 40)
                StepTitle(title: "Set up \(provider.name)", lead: lead)
            }

            if provider == .apple {
                appleSteps
            } else {
                if provider == .local {
                    stepRow(number: 1, done: installed, active: !installed) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Choose your server").font(.system(size: 13, weight: .semibold))
                            LocalServerPicker()
                            if !installed {
                                ForEach(store.localSetupCommands, id: \.self) { cmd in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(cmd.title).font(.system(size: 12)).foregroundStyle(Theme.text2)
                                        CommandBox(command: cmd.command)
                                        if let note = cmd.note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.text3) }
                                    }
                                }
                            } else if case .ready(let d) = status {
                                Text(d).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                            }
                        }
                    }
                } else {
                    stepRow(number: 1, done: installed, active: !installed) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(provider.installCommands.first?.title ?? "Install").font(.system(size: 13, weight: .semibold))
                            if !installed {
                                ForEach(provider.installCommands, id: \.self) { cmd in
                                    CommandBox(command: cmd.command)
                                    if let note = cmd.note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.text3) }
                                }
                            } else if let v = store.versions[provider] {
                                Text("Installed · v\(v)").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                            } else if case .ready(let d) = status {
                                Text(d).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                            }
                        }
                    }
                }
                if let signIn = provider.signInCommand {
                    stepRow(number: 2, done: status.isReady, active: installed && !status.isReady) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(signIn.title).font(.system(size: 13, weight: .semibold))
                            if installed && !status.isReady {
                                CommandBox(command: signIn.command)
                                if let note = signIn.note { Text(note).font(.system(size: 11)).foregroundStyle(Theme.text3) }
                            }
                        }
                    }
                }
                stepRow(number: provider.signInCommand == nil ? 2 : 3, done: isTestPassed, active: status.isReady && !isTestPassed) {
                    testView
                }
            }

            Spacer(minLength: 16)
            HStack {
                if onboarding {
                    Button("← Back") { nav.onboardingStep = .provider }.buttonStyle(.secondary)
                }
                Spacer()
                if status.isReady {
                    if onboarding {
                        Button("Continue") { nav.onboardingStep = Selection.isTrusted ? .done : .accessibility }
                            .buttonStyle(.primary).keyboardShortcut(.defaultAction)
                    }
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(provider == .local ? "Waiting for the server…" : installed ? "Waiting for sign-in…" : "Waiting for install…")
                            .font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                    }
                }
            }
        }
        .foregroundStyle(Theme.text)
        .onAppear(perform: startPolling)
        .onDisappear { poller?.cancel() }
    }

    private var lead: String {
        switch provider {
        case .claude: "Plume uses Claude Code with your Claude plan. It continues on its own when Claude is ready."
        case .codex: "Plume uses Codex CLI with your ChatGPT plan. It continues on its own when Codex is ready."
        case .local: "Runs a small model on this Mac. Nothing leaves your computer and it works offline."
        case .apple: "Apple's on-device model. Free and private, no setup beyond turning on Apple Intelligence."
        }
    }

    private var isTestPassed: Bool { if case .passed = test { true } else { false } }

    private var appleSteps: some View {
        VStack(alignment: .leading, spacing: 10) {
            stepRow(number: 1, done: status.isReady, active: !status.isReady) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Turn on Apple Intelligence").font(.system(size: 13, weight: .semibold))
                    Text(status.isReady ? "Available on this Mac." : status.detail).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                    if !status.isReady {
                        Button("Open System Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!)
                        }.buttonStyle(.secondary)
                    }
                }
            }
            stepRow(number: 2, done: isTestPassed, active: status.isReady && !isTestPassed) { testView }
        }
    }

    private var testView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Send a test message").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(status.isReady ? Theme.text : Theme.text3)
                Spacer()
                if status.isReady && test != .running {
                    Button(isTestPassed ? "Test again" : "Test") { runTest() }.buttonStyle(.secondary)
                }
            }
            switch test {
            case .idle: EmptyView()
            case .running:
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Asking \(provider.shortName) to fix “i has went to the meating”…").font(.system(size: 11.5)).foregroundStyle(Theme.text3) }
            case .passed(let text):
                Text("✓ “\(text)”").font(.system(size: 12)).foregroundStyle(Theme.good).lineLimit(2)
            case .failed(let message):
                Text(message).font(.system(size: 12)).foregroundStyle(Theme.bad).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func stepRow(number: Int, done: Bool, active: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if done {
                    Circle().fill(Color.white)
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                } else {
                    Circle().strokeBorder(active ? Color.white : Theme.line2, lineWidth: 2)
                    Text("\(number)").font(.system(size: 10, weight: .bold)).foregroundStyle(active ? Theme.text : Theme.text3)
                }
            }
            .frame(width: 22, height: 22)
            content().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
    }

    private func startPolling() {
        poller?.cancel()
        poller = Task {
            Env.refreshFromLoginShell()
            while !Task.isCancelled {
                await store.refresh(provider)
                if store.status(provider).isReady, test == .idle { runTest() }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func runTest() {
        test = .running
        Task {
            do {
                let engine = try store.engine(for: provider)
                var out = ""
                let stream = engine.run(system: Prompt.system(voice: ""),
                                        prompt: Prompt.initial(text: "i has went to the meating", style: .grammar),
                                        model: store.model(for: provider),
                                        effort: store.usableEffort(store.effort(for: provider), for: provider, model: store.model(for: provider)))
                for try await chunk in stream { out = Prompt.clean(chunk) }
                test = out.isEmpty ? .failed("No answer. Try again.") : .passed(out)
            } catch {
                test = .failed(error.localizedDescription)
            }
        }
    }
}

/// Ollama / LM Studio / Custom, with the port (or full address for Custom).
struct LocalServerPicker: View {
    @State private var store = ProviderStore.shared
    @State private var portText = ""
    @State private var urlText = ""

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: Binding(get: { store.localKind }, set: { store.localKind = $0; sync(); recheck() })) {
                ForEach(LocalServerKind.allCases) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            if store.localKind == .custom {
                TextField("http://localhost:8080/v1", text: $urlText)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
                    .frame(minWidth: 200)
                    .onSubmit { store.localCustomURL = urlText.trimmingCharacters(in: .whitespaces); recheck() }
            } else {
                Text("Port").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                TextField("\(store.localKind.defaultPort)", text: $portText)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced))
                    .frame(width: 70)
                    .onSubmit(applyPort)
                    .onChange(of: portText) { _, _ in applyPort() }
            }
        }
        .onAppear(perform: sync)
    }

    private func sync() {
        portText = String(store.localPort)
        urlText = store.localCustomURL
    }

    private func applyPort() {
        guard let p = Int(portText.filter(\.isNumber)), (1...65535).contains(p), p != store.localPort else { return }
        store.localPort = p
        recheck()
    }

    private func recheck() { Task { await store.refresh(.local) } }
}

// MARK: 3 · Accessibility

private struct AccessibilityStep: View {
    @State private var nav = Navigation.shared
    @State private var trusted = Selection.isTrusted
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepTitle(title: "Allow Plume to read your selection",
                      lead: "macOS asks once. Plume reads the selected text only when you press the shortcut, and pastes the result back for you.")
            Card {
                Row {
                    RowLabel(title: "1. Open System Settings → Privacy & Security → Accessibility",
                             detail: "On newer macOS it's called Device Control and Data Access.")
                } trailing: { EmptyView() }
                Row {
                    RowLabel(title: "2. Turn on Plume")
                } trailing: {
                    if trusted { Pill(text: "Allowed", kind: .good) } else { Pill(text: "Waiting", kind: .warn) }
                }
                Row(last: true) {
                    RowLabel(title: "3. Still waiting? Restart Plume",
                             detail: "macOS sometimes applies the permission only after a restart. Plume reopens right here.")
                } trailing: { EmptyView() }
            }
            Text("Plume never reads anything until you press the shortcut, and nothing is stored.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.text3).padding(.top, 10)
            Spacer(minLength: 16)
            HStack(spacing: 8) {
                Button("← Back") { nav.onboardingStep = .provider }.buttonStyle(.secondary)
                Spacer()
                if trusted {
                    Button("Continue") { nav.onboardingStep = .done }.buttonStyle(.primary).keyboardShortcut(.defaultAction)
                } else {
                    Button("Restart Plume") { AppDelegate.relaunch(resumeAt: .accessibility) }.buttonStyle(.secondary)
                    Button("Open System Settings") {
                        Selection.requestTrust()
                        Selection.openAccessibilitySettings()
                    }
                    .buttonStyle(.primary)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .onReceive(timer) { _ in
            let now = Selection.isTrusted
            if now != trusted { trusted = now }
        }
    }
}

// MARK: 4 · Done

private struct DoneStep: View {
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepTitle(title: "You're all set", lead: "Select text in any app and press:")
            ShortcutRecorder(key: Prefs.rephraseShortcut, defaultValue: .rephraseDefault, big: true)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line2, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
            Text("Click the keys to choose a different shortcut.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.text3).frame(maxWidth: .infinity).padding(.top, 8)

            Card {
                Row {
                    RowLabel(title: "Fix grammar only", detail: "Fixes spelling and grammar without rephrasing")
                } trailing: {
                    ShortcutRecorder(key: Prefs.grammarShortcut, defaultValue: .grammarDefault)
                }
                Row(last: true) {
                    RowLabel(title: "Launch at login")
                } trailing: {
                    Toggle("", isOn: $launchAtLogin).labelsHidden().toggleStyle(.mono)
                        .onChange(of: launchAtLogin) { _, on in try? LaunchAtLogin.set(on) }
                }
            }
            .padding(.top, 18)

            Text("Plume lives in the menu bar. Closing this window keeps it running.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.text3).padding(.top, 10)
            Spacer(minLength: 16)
            HStack {
                Spacer()
                Button("Done") {
                    Prefs.set(true, Prefs.hasOnboarded)
                    Windows.closeOnboarding()
                }
                .buttonStyle(.primary)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear {
            if !Demo.isOn && !UserDefaults.standard.bool(forKey: "launchAtLoginAsked") {
                UserDefaults.standard.set(true, forKey: "launchAtLoginAsked")
                try? LaunchAtLogin.set(true)
                launchAtLogin = LaunchAtLogin.isEnabled
            }
        }
    }
}
