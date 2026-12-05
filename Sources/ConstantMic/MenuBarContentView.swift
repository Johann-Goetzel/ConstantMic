import AppKit
import ConstantMicCore
import SwiftUI

struct MenuBarContentView: View {
    @Bindable var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if case .permissionRequired(let status) = appState.keepAliveState {
                permissionCallout(status: status)
            }

            Divider()

            micActivitySection

            Divider()

            keepAliveSection

            targetPickerSection

            Divider()

            optionsSection

            Divider()

            footerSection
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            appState.refreshAll()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(headerBadgeColor.opacity(0.16))
                    .frame(width: 30, height: 30)
                Image(systemName: appState.isAnotherAppUsingMic ? "mic.fill" : "mic")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(headerBadgeColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("ConstantMic")
                    .font(.headline)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Toggle("Keep Alive", isOn: $appState.keepAliveEnabled)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .help(appState.keepAliveEnabled ? "Disable microphone keep-alive" : "Enable microphone keep-alive")
        }
    }

    private var headerBadgeColor: Color {
        if appState.isAnotherAppUsingMic {
            return .orange
        }
        if appState.keepAliveState.isActivelyKeepingWarm {
            return .green
        }
        return .secondary
    }

    private var headerSubtitle: String {
        if appState.isAnotherAppUsingMic {
            let count = appState.activeClients.count
            return count == 1 ? "1 other app using mic" : "\(count) other apps using mic"
        }
        return appState.keepAliveEnabled ? "Keep-Alive Enabled" : "Keep-Alive Paused"
    }

    // MARK: - Permission Callout

    private func permissionCallout(status: MicrophoneAuthorizationStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Microphone Permission Needed")
                    .font(.subheadline.weight(.semibold))
            }

            Text(
                "ConstantMic needs Microphone access only to keep the Continuity audio link awake. Audio is never recorded or stored."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button(status == .notDetermined ? "Grant Microphone Access" : "Open Privacy Settings") {
                appState.requestMicrophonePermission()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Other Apps Using Microphone

    private var micActivitySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("OTHER APPS USING MIC")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                if appState.isAnotherAppUsingMic {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                        Text("IN USE")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                } else {
                    Text("IDLE")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            if appState.activeClients.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green.opacity(0.85))
                        .font(.system(size: 14))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("No other apps are listening")
                            .font(.subheadline)
                        if appState.keepAliveState.isActivelyKeepingWarm {
                            Text("Menu bar icon turns orange when another app uses a mic.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                VStack(spacing: 6) {
                    ForEach(appState.activeClients) { client in
                        activeClientRow(client)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                )
            }
        }
    }

    private func activeClientRow(_ client: ActiveMicClient) -> some View {
        HStack(spacing: 8) {
            Image(nsImage: appState.appIcon(for: client))
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(client.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)

                    if client.isSystemService {
                        Text("System")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }

                if !client.deviceNames.isEmpty {
                    Text(client.deviceNames.joined(separator: ", "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Circle()
                .fill(Color.orange)
                .frame(width: 7, height: 7)
        }
    }

    // MARK: - Keep-Alive Status

    private var keepAliveSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("KEEP-ALIVE CONNECTION")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 9) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)

                VStack(alignment: .leading, spacing: 1) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(statusSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if shouldShowReconnectButton {
                    Button("Retry") {
                        appState.reconnectNow()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var statusDotColor: Color {
        switch appState.keepAliveState {
        case .active:
            return .green
        case .connecting:
            return .blue
        case .waitingForDevice, .retrying, .pausedForSleepOrLock, .permissionRequired:
            return .yellow
        case .disabled:
            return .secondary.opacity(0.5)
        }
    }

    private var statusTitle: String {
        switch appState.keepAliveState {
        case .active(let device):
            return device.name
        case .connecting(let device):
            return "Connecting to \(device.name)…"
        case .waitingForDevice:
            return "Waiting for Microphone"
        case .retrying(let deviceName, _, _):
            return "\(deviceName) Paused"
        case .pausedForSleepOrLock:
            return "Paused While Locked"
        case .permissionRequired:
            return "Permission Required"
        case .disabled:
            return "Keep-Alive Disabled"
        }
    }

    private var statusSubtitle: String {
        switch appState.keepAliveState {
        case .active(let device):
            return "\(device.transportType.displayName) • Connection warm"
        case .connecting(let device):
            return "Waking \(device.transportType.displayName) audio stream"
        case .waitingForDevice(let reason):
            return reason
        case .retrying(_, let seconds, _):
            return "iPhone may be unlocked or in use — retrying in \(seconds)s"
        case .pausedForSleepOrLock:
            return "Resumes automatically when your Mac unlocks"
        case .permissionRequired:
            return "Grant Microphone permission above to start"
        case .disabled:
            return "Toggle on above to keep your mic connected"
        }
    }

    private var shouldShowReconnectButton: Bool {
        switch appState.keepAliveState {
        case .waitingForDevice, .retrying:
            return true
        default:
            return false
        }
    }

    // MARK: - Target Microphone Picker

    private var targetPickerSection: some View {
        HStack {
            Text("Target Mic")
                .font(.subheadline)

            Spacer()

            Menu {
                Button {
                    appState.targetChoice = .autoContinuity
                } label: {
                    selectionMenuRow(
                        title: "Auto (Continuity iPhone)",
                        isSelected: appState.targetChoice == .autoContinuity
                    )
                }

                Button {
                    appState.targetChoice = .systemDefaultSkipBluetooth
                } label: {
                    selectionMenuRow(
                        title: "System Default (Skip Bluetooth)",
                        isSelected: appState.targetChoice == .systemDefaultSkipBluetooth
                    )
                }

                if !appState.availableDevices.isEmpty {
                    Divider()

                    ForEach(appState.availableDevices) { device in
                        let choice = TargetSelectionChoice.device(uid: device.uid)
                        let bluetoothNote = device.transportType.isBluetooth ? " ⚠︎ lowers BT audio" : ""
                        let label = "\(device.name) (\(device.transportType.displayName)\(bluetoothNote))"

                        Button {
                            appState.targetChoice = choice
                        } label: {
                            selectionMenuRow(
                                title: label,
                                isSelected: appState.targetChoice == choice
                            )
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(appState.targetChoiceSummary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .frame(maxWidth: 190, alignment: .trailing)
            }
            .menuStyle(.borderlessButton)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private func selectionMenuRow(title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Pause when Mac locks or sleeps", isOn: $appState.pauseOnSleepOrLock)
                .toggleStyle(.checkbox)
                .font(.subheadline)

            Toggle(
                "Launch at Login",
                isOn: Binding(
                    get: { appState.launchAtLoginEnabled },
                    set: { appState.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.checkbox)
            .font(.subheadline)
            .disabled(!appState.isRunningFromAppBundle)
            .help(
                appState.isRunningFromAppBundle
                    ? "Start ConstantMic automatically when you log in"
                    : "Build and run ConstantMic.app to enable Launch at Login"
            )

            if let error = appState.launchAtLoginError {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack {
            Button {
                appState.openSoundInputSettings()
            } label: {
                Label("Sound Settings…", systemImage: "slider.horizontal.3")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Button("Quit") {
                appState.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}
