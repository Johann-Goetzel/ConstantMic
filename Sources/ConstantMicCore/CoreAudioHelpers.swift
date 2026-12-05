import CoreAudio
import Foundation

/// Low-level, leak-free CoreAudio HAL query utilities.
public enum CoreAudioHAL {
    public static func allDeviceIDs() -> [AudioDeviceID] {
        audioObjectIDArrayProperty(
            kAudioHardwarePropertyDevices,
            on: AudioObjectID(kAudioObjectSystemObject)
        )
    }

    public static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != AudioDeviceID(kAudioObjectUnknown) else {
            return nil
        }
        return deviceID
    }

    public static func inputDevices() -> [AudioDeviceInfo] {
        let defaultInputID = defaultInputDeviceID()
        return allDeviceIDs()
            .compactMap { deviceInfo(for: $0, defaultInputID: defaultInputID) }
            .filter { $0.hasInput }
            .sorted { lhs, rhs in
                if lhs.transportType.isContinuity != rhs.transportType.isContinuity {
                    return lhs.transportType.isContinuity
                }
                if lhs.isDefaultInput != rhs.isDefaultInput {
                    return lhs.isDefaultInput
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    public static func deviceInfo(
        for deviceID: AudioDeviceID,
        defaultInputID: AudioDeviceID? = nil
    ) -> AudioDeviceInfo? {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        guard !isDeviceHidden(deviceID) else { return nil }

        let inputStreams = streamCount(for: deviceID, scope: kAudioObjectPropertyScopeInput)
        let outputStreams = streamCount(for: deviceID, scope: kAudioObjectPropertyScopeOutput)
        guard inputStreams > 0 || outputStreams > 0 else { return nil }

        let name = stringProperty(kAudioObjectPropertyName, on: deviceID) ?? "Unknown Audio Device"
        let uid = stringProperty(kAudioDevicePropertyDeviceUID, on: deviceID) ?? "device-\(deviceID)"
        let manufacturer = stringProperty(kAudioObjectPropertyManufacturer, on: deviceID) ?? ""
        let rawTransport = uint32Property(kAudioDevicePropertyTransportType, on: deviceID) ?? 0
        let alive = isDeviceAlive(deviceID)
        let resolvedDefault = defaultInputID ?? defaultInputDeviceID()

        return AudioDeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            manufacturer: manufacturer,
            transportType: AudioTransportType(rawTransportType: rawTransport),
            hasInput: inputStreams > 0,
            hasOutput: outputStreams > 0,
            isAlive: alive,
            isDefaultInput: resolvedDefault == deviceID
        )
    }

    public static func deviceName(for deviceID: AudioDeviceID) -> String? {
        guard deviceID != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return stringProperty(kAudioObjectPropertyName, on: deviceID)
    }

    public static func streamCount(for deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        guard status == noErr, size > 0 else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    public static func isDeviceAlive(_ deviceID: AudioDeviceID) -> Bool {
        (uint32Property(kAudioDevicePropertyDeviceIsAlive, on: deviceID) ?? 0) != 0
    }

    public static func isDeviceRunning(_ deviceID: AudioDeviceID) -> Bool {
        (uint32Property(kAudioDevicePropertyDeviceIsRunning, on: deviceID) ?? 0) != 0
    }

    public static func isDeviceRunningSomewhere(_ deviceID: AudioDeviceID) -> Bool {
        (uint32Property(kAudioDevicePropertyDeviceIsRunningSomewhere, on: deviceID) ?? 0) != 0
    }

    public static func isDeviceHidden(_ deviceID: AudioDeviceID) -> Bool {
        (uint32Property(kAudioDevicePropertyIsHidden, on: deviceID) ?? 0) != 0
    }

    /// Disables all output streams for a given IOProc on a duplex device so that
    /// ConstantMic only holds input streams active.
    public static func disableOutputStreams(
        for ioProcID: AudioDeviceIOProcID,
        on deviceID: AudioDeviceID
    ) {
        let outputStreamCount = streamCount(for: deviceID, scope: kAudioObjectPropertyScopeOutput)
        guard outputStreamCount > 0 else { return }

        guard let streamArrayOffset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn) else {
            return
        }
        let byteSize = streamArrayOffset + outputStreamCount * MemoryLayout<UInt32>.stride
        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: byteSize,
            alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment
        )
        defer { rawBuffer.deallocate() }
        rawBuffer.initializeMemory(as: UInt8.self, repeating: 0, count: byteSize)

        let usagePtr = rawBuffer.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        usagePtr.pointee.mIOProc = unsafeBitCast(ioProcID, to: UnsafeMutableRawPointer.self)
        usagePtr.pointee.mNumberStreams = UInt32(outputStreamCount)

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        _ = AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(byteSize),
            rawBuffer
        )
    }

    // MARK: - Process-Level Input Tracking (macOS 14.2+)

    public static func allProcessObjectIDs() -> [AudioObjectID] {
        guard #available(macOS 14.2, *) else { return [] }
        return audioObjectIDArrayProperty(
            kAudioHardwarePropertyProcessObjectList,
            on: AudioObjectID(kAudioObjectSystemObject)
        )
    }

    public static func isProcessRunningInput(_ processObjectID: AudioObjectID) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        return (uint32Property(kAudioProcessPropertyIsRunningInput, on: processObjectID) ?? 0) != 0
    }

    public static func processPID(_ processObjectID: AudioObjectID) -> pid_t? {
        guard #available(macOS 14.2, *) else { return nil }
        return pidProperty(kAudioProcessPropertyPID, on: processObjectID)
    }

    public static func processBundleID(_ processObjectID: AudioObjectID) -> String? {
        guard #available(macOS 14.2, *) else { return nil }
        let value = stringProperty(kAudioProcessPropertyBundleID, on: processObjectID)
        return (value?.isEmpty == false) ? value : nil
    }

    public static func processInputDeviceIDs(_ processObjectID: AudioObjectID) -> [AudioDeviceID] {
        guard #available(macOS 14.2, *) else { return [] }
        return audioObjectIDArrayProperty(
            kAudioProcessPropertyDevices,
            on: processObjectID,
            scope: kAudioObjectPropertyScopeInput
        )
    }

    // MARK: - Generic Property Helpers

    public static func stringProperty(
        _ selector: AudioObjectPropertySelector,
        on objectID: AudioObjectID,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }

        var unmanagedString: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(
            objectID,
            &address,
            0,
            nil,
            &size,
            &unmanagedString
        )
        guard status == noErr, let cfString = unmanagedString?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }

    public static func uint32Property(
        _ selector: AudioObjectPropertySelector,
        on objectID: AudioObjectID,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }

        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        guard status == noErr else { return nil }
        return value
    }

    public static func pidProperty(
        _ selector: AudioObjectPropertySelector,
        on objectID: AudioObjectID
    ) -> pid_t? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }

        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        guard status == noErr else { return nil }
        return value
    }

    public static func audioObjectIDArrayProperty(
        _ selector: AudioObjectPropertySelector,
        on objectID: AudioObjectID,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return [] }

        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &size)
        guard status == noErr, size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var values = [AudioObjectID](repeating: AudioObjectID(kAudioObjectUnknown), count: count)
        status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &values)
        guard status == noErr else { return [] }
        return values.filter { $0 != AudioObjectID(kAudioObjectUnknown) }
    }
}
