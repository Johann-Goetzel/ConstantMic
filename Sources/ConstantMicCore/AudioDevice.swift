import CoreAudio
import Foundation

/// Categorizes how an audio input device is connected to the Mac.
public enum AudioTransportType: Hashable, Sendable {
    case continuityWired
    case continuityWireless
    case builtIn
    case usb
    case bluetooth
    case bluetoothLE
    case thunderbolt
    case pci
    case airPlay
    case virtual
    case aggregate
    case hdmi
    case displayPort
    case other(UInt32)

    public init(rawTransportType: UInt32) {
        switch rawTransportType {
        case kAudioDeviceTransportTypeContinuityCaptureWired:
            self = .continuityWired
        case kAudioDeviceTransportTypeContinuityCaptureWireless:
            self = .continuityWireless
        case kAudioDeviceTransportTypeBuiltIn:
            self = .builtIn
        case kAudioDeviceTransportTypeUSB:
            self = .usb
        case kAudioDeviceTransportTypeBluetooth:
            self = .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE:
            self = .bluetoothLE
        case kAudioDeviceTransportTypeThunderbolt:
            self = .thunderbolt
        case kAudioDeviceTransportTypePCI:
            self = .pci
        case kAudioDeviceTransportTypeAirPlay:
            self = .airPlay
        case kAudioDeviceTransportTypeVirtual:
            self = .virtual
        case kAudioDeviceTransportTypeAggregate:
            self = .aggregate
        case kAudioDeviceTransportTypeHDMI:
            self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort:
            self = .displayPort
        default:
            self = .other(rawTransportType)
        }
    }

    public var isContinuity: Bool {
        switch self {
        case .continuityWired, .continuityWireless:
            return true
        default:
            return false
        }
    }

    public var isBluetooth: Bool {
        switch self {
        case .bluetooth, .bluetoothLE:
            return true
        default:
            return false
        }
    }

    /// Software devices, such as BlackHole or a meeting app's sound device. They have no hardware to keep awake.
    public var isSoftware: Bool {
        switch self {
        case .virtual, .aggregate:
            return true
        default:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .continuityWired:
            return "Continuity (USB)"
        case .continuityWireless:
            return "Continuity (Wireless)"
        case .builtIn:
            return "Built-in"
        case .usb:
            return "USB"
        case .bluetooth:
            return "Bluetooth"
        case .bluetoothLE:
            return "Bluetooth LE"
        case .thunderbolt:
            return "Thunderbolt"
        case .pci:
            return "PCI"
        case .airPlay:
            return "AirPlay"
        case .virtual:
            return "Virtual"
        case .aggregate:
            return "Aggregate"
        case .hdmi:
            return "HDMI"
        case .displayPort:
            return "DisplayPort"
        case .other:
            return "External"
        }
    }

    public var symbolName: String {
        switch self {
        case .continuityWired, .continuityWireless:
            return "iphone"
        case .builtIn:
            return "laptopcomputer"
        case .usb, .thunderbolt:
            return "cable.connector"
        case .bluetooth, .bluetoothLE:
            return "airpodspro"
        case .airPlay:
            return "airplayaudio"
        case .virtual, .aggregate:
            return "waveform"
        default:
            return "mic"
        }
    }
}

/// Snapshot metadata for an available macOS CoreAudio input device.
public struct AudioDeviceInfo: Identifiable, Hashable, Sendable {
    public let id: AudioDeviceID
    public let uid: String
    public let name: String
    public let manufacturer: String
    public let transportType: AudioTransportType
    public let hasInput: Bool
    public let hasOutput: Bool
    public let isAlive: Bool
    public let isDefaultInput: Bool

    public init(
        id: AudioDeviceID,
        uid: String,
        name: String,
        manufacturer: String = "",
        transportType: AudioTransportType,
        hasInput: Bool = true,
        hasOutput: Bool = false,
        isAlive: Bool = true,
        isDefaultInput: Bool = false
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.manufacturer = manufacturer
        self.transportType = transportType
        self.hasInput = hasInput
        self.hasOutput = hasOutput
        self.isAlive = isAlive
        self.isDefaultInput = isDefaultInput
    }
}
