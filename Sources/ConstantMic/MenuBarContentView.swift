import AppKit
import ConstantMicCore
import SwiftUI

struct MenuBarContentView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppTitle()
            header
            if case .permissionRequired(let status) = appState.keepAliveState {
                permissionCard(status)
            }
            targetCard
            systemDefaultCard
            optionsCard
        }
        .padding(16)
        .frame(width: 350)
        .onAppear { appState.refreshAll() }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(symbol: isOff ? "mic.slash.fill" : "mic.fill", tint: status.tint, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title)
                    .font(.title3.weight(.semibold))
                Text(status.detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("Keep the microphone ready", isOn: $appState.keepAliveEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .help(appState.keepAliveEnabled ? "Turn off until ConstantMic is opened again" : "Keep the microphone ready")
        }
    }

    /// Off or paused, matching the menu bar icon.
    private var isOff: Bool {
        MenuBarIconRenderer.Activity(appState.keepAliveState) == .off
    }

    private var status: (title: String, detail: String, tint: Color) {
        switch appState.keepAliveState {
        case .active(let device):
            return ("Mic is ready", device.name, .green)
        case .connecting(let device):
            return ("Connecting…", device.name, .blue)
        case .waitingForDevice(let reason):
            return ("Waiting for mic", reason, .orange)
        case .retrying(let name, let seconds, _):
            return ("Reconnecting", "\(name) may be in use. Next try in \(seconds) s.", .orange)
        case .pausedForSleepOrLock:
            return ("Paused", "Continues when your Mac is unlocked", .secondary)
        case .pausedNotSystemDefault(let device):
            return ("Paused", "\(device.name) isn’t the system default", .secondary)
        case .permissionRequired:
            return ("Access needed", "ConstantMic can’t reach the microphone", .orange)
        case .disabled:
            return ("Off", "Your mic may take a few seconds to start", .secondary)
        }
    }

    private func permissionCard(_ status: MicrophoneAuthorizationStatus) -> some View {
        Card(highlight: .orange) {
            Text("Allow microphone access so the connection stays open. ConstantMic never records or stores sound.")
                .fixedSize(horizontal: false, vertical: true)
            Button(status == .notDetermined ? "Allow Access" : "Open Privacy Settings") {
                appState.requestMicrophonePermission()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Target

    private var targetCard: some View {
        Card {
            CardTitle(symbol: appState.targetDevice?.transportType.symbolName ?? "mic", tint: .accentColor, title: "Keep ready")
            Picker("Microphone to keep ready", selection: $appState.targetChoice) {
                Text("iPhone, automatically").tag(TargetSelectionChoice.autoContinuity)
                Text("System default, except Bluetooth").tag(TargetSelectionChoice.systemDefaultSkipBluetooth)
                Divider()
                if case .device(let uid) = appState.targetChoice, !appState.availableDevices.contains(where: { $0.uid == uid }) {
                    Text("Saved microphone (not connected)").tag(appState.targetChoice)
                }
                ForEach(appState.keepReadyDevices) { device in
                    Text(device.name).tag(TargetSelectionChoice.device(uid: device.uid))
                }
            }
            .labelsHidden()

            if let target = appState.targetDevice, target.transportType.isBluetooth {
                Label("Sound on these headphones gets worse while their mic is open.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if appState.selectionMode != .systemDefaultSkipBluetooth {
                    let target = appState.targetDevice
                    if let target, target.isDefaultInput {
                        Label("Is the system default", systemImage: "checkmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.green)
                    } else {
                        Button("Make System Default") { if let target { appState.setSystemDefault(target) } }
                            .disabled(target == nil)
                            .help(target.map { "Use \($0.name) in all apps that follow the system default" } ?? "The microphone is not connected")
                    }
                }
                Spacer()
                if canRetry {
                    Button("Try Again", action: appState.reconnectNow)
                }
            }

            // Following the system default makes this true anyway.
            if appState.selectionMode != .systemDefaultSkipBluetooth {
                SwitchRow(title: "Only while set as system default", isOn: $appState.pauseWhenNotSystemDefault)
                    .help("ConstantMic pauses when macOS uses another microphone, and continues when it uses this one again")
            }
        }
    }

    private var canRetry: Bool {
        switch appState.keepAliveState {
        case .waitingForDevice, .retrying: return true
        default: return false
        }
    }

    // MARK: - System default

    private var systemDefaultCard: some View {
        Card {
            CardTitle(symbol: "gearshape.fill", tint: .accentColor, title: "System default")
            Picker("System default microphone", selection: Binding(
                get: { appState.systemDefault?.uid ?? "" },
                set: { uid in
                    if let device = appState.availableDevices.first(where: { $0.uid == uid }) { appState.setSystemDefault(device) }
                }
            )) {
                if appState.systemDefault == nil { Text("None").tag("") }
                ForEach(appState.availableDevices) { Text($0.name).tag($0.uid) }
            }
            .labelsHidden()
            if let error = appState.systemDefaultError {
                Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Options

    private var optionsCard: some View {
        Card {
            SwitchRow(title: "Pause while locked or asleep", isOn: $appState.pauseOnSleepOrLock)
            SwitchRow(title: "Open at login", isOn: Binding(
                get: { appState.launchAtLoginEnabled },
                set: { appState.setLaunchAtLogin($0) }
            ))
            .disabled(!appState.isRunningFromAppBundle)
            if let error = appState.launchAtLoginError {
                Text(error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Button("Open Sound Settings", action: appState.openSoundInputSettings)
                .buttonStyle(.link)
        }
    }
}

// MARK: - Building blocks

private struct Card<Content: View>: View {
    var highlight: Color?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(highlight?.opacity(0.10) ?? .primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if let highlight {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(highlight.opacity(0.45))
                }
            }
    }
}

private struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

private struct CardTitle: View {
    let symbol: String
    let tint: Color
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            IconTile(symbol: symbol, tint: tint)
            Text(title).font(.headline)
        }
    }
}

private struct SwitchRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

/// The app's icon and name, at the top of the popover.
struct AppTitle: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            Text("ConstantMic").font(.system(size: 17, weight: .semibold))
            Spacer()
        }
    }
}
