import AppKit
import ConstantMicCore
import Foundation
import Observation
import ServiceManagement

/// Unified target choice for the menu bar microphone picker.
enum TargetSelectionChoice: Hashable {
    case autoContinuity
    case systemDefaultSkipBluetooth
    case device(uid: String)
}

@MainActor
@Observable
final class AppState {
    private enum DefaultsKey {
        static let keepAliveEnabled = "keepAliveEnabled"
        static let selectionMode = "selectionMode"
        static let preferredDeviceUID = "preferredDeviceUID"
        static let pauseOnSleepOrLock = "pauseOnSleepOrLock"
    }

    private let defaults: UserDefaults
    private let keepAliveEngine: MicKeepAliveEngine
    private let usageMonitor: MicUsageMonitor
    private let isPreview: Bool

    var keepAliveState: KeepAliveState = .disabled
    var availableDevices: [AudioDeviceInfo] = []
    var activeClients: [ActiveMicClient] = []
    var launchAtLoginError: String?
    var launchAtLoginEnabled: Bool = false

    var keepAliveEnabled: Bool {
        didSet {
            guard !isPreview else { return }
            defaults.set(keepAliveEnabled, forKey: DefaultsKey.keepAliveEnabled)
            keepAliveEngine.isEnabled = keepAliveEnabled
        }
    }

    var selectionMode: TargetSelectionMode {
        didSet {
            guard !isPreview else { return }
            defaults.set(selectionMode.rawValue, forKey: DefaultsKey.selectionMode)
            keepAliveEngine.selectionMode = selectionMode
        }
    }

    var preferredDeviceUID: String {
        didSet {
            guard !isPreview else { return }
            defaults.set(preferredDeviceUID, forKey: DefaultsKey.preferredDeviceUID)
            keepAliveEngine.preferredDeviceUID = preferredDeviceUID.isEmpty ? nil : preferredDeviceUID
        }
    }

    var pauseOnSleepOrLock: Bool {
        didSet {
            guard !isPreview else { return }
            defaults.set(pauseOnSleepOrLock, forKey: DefaultsKey.pauseOnSleepOrLock)
            keepAliveEngine.pauseOnSleepOrLock = pauseOnSleepOrLock
        }
    }

    var isAnotherAppUsingMic: Bool {
        !activeClients.isEmpty
    }

    var isRunningFromAppBundle: Bool {
        isPreview || Bundle.main.bundleURL.pathExtension == "app"
    }

    var targetChoice: TargetSelectionChoice {
        get {
            switch selectionMode {
            case .autoContinuity:
                return .autoContinuity
            case .systemDefaultSkipBluetooth:
                return .systemDefaultSkipBluetooth
            case .specificDevice:
                if preferredDeviceUID.isEmpty {
                    return .autoContinuity
                }
                return .device(uid: preferredDeviceUID)
            }
        }
        set {
            switch newValue {
            case .autoContinuity:
                selectionMode = .autoContinuity
            case .systemDefaultSkipBluetooth:
                selectionMode = .systemDefaultSkipBluetooth
            case .device(let uid):
                preferredDeviceUID = uid
                selectionMode = .specificDevice
            }
        }
    }

    var targetChoiceSummary: String {
        switch selectionMode {
        case .autoContinuity:
            return "Auto (Continuity iPhone)"
        case .systemDefaultSkipBluetooth:
            return "System Default (Skip Bluetooth)"
        case .specificDevice:
            if let match = availableDevices.first(where: { $0.uid == preferredDeviceUID }) {
                return match.name
            }
            return preferredDeviceUID.isEmpty ? "Auto (Continuity iPhone)" : "Saved Device (Offline)"
        }
    }

    private var hasStarted = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.keepAliveEngine = MicKeepAliveEngine()
        self.usageMonitor = MicUsageMonitor()
        self.isPreview = false

        let initialEnabled = defaults.object(forKey: DefaultsKey.keepAliveEnabled) as? Bool ?? true
        let initialModeRaw = defaults.string(forKey: DefaultsKey.selectionMode)
        let initialMode = initialModeRaw.flatMap(TargetSelectionMode.init(rawValue:)) ?? .autoContinuity
        let initialUID = defaults.string(forKey: DefaultsKey.preferredDeviceUID) ?? ""
        let initialPause = defaults.object(forKey: DefaultsKey.pauseOnSleepOrLock) as? Bool ?? true

        self.keepAliveEnabled = initialEnabled
        self.selectionMode = initialMode
        self.preferredDeviceUID = initialUID
        self.pauseOnSleepOrLock = initialPause

        self.keepAliveEngine.isEnabled = initialEnabled
        self.keepAliveEngine.selectionMode = initialMode
        self.keepAliveEngine.preferredDeviceUID = initialUID.isEmpty ? nil : initialUID
        self.keepAliveEngine.pauseOnSleepOrLock = initialPause

        self.keepAliveEngine.onStateChanged = { [weak self] newState in
            self?.keepAliveState = newState
        }
        self.keepAliveEngine.onDevicesChanged = { [weak self] devices in
            self?.availableDevices = devices
        }
        self.usageMonitor.onClientsChanged = { [weak self] clients in
            self?.activeClients = clients
        }

        refreshLaunchAtLoginStatus()
    }

    private init(
        previewKeepAliveState: KeepAliveState,
        previewDevices: [AudioDeviceInfo],
        previewClients: [ActiveMicClient],
        keepAliveEnabled: Bool,
        pauseOnSleepOrLock: Bool,
        launchAtLoginEnabled: Bool
    ) {
        self.defaults = .standard
        self.keepAliveEngine = MicKeepAliveEngine()
        self.usageMonitor = MicUsageMonitor()
        self.isPreview = true
        self.keepAliveEnabled = keepAliveEnabled
        self.selectionMode = .autoContinuity
        self.preferredDeviceUID = ""
        self.pauseOnSleepOrLock = pauseOnSleepOrLock
        self.keepAliveState = previewKeepAliveState
        self.availableDevices = previewDevices
        self.activeClients = previewClients
        self.launchAtLoginEnabled = launchAtLoginEnabled
    }

    static func preview(
        keepAliveState: KeepAliveState,
        availableDevices: [AudioDeviceInfo],
        activeClients: [ActiveMicClient],
        keepAliveEnabled: Bool = true,
        pauseOnSleepOrLock: Bool = true,
        launchAtLoginEnabled: Bool = true
    ) -> AppState {
        AppState(
            previewKeepAliveState: keepAliveState,
            previewDevices: availableDevices,
            previewClients: activeClients,
            keepAliveEnabled: keepAliveEnabled,
            pauseOnSleepOrLock: pauseOnSleepOrLock,
            launchAtLoginEnabled: launchAtLoginEnabled
        )
    }

    func start() {
        guard !isPreview, !hasStarted else { return }
        hasStarted = true

        usageMonitor.start()
        keepAliveEngine.start()

        keepAliveState = keepAliveEngine.state
        availableDevices = keepAliveEngine.availableDevices
        activeClients = usageMonitor.activeClients

        // Request microphone permission cleanly on first launch if enabled.
        if keepAliveEnabled && MicrophoneAuthorizationStatus.current() == .notDetermined {
            Task { [weak self] in
                _ = await self?.keepAliveEngine.requestMicrophonePermission()
            }
        }
    }

    func shutdown() {
        guard hasStarted else { return }
        hasStarted = false
        keepAliveEngine.stop()
        usageMonitor.stop()
    }

    func requestMicrophonePermission() {
        Task { [weak self] in
            guard let self else { return }
            let status = await self.keepAliveEngine.requestMicrophonePermission()
            if status == .denied || status == .restricted {
                self.openMicrophonePrivacySettings()
            }
        }
    }

    func reconnectNow() {
        keepAliveEngine.reconnectNow()
        usageMonitor.refresh()
    }

    func refreshAll() {
        guard !isPreview else { return }
        keepAliveEngine.refreshDevices()
        availableDevices = keepAliveEngine.availableDevices
        usageMonitor.refresh()
        refreshLaunchAtLoginStatus()
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        guard isRunningFromAppBundle else {
            launchAtLoginError = "Install ConstantMic.app in /Applications to enable Launch at Login."
            refreshLaunchAtLoginStatus()
            return
        }

        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func refreshLaunchAtLoginStatus() {
        guard isRunningFromAppBundle else {
            launchAtLoginEnabled = false
            return
        }
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = (status == .enabled)
    }

    func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func openSoundInputSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func appIcon(for client: ActiveMicClient) -> NSImage {
        if let appPath = client.iconAppPath, FileManager.default.fileExists(atPath: appPath) {
            return NSWorkspace.shared.icon(forFile: appPath)
        }

        if let bundleID = client.iconBundleIdentifier,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }

        if let pid = client.iconPID,
           let runningApp = NSRunningApplication(processIdentifier: pid),
           let icon = runningApp.icon
        {
            return icon
        }

        let symbolName = client.isSystemService ? "waveform.circle.fill" : "app.fill"
        return NSImage(systemSymbolName: symbolName, accessibilityDescription: client.displayName)
            ?? NSImage(size: NSSize(width: 24, height: 24))
    }

    var menuBarAccessibilityDescription: String {
        if isAnotherAppUsingMic {
            let names = activeClients.map(\.displayName).joined(separator: ", ")
            return "ConstantMic — Microphone in use by \(names)"
        }
        switch keepAliveState {
        case .active(let device):
            return "ConstantMic — Keeping \(device.name) warm"
        case .connecting(let device):
            return "ConstantMic — Connecting to \(device.name)"
        case .waitingForDevice:
            return "ConstantMic — Waiting for microphone"
        case .retrying(let deviceName, _, _):
            return "ConstantMic — Waiting to reconnect to \(deviceName)"
        case .pausedForSleepOrLock:
            return "ConstantMic — Paused while Mac is locked"
        case .permissionRequired:
            return "ConstantMic — Microphone permission required"
        case .disabled:
            return "ConstantMic — Disabled"
        }
    }
}
