import ConstantMicCore
import Foundation
import Testing

@Suite("DeviceSelectionPolicy")
struct DeviceSelectionPolicyTests {
    private let builtInMic = AudioDeviceInfo(
        id: 1,
        uid: "builtin-mic",
        name: "MacBook Pro Microphone",
        transportType: .builtIn,
        hasInput: true,
        hasOutput: false,
        isAlive: true,
        isDefaultInput: true
    )

    private let continuityWireless = AudioDeviceInfo(
        id: 2,
        uid: "iphone-wireless",
        name: "iPhone Microphone",
        transportType: .continuityWireless,
        hasInput: true,
        hasOutput: false,
        isAlive: true,
        isDefaultInput: false
    )

    private let continuityWired = AudioDeviceInfo(
        id: 3,
        uid: "iphone-wired",
        name: "iPhone Microphone (USB)",
        transportType: .continuityWired,
        hasInput: true,
        hasOutput: false,
        isAlive: true,
        isDefaultInput: false
    )

    private let airPods = AudioDeviceInfo(
        id: 4,
        uid: "airpods-bt",
        name: "AirPods Pro",
        transportType: .bluetooth,
        hasInput: true,
        hasOutput: true,
        isAlive: true,
        isDefaultInput: true
    )

    @Test("Auto Continuity prefers wired over wireless Continuity mic")
    func autoContinuityPrefersWired() {
        let result = DeviceSelectionPolicy.select(
            from: [builtInMic, continuityWireless, continuityWired],
            mode: .autoContinuity,
            preferredUID: nil
        )
        #expect(result == .selected(continuityWired))
    }

    @Test("Auto Continuity selects wireless Continuity mic when available")
    func autoContinuitySelectsWireless() {
        let result = DeviceSelectionPolicy.select(
            from: [builtInMic, continuityWireless],
            mode: .autoContinuity,
            preferredUID: nil
        )
        #expect(result == .selected(continuityWireless))
    }

    @Test("Auto Continuity waits when no Continuity device is present")
    func autoContinuityWaitsWhenAbsent() {
        let result = DeviceSelectionPolicy.select(
            from: [builtInMic, airPods],
            mode: .autoContinuity,
            preferredUID: nil
        )
        #expect(result == .waitingForContinuity)
    }

    @Test("System Default mode skips Bluetooth microphones to protect audio quality")
    func systemDefaultSkipsBluetooth() {
        let nonDefaultBuiltIn = AudioDeviceInfo(
            id: 1,
            uid: "builtin-mic",
            name: "MacBook Pro Microphone",
            transportType: .builtIn,
            hasInput: true,
            hasOutput: false,
            isAlive: true,
            isDefaultInput: false
        )
        let result = DeviceSelectionPolicy.select(
            from: [nonDefaultBuiltIn, airPods],
            mode: .systemDefaultSkipBluetooth,
            preferredUID: nil
        )
        #expect(result == .skippedBluetooth(airPods))
    }

    @Test("System Default mode selects non-Bluetooth default device")
    func systemDefaultSelectsBuiltIn() {
        let result = DeviceSelectionPolicy.select(
            from: [builtInMic, continuityWireless],
            mode: .systemDefaultSkipBluetooth,
            preferredUID: nil
        )
        #expect(result == .selected(builtInMic))
    }

    @Test("Can require the target to be the system default")
    func onlySystemDefault() {
        func select(_ devices: [AudioDeviceInfo], _ only: Bool) -> TargetSelectionResult {
            DeviceSelectionPolicy.select(from: devices, mode: .autoContinuity, preferredUID: nil, onlySystemDefault: only)
        }
        #expect(select([builtInMic, continuityWireless], true) == .notSystemDefault(continuityWireless))
        #expect(select([builtInMic, continuityWireless], false) == .selected(continuityWireless))
        #expect(select([builtInMic], true) == .waitingForContinuity)
        let defaultPhone = AudioDeviceInfo(id: 2, uid: "iphone-wireless", name: "iPhone Microphone",
                                           transportType: .continuityWireless, isDefaultInput: true)
        #expect(select([defaultPhone], true) == .selected(defaultPhone))
    }

    @Test("Specific device mode matches persistent UID and ignores dead devices")
    func specificDeviceMatchesUID() {
        let found = DeviceSelectionPolicy.select(
            from: [builtInMic, continuityWireless],
            mode: .specificDevice,
            preferredUID: "builtin-mic"
        )
        #expect(found == .selected(builtInMic))

        let deadDevice = AudioDeviceInfo(
            id: 5,
            uid: "dead-usb",
            name: "USB Mic",
            transportType: .usb,
            hasInput: true,
            hasOutput: false,
            isAlive: false,
            isDefaultInput: false
        )
        let missing = DeviceSelectionPolicy.select(
            from: [builtInMic, deadDevice],
            mode: .specificDevice,
            preferredUID: "dead-usb"
        )
        #expect(missing == .deviceUnavailable(uid: "dead-usb"))
    }
}

@Suite("AudioTransportType")
struct AudioTransportTypeTests {
    @Test("Only virtual and aggregate devices count as software")
    func software() {
        #expect(AudioTransportType.virtual.isSoftware)
        #expect(AudioTransportType.aggregate.isSoftware)
        for real in [AudioTransportType.usb, .builtIn, .bluetooth, .continuityWireless, .continuityWired, .other(0)] {
            #expect(!real.isSoftware)
        }
    }
}

@Suite("System default input")
struct SystemDefaultInputTests {
    @Test("Setting the current default again succeeds and keeps it, and an unknown device is refused")
    func setDefault() throws {
        #expect(!CoreAudioHAL.setDefaultInputDevice(999_999))
        // CI machines may have no audio input.
        guard let current = CoreAudioHAL.defaultInputDeviceID() else { return }
        #expect(CoreAudioHAL.setDefaultInputDevice(current))
        #expect(CoreAudioHAL.defaultInputDeviceID() == current)
    }
}

@Suite("ReconnectBackoff")
struct ReconnectBackoffTests {
    @Test("Exponential backoff escalates, caps, and resets")
    func backoffProgression() {
        var backoff = ReconnectBackoff(schedule: [2, 4, 8])
        #expect(backoff.nextDelay() == 2)
        #expect(backoff.nextDelay() == 4)
        #expect(backoff.nextDelay() == 8)
        #expect(backoff.nextDelay() == 8)
        #expect(backoff.attemptCount == 4)

        backoff.reset()
        #expect(backoff.attemptCount == 0)
        #expect(backoff.nextDelay() == 2)
    }
}
