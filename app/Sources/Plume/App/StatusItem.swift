import AppKit
import SwiftUI

/// The feather in the menu bar. A plain NSStatusItem (rather than SwiftUI's MenuBarExtra) so that turning
/// "Show icon in menu bar" off removes it immediately, wherever the setting is changed from.
@MainActor
final class StatusItemController: NSObject {
    static let shared = StatusItemController()

    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var defaultsObserver: NSObjectProtocol?

    func start() {
        apply()
        defaultsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in StatusItemController.shared.apply() }
        }
    }

    /// Shows or removes the icon to match the setting.
    func apply() {
        let show = Prefs.bool(Prefs.showMenuBarIcon)
        if show, item == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = Feather.menuBarImage()
            item.button?.toolTip = "Plume"
            item.button?.target = self
            item.button?.action = #selector(toggleMenu)
            self.item = item
        } else if !show, let item {
            closeMenu()
            NSStatusBar.system.removeStatusItem(item)
            self.item = nil
        }
    }

    @objc private func toggleMenu() {
        if popover?.isShown == true { closeMenu(); return }
        guard let button = item?.button else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.appearance = NSAppearance(named: .darkAqua)
        let host = NSHostingController(rootView: MenuBarView().preferredColorScheme(.dark))
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        self.popover = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func closeMenu() {
        popover?.performClose(nil)
        popover = nil
    }
}
