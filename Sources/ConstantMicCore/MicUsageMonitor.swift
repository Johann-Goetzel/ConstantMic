import CoreAudio
import Foundation

/// Monitors CoreAudio process objects to detect when any application OTHER than
/// ConstantMic is actively capturing microphone input.
@MainActor
public final class MicUsageMonitor {
    public var onClientsChanged: (([ActiveMicClient]) -> Void)?

    public private(set) var activeClients: [ActiveMicClient] = [] {
        didSet {
            if oldValue != activeClients {
                onClientsChanged?(activeClients)
            }
        }
    }

    public var isAnotherAppUsingMic: Bool {
        !activeClients.isEmpty
    }

    private let resolver: ProcessIdentityResolver
    private let ownPID: pid_t
    private let ownBundleID: String?
    private let pollInterval: TimeInterval
    private let listenerQueue = DispatchQueue(label: "com.constantmic.usage-monitor", qos: .utility)

    private var isStarted = false
    private var processListListener: AudioObjectPropertyListenerBlock?
    private var perProcessListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var safetyPollTask: Task<Void, Never>?

    public init(
        resolver: ProcessIdentityResolver = ProcessIdentityResolver(),
        ownPID: pid_t = ProcessInfo.processInfo.processIdentifier,
        ownBundleID: String? = Bundle.main.bundleIdentifier,
        pollInterval: TimeInterval = 1.5
    ) {
        self.resolver = resolver
        self.ownPID = ownPID
        self.ownBundleID = ownBundleID
        self.pollInterval = pollInterval
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        installProcessListListener()
        refresh()
        startSafetyPoll()
    }

    public func stop() {
        guard isStarted else { return }
        isStarted = false
        safetyPollTask?.cancel()
        safetyPollTask = nil
        removePerProcessListeners()
        removeProcessListListener()
        activeClients = []
    }

    public func refresh() {
        guard isStarted else { return }

        let processObjectIDs = CoreAudioHAL.allProcessObjectIDs()
        syncPerProcessListeners(with: Set(processObjectIDs))

        var deviceNameCache: [AudioDeviceID: String] = [:]
        var rawInputs: [RawAudioProcessInput] = []

        for procObjID in processObjectIDs {
            guard CoreAudioHAL.isProcessRunningInput(procObjID) else { continue }
            guard let pid = CoreAudioHAL.processPID(procObjID) else { continue }

            let bundleID = CoreAudioHAL.processBundleID(procObjID)
            let deviceIDs = CoreAudioHAL.processInputDeviceIDs(procObjID)
            let deviceNames: [String] = deviceIDs.compactMap { deviceID in
                if let cached = deviceNameCache[deviceID] {
                    return cached
                }
                if let name = CoreAudioHAL.deviceName(for: deviceID) {
                    deviceNameCache[deviceID] = name
                    return name
                }
                return nil
            }

            rawInputs.append(
                RawAudioProcessInput(
                    pid: pid,
                    bundleID: bundleID,
                    deviceNames: deviceNames
                )
            )
        }

        activeClients = resolver.resolve(
            inputs: rawInputs,
            excludingPID: ownPID,
            excludingBundleID: ownBundleID
        )
    }

    // MARK: - Listeners & Safety Net Polling

    private func installProcessListListener() {
        guard #available(macOS 14.2, *) else { return }

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }

        if AudioObjectAddPropertyListenerBlock(systemObject, &address, listenerQueue, block) == noErr {
            processListListener = block
        }
    }

    private func removeProcessListListener() {
        guard #available(macOS 14.2, *) else { return }
        guard let processListListener else { return }

        let systemObject = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        _ = AudioObjectRemovePropertyListenerBlock(systemObject, &address, listenerQueue, processListListener)
        self.processListListener = nil
    }

    private func syncPerProcessListeners(with currentIDs: Set<AudioObjectID>) {
        guard #available(macOS 14.2, *) else { return }

        let staleIDs = Set(perProcessListeners.keys).subtracting(currentIDs)
        for staleID in staleIDs {
            if let listener = perProcessListeners.removeValue(forKey: staleID) {
                var address = AudioObjectPropertyAddress(
                    mSelector: kAudioProcessPropertyIsRunningInput,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain
                )
                _ = AudioObjectRemovePropertyListenerBlock(staleID, &address, listenerQueue, listener)
            }
        }

        let newIDs = currentIDs.subtracting(perProcessListeners.keys)
        for newID in newIDs {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
            if AudioObjectAddPropertyListenerBlock(newID, &address, listenerQueue, block) == noErr {
                perProcessListeners[newID] = block
            }
        }
    }

    private func removePerProcessListeners() {
        guard #available(macOS 14.2, *) else { return }
        for (procObjID, listener) in perProcessListeners {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningInput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectRemovePropertyListenerBlock(procObjID, &address, listenerQueue, listener)
        }
        perProcessListeners.removeAll()
    }

    private func startSafetyPoll() {
        safetyPollTask?.cancel()
        let interval = pollInterval
        safetyPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { break }
                self?.refresh()
            }
        }
    }
}
