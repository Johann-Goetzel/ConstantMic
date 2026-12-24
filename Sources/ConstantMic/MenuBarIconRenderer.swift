import AppKit
import ConstantMicCore
import Foundation

/// Renders the menu bar icon, which shows whether ConstantMic is on.
enum MenuBarIconRenderer {
    enum Activity {
        /// Filled: the mic is kept ready.
        case on
        /// Outlined: on, but waiting for the mic.
        case waiting
        /// Crossed out: turned off or paused.
        case off

        init(_ state: KeepAliveState) {
            switch state {
            case .active: self = .on
            case .connecting, .waitingForDevice, .retrying, .permissionRequired: self = .waiting
            case .disabled, .pausedForSleepOrLock, .pausedNotSystemDefault: self = .off
            }
        }

        var symbolName: String {
            switch self {
            case .on: return "mic.fill"
            case .waiting: return "mic"
            case .off: return "mic.slash"
            }
        }
    }

    static func makeImage(for activity: Activity, accessibilityDescription: String) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { rect in
            drawTemplateSymbol(activity.symbolName, alpha: activity == .on ? 1 : 0.6, in: rect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private static func drawTemplateSymbol(_ symbolName: String, alpha: CGFloat, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else {
            return
        }

        let symbolSize = symbol.size
        let origin = NSPoint(
            x: floor((rect.width - symbolSize.width) / 2.0),
            y: floor((rect.height - symbolSize.height) / 2.0)
        )
        symbol.draw(
            in: NSRect(origin: origin, size: symbolSize),
            from: .zero,
            operation: .sourceOver,
            fraction: alpha
        )
    }
}
