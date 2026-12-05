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
enum ConstantMicEntryPoint {
    static func main() {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--render-screenshots") {
            let outputDir = (index + 1 < args.count) ? args[index + 1] : "docs/screenshots"
            MainActor.assumeIsolated {
                do {
                    try ScreenshotRenderer.renderAll(to: outputDir)
                } catch {
                    fputs("Screenshot rendering failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }
            }
            return
        }

        ConstantMicApp.main()
    }
}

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
