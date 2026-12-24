import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        appState.start()
        statusBarController = StatusBarController(appState: appState)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.openPopover()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        statusBarController?.stop()
        statusBarController = nil
        appState.shutdown()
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

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
