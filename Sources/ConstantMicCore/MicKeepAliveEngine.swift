import AppKit
import AVFoundation
import CoreAudio
import Foundation

/// Authorization status for macOS microphone access.
public enum MicrophoneAuthorizationStatus: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted

    public static func current() -> MicrophoneAuthorizationStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .denied
        }
    }
}

/// Observable lifecycle state of the CoreAudio microphone keep-alive stream.
public enum KeepAliveState: Equatable, Sendable {
    case disabled
    case permissionRequired(MicrophoneAuthorizationStatus)
    case pausedForSleepOrLock
    case pausedNotSystemDefault(device: AudioDeviceInfo)
    case waitingForDevice(reason: String)
    case connecting(device: AudioDeviceInfo)
    case active(device: AudioDeviceInfo)
    case retrying(deviceName: String, nextRetrySeconds: Int, detail: String?)

    public var isActivelyKeepingWarm: Bool {
        if case .active = self { return true }
        return false
    }

    public var activeDevice: AudioDeviceInfo? {
        switch self {
        case .active(let device), .connecting(let device):
            return device
        default:
            return nil
        }
    }
}

/// Real-time audio-thread callback that intentionally does nothing.
/// ConstantMic never reads, copies, buffers, analyzes, or stores audio samples.
private func noOpAudioIOProc(
    _ inDevice: AudioObjectID,
    _ inNow: UnsafePointer<AudioTimeStamp>,
    _ inInputData: UnsafePointer<AudioBufferList>,
    _ inInputTime: UnsafePointer<AudioTimeStamp>,
    _ outOutputData: UnsafeMutablePointer<AudioBufferList>,
    _ inOutputTime: UnsafePointer<AudioTimeStamp>,
    _ inClientData: UnsafeMutableRawPointer?
) -> OSStatus {
    noErr
}

/// Manages a low-overhead CoreAudio HAL input IOProc on a dedicated background
/// serial queue so Continuity Camera wakeups never stall the UI.
private final class CoreAudioStreamHandle: @unchecked Sendable {
    private let controlQueue = DispatchQueue(
        label: "com.constantmic.audio-control",
        qos: .utility
    )

    private var activeDeviceID: AudioDeviceID?
    private var ioProcID: AudioDeviceIOProcID?

    func start(
        deviceID: AudioDeviceID,
        hasOutputStreams: Bool,
        completion: @escaping @Sendable (Result<Void, OSStatusError>) -> Void
    ) {
        controlQueue.async { [weak self] in
            guard let self else { return }
            self.stopSync()

            var procID: AudioDeviceIOProcID?
            let createStatus = AudioDeviceCreateIOProcID(deviceID, noOpAudioIOProc, nil, &procID)
            guard createStatus == noErr, let procID else {
                completion(.failure(OSStatusError(code: createStatus, operation: "AudioDeviceCreateIOProcID")))
                return
            }

            if hasOutputStreams {
                CoreAudioHAL.disableOutputStreams(for: procID, on: deviceID)
            }

            let startStatus = AudioDeviceStart(deviceID, procID)
            guard startStatus == noErr else {
                _ = AudioDeviceDestroyIOProcID(deviceID, procID)
                completion(.failure(OSStatusError(code: startStatus, operation: "AudioDeviceStart")))
                return
            }

            self.activeDeviceID = deviceID
            self.ioProcID = procID
            completion(.success(()))
        }
    }

    func stop(completion: (@Sendable () -> Void)? = nil) {
        controlQueue.async { [weak self] in
            self?.stopSync()
            completion?()
        }
    }

    func stopSynchronously() {
        controlQueue.sync {
            self.stopSync()
        }
    }

    private func stopSync() {
        guard let deviceID = activeDeviceID, let procID = ioProcID else {
            activeDeviceID = nil
            ioProcID = nil
            return
        }
        _ = AudioDeviceStop(deviceID, procID)
        _ = AudioDeviceDestroyIOProcID(deviceID, procID)
        activeDeviceID = nil
        ioProcID = nil
    }
}

public struct OSStatusError: Error, Sendable, LocalizedError {
    public let code: OSStatus
    public let operation: String

    public init(code: OSStatus, operation: String) {
        self.code = code
        self.operation = operation
    }

    public var errorDescription: String? {
        let fourCC = Self.fourCharString(code)
        if let fourCC {
            return "\(operation) failed (\(fourCC), \(code))"
        }
        return "\(operation) failed (OSStatus \(code))"
    }

    private static func fourCharString(_ status: OSStatus) -> String? {
        let value = UInt32(bitPattern: status)
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF)
        ]
        guard bytes.allSatisfy({ $0 >= 32 && $0 <= 126 }) else { return nil }
        return "'\(String(bytes: bytes, encoding: .ascii) ?? "")'"
    }
}

/// High-level controller that keeps the selected microphone (by default, the
/// Continuity Camera iPhone microphone) connected and warm, while respecting
/// system sleep, screen lock, Bluetooth headphone quality, and gentle reconnect backoff.
@MainActor
public final class MicKeepAliveEngine {
    public var onStateChanged: ((KeepAliveState) -> Void)?
    public var onDevicesChanged: (([AudioDeviceInfo]) -> Void)?

    public private(set) var state: KeepAliveState = .disabled {
        didSet {
            if oldValue != state {
                onStateChanged?(state)
            }
        }
    }

    public private(set) var availableDevices: [AudioDeviceInfo] = [] {
        didSet {
            if oldValue != availableDevices {
                onDevicesChanged?(availableDevices)
            }
        }
    }

    public var isEnabled: Bool = true {
        didSet {
            guard oldValue != isEnabled else { return }
            backoff.reset()
            reconcile()
        }
    }

    public var selectionMode: TargetSelectionMode = .autoContinuity {
        didSet {
            guard oldValue != selectionMode else { return }
            backoff.reset()
            reconcile()
        }
    }

    public var preferredDeviceUID: String? {
        didSet {
            guard oldValue != preferredDeviceUID else { return }
            backoff.reset()
            reconcile()
        }
    }

    public var pauseOnSleepOrLock: Bool = true {
        didSet {
            guard oldValue != pauseOnSleepOrLock else { return }
            reconcile()
        }
    }

    /// Keeps the mic ready only while it is the system default input, and resumes when it becomes that again.
    public var pauseWhenNotSystemDefault: Bool = false {
        didSet {
            guard oldValue != pauseWhenNotSystemDefault else { return }
            reconcile()
        }
    }

    private let streamHandle = CoreAudioStreamHandle()
    private let listenerQueue = DispatchQueue(label: "com.constantmic.hal-listeners", qos: .utility)

    private var backoff = ReconnectBackoff()
    private var retryTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var stableResetTask: Task<Void, Never>?
    private var connectGeneration: UInt64 = 0

    private var isSleeping = false
    private var isScreenLocked = false
    private var isStarted = false

    private var observedDeviceID: AudioDeviceID?
    private var deviceAliveListener: AudioObjectPropertyListenerBlock?
    private var deviceRunningListener: AudioObjectPropertyListenerBlock?
    private var devicesListListener: AudioObjectPropertyListenerBlock?
    private var defaultInputListener: AudioObjectPropertyListenerBlock?

    private var workspaceObservers: [NSObjectProtocol] = []
    private var screenLockObservers: [NSObjectProtocol] = []

    public init() {}

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        installSystemListeners()
        installSleepAndLockObservers()
        refreshDevicesAndReconcile(resetBackoff: true)
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        connectGeneration &+= 1
        retryTask?.cancel()
        retryTask = nil
        settleTask?.cancel()
        settleTask = nil
        stableResetTask?.cancel()
        stableResetTask = nil
        removeObservedDeviceListeners()
        removeSystemListeners()
        removeSleepAndLockObservers()
        streamHandle.stopSynchronously()
        state = .disabled
    }

    public func requestMicrophonePermission() async -> MicrophoneAuthorizationStatus {
        let status = MicrophoneAuthorizationStatus.current()
        if status == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        let updated = MicrophoneAuthorizationStatus.current()
        reconcile()
        return updated
    }

    public func reconnectNow() {
        backoff.reset()
        retryTask?.cancel()
        retryTask = nil
        settleTask?.cancel()
        settleTask = nil
        refreshDevicesAndReconcile(resetBackoff: true)
    }

    public func refreshDevices() {
        availableDevices = CoreAudioHAL.inputDevices()
    }

    // MARK: - Reconciliation

    private func refreshDevicesAndReconcile(resetBackoff: Bool = false) {
        availableDevices = CoreAudioHAL.inputDevices()
        if resetBackoff {
            backoff.reset()
        }
        reconcile()
    }

    private func reconcile() {
        guard isStarted else { return }

        retryTask?.cancel()
        retryTask = nil

        guard isEnabled else {
            teardownActiveStream()
            state = .disabled
            return
        }

        if pauseOnSleepOrLock && (isSleeping || isScreenLocked) {
            teardownActiveStream()
            state = .pausedForSleepOrLock
            return
        }

        let authStatus = MicrophoneAuthorizationStatus.current()
        guard authStatus == .authorized else {
            teardownActiveStream()
            state = .permissionRequired(authStatus)
            return
        }

        availableDevices = CoreAudioHAL.inputDevices()
        let selection = DeviceSelectionPolicy.select(
            from: availableDevices,
            mode: selectionMode,
            preferredUID: preferredDeviceUID,
            onlySystemDefault: pauseWhenNotSystemDefault
        )

        switch selection {
        case .selected(let targetDevice):
            if case .active(let current) = state,
               current.id == targetDevice.id,
               CoreAudioHAL.isDeviceAlive(current.id),
               CoreAudioHAL.isDeviceRunning(current.id)
            {
                // Already actively keeping this exact device warm.
                if current != targetDevice {
                    state = .active(device: targetDevice)
                }
                return
            }

            if case .connecting(let connectingDevice) = state,
               connectingDevice.id == targetDevice.id
            {
                return
            }

            beginConnecting(to: targetDevice)

        case .waitingForContinuity:
            teardownActiveStream()
            state = .waitingForDevice(reason: "macOS doesn’t offer your iPhone’s mic. If you tapped Disconnect on the iPhone, plug it into this Mac once.")

        case .skippedBluetooth(let bluetoothDevice):
            teardownActiveStream()
            state = .waitingForDevice(
                reason: "Skipped \(bluetoothDevice.name) to preserve Bluetooth audio quality"
            )

        case .notSystemDefault(let device):
            teardownActiveStream()
            state = .pausedNotSystemDefault(device: device)

        case .deviceUnavailable:
            teardownActiveStream()
            state = .waitingForDevice(reason: "Selected microphone is currently unavailable")

        case .noInputDevices:
            teardownActiveStream()
            state = .waitingForDevice(reason: "No active microphone input devices found")
        }
    }

    private func beginConnecting(to device: AudioDeviceInfo) {
        teardownActiveStream()
        connectGeneration &+= 1
        let generation = connectGeneration
        state = .connecting(device: device)

        streamHandle.start(deviceID: device.id, hasOutputStreams: device.hasOutput) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted, self.connectGeneration == generation else { return }

                switch result {
                case .success:
                    self.installObservedDeviceListeners(for: device.id)
                    self.state = .active(device: device)
                    self.scheduleStableBackoffReset(forGeneration: generation)

                case .failure(let error):
                    self.scheduleRetry(for: device, detail: error.localizedDescription)
                }
            }
        }
    }

    private func handleActiveDeviceDropped(deviceID: AudioDeviceID, reason: String) {
        guard observedDeviceID == deviceID else { return }

        let droppedDevice = state.activeDevice
        teardownActiveStream()

        guard isEnabled, !(pauseOnSleepOrLock && (isSleeping || isScreenLocked)) else {
            reconcile()
            return
        }

        availableDevices = CoreAudioHAL.inputDevices()
        if let droppedDevice,
           availableDevices.contains(where: { $0.id == droppedDevice.id && $0.isAlive })
        {
            // Device is still listed in CoreAudio (e.g. user paused/unlocked iPhone).
            // Back off gently instead of immediately re-triggering Continuity chimes.
            scheduleRetry(for: droppedDevice, detail: reason)
        } else {
            // Device vanished from HAL; wait for CoreAudio to notify us when it returns.
            reconcile()
        }
    }

    private func scheduleRetry(for device: AudioDeviceInfo, detail: String?) {
        retryTask?.cancel()
        let delay = backoff.nextDelay()
        let seconds = max(1, Int(delay.rounded()))
        state = .retrying(deviceName: device.name, nextRetrySeconds: seconds, detail: detail)

        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.reconcile()
        }
    }

    private func scheduleSettledReconcile(delay: TimeInterval = 1.5, resetBackoff: Bool = false) {
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refreshDevicesAndReconcile(resetBackoff: resetBackoff)
        }
    }

    private func scheduleStableBackoffReset(forGeneration generation: UInt64) {
        stableResetTask?.cancel()
        stableResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, self.connectGeneration == generation else { return }
            self.backoff.reset()
        }
    }

    private func teardownActiveStream() {
        connectGeneration &+= 1
        stableResetTask?.cancel()
        stableResetTask = nil
        removeObservedDeviceListeners()
        streamHandle.stop()
    }

    // MARK: - CoreAudio HAL Listeners

    private func installSystemListeners() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)

        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                let previousIDs = Set(self.availableDevices.map(\.id))
                let updated = CoreAudioHAL.inputDevices()
                let updatedIDs = Set(updated.map(\.id))
                self.availableDevices = updated

                // If a newly arrived device appeared while we were waiting/retrying,
                // wait briefly for Continuity to finish handshaking and then reconnect.
                let newDevicesAppeared = !updatedIDs.subtracting(previousIDs).isEmpty
                if newDevicesAppeared && !self.state.isActivelyKeepingWarm {
                    self.scheduleSettledReconcile(delay: 1.5, resetBackoff: true)
                } else {
                    self.reconcile()
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemObject, &devicesAddress, listenerQueue, devicesBlock) == noErr {
            devicesListListener = devicesBlock
        }

        var defaultInputAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultInputBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                self.refreshDevicesAndReconcile(resetBackoff: false)
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemObject, &defaultInputAddress, listenerQueue, defaultInputBlock) == noErr {
            defaultInputListener = defaultInputBlock
        }
    }

    private func removeSystemListeners() {
        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        if let devicesListListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemObject, &address, listenerQueue, devicesListListener)
            self.devicesListListener = nil
        }
        if let defaultInputListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(systemObject, &address, listenerQueue, defaultInputListener)
            self.defaultInputListener = nil
        }
    }

    private func installObservedDeviceListeners(for deviceID: AudioDeviceID) {
        removeObservedDeviceListeners()
        observedDeviceID = deviceID

        var aliveAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let aliveBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.observedDeviceID == deviceID else { return }
                if !CoreAudioHAL.isDeviceAlive(deviceID) {
                    self.handleActiveDeviceDropped(deviceID: deviceID, reason: "Device disconnected")
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddress, listenerQueue, aliveBlock) == noErr {
            deviceAliveListener = aliveBlock
        }

        var runningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunning,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let runningBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, self.observedDeviceID == deviceID else { return }
                if !CoreAudioHAL.isDeviceRunning(deviceID) {
                    self.handleActiveDeviceDropped(
                        deviceID: deviceID,
                        reason: "Stream paused by iPhone or macOS"
                    )
                }
            }
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &runningAddress, listenerQueue, runningBlock) == noErr {
            deviceRunningListener = runningBlock
        }
    }

    private func removeObservedDeviceListeners() {
        guard let deviceID = observedDeviceID else { return }
        if let deviceAliveListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(deviceID, &address, listenerQueue, deviceAliveListener)
            self.deviceAliveListener = nil
        }
        if let deviceRunningListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunning,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(deviceID, &address, listenerQueue, deviceRunningListener)
            self.deviceRunningListener = nil
        }
        observedDeviceID = nil
    }

    // MARK: - Sleep & Screen Lock Observers

    private func installSleepAndLockObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        let willSleep = workspaceCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSleeping = true
                self?.reconcile()
            }
        }

        let didWake = workspaceCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isSleeping = false
                self?.scheduleSettledReconcile(delay: 2.0, resetBackoff: true)
            }
        }
        workspaceObservers = [willSleep, didWake]

        let distributedCenter = DistributedNotificationCenter.default()
        let locked = distributedCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = true
                self?.reconcile()
            }
        }

        let unlocked = distributedCenter.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isScreenLocked = false
                self?.scheduleSettledReconcile(delay: 1.5, resetBackoff: true)
            }
        }
        screenLockObservers = [locked, unlocked]
    }

    private func removeSleepAndLockObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        let distributedCenter = DistributedNotificationCenter.default()
        for observer in screenLockObservers {
            distributedCenter.removeObserver(observer)
        }
        screenLockObservers.removeAll()
    }
}
