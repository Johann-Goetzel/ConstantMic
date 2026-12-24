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
        static let selectionMode = "selectionMode"
        static let preferredDeviceUID = "preferredDeviceUID"
        static let pauseOnSleepOrLock = "pauseOnSleepOrLock"
        static let pauseWhenNotSystemDefault = "pauseWhenNotSystemDefault"
    }

    private let defaults: UserDefaults
    private let keepAliveEngine: MicKeepAliveEngine
    private let isPreview: Bool

    var keepAliveState: KeepAliveState = .disabled
    var availableDevices: [AudioDeviceInfo] = []
    var launchAtLoginError: String?
    var launchAtLoginEnabled: Bool = false

    /// Always on after launch. Turning it off lasts until the app is opened again.
    var keepAliveEnabled: Bool {
        didSet {
            guard !isPreview else { return }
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

    var pauseWhenNotSystemDefault: Bool {
        didSet {
            guard !isPreview else { return }
            defaults.set(pauseWhenNotSystemDefault, forKey: DefaultsKey.pauseWhenNotSystemDefault)
            keepAliveEngine.pauseWhenNotSystemDefault = pauseWhenNotSystemDefault
        }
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

    /// The mic that macOS and most apps use.
    var systemDefault: AudioDeviceInfo? {
        availableDevices.first(where: \.isDefaultInput)
    }

    /// The connected mic that the target choice stands for.
    var targetDevice: AudioDeviceInfo? {
        let result = DeviceSelectionPolicy.select(from: availableDevices, mode: selectionMode, preferredUID: preferredDeviceUID)
        guard case .selected(let device) = result else { return nil }
        return device
    }

    /// The mics worth keeping ready: real ones only, plus a software device that was chosen earlier.
    var keepReadyDevices: [AudioDeviceInfo] {
        availableDevices.filter { !$0.transportType.isSoftware || targetChoice == .device(uid: $0.uid) }
    }

    var systemDefaultError: String?

    func setSystemDefault(_ device: AudioDeviceInfo) {
        guard !isPreview else { return }
        systemDefaultError = CoreAudioHAL.setDefaultInputDevice(device.id)
            ? nil : "Couldn’t make \(device.name) the default. Check that it is connected."
        refreshAll()
    }

    private var hasStarted = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.keepAliveEngine = MicKeepAliveEngine()
        self.isPreview = false

        let initialModeRaw = defaults.string(forKey: DefaultsKey.selectionMode)
        let initialMode = initialModeRaw.flatMap(TargetSelectionMode.init(rawValue:)) ?? .autoContinuity
        let initialUID = defaults.string(forKey: DefaultsKey.preferredDeviceUID) ?? ""
        let initialPause = defaults.object(forKey: DefaultsKey.pauseOnSleepOrLock) as? Bool ?? true

        self.keepAliveEnabled = true
        self.selectionMode = initialMode
        self.preferredDeviceUID = initialUID
        self.pauseOnSleepOrLock = initialPause

        self.pauseWhenNotSystemDefault = defaults.bool(forKey: DefaultsKey.pauseWhenNotSystemDefault)

        self.keepAliveEngine.isEnabled = true
        self.keepAliveEngine.pauseWhenNotSystemDefault = pauseWhenNotSystemDefault
        self.keepAliveEngine.selectionMode = initialMode
        self.keepAliveEngine.preferredDeviceUID = initialUID.isEmpty ? nil : initialUID
        self.keepAliveEngine.pauseOnSleepOrLock = initialPause

        self.keepAliveEngine.onStateChanged = { [weak self] newState in
            self?.keepAliveState = newState
        }
        self.keepAliveEngine.onDevicesChanged = { [weak self] devices in
            self?.availableDevices = devices
        }

        refreshLaunchAtLoginStatus()
    }

    private init(
        previewKeepAliveState: KeepAliveState,
        previewDevices: [AudioDeviceInfo],
        keepAliveEnabled: Bool,
        pauseOnSleepOrLock: Bool,
        launchAtLoginEnabled: Bool
    ) {
        self.defaults = .standard
        self.keepAliveEngine = MicKeepAliveEngine()
        self.isPreview = true
        self.keepAliveEnabled = keepAliveEnabled
        self.selectionMode = .autoContinuity
        self.preferredDeviceUID = ""
        self.pauseOnSleepOrLock = pauseOnSleepOrLock
        self.pauseWhenNotSystemDefault = false
        self.keepAliveState = previewKeepAliveState
        self.availableDevices = previewDevices
        self.launchAtLoginEnabled = launchAtLoginEnabled
    }

    static func preview(
        keepAliveState: KeepAliveState,
        availableDevices: [AudioDeviceInfo],
        keepAliveEnabled: Bool = true,
        pauseOnSleepOrLock: Bool = true,
        launchAtLoginEnabled: Bool = true
    ) -> AppState {
        AppState(
            previewKeepAliveState: keepAliveState,
            previewDevices: availableDevices,
            keepAliveEnabled: keepAliveEnabled,
            pauseOnSleepOrLock: pauseOnSleepOrLock,
            launchAtLoginEnabled: launchAtLoginEnabled
        )
    }

    func start() {
        guard !isPreview, !hasStarted else { return }
        hasStarted = true

        keepAliveEngine.start()

        keepAliveState = keepAliveEngine.state
        availableDevices = keepAliveEngine.availableDevices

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
    }

    func refreshAll() {
        guard !isPreview else { return }
        keepAliveEngine.refreshDevices()
        availableDevices = keepAliveEngine.availableDevices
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

    var menuBarAccessibilityDescription: String {
        let state = switch keepAliveState {
        case .active(let device): "On, \(device.name) is ready"
        case .connecting(let device): "On, connecting to \(device.name)"
        case .waitingForDevice: "On, waiting for the microphone"
        case .retrying(let deviceName, _, _): "On, reconnecting to \(deviceName)"
        case .pausedForSleepOrLock: "Paused while locked"
        case .pausedNotSystemDefault(let device): "Paused, \(device.name) isn’t the system default"
        case .permissionRequired: "Microphone access needed"
        case .disabled: "Off"
        }
        return "ConstantMic: \(state)"
    }
}
