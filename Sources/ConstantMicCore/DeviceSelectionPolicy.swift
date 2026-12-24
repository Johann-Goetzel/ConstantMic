import Foundation

/// Strategy for choosing which microphone ConstantMic keeps warm.
public enum TargetSelectionMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case autoContinuity
    case systemDefaultSkipBluetooth
    case specificDevice

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoContinuity:
            return "Auto (Continuity iPhone)"
        case .systemDefaultSkipBluetooth:
            return "System Default (Skip Bluetooth)"
        case .specificDevice:
            return "Specific Microphone"
        }
    }
}

/// Result of resolving which microphone device ConstantMic should keep warm.
public enum TargetSelectionResult: Equatable, Sendable {
    case selected(AudioDeviceInfo)
    case waitingForContinuity
    case skippedBluetooth(AudioDeviceInfo)
    case notSystemDefault(AudioDeviceInfo)
    case deviceUnavailable(uid: String)
    case noInputDevices
}

/// Pure, testable device-selection logic.
public enum DeviceSelectionPolicy {
    /// With `onlySystemDefault`, a target that isn't the system default input is reported as `.notSystemDefault`.
    public static func select(
        from devices: [AudioDeviceInfo],
        mode: TargetSelectionMode,
        preferredUID: String?,
        onlySystemDefault: Bool
    ) -> TargetSelectionResult {
        let result = select(from: devices, mode: mode, preferredUID: preferredUID)
        if onlySystemDefault, case .selected(let device) = result, !device.isDefaultInput {
            return .notSystemDefault(device)
        }
        return result
    }

    public static func select(
        from devices: [AudioDeviceInfo],
        mode: TargetSelectionMode,
        preferredUID: String?
    ) -> TargetSelectionResult {
        let aliveInputs = devices.filter { $0.hasInput && $0.isAlive }
        guard !aliveInputs.isEmpty else {
            return .noInputDevices
        }

        switch mode {
        case .autoContinuity:
            return selectContinuityDevice(from: aliveInputs)

        case .systemDefaultSkipBluetooth:
            guard let defaultInput = aliveInputs.first(where: { $0.isDefaultInput }) else {
                return .noInputDevices
            }
            if defaultInput.transportType.isBluetooth {
                return .skippedBluetooth(defaultInput)
            }
            return .selected(defaultInput)

        case .specificDevice:
            guard let preferredUID, !preferredUID.isEmpty else {
                return selectContinuityDevice(from: aliveInputs)
            }
            if let match = aliveInputs.first(where: { $0.uid == preferredUID }) {
                return .selected(match)
            }
            return .deviceUnavailable(uid: preferredUID)
        }
    }

    private static func selectContinuityDevice(from aliveInputs: [AudioDeviceInfo]) -> TargetSelectionResult {
        let continuityDevices = aliveInputs.filter { $0.transportType.isContinuity }
        guard !continuityDevices.isEmpty else {
            return .waitingForContinuity
        }

        let sorted = continuityDevices.sorted { lhs, rhs in
            let lhsRank = continuityPriority(lhs)
            let rhsRank = continuityPriority(rhs)
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            if lhs.isDefaultInput != rhs.isDefaultInput {
                return lhs.isDefaultInput
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return .selected(sorted[0])
    }

    private static func continuityPriority(_ device: AudioDeviceInfo) -> Int {
        switch device.transportType {
        case .continuityWired:
            return 0
        case .continuityWireless:
            return 1
        default:
            return 2
        }
    }
}
