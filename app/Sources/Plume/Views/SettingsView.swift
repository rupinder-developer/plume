import Combine
import SwiftUI

struct SettingsView: View {
    @State private var nav = Navigation.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    Button { nav.settingsTab = tab } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.icon).font(.system(size: 14))
                            Text(tab.rawValue).font(.system(size: 11, weight: nav.settingsTab == tab ? .semibold : .regular))
                        }
                        .foregroundStyle(nav.settingsTab == tab ? Theme.text : Theme.text3)
                        .frame(width: 84, height: 46)
                        .background(RoundedRectangle(cornerRadius: 8).fill(nav.settingsTab == tab ? Theme.line : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 34).padding(.bottom, 10)
            Rectangle().fill(Theme.line).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch nav.settingsTab {
                    case .general: GeneralSettings()
                    case .providers: ProviderSettings()
                    case .styles: StyleSettings()
                    case .updates: UpdateSettings()
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 520)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.text)
    }
}

private struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(Theme.text3)
            .padding(.top, 4)
    }
}

// MARK: General

private struct GeneralSettings: View {
    @AppStorage(Prefs.showMenuBarIcon) private var showMenuBarIcon = true
    @AppStorage(Prefs.pauseShortcuts) private var pauseShortcuts = false
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var trusted = Selection.isTrusted
    let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        SectionTitle(text: "Shortcuts")
        Card {
            Row {
                RowLabel(title: "Rephrase selection", detail: "Opens the panel with your selection rewritten")
            } trailing: { ShortcutRecorder(key: Prefs.rephraseShortcut, defaultValue: .rephraseDefault) }
            Row {
                RowLabel(title: "Fix grammar only", detail: "Spelling and grammar, no rephrasing")
            } trailing: { ShortcutRecorder(key: Prefs.grammarShortcut, defaultValue: .grammarDefault) }
            Row(last: true) {
                RowLabel(title: "Pause shortcuts", detail: "Handy while gaming or presenting")
            } trailing: {
                Toggle("", isOn: $pauseShortcuts).labelsHidden().toggleStyle(.mono)
                    .onChange(of: pauseShortcuts) { _, _ in AppShortcuts.registerAll() }
            }
        }

        SectionTitle(text: "App")
        Card {
            Row {
                RowLabel(title: "Launch at login")
            } trailing: {
                Toggle("", isOn: $launchAtLogin).labelsHidden().toggleStyle(.mono)
                    .onChange(of: launchAtLogin) { _, on in try? LaunchAtLogin.set(on); launchAtLogin = LaunchAtLogin.isEnabled }
            }
            Row {
                RowLabel(title: "Show icon in menu bar",
                         detail: "When hidden, Plume keeps running and your shortcuts still work. Open Plume from Spotlight to get back here.")
            } trailing: {
                Toggle("", isOn: $showMenuBarIcon).labelsHidden().toggleStyle(.mono)
                    .onChange(of: showMenuBarIcon) { _, _ in StatusItemController.shared.apply() }
            }
            Row(last: true) {
                RowLabel(title: "Accessibility", detail: trusted ? "Allowed: Plume can read your selection and paste." : "Needed to read your selection and paste the result.")
            } trailing: {
                if trusted { Pill(text: "Allowed", kind: .good) } else {
                    HStack(spacing: 8) {
                        Button("Restart Plume") { AppDelegate.relaunch() }.buttonStyle(.secondary)
                        Button("Allow…") { Selection.requestTrust(); Selection.openAccessibilitySettings() }.buttonStyle(.secondary)
                    }
                }
            }
        }
        .onReceive(timer) { _ in trusted = Selection.isTrusted }

        HStack {
            Button("Run setup again") { Windows.showOnboarding(step: .provider) }.buttonStyle(.secondary)
            Spacer()
            Button("Quit Plume completely") { AppDelegate.quitForReal() }.buttonStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

// MARK: Providers

private struct ProviderSettings: View {
    @State private var store = ProviderStore.shared
    @State private var refreshing = false

    var body: some View {
        SectionTitle(text: "Default")
        .onAppear { store.refreshIfStale() }
        Card {
            Row {
                RowLabel(title: "Use", detail: "For every rewrite. You can switch for a single rewrite from the panel.")
            } trailing: {
                Picker("", selection: $store.defaultProvider) {
                    ForEach(ProviderID.allCases) { id in Text(id.name).tag(id) }
                }
                .labelsHidden().frame(width: 180)
            }
            Row(last: true) {
                RowLabel(title: "Fallback", detail: "Used when the default fails, e.g. offline or rate-limited")
            } trailing: {
                Picker("", selection: $store.fallbackProvider) {
                    Text("None").tag(ProviderID?.none)
                    ForEach(ProviderID.allCases.filter { $0 != store.defaultProvider }) { id in Text(id.name).tag(ProviderID?.some(id)) }
                }
                .labelsHidden().frame(width: 180)
            }
        }

        HStack {
            SectionTitle(text: "Providers")
            Spacer()
            Button(refreshing ? "Checking…" : "Check again") {
                Task { refreshing = true; Env.refreshFromLoginShell(); await store.refreshAll(); refreshing = false }
            }
            .buttonStyle(.plain).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
        }
        ForEach(ProviderID.allCases) { id in ProviderCard(id: id) }
        Text(ProviderID.disclaimer).font(.system(size: 11)).foregroundStyle(Theme.text3).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ProviderCard: View {
    let id: ProviderID
    @State private var store = ProviderStore.shared
    @State private var customModel = ""
    @State private var editingCustom = false
    @State private var showSetup = false
    @State private var pathText = ""

    var body: some View {
        Card {
            Row(last: !store.status(id).isReady && id != .local && id.cliName == nil) {
                HStack(spacing: 10) {
                    ProviderIcon(id: id, size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(id.name).font(.system(size: 13, weight: .semibold))
                            if store.defaultProvider == id { Pill(text: "Default") }
                        }
                        Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(2)
                    }
                }
            } trailing: {
                HStack(spacing: 8) {
                    store.status(id).pill
                    if !store.status(id).isReady {
                        Button("Set up…") { showSetup = true }.buttonStyle(.secondary)
                    }
                }
            }
            if store.status(id).isReady && id != .apple {
                Row {
                    RowLabel(title: "Model")
                } trailing: { modelPicker }
                if !store.effortLevels(for: id, model: store.model(for: id)).isEmpty {
                    Row {
                        RowLabel(title: "Effort", detail: "Higher thinks longer. Default suits most rewrites.")
                    } trailing: { effortPicker }
                }
            }
            if id == .local {
                Row(last: true) {
                    RowLabel(title: "Server", detail: "Ollama, LM Studio, or any OpenAI-compatible address")
                } trailing: {
                    LocalServerPicker()
                }
            }
            if id.cliName != nil {
                Row(last: true) {
                    RowLabel(title: "CLI location", detail: "Leave empty to find it automatically")
                } trailing: {
                    TextField(store.status(id).isReady ? "Auto-detected" : "e.g. ~/.local/bin/\(id.cliName!)", text: $pathText)
                        .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced)).frame(width: 220)
                        .onSubmit { store.setPathOverride(pathText, for: id); Task { await store.refresh(id) } }
                }
            }
        }
        .onAppear {
            pathText = store.pathOverride(id)
            let m = store.model(for: id)
            if !store.modelOptions(for: id).contains(where: { $0.id == m }) { customModel = m }
        }
        .sheet(isPresented: $showSetup) {
            VStack(spacing: 0) {
                ProviderSetupView(provider: id)
                HStack { Spacer(); Button("Close") { showSetup = false }.buttonStyle(.secondary).keyboardShortcut(.cancelAction) }
                    .padding(.top, 10)
            }
            .padding(24)
            .frame(width: 520, height: 500)
            .background(Theme.bg)
            .preferredColorScheme(.dark)
        }
    }

    private var detail: String {
        let s = store.status(id)
        if let v = store.versions[id], s.isReady { return "v\(v) · \(s.detail)" }
        return s.isReady ? s.detail : (s == .notInstalled ? id.tagline : s.detail)
    }

    /// Current models first; older ones and custom IDs are one step away.
    private var modelPicker: some View {
        let all = store.modelOptions(for: id)
        let model = store.model(for: id)
        let older = all.filter(\.isOlder)
        let isCustom = editingCustom || !all.contains { $0.id == model }
        return HStack(spacing: 6) {
            if isCustom && id != .local {
                TextField("Model ID", text: $customModel)
                    .textFieldStyle(.roundedBorder).font(.system(size: 11.5, design: .monospaced)).frame(width: 170)
                    .onSubmit {
                        let m = customModel.trimmingCharacters(in: .whitespaces)
                        if !m.isEmpty { store.setModel(m, for: id); editingCustom = false }
                    }
                    .help("Any model ID \(id.name) accepts. Press Return to save.")
            }
            Menu(isCustom ? "Custom" : all.first { $0.id == model }?.title ?? model) {
                ForEach(all.filter { !$0.isOlder }) { item($0, selected: !isCustom && $0.id == model) }
                if id != .local {
                    Divider()
                    if !older.isEmpty {
                        Menu("More models") {
                            ForEach(older) { item($0, selected: !isCustom && $0.id == model) }
                        }
                    }
                    Toggle("Custom model ID…", isOn: Binding(get: { isCustom }, set: { _ in editingCustom = true }))
                }
            }
            .frame(width: 180)
        }
    }

    private func item(_ option: ModelOption, selected: Bool) -> some View {
        ModelMenuItem(option: option, selected: selected) {
            store.setModel(option.id, for: id)
            editingCustom = false
            customModel = ""
        }
    }

    private var effortPicker: some View {
        let model = store.model(for: id)
        let effort = store.usableEffort(store.effort(for: id), for: id, model: model)
        return Menu(store.effortTitle(effort, for: id, model: model)) {
            EffortMenuItems(provider: id, model: model, effort: effort) { store.setEffort($0, for: id) }
        }
        .frame(width: 180)
    }
}

// MARK: Styles

private struct StyleSettings: View {
    @State private var styles = StyleStore.shared
    @State private var editing: Style?

    var body: some View {
        SectionTitle(text: "My voice")
        VStack(alignment: .leading, spacing: 6) {
            TextEditor(text: $styles.voice)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 70)
                .background(RoundedRectangle(cornerRadius: 8).fill(Theme.bg))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.line2))
                .overlay(alignment: .topLeading) {
                    if styles.voice.isEmpty {
                        Text("e.g. Concise and friendly. No emojis. British English. Keep ticket IDs as written.")
                            .font(.system(size: 12.5)).foregroundStyle(Theme.text3).padding(13).allowsHitTesting(false)
                    }
                }
            Text("Added to every rewrite.").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
        }

        HStack {
            SectionTitle(text: "Styles")
            Spacer()
            Text("Shown as chips in the panel · ⌘1–9").font(.system(size: 11)).foregroundStyle(Theme.text3)
        }
        Card {
            ForEach(Array(styles.styles.enumerated()), id: \.element.id) { index, style in
                Row(last: index == styles.styles.count - 1) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(style.name).font(.system(size: 13))
                            if index < 9 { Text("⌘\(index + 1)").font(.system(size: 10.5)).foregroundStyle(Theme.text3) }
                        }
                        Text(style.instruction).font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(2)
                    }
                } trailing: {
                    HStack(spacing: 6) {
                        Text(style.builtIn ? "built-in" : "custom").font(.system(size: 11)).foregroundStyle(Theme.text3)
                        Button("Edit") { editing = style }.buttonStyle(MiniButtonStyle())
                    }
                }
            }
        }
        Button("+ Add style") { editing = styles.add() }.buttonStyle(.secondary)
            .sheet(item: $editing) { style in StyleEditor(style: style).preferredColorScheme(.dark) }
    }
}

private struct StyleEditor: View {
    @State var style: Style
    @State private var store = StyleStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(style.builtIn ? "Edit built-in style" : "Edit style").font(.system(size: 16, weight: .semibold))
            VStack(alignment: .leading, spacing: 4) {
                Text("Name").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                TextField("e.g. Jira comment", text: $style.name).textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Instruction").font(.system(size: 11.5)).foregroundStyle(Theme.text3)
                TextEditor(text: $style.instruction)
                    .font(.system(size: 12.5)).scrollContentBackground(.hidden).padding(6)
                    .frame(height: 110)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.bg))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line2))
                Text("Tell the AI how to rewrite, e.g. “Clear and structured, with bullet points for steps.”")
                    .font(.system(size: 11)).foregroundStyle(Theme.text3)
            }
            HStack {
                if style.builtIn {
                    Button("Reset") { store.reset(style.id); dismiss() }.buttonStyle(.secondary)
                } else {
                    Button("Delete") { store.remove(style.id); dismiss() }.buttonStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.secondary).keyboardShortcut(.cancelAction)
                Button("Save") {
                    if style.name.trimmingCharacters(in: .whitespaces).isEmpty { style.name = "Untitled" }
                    store.update(style)
                    dismiss()
                }
                .buttonStyle(.primary).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Theme.bg)
    }
}

// MARK: Updates

private struct UpdateSettings: View {
    @State private var updater = Updater.shared
    @AppStorage(Prefs.autoCheckUpdates) private var autoCheck = true
    @AppStorage(Prefs.autoInstallUpdates) private var autoInstall = true

    var body: some View {
        HStack(spacing: 14) {
            PlumeLogo(size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Plume \(AppVersion.current)").font(.system(size: 16, weight: .semibold))
                Text(lastCheckedText).font(.system(size: 11.5)).foregroundStyle(Theme.text3)
            }
            Spacer()
            Button(updater.state == .checking ? "Checking…" : "Check now") { Task { await updater.check() } }
                .buttonStyle(.secondary)
                .disabled(updater.state == .checking)
        }
        .padding(.bottom, 4)

        stateCard

        Card {
            Row {
                RowLabel(title: "Check for updates automatically", detail: "Once a day, from GitHub Releases")
            } trailing: { Toggle("", isOn: $autoCheck).labelsHidden().toggleStyle(.mono) }
            Row(last: true) {
                RowLabel(title: "Install updates in the background", detail: "Only while the panel and Settings are closed. Each update's signature is checked first.")
            } trailing: { Toggle("", isOn: $autoInstall).labelsHidden().toggleStyle(.mono) }
        }

        SectionTitle(text: "About")
        Card {
            Row {
                RowLabel(title: "Open source", detail: "MIT licensed. Read the code, report bugs or add a provider.")
            } trailing: {
                Button("GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/\(Updater.repo)")!) }.buttonStyle(.secondary)
            }
            Row(last: true) {
                RowLabel(title: "Privacy", detail: "No accounts, no analytics. Your text goes only to the provider you choose.")
            } trailing: { EmptyView() }
        }
    }

    private var lastCheckedText: String {
        guard let d = updater.lastChecked else { return "Not checked yet" }
        let f = RelativeDateTimeFormatter()
        return "Last checked \(f.localizedString(for: d, relativeTo: Date()))"
    }

    @ViewBuilder
    private var stateCard: some View {
        switch updater.state {
        case .available(let r), .downloading(let r), .ready(let r), .installing(let r):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(updater.isReadyToInstall ? "\(r.version) is ready" : "\(r.version) is available").font(.system(size: 13, weight: .semibold))
                        Text(notesSummary(r.notes)).font(.system(size: 11.5)).foregroundStyle(Theme.text3).lineLimit(3)
                    }
                    Spacer()
                    if case .downloading = updater.state {
                        ProgressView().controlSize(.small)
                    } else if case .installing = updater.state {
                        Text("Installing…").font(.system(size: 12)).foregroundStyle(Theme.text2)
                    } else {
                        Button(updater.isReadyToInstall ? "Relaunch" : "Update") { Task { await updater.installNow() } }.buttonStyle(.primary)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.7)))
        case .upToDate:
            Text("✓ You're on the latest version.").font(.system(size: 12)).foregroundStyle(Theme.good)
        case .failed(let message):
            Text(message).font(.system(size: 12)).foregroundStyle(Theme.warn)
        default:
            EmptyView()
        }
    }

    private func notesSummary(_ notes: String) -> String {
        let lines = notes.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.hasPrefix("- ") || $0.hasPrefix("* ") ? "• " + $0.dropFirst(2) : $0 }
        return lines.prefix(3).joined(separator: "\n")
    }
}
