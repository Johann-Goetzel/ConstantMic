import AppKit
import ConstantMicCore
import SwiftUI

/// Renders crisp 2× Retina documentation screenshots directly from the real
/// `MenuBarContentView` and `MenuBarIconRenderer` views.
@MainActor
enum ScreenshotRenderer {
    static func renderAll(to outputDirectory: String) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let dirURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let iPhoneMic = AudioDeviceInfo(
            id: 42,
            uid: "continuity-iphone-preview",
            name: "iPhone Microphone",
            manufacturer: "Apple Inc.",
            transportType: .continuityWireless,
            hasInput: true,
            hasOutput: false,
            isAlive: true,
            isDefaultInput: true
        )

        let macBookMic = AudioDeviceInfo(
            id: 43,
            uid: "builtin-macbook-preview",
            name: "MacBook Pro Microphone",
            manufacturer: "Apple Inc.",
            transportType: .builtIn,
            hasInput: true,
            hasOutput: false,
            isAlive: true,
            isDefaultInput: false
        )

        let idleState = AppState.preview(
            keepAliveState: .active(device: iPhoneMic),
            availableDevices: [iPhoneMic, macBookMic],
            activeClients: []
        )

        let activeClients = [
            ActiveMicClient(
                id: "com.apple.VoiceMemos",
                displayName: "Voice Memos",
                bundleIdentifier: "com.apple.VoiceMemos",
                pids: [4102],
                deviceNames: ["iPhone Microphone"],
                isSystemService: false,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.VoiceMemos"
            ),
            ActiveMicClient(
                id: "system:dictation-siri",
                displayName: "Dictation / Siri",
                bundleIdentifier: "com.apple.Siri",
                pids: [812],
                deviceNames: ["iPhone Microphone"],
                isSystemService: true,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.Siri"
            )
        ]

        let inUseState = AppState.preview(
            keepAliveState: .active(device: iPhoneMic),
            availableDevices: [iPhoneMic, macBookMic],
            activeClients: activeClients
        )

        try renderView(
            PopoverScreenshotFrame(appState: idleState),
            to: dirURL.appendingPathComponent("popover-idle.png")
        )

        try renderView(
            PopoverScreenshotFrame(appState: inUseState),
            to: dirURL.appendingPathComponent("popover-in-use.png")
        )

        try renderView(
            MenuBarComparisonFrame(idleState: idleState, inUseState: inUseState),
            to: dirURL.appendingPathComponent("menubar-states.png")
        )
    }

    private static func renderView<V: View>(_ view: V, to outputURL: URL) throws {
        let wrapped = view
            .environment(\.colorScheme, .dark)
            .environment(\.controlActiveState, .key)

        let hosting = NSHostingView(rootView: wrapped)
        hosting.appearance = NSAppearance(named: .darkAqua)
        let fittingSize = hosting.fittingSize
        let size = NSSize(width: ceil(fittingSize.width), height: ceil(fittingSize.height))

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = hosting
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.layoutSubtreeIfNeeded()

        let scale = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width) * scale,
            pixelsHigh: Int(size.height) * scale,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ConstantMic.Screenshot", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Failed to allocate bitmap representation"
            ])
        }
        rep.size = size

        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ConstantMic.Screenshot", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to encode PNG"
            ])
        }

        try pngData.write(to: outputURL)
    }
}

// MARK: - Screenshot Presentation Chrome

private struct MenuBarStripView: View {
    let appState: AppState
    let highlightConstantMic: Bool
    let width: CGFloat
    var centerConstantMic: Bool = false

    var body: some View {
        let visualState = MenuBarIconRenderer.visualState(
            isAnotherAppUsingMic: appState.isAnotherAppUsingMic,
            keepAliveState: appState.keepAliveState
        )
        let iconImage = MenuBarIconRenderer.makeImage(
            for: visualState,
            accessibilityDescription: appState.menuBarAccessibilityDescription
        )

        let constantMicItem = Image(nsImage: iconImage)
            .renderingMode(visualState == .otherAppUsingMic ? .original : .template)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(highlightConstantMic ? 0.20 : 0.0))
            )

        let rightSystemItems = HStack(spacing: 12) {
            Image(systemName: "wifi")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))

            HStack(spacing: 4) {
                Image(systemName: "switch.2")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                Circle()
                    .fill(Color.orange)
                    .frame(width: 5.5, height: 5.5)
            }

            Text("Sat 9:41 PM")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.92))
        }

        Group {
            if centerConstantMic {
                ZStack {
                    constantMicItem
                    HStack {
                        Spacer()
                        rightSystemItems
                    }
                    .padding(.trailing, 14)
                }
            } else {
                HStack(spacing: 12) {
                    Spacer()
                    constantMicItem
                    rightSystemItems
                }
                .padding(.horizontal, 14)
            }
        }
        .frame(width: width, height: 28)
        .background(
            Color(red: 0.10, green: 0.11, blue: 0.15).opacity(0.86)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.10))
                .frame(height: 0.5)
        }
    }
}

/// Seamless macOS `NSPopover` bubble shape with a top-centered upward arrow.
private struct PopoverBubbleShape: Shape {
    var cornerRadius: CGFloat = 14
    var arrowWidth: CGFloat = 24
    var arrowHeight: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + arrowHeight
        let bottom = rect.maxY
        let left = rect.minX
        let right = rect.maxX
        let r = min(cornerRadius, (right - left) / 2, (bottom - top) / 2)
        let midX = rect.midX
        let halfArrow = arrowWidth / 2
        let tipCurve: CGFloat = 2.0

        var path = Path()
        path.move(to: CGPoint(x: left + r, y: top))
        path.addLine(to: CGPoint(x: midX - halfArrow, y: top))
        path.addLine(to: CGPoint(x: midX - tipCurve, y: rect.minY + tipCurve))
        path.addQuadCurve(
            to: CGPoint(x: midX + tipCurve, y: rect.minY + tipCurve),
            control: CGPoint(x: midX, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: midX + halfArrow, y: top))
        path.addLine(to: CGPoint(x: right - r, y: top))
        path.addArc(
            center: CGPoint(x: right - r, y: top + r),
            radius: r,
            startAngle: .degrees(-90),
            endAngle: .degrees(0),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: right, y: bottom - r))
        path.addArc(
            center: CGPoint(x: right - r, y: bottom - r),
            radius: r,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: left + r, y: bottom))
        path.addArc(
            center: CGPoint(x: left + r, y: bottom - r),
            radius: r,
            startAngle: .degrees(90),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addLine(to: CGPoint(x: left, y: top + r))
        path.addArc(
            center: CGPoint(x: left + r, y: top + r),
            radius: r,
            startAngle: .degrees(180),
            endAngle: .degrees(270),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

private struct PopoverScreenshotFrame: View {
    let appState: AppState
    private let arrowHeight: CGFloat = 10

    var body: some View {
        let bubble = PopoverBubbleShape(cornerRadius: 14, arrowWidth: 24, arrowHeight: arrowHeight)

        VStack(spacing: 0) {
            MenuBarStripView(
                appState: appState,
                highlightConstantMic: true,
                width: 384,
                centerConstantMic: true
            )

            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        Color(red: 0.14, green: 0.17, blue: 0.26),
                        Color(red: 0.08, green: 0.10, blue: 0.16)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                MenuBarContentView(appState: appState)
                    .padding(.top, arrowHeight)
                    .background(
                        bubble
                            .fill(Color(red: 0.15, green: 0.16, blue: 0.19).opacity(0.96))
                    )
                    .overlay(
                        bubble
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 10)
                    .padding(.top, 4)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
            }
            .frame(width: 384)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .padding(8)
        .background(Color.clear)
    }
}

private struct MenuBarComparisonFrame: View {
    let idleState: AppState
    let inUseState: AppState

    var body: some View {
        HStack(spacing: 18) {
            comparisonCard(
                title: "Idle — Keep-Alive Active",
                subtitle: "macOS's dot stays orange, while ConstantMic stays subtle.",
                appState: idleState,
                accent: .secondary
            )

            comparisonCard(
                title: "In Use — Another App Listening",
                subtitle: "ConstantMic lights up orange when another app opens a mic.",
                appState: inUseState,
                accent: .orange
            )
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.13, green: 0.15, blue: 0.22),
                            Color(red: 0.08, green: 0.09, blue: 0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private func comparisonCard(
        title: String,
        subtitle: String,
        appState: AppState,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuBarStripView(appState: appState, highlightConstantMic: false, width: 280)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent == .orange ? Color.orange : Color.green)
                        .frame(width: 7, height: 7)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: 280)
    }
}
