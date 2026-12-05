import AppKit
import ConstantMicCore
import Observation
import SwiftUI

/// Reports the intrinsic rendered size of a SwiftUI view without requiring macOS 15+.
private struct ContentSizeKey: PreferenceKey {
    static let defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero {
            value = next
        }
    }
}

private struct PopoverSizedWrapper<Content: View>: View {
    let content: Content
    let onSizeChange: (CGSize) -> Void

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear.preference(key: ContentSizeKey.self, value: proxy.size)
                }
            )
            .onPreferenceChange(ContentSizeKey.self, perform: onSizeChange)
    }
}

/// Manages the macOS menu bar `NSStatusItem` and a native `NSPopover` that
/// dynamically resizes to fit `MenuBarContentView` cleanly without extra top or
/// bottom window chrome.
@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let appState: AppState
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private var hostingController: NSHostingController<PopoverSizedWrapper<MenuBarContentView>>?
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
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseDown, .rightMouseDown])
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let wrappedView = PopoverSizedWrapper(
            content: MenuBarContentView(appState: appState)
        ) { [weak self] newSize in
            self?.updatePopoverSize(newSize)
        }

        let controller = NSHostingController(rootView: wrappedView)
        controller.sizingOptions = [.preferredContentSize]
        hostingController = controller
        popover.contentViewController = controller
    }

    private func observeIconState() {
        guard !isStopped else { return }

        withObservationTracking {
            _ = appState.isAnotherAppUsingMic
            _ = appState.keepAliveState
            _ = appState.activeClients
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
        let visualState = MenuBarIconRenderer.visualState(
            isAnotherAppUsingMic: appState.isAnotherAppUsingMic,
            keepAliveState: appState.keepAliveState
        )
        let description = appState.menuBarAccessibilityDescription
        button.image = MenuBarIconRenderer.makeImage(
            for: visualState,
            accessibilityDescription: description
        )
        button.toolTip = description
    }

    private func updatePopoverSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        let rounded = NSSize(width: ceil(size.width), height: ceil(size.height))
        if popover.contentSize != rounded {
            popover.contentSize = rounded
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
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

    private func openPopover() {
        guard let button = statusItem.button else { return }
        appState.refreshAll()

        if let controller = hostingController {
            controller.view.layoutSubtreeIfNeeded()
            let fitting = controller.view.fittingSize
            if fitting.width > 1 && fitting.height > 1 {
                popover.contentSize = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
            }
        }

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
