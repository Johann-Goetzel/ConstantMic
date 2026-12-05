import AppKit
import ConstantMicCore
import Foundation

/// Renders crisp Retina menu bar icons with a genuine orange indicator when
/// another application is actively using the microphone.
enum MenuBarIconRenderer {
    enum VisualState: Equatable {
        case otherAppUsingMic
        case keepingWarm
        case standby
        case disabled
    }

    static func visualState(
        isAnotherAppUsingMic: Bool,
        keepAliveState: KeepAliveState
    ) -> VisualState {
        if isAnotherAppUsingMic {
            return .otherAppUsingMic
        }
        switch keepAliveState {
        case .active:
            return .keepingWarm
        case .disabled:
            return .disabled
        case .connecting, .waitingForDevice, .retrying, .pausedForSleepOrLock, .permissionRequired:
            return .standby
        }
    }

    static func makeImage(
        for state: VisualState,
        accessibilityDescription: String
    ) -> NSImage {
        let canvasSize = NSSize(width: 22, height: 18)

        if state == .otherAppUsingMic {
            // Render into an explicit 2x Retina bitmap so macOS MenuBarExtra
            // preserves original orange colors cleanly without template conversion.
            let scale = 2
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(canvasSize.width) * scale,
                pixelsHigh: Int(canvasSize.height) * scale,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            )!
            rep.size = canvasSize

            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            drawOtherAppUsingMic(in: NSRect(origin: .zero, size: canvasSize))
            NSGraphicsContext.restoreGraphicsState()

            let image = NSImage(size: canvasSize)
            image.addRepresentation(rep)
            image.isTemplate = false
            image.accessibilityDescription = accessibilityDescription
            return image
        }

        let image = NSImage(size: canvasSize, flipped: false) { rect in
            switch state {
            case .otherAppUsingMic:
                drawOtherAppUsingMic(in: rect)
            case .keepingWarm:
                drawTemplateSymbol("mic", alpha: 1.0, in: rect)
            case .standby:
                drawTemplateSymbol("mic", alpha: 0.48, in: rect)
            case .disabled:
                drawTemplateSymbol("mic.slash", alpha: 0.72, in: rect)
            }
            return true
        }

        image.isTemplate = true
        image.accessibilityDescription = accessibilityDescription
        return image
    }

    private static func drawOtherAppUsingMic(in rect: NSRect) {
        let orange = NSColor(calibratedRed: 1.0, green: 0.45, blue: 0.0, alpha: 1.0)
        let config = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
            .applying(.init(paletteColors: [orange]))

        if let symbol = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        {
            let symbolSize = symbol.size
            let origin = NSPoint(
                x: floor((rect.width - symbolSize.width) / 2.0) - 2.0,
                y: floor((rect.height - symbolSize.height) / 2.0)
            )
            symbol.draw(in: NSRect(origin: origin, size: symbolSize))
        }

        // Crisp orange privacy dot in the top-right corner, echoing macOS's indicator.
        let dotDiameter: CGFloat = 5.5
        let dotRect = NSRect(
            x: rect.maxX - dotDiameter - 1.5,
            y: rect.maxY - dotDiameter - 1.5,
            width: dotDiameter,
            height: dotDiameter
        )

        let glowRect = dotRect.insetBy(dx: -1.2, dy: -1.2)
        orange.withAlphaComponent(0.28).setFill()
        NSBezierPath(ovalIn: glowRect).fill()

        orange.setFill()
        NSBezierPath(ovalIn: dotRect).fill()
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
