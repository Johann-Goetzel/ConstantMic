import AppKit
import ConstantMicCore
import Observation
import SwiftUI

/// Manages the macOS menu bar `NSStatusItem` and a native `NSPopover` that
/// dynamically resizes to fit `MenuBarContentView` cleanly without extra top or
/// bottom window chrome.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let appState: AppState
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var outsideClickMonitor: Any?
    private var lastClosedAt: Date = .distantPast
    private var isStopped = false

    init(appState: AppState) {
        self.appState = appState
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.popover = NSPopover()
        super.init()

        configureStatusItem()
        configurePopover()
        updateStatusIcon()
        observeIconState()
    }

    func stop() {
        isStopped = true
        removeOutsideClickMonitor()
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        // Opening the menu on right mouse *down* makes the button ignore the next left click.
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])

        // Not visible in a menu bar app, but keeps ⌘Q working while the popover is open.
        let appItem = NSMenuItem()
        appItem.submenu = makeQuitMenu()
        NSApp.mainMenu = NSMenu()
        NSApp.mainMenu?.addItem(appItem)
    }

    private func makeQuitMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Quit ConstantMic", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        return menu
    }

    @objc private func statusItemClicked(_ sender: AnyObject?) {
        let event = NSApp.currentEvent
        guard event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true else {
            togglePopover(sender)
            return
        }
        closePopover(sender)
        // Attach the menu only for this click, so a left click still opens the popover.
        statusItem.menu = makeQuitMenu()
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func configurePopover() {
        popover.behavior = .transient
        // The system animation delays the popover by about half a second.
        popover.animates = false
        popover.delegate = self
        // Extend the opaque background behind the arrow and rounded edges.
        popover.hasFullSizeContent = true

        let content = NSHostingController(
            rootView: MenuBarContentView(appState: appState)
                .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
        )
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
    }

    private func observeIconState() {
        guard !isStopped else { return }

        withObservationTracking {
            _ = appState.keepAliveState
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isStopped else { return }
                self.updateStatusIcon()
                self.observeIconState()
            }
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let description = appState.menuBarAccessibilityDescription
        button.image = MenuBarIconRenderer.makeImage(
            for: .init(appState.keepAliveState),
            accessibilityDescription: description
        )
        button.toolTip = description
    }

    private func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            closePopover(sender)
            return
        }
        // Prevent `.transient` dismissal on the same click from immediately reopening.
        if Date().timeIntervalSince(lastClosedAt) < 0.2 {
            return
        }
        openPopover()
    }

    func openPopover() {
        guard let button = statusItem.button, !popover.isShown else { return }
        appState.refreshAll()

        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        installOutsideClickMonitor()
    }

    private func closePopover(_ sender: AnyObject? = nil) {
        popover.performClose(sender)
        removeOutsideClickMonitor()
    }

    // MARK: - NSPopoverDelegate

    func popoverDidClose(_ notification: Notification) {
        lastClosedAt = Date()
        removeOutsideClickMonitor()
    }

    // MARK: - Outside Click Dismissal Backup

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.popover.isShown else { return }
                self.closePopover()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }
}
