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

@Suite("ProcessIdentityResolver")
struct ProcessIdentityResolverTests {
    private struct FakeLookup: ProcessLookup {
        let table: [pid_t: ProcessMetadata]

        func metadata(for pid: pid_t) -> ProcessMetadata? {
            table[pid]
        }
    }

    @Test("Excludes own PID, child PIDs, and own bundle ID")
    func excludesSelf() {
        let lookup = FakeLookup(table: [
            100: ProcessMetadata(
                pid: 100,
                parentPID: 1,
                localizedName: "ConstantMic",
                executableName: "ConstantMic",
                bundleIdentifier: "com.constantmic.app",
                isRegularGUIApp: false
            ),
            101: ProcessMetadata(
                pid: 101,
                parentPID: 100,
                localizedName: "ConstantMic Helper",
                executableName: "ConstantMicHelper",
                bundleIdentifier: nil,
                isRegularGUIApp: false
            ),
            200: ProcessMetadata(
                pid: 200,
                parentPID: 1,
                localizedName: "Zoom",
                executableName: "zoom.us",
                bundleIdentifier: "us.zoom.xos",
                isRegularGUIApp: true
            )
        ])

        let resolver = ProcessIdentityResolver(lookup: lookup)
        let clients = resolver.resolve(
            inputs: [
                RawAudioProcessInput(pid: 100, bundleID: "com.constantmic.app", deviceNames: ["iPhone Microphone"]),
                RawAudioProcessInput(pid: 101, bundleID: nil, deviceNames: ["iPhone Microphone"]),
                RawAudioProcessInput(pid: 200, bundleID: "us.zoom.xos", deviceNames: ["iPhone Microphone"])
            ],
            excludingPID: 100,
            excludingBundleID: "com.constantmic.app"
        )

        #expect(clients.count == 1)
        #expect(clients.first?.displayName == "Zoom")
        #expect(clients.first?.deviceNames == ["iPhone Microphone"])
    }

    @Test("Attributes browser helper processes to parent app and deduplicates")
    func resolvesBrowserHelpers() {
        let lookup = FakeLookup(table: [
            500: ProcessMetadata(
                pid: 500,
                parentPID: 1,
                localizedName: "Google Chrome",
                executableName: "Google Chrome",
                bundleIdentifier: "com.google.Chrome",
                isRegularGUIApp: true
            ),
            501: ProcessMetadata(
                pid: 501,
                parentPID: 500,
                localizedName: "Google Chrome Helper (Audio)",
                executableName: "Google Chrome Helper",
                bundleIdentifier: "com.google.Chrome.helper",
                isRegularGUIApp: false
            ),
            502: ProcessMetadata(
                pid: 502,
                parentPID: 501,
                localizedName: "Google Chrome Helper (Renderer)",
                executableName: "Google Chrome Helper (Renderer)",
                bundleIdentifier: "com.google.Chrome.helper.renderer",
                isRegularGUIApp: false
            )
        ])

        let resolver = ProcessIdentityResolver(lookup: lookup)
        let clients = resolver.resolve(
            inputs: [
                RawAudioProcessInput(pid: 501, bundleID: "com.google.Chrome.helper", deviceNames: ["iPhone Microphone"]),
                RawAudioProcessInput(pid: 502, bundleID: "com.google.Chrome.helper.renderer", deviceNames: ["MacBook Pro Microphone"])
            ],
            excludingPID: 999
        )

        #expect(clients.count == 1)
        #expect(clients[0].displayName == "Google Chrome")
        #expect(clients[0].bundleIdentifier == "com.google.Chrome")
        #expect(clients[0].pids == [501, 502])
        #expect(clients[0].deviceNames == ["iPhone Microphone", "MacBook Pro Microphone"])
    }

    @Test("Maps Dictation and System Settings extensions to friendly names")
    func mapsKnownSystemServices() {
        let lookup = FakeLookup(table: [
            600: ProcessMetadata(
                pid: 600,
                parentPID: 1,
                localizedName: nil,
                executableName: "corespeechd",
                bundleIdentifier: nil,
                isRegularGUIApp: false
            ),
            601: ProcessMetadata(
                pid: 601,
                parentPID: 1,
                localizedName: "Sound",
                executableName: "Sound",
                bundleIdentifier: "com.apple.Sound-Settings.extension",
                isRegularGUIApp: false
            )
        ])

        let resolver = ProcessIdentityResolver(lookup: lookup)
        let clients = resolver.resolve(
            inputs: [
                RawAudioProcessInput(pid: 600, bundleID: nil, deviceNames: ["iPhone Microphone"]),
                RawAudioProcessInput(pid: 601, bundleID: "com.apple.Sound-Settings.extension", deviceNames: ["iPhone Microphone"])
            ],
            excludingPID: 999
        )

        #expect(clients.count == 2)
        #expect(clients.contains(where: { $0.displayName == "System Settings" && !$0.isSystemService }))
        #expect(clients.contains(where: { $0.displayName == "Dictation / Siri" && $0.isSystemService }))
    }

    @Test("Handles cyclic parent PIDs without hanging")
    func handlesParentCyclesSafely() {
        let lookup = FakeLookup(table: [
            700: ProcessMetadata(
                pid: 700,
                parentPID: 701,
                localizedName: "LoopA",
                executableName: "LoopA",
                bundleIdentifier: nil,
                isRegularGUIApp: false
            ),
            701: ProcessMetadata(
                pid: 701,
                parentPID: 700,
                localizedName: "LoopB",
                executableName: "LoopB",
                bundleIdentifier: nil,
                isRegularGUIApp: false
            )
        ])

        let resolver = ProcessIdentityResolver(lookup: lookup)
        let clients = resolver.resolve(
            inputs: [RawAudioProcessInput(pid: 700, bundleID: nil, deviceNames: ["Mic"])],
            excludingPID: 999
        )
        #expect(clients.count == 1)
        #expect(clients[0].displayName == "LoopA")
    }

    @Test("Resolves enclosing .app bundle path for background helpers and menu-bar apps")
    func resolvesEnclosingAppPath() {
        #expect(
            ProcessIdentityResolver.enclosingAppPath(
                from: "/Applications/SoundDesk.app/Contents/MacOS/SoundDesk"
            ) == "/Applications/SoundDesk.app"
        )
        #expect(
            ProcessIdentityResolver.enclosingAppPath(
                from: "/Applications/Example.app/Contents/Library/LoginItems/ExampleHelper.app/Contents/MacOS/ExampleHelper"
            ) == "/Applications/Example.app"
        )
        #expect(
            ProcessIdentityResolver.enclosingAppPath(from: "/usr/sbin/corespeechd") == nil
        )

        let lookup = FakeLookup(table: [
            800: ProcessMetadata(
                pid: 800,
                parentPID: 1,
                localizedName: nil,
                executableName: "SoundDeskHelper",
                executablePath: "/Applications/SoundDesk.app/Contents/Library/LoginItems/SoundDeskHelper.app/Contents/MacOS/SoundDeskHelper",
                bundleIdentifier: "com.example.sounddesk.helper",
                isRegularGUIApp: false
            )
        ])

        let resolver = ProcessIdentityResolver(lookup: lookup)
        let clients = resolver.resolve(
            inputs: [RawAudioProcessInput(pid: 800, bundleID: "com.example.sounddesk.helper", deviceNames: ["iPhone Microphone"])],
            excludingPID: 999
        )
        #expect(clients.count == 1)
        #expect(clients[0].displayName == "SoundDesk")
        #expect(clients[0].iconAppPath == "/Applications/SoundDesk.app")
        #expect(!clients[0].isSystemService)
    }
}
