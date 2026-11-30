import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// What was selected when the shortcut was pressed.
struct CapturedSelection {
    let text: String
    let app: NSRunningApplication?
    /// The selection's rectangle on screen in Cocoa coordinates (bottom-left origin), when the app reports it.
    let bounds: CGRect?
}

/// Reads the selected text in the frontmost app and pastes text back into it.
///
/// Reading tries the Accessibility API first (instant, leaves the clipboard alone). Apps that don't expose
/// their selection that way (Slack, Chrome, other Electron apps) get a simulated ⌘C instead, and the
/// clipboard is put back exactly as it was afterwards.
enum Selection {
    /// macOS often keeps answering "not allowed" to a running app after you turn it on, until the app restarts.
    /// So besides asking, try a real Accessibility call on another app (the Dock, which always runs): it only
    /// succeeds when the permission is really there. (Asking about Plume itself would always succeed.)
    static var isTrusted: Bool {
        if AXIsProcessTrusted() { return true }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return false }
        let element = AXUIElementCreateApplication(dock.processIdentifier)
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success
    }

    /// Shows macOS's own "Plume would like to control this computer" prompt (once).
    static func requestTrust() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    static func capture() async -> CapturedSelection? {
        let app = NSWorkspace.shared.frontmostApplication
        var ax = app.flatMap { axSelection(pid: $0.processIdentifier) }
        // Chrome, Slack, VS Code and other Chromium/Electron apps only build their accessibility tree once
        // asked to. Ask, give them a moment, and look again.
        if let app, ax?.bounds == nil, enableAccessibilityTree(app) {
            // Up to 1.5 s, only the first time for each app; after that the tree is ready instantly.
            for _ in 0..<25 {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if let again = axSelection(pid: app.processIdentifier), again.bounds != nil { ax = again; break }
            }
        }
        if let ax, !ax.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CapturedSelection(text: ax.text, app: app, bounds: ax.bounds)
        }
        await waitForModifierRelease()
        guard let copied = await copyViaClipboard(),
              !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return CapturedSelection(text: copied, app: app, bounds: ax?.bounds)
    }

    // MARK: Accessibility

    private static var treeEnabled = Set<pid_t>()
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
        "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
    ]

    private static var activationObserver: NSObjectProtocol?

    /// Prepares Chromium and Electron apps as soon as you switch to them, so their selection position is
    /// ready by the time you press the shortcut (building it on the first press can take over a second).
    static func startPreparingApps() {
        guard activationObserver == nil else { return }
        if let app = NSWorkspace.shared.frontmostApplication, isTrusted { _ = enableAccessibilityTree(app) }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard isTrusted,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app != NSRunningApplication.current
            else { return }
            _ = enableAccessibilityTree(app)
        }
    }

    /// Turns on the accessibility tree in Electron apps (AXManualAccessibility) and Chromium browsers
    /// (AXEnhancedUserInterface). Returns true the first time for an app, when a second look is worth it.
    private static func enableAccessibilityTree(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard !treeEnabled.contains(pid), isChromiumOrElectron(app) else { return false }
        treeEnabled.insert(pid)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if let id = app.bundleIdentifier, chromiumBrowsers.contains(id) {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        return true
    }

    /// Electron apps bundle "Electron Framework"; Chromium browsers are listed above.
    private static func isChromiumOrElectron(_ app: NSRunningApplication) -> Bool {
        if let id = app.bundleIdentifier, chromiumBrowsers.contains(id) { return true }
        guard let bundle = app.bundleURL else { return false }
        let electron = bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        return FileManager.default.fileExists(atPath: electron.path)
    }

    private static func copyAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func rect(from value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.width > 1 || rect.height > 1 else { return nil }
        return rect
    }

    private static func axSelection(pid: pid_t) -> (text: String, bounds: CGRect?)? {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.25)
        let systemWide = AXUIElementCreateSystemWide()
        guard let focusedRef = copyAttribute(appElement, kAXFocusedUIElementAttribute)
                ?? copyAttribute(systemWide, kAXFocusedUIElementAttribute),
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID()
        else { return nil }
        let element = focusedRef as! AXUIElement

        let text = copyAttribute(element, kAXSelectedTextAttribute) as? String ?? ""

        var bounds: CGRect?
        // Native text views: the selected character range.
        if let range = copyAttribute(element, kAXSelectedTextRangeAttribute) {
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                          range, &value) == .success {
                bounds = rect(from: value)
            }
        }
        // Web content (Safari, Chrome, Electron): text marker ranges.
        if bounds == nil, let markers = copyAttribute(element, "AXSelectedTextMarkerRange") {
            var value: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(element, "AXBoundsForTextMarkerRange" as CFString,
                                                          markers, &value) == .success {
                bounds = rect(from: value)
            }
        }
        if let b = bounds {
            bounds = cocoaRect(fromAX: b)
        } else {
            bounds = elementFrame(element)
        }
        return (text, bounds)
    }

    private static func elementFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef
        else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        // Huge elements (a whole web page) aren't a useful anchor.
        guard size.width > 0, size.height > 0, size.height < 600 else { return nil }
        return cocoaRect(fromAX: CGRect(origin: pos, size: size))
    }

    /// Accessibility uses a top-left origin on the primary screen; Cocoa uses bottom-left.
    static func cocoaRect(fromAX rect: CGRect) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Clipboard

    private static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    private static let autoGeneratedType = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")

    @MainActor
    private static func copyViaClipboard() async -> String? {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        let before = pasteboard.changeCount
        postKey(kVK_ANSI_C)
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            if pasteboard.changeCount != before { break }
        }
        guard pasteboard.changeCount != before else { return nil }
        // Give apps that write several flavours a moment to finish.
        try? await Task.sleep(nanoseconds: 30_000_000)
        let text = pasteboard.string(forType: .string)
        restore(pasteboard, saved)
        return text
    }

    /// Puts `text` over the selection in `app` with a simulated ⌘V, then restores the clipboard.
    @MainActor
    static func paste(_ text: String, into app: NSRunningApplication?) async {
        let pasteboard = NSPasteboard.general
        let saved = snapshot(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        // Tells clipboard managers this entry is temporary.
        pasteboard.setData(Data(), forType: transientType)
        pasteboard.setData(Data(), forType: autoGeneratedType)
        let ours = pasteboard.changeCount

        if let app, app != NSRunningApplication.current {
            app.activate()
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        await waitForModifierRelease()
        postKey(kVK_ANSI_V)
        try? await Task.sleep(nanoseconds: 700_000_000)
        if pasteboard.changeCount == ours { restore(pasteboard, saved) }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var out: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { if let data = item.data(forType: type) { out[type] = data } }
            return out
        }
    }

    private static func restore(_ pasteboard: NSPasteboard, _ items: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        let restored = items.map { flavours -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in flavours { item.setData(data, forType: type) }
            return item
        }
        pasteboard.writeObjects(restored)
    }

    // MARK: Keys

    /// Sends ⌘+key with only ⌘ set, so a still-held ⌥ from the shortcut can't turn ⌘C into ⌥⌘C.
    private static func postKey(_ key: Int) {
        let source = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    /// Waits (briefly) for the user to let go of ⌥ ⇧ ⌃ from the shortcut.
    private static func waitForModifierRelease() async {
        for _ in 0..<25 {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection([.maskAlternate, .maskShift, .maskControl]).isEmpty { return }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
