import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var appState: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        appState?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.shutdown()
    }
}

@main
struct ConstantMicApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState: AppState

    init() {
        let state = AppState()
        _appState = State(initialValue: state)
        appDelegate.appState = state
    }

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(appState: appState)
        } label: {
            let visualState = MenuBarIconRenderer.visualState(
                isAnotherAppUsingMic: appState.isAnotherAppUsingMic,
                keepAliveState: appState.keepAliveState
            )
            let image = MenuBarIconRenderer.makeImage(
                for: visualState,
                accessibilityDescription: appState.menuBarAccessibilityDescription
            )
            Image(nsImage: image)
                .renderingMode(visualState == .otherAppUsingMic ? .original : .template)
        }
        .menuBarExtraStyle(.window)
    }
}
