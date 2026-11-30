import AppKit
import SwiftUI

/// A floating panel that can take typing without activating Plume, so the app you were writing in
/// stays frontmost and gets the paste.
/// Lets the user drag the panel by its header (SwiftUI views otherwise swallow the mouse).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
            Task { @MainActor in PanelController.shared.userMovedPanel() }
        }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class PlumePanel: NSPanel {
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

@MainActor
final class PanelController {
    static let shared = PanelController()

    private(set) var panel: PlumePanel?
    private(set) var session: RewriteSession?
    /// Which edge stays put as the panel grows with the text: the bottom when it sits above the selection.
    private enum Anchor { case bottom(CGFloat), top(CGFloat) }
    private var anchor: Anchor = .top(0)
    private var anchorRect: CGRect?
    private var clickMonitor: Any?
    private var resizeObserver: NSObjectProtocol?
    private var messageTimer: Timer?

    static let width: CGFloat = 460

    var isVisible: Bool { panel?.isVisible == true }

    // MARK: Trigger

    /// The global shortcut: grab the selection, open the panel next to it and start rewriting.
    func trigger(styleID: String) async {
        if isVisible { close() }
        guard Selection.isTrusted else {
            Windows.showOnboarding(step: .accessibility)
            return
        }
        let store = ProviderStore.shared
        if !store.status(store.defaultProvider).isReady, store.status(store.defaultProvider) != .checking {
            await store.refresh(store.defaultProvider)
        }
        guard let captured = await Selection.capture() else {
            showMessage("Select some text first, then press \(Shortcut.load(Prefs.rephraseShortcut, default: .rephraseDefault).display).")
            return
        }
        let session = RewriteSession(original: captured.text, targetApp: captured.app, styleID: styleID)
        present(session, near: captured.bounds)
        session.run(style: styleID)
    }

    // MARK: Present

    func present(_ session: RewriteSession, near bounds: CGRect?, demo: Bool = false) {
        self.session = session
        let view = PanelView(session: session, controller: self).preferredColorScheme(.dark)
        let panel = makePanel(content: AnyView(view))
        position(panel, near: bounds, demo: demo)
        if demo {
            panel.orderFrontRegardless()   // screenshots: never take keyboard focus from whatever you're doing
        } else {
            panel.makeKeyAndOrderFront(nil)
            installClickMonitor()
        }
    }

    /// A short note ("Select some text first") that fades on its own.
    func showMessage(_ text: String) {
        session = nil
        let panel = makePanel(content: AnyView(MessageView(text: text).preferredColorScheme(.dark)))
        position(panel, near: nil, demo: false)
        panel.orderFrontRegardless()
        messageTimer = Timer.scheduledTimer(withTimeInterval: 2.6, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.close() }
        }
    }

    private func makePanel(content: AnyView) -> PlumePanel {
        teardown()
        let panel = PlumePanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                               styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                               backing: .buffered, defer: false)
        panel.title = "Plume"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onCancel = { [weak self] in self?.close() }

        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.preferredContentSize]
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = .clear
        panel.contentViewController = host
        panel.setContentSize(host.view.fittingSize)

        // Keep the top edge where it was as the panel grows with the text.
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.pin() }
        }
        self.panel = panel
        return panel
    }

    /// Puts the panel just above the selected text (or above the pointer when the app doesn't say where the
    /// text is). Only when there's no room above does it go below.
    private func position(_ panel: NSPanel, near bounds: CGRect?, demo: Bool) {
        let size = panel.frame.size
        let mouse = NSEvent.mouseLocation
        let target = bounds ?? CGRect(x: mouse.x - 24, y: mouse.y - 8, width: 1, height: 16)
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: target.midX, y: target.midY)) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        anchorRect = demo ? nil : target

        let x = demo ? visible.midX - size.width / 2 : min(max(target.minX, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: panel.frame.minY))
        anchor = demo ? .top(visible.midY + max(size.height, 260) / 2) : .bottom(target.maxY + 8)
        pin()
    }

    /// Called after the user drags the panel: from then on it grows downward from wherever they put it.
    func userMovedPanel() {
        guard let panel else { return }
        anchorRect = nil
        anchor = .top(panel.frame.maxY)
    }

    /// Keeps the anchored edge in place as the panel resizes; goes below the text if it no longer fits above.
    private func pin() {
        guard let panel else { return }
        let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
        let height = panel.frame.height
        var origin = panel.frame.origin
        switch anchor {
        case .bottom(let bottom):
            if bottom + height > visible.maxY, let r = anchorRect, r.minY - 8 - height >= visible.minY {
                anchor = .top(r.minY - 8)
                pin()
                return
            }
            origin.y = max(min(bottom, visible.maxY - height), visible.minY)
        case .top(let top):
            origin.y = max(top - height, visible.minY)
        }
        if abs(origin.y - panel.frame.minY) > 0.5 { panel.setFrameOrigin(origin) }
    }

    /// Clicking anywhere outside the panel (in another app) closes it.
    private func installClickMonitor() {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) { self.close() }
            }
        }
    }

    // MARK: Actions

    func replace() {
        guard let session, let text = session.current, !session.isRunning else { return }
        let app = session.targetApp
        close()
        Task { await Selection.paste(text, into: app) }
    }

    func copy() {
        guard let text = session?.current else { return }
        Selection.copyToClipboard(text)
        close()
    }

    func close() {
        session?.cancel()
        session = nil
        teardown()
    }

    private func teardown() {
        messageTimer?.invalidate()
        messageTimer = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        panel?.orderOut(nil)
        panel?.contentViewController = nil
        panel = nil
    }
}

private struct MessageView: View {
    let text: String
    var body: some View {
        HStack(spacing: 10) {
            FeatherGlyph(size: 16)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(width: PanelController.width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(white: 0.04).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line2))
    }
}
