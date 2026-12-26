import SwiftUI

/// The rewrite panel: result (with changes highlighted), tone chips, a follow-up box, Copy and Replace.
struct PanelView: View {
    @Bindable var session: RewriteSession
    let controller: PanelController
    @State private var styles = StyleStore.shared
    @State private var providers = ProviderStore.shared
    @FocusState private var followUpFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            SpectrumLine(flowing: session.isRunning)
            header
            Rectangle().fill(Theme.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 12) {
                if !session.refinements.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(session.refinements.enumerated()), id: \.offset) { _, r in
                            Text("↳ \(r)")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.text2)
                                .lineLimit(2)
                                .padding(.leading, 8)
                                .overlay(alignment: .leading) { Rectangle().fill(Theme.line2).frame(width: 2) }
                        }
                    }
                }
                result
                if !session.isRunning, let current = session.current, session.refinements.isEmpty,
                   Diff.isUnchanged(session.original, current) {
                    Label("Looks good already: no changes needed.", systemImage: "checkmark.circle")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.good)
                }
                if let notice = session.notice {
                    Text(notice).font(.system(size: 11)).foregroundStyle(Theme.warn).lineLimit(2)
                }
                chips
                followUpField
            }
            .padding(14)
            Rectangle().fill(Theme.line).frame(height: 1)
            footer
        }
        .frame(width: PanelController.width)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(white: 0.04).opacity(0.98)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line2))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear { DispatchQueue.main.async { followUpFocused = true } }
        .onExitCommand { controller.close() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            FeatherGlyph(size: 15)
            Text(session.refinements.isEmpty ? styles.style(session.styleID).name : "Refine")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.text2)
            Spacer()
            modelMenu
            effortMenu
            Button { controller.close() } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.text3)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help("Close (Esc)")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(WindowDragArea())
        .help("Drag to move")
    }

    private var modelMenu: some View {
        Menu {
            ModelMenuItems(provider: session.provider, model: session.model) { session.use(provider: $0, model: $1) }
        } label: {
            chip("\(session.provider.shortName) · \(providers.modelName(session.model, for: session.provider))")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Use another model for this rewrite")
    }

    @ViewBuilder
    private var effortMenu: some View {
        if !providers.effortLevels(for: session.provider, model: session.model).isEmpty {
            let effort = providers.usableEffort(session.effort, for: session.provider, model: session.model)
            Menu {
                EffortMenuItems(provider: session.provider, model: session.model, effort: effort) { session.use(effort: $0) }
            } label: {
                chip("Effort · " + ((effort ?? providers.defaultEffort(for: session.provider, model: session.model))?.name ?? "Default"))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Use another effort for this rewrite. Higher thinks longer before answering.")
        }
    }

    private func chip(_ title: String) -> some View {
        (Text(title + "  ")
            + Text(Image(systemName: "chevron.down")).font(.system(size: 8, weight: .bold)).foregroundColor(Theme.text3))
            .font(.system(size: 11.5))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line2))
    }

    // MARK: Result

    @ViewBuilder
    private var result: some View {
        if let error = session.error {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warn).font(.system(size: 12))
                    Text(error).font(.system(size: 13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                HStack(spacing: 8) {
                    Button("Try again") { session.retry() }.buttonStyle(.secondary)
                    Button("Open Settings") { controller.close(); Windows.showSettings(tab: .providers) }.buttonStyle(.secondary)
                }
            }
        } else {
            ScrollView {
                resultText
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The result as clean, complete text (no inline corrections).
    private var resultText: Text {
        if session.isRunning {
            let base = session.streamingText.isEmpty ? Text("Writing…").foregroundColor(Theme.text3) : Text(session.streamingText)
            return base + Text(" ▍").foregroundColor(Spectrum.pink)
        }
        return Text(session.current ?? "")
    }

    // MARK: Chips

    private var chips: some View {
        FlowLayout(spacing: 6) {
            ForEach(Array(styles.styles.enumerated()), id: \.element.id) { index, style in
                let on = session.styleID == style.id && session.refinements.isEmpty
                Button { session.run(style: style.id) } label: {
                    Text(style.name)
                        .font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Theme.text : Theme.text2)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(Capsule().fill(on ? Theme.accentSoft : .clear))
                        .overlay(Capsule().strokeBorder(on ? AnyShapeStyle(Spectrum.gradient) : AnyShapeStyle(Theme.line2), lineWidth: on ? 1.2 : 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(session.isRunning)
                .modifier(NumberShortcut(index: index))
                .help(index < 9 ? "⌘\(index + 1)" : style.instruction)
            }
        }
    }

    private var followUpField: some View {
        HStack(spacing: 8) {
            TextField("", text: $session.followUp, prompt: Text("Ask for a change… e.g. \"less formal\"").foregroundColor(Theme.text3))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.text)
                .focused($followUpFocused)
                .onSubmit(submit)
            Button(action: { session.refine(session.followUp) }) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(session.followUp.isEmpty ? Theme.text3 : Color.white))
            }
            .buttonStyle(.plain)
            .disabled(session.followUp.trimmingCharacters(in: .whitespaces).isEmpty || session.isRunning || session.current == nil)
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.black))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(followUpFocused ? Theme.text3 : Theme.line2))
    }

    /// Return sends a typed follow-up; with the box empty it replaces the selection.
    private func submit() {
        if session.followUp.trimmingCharacters(in: .whitespaces).isEmpty {
            controller.replace()
        } else if !session.isRunning {
            session.refine(session.followUp)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            if session.canUndo {
                Button { session.undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").font(.system(size: 11.5)).foregroundStyle(Theme.text2)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .help("Back to the previous version (⇧⌘Z)")
            }
            Spacer()
            Button("Copy") { controller.copy() }
                .buttonStyle(.secondary)
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(session.current == nil || session.isRunning)
                .help("Copy the result (⇧⌘C)")
            Button { controller.replace() } label: { Text("Replace  ↩") }
                .buttonStyle(.primary)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(session.current == nil || session.isRunning)
                .opacity(session.current == nil || session.isRunning ? 0.5 : 1)
                .help("Paste over your selection (↩ or ⌘↩)")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

private struct NumberShortcut: ViewModifier {
    let index: Int
    func body(content: Content) -> some View {
        if index < 9 {
            content.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
        } else {
            content
        }
    }
}

/// Lays chips out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += lineHeight + spacing; lineHeight = 0 }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += lineHeight + spacing; lineHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
