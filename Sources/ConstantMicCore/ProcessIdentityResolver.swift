import AppKit
import Darwin
import Foundation

/// Represents another app or system service currently capturing microphone audio.
public struct ActiveMicClient: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let bundleIdentifier: String?
    public let pids: [pid_t]
    public let deviceNames: [String]
    public let isSystemService: Bool
    public let iconPID: pid_t?
    public let iconBundleIdentifier: String?
    public let iconAppPath: String?

    public init(
        id: String,
        displayName: String,
        bundleIdentifier: String?,
        pids: [pid_t],
        deviceNames: [String],
        isSystemService: Bool,
        iconPID: pid_t?,
        iconBundleIdentifier: String?,
        iconAppPath: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.bundleIdentifier = bundleIdentifier
        self.pids = pids
        self.deviceNames = deviceNames
        self.isSystemService = isSystemService
        self.iconPID = iconPID
        self.iconBundleIdentifier = iconBundleIdentifier
        self.iconAppPath = iconAppPath
    }
}

/// Raw CoreAudio process input record before resolution to a user-facing app.
public struct RawAudioProcessInput: Hashable, Sendable {
    public let pid: pid_t
    public let bundleID: String?
    public let deviceNames: [String]

    public init(pid: pid_t, bundleID: String?, deviceNames: [String]) {
        self.pid = pid
        self.bundleID = bundleID
        self.deviceNames = deviceNames
    }
}

/// Minimal metadata about a running OS process, abstracted for unit testing.
public struct ProcessMetadata: Hashable, Sendable {
    public let pid: pid_t
    public let parentPID: pid_t?
    public let localizedName: String?
    public let executableName: String?
    public let executablePath: String?
    public let bundleIdentifier: String?
    public let isRegularGUIApp: Bool

    public init(
        pid: pid_t,
        parentPID: pid_t?,
        localizedName: String?,
        executableName: String?,
        executablePath: String? = nil,
        bundleIdentifier: String?,
        isRegularGUIApp: Bool
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.localizedName = localizedName
        self.executableName = executableName
        self.executablePath = executablePath
        self.bundleIdentifier = bundleIdentifier
        self.isRegularGUIApp = isRegularGUIApp
    }
}

public protocol ProcessLookup: Sendable {
    func metadata(for pid: pid_t) -> ProcessMetadata?
}

/// Live macOS implementation using `NSRunningApplication` and `libproc`.
public struct SystemProcessLookup: ProcessLookup {
    public init() {}

    public func metadata(for pid: pid_t) -> ProcessMetadata? {
        guard pid > 0 else { return nil }

        let runningApp = NSRunningApplication(processIdentifier: pid)
        let parentPID = readParentPID(pid)
        let executableName = readExecutableName(pid)
        let executablePath = readExecutablePath(pid)

        if runningApp == nil && parentPID == nil && executableName == nil && executablePath == nil {
            return nil
        }

        return ProcessMetadata(
            pid: pid,
            parentPID: parentPID,
            localizedName: runningApp?.localizedName,
            executableName: executableName,
            executablePath: executablePath,
            bundleIdentifier: runningApp?.bundleIdentifier,
            isRegularGUIApp: runningApp?.activationPolicy == .regular
        )
    }

    private func readParentPID(_ pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard result == size else { return nil }
        let ppid = pid_t(info.pbi_ppid)
        return ppid > 0 ? ppid : nil
    }

    private func readExecutableName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        if length > 0 {
            let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
            if let name = String(bytes: bytes, encoding: .utf8), !name.isEmpty {
                return name
            }
        }
        return nil
    }

    private func readExecutablePath(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let bytes = buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }
        guard let path = String(bytes: bytes, encoding: .utf8), !path.isEmpty else {
            return nil
        }
        return path
    }
}

/// Resolves raw CoreAudio process objects into clean, deduplicated user-facing apps,
/// excluding ConstantMic itself and attributing helper processes (browsers, Electron,
/// WebKit) back to their owning macOS application.
public struct ProcessIdentityResolver: Sendable {
    private let lookup: any ProcessLookup
    private let maxParentHops: Int

    public init(lookup: any ProcessLookup = SystemProcessLookup(), maxParentHops: Int = 6) {
        self.lookup = lookup
        self.maxParentHops = maxParentHops
    }

    public func resolve(
        inputs: [RawAudioProcessInput],
        excludingPID ownPID: pid_t,
        excludingBundleID ownBundleID: String? = nil
    ) -> [ActiveMicClient] {
        struct GroupingBucket {
            var id: String
            var displayName: String
            var bundleIdentifier: String?
            var pids: Set<pid_t>
            var deviceNames: Set<String>
            var isSystemService: Bool
            var iconPID: pid_t?
            var iconBundleIdentifier: String?
            var iconAppPath: String?
        }

        var buckets: [String: GroupingBucket] = [:]

        for input in inputs {
            guard input.pid != ownPID else { continue }
            if isDescendant(of: ownPID, pid: input.pid) { continue }
            if let ownBundleID, !ownBundleID.isEmpty, input.bundleID == ownBundleID {
                continue
            }

            let resolved = resolveSingle(input)

            if let ownBundleID, !ownBundleID.isEmpty, resolved.bundleIdentifier == ownBundleID {
                continue
            }

            if var existing = buckets[resolved.id] {
                existing.pids.insert(input.pid)
                existing.deviceNames.formUnion(input.deviceNames)
                if existing.iconPID == nil { existing.iconPID = resolved.iconPID }
                if existing.iconBundleIdentifier == nil {
                    existing.iconBundleIdentifier = resolved.iconBundleIdentifier
                }
                if existing.iconAppPath == nil {
                    existing.iconAppPath = resolved.iconAppPath
                }
                buckets[resolved.id] = existing
            } else {
                buckets[resolved.id] = GroupingBucket(
                    id: resolved.id,
                    displayName: resolved.displayName,
                    bundleIdentifier: resolved.bundleIdentifier,
                    pids: [input.pid],
                    deviceNames: Set(input.deviceNames),
                    isSystemService: resolved.isSystemService,
                    iconPID: resolved.iconPID,
                    iconBundleIdentifier: resolved.iconBundleIdentifier,
                    iconAppPath: resolved.iconAppPath
                )
            }
        }

        return buckets.values
            .map { bucket in
                ActiveMicClient(
                    id: bucket.id,
                    displayName: bucket.displayName,
                    bundleIdentifier: bucket.bundleIdentifier,
                    pids: bucket.pids.sorted(),
                    deviceNames: bucket.deviceNames.sorted {
                        $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
                    },
                    isSystemService: bucket.isSystemService,
                    iconPID: bucket.iconPID,
                    iconBundleIdentifier: bucket.iconBundleIdentifier,
                    iconAppPath: bucket.iconAppPath
                )
            }
            .sorted { lhs, rhs in
                if lhs.isSystemService != rhs.isSystemService {
                    return !lhs.isSystemService
                }
                return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            }
    }

    private func isDescendant(of ancestorPID: pid_t, pid: pid_t) -> Bool {
        var current = pid
        var visited: Set<pid_t> = [current]
        for _ in 0..<maxParentHops {
            guard let parent = lookup.metadata(for: current)?.parentPID,
                  parent > 1,
                  visited.insert(parent).inserted else {
                return false
            }
            if parent == ancestorPID {
                return true
            }
            current = parent
        }
        return false
    }

    private struct ResolvedIdentity {
        let id: String
        let displayName: String
        let bundleIdentifier: String?
        let isSystemService: Bool
        let iconPID: pid_t?
        let iconBundleIdentifier: String?
        let iconAppPath: String?
    }

    /// Extracts the outermost enclosing `.app` bundle path from an executable path
    /// (e.g. `/Applications/Foo.app/Contents/Library/LoginItems/Helper.app/Contents/MacOS/Helper`
    /// -> `/Applications/Foo.app`).
    public static func enclosingAppPath(from executablePath: String) -> String? {
        let components = (executablePath as NSString).pathComponents
        var prefix: [String] = []
        for component in components {
            prefix.append(component)
            if component.hasSuffix(".app") {
                return NSString.path(withComponents: prefix)
            }
        }
        return nil
    }

    private func resolveSingle(_ input: RawAudioProcessInput) -> ResolvedIdentity {
        let directMeta = lookup.metadata(for: input.pid)
        let directBundleID = input.bundleID ?? directMeta?.bundleIdentifier
        let enclosingApp = directMeta?.executablePath.flatMap(Self.enclosingAppPath(from:))

        // 1. Check if the process itself or an ancestor is a regular GUI application.
        if let owner = findOwningRegularApp(startingAt: input.pid) {
            let ownerBundleID = owner.bundleIdentifier ?? directBundleID
            let ownerAppPath = owner.executablePath.flatMap(Self.enclosingAppPath(from:)) ?? enclosingApp
            let name = owner.localizedName
                ?? owner.executableName
                ?? ownerBundleID
                ?? "PID \(owner.pid)"
            let id = ownerBundleID ?? "pid:\(owner.pid)"
            return ResolvedIdentity(
                id: id,
                displayName: name,
                bundleIdentifier: ownerBundleID,
                isSystemService: false,
                iconPID: owner.pid,
                iconBundleIdentifier: ownerBundleID,
                iconAppPath: ownerAppPath
            )
        }

        // 2. Check well-known helper/service bundle IDs or executable names.
        if let friendly = knownSystemOrAppIdentity(
            bundleID: directBundleID,
            executableName: directMeta?.executableName ?? directMeta?.localizedName
        ) {
            return friendly
        }

        // 3. If the process lives inside an `.app` bundle (common for menu-bar apps
        // and launchd background audio helpers like SoundDesk), attribute it to that `.app`.
        if let enclosingApp {
            let appBundle = Bundle(path: enclosingApp)
            let bundleID = appBundle?.bundleIdentifier ?? directBundleID
            let bundleDisplayName = (appBundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (appBundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? URL(fileURLWithPath: enclosingApp).deletingPathExtension().lastPathComponent
            let name = cleanHelperDisplayName(bundleDisplayName)
            return ResolvedIdentity(
                id: bundleID ?? "app:\(enclosingApp)",
                displayName: name,
                bundleIdentifier: bundleID,
                isSystemService: false,
                iconPID: input.pid,
                iconBundleIdentifier: bundleID,
                iconAppPath: enclosingApp
            )
        }

        // 4. Check if a known browser/app helper bundle prefix can be trimmed (e.g. com.google.Chrome.helper).
        if let directBundleID, let parentBundleID = stripHelperSuffix(from: directBundleID) {
            return ResolvedIdentity(
                id: parentBundleID,
                displayName: cleanHelperDisplayName(
                    directMeta?.localizedName ?? directMeta?.executableName ?? parentBundleID
                ),
                bundleIdentifier: parentBundleID,
                isSystemService: false,
                iconPID: input.pid,
                iconBundleIdentifier: parentBundleID,
                iconAppPath: nil
            )
        }

        // 5. Fallback to localized name, executable name, bundle ID, or PID.
        let fallbackName = cleanHelperDisplayName(
            directMeta?.localizedName
                ?? directMeta?.executableName
                ?? directBundleID
                ?? "Process \(input.pid)"
        )
        let isAppleDaemon = (directBundleID?.hasPrefix("com.apple.") == true)
            || (directMeta?.isRegularGUIApp == false && directBundleID == nil)
        return ResolvedIdentity(
            id: directBundleID ?? "name:\(fallbackName)",
            displayName: fallbackName,
            bundleIdentifier: directBundleID,
            isSystemService: isAppleDaemon,
            iconPID: input.pid,
            iconBundleIdentifier: directBundleID,
            iconAppPath: nil
        )
    }

    private func findOwningRegularApp(startingAt pid: pid_t) -> ProcessMetadata? {
        var currentPID = pid
        var visited: Set<pid_t> = []
        for _ in 0...maxParentHops {
            guard currentPID > 1, visited.insert(currentPID).inserted else { break }
            guard let meta = lookup.metadata(for: currentPID) else { break }
            if meta.isRegularGUIApp {
                return meta
            }
            guard let parentPID = meta.parentPID, parentPID > 1 else { break }
            currentPID = parentPID
        }
        return nil
    }

    private func knownSystemOrAppIdentity(
        bundleID: String?,
        executableName: String?
    ) -> ResolvedIdentity? {
        let lowerBundle = bundleID?.lowercased() ?? ""
        let lowerExec = executableName?.lowercased() ?? ""

        if lowerBundle.contains("webkit") || lowerExec.contains("webkit") {
            return ResolvedIdentity(
                id: "com.apple.Safari",
                displayName: "Safari / WebKit",
                bundleIdentifier: "com.apple.Safari",
                isSystemService: false,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.Safari",
                iconAppPath: nil
            )
        }

        if lowerExec == "corespeechd"
            || lowerExec == "dictationim"
            || lowerExec == "siri"
            || lowerBundle.contains("dictation")
            || lowerBundle.contains("corespeech")
            || lowerBundle.contains("assistant")
            || lowerBundle.contains("siri")
        {
            return ResolvedIdentity(
                id: "system:dictation-siri",
                displayName: "Dictation / Siri",
                bundleIdentifier: bundleID,
                isSystemService: true,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.Siri",
                iconAppPath: nil
            )
        }

        if lowerExec == "avconferenced"
            || lowerExec == "callservicesd"
            || lowerBundle.contains("facetime")
            || lowerBundle.contains("avconferenced")
        {
            return ResolvedIdentity(
                id: "com.apple.FaceTime",
                displayName: "FaceTime / Call",
                bundleIdentifier: "com.apple.FaceTime",
                isSystemService: false,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.FaceTime",
                iconAppPath: nil
            )
        }

        if lowerBundle == "com.apple.systempreferences"
            || lowerBundle.hasPrefix("com.apple.sound-settings")
            || lowerExec == "sound"
            || lowerExec.contains("systemsettings")
        {
            return ResolvedIdentity(
                id: "com.apple.systempreferences",
                displayName: "System Settings",
                bundleIdentifier: "com.apple.systempreferences",
                isSystemService: false,
                iconPID: nil,
                iconBundleIdentifier: "com.apple.systempreferences",
                iconAppPath: nil
            )
        }

        return nil
    }

    private func stripHelperSuffix(from bundleID: String) -> String? {
        let suffixes = [
            ".helper.renderer",
            ".helper.plugin",
            ".helper.gpu",
            ".helper.audio",
            ".helper",
            ".Helper",
            ".plugin"
        ]
        for suffix in suffixes where bundleID.hasSuffix(suffix) {
            let trimmed = String(bundleID.dropLast(suffix.count))
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }

    private func cleanHelperDisplayName(_ rawName: String) -> String {
        let patterns = [
            " Helper (Audio)",
            " Helper (Renderer)",
            " Helper (GPU)",
            " Helper (Plugin)",
            " Helper"
        ]
        var cleaned = rawName
        for pattern in patterns where cleaned.hasSuffix(pattern) {
            cleaned = String(cleaned.dropLast(pattern.count))
        }
        return cleaned.isEmpty ? rawName : cleaned
    }
}
