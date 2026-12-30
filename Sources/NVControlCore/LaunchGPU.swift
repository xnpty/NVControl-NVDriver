import Foundation
import IOKit
import Metal

/// Registry IDs and enumeration order can change across reboots.
/// Persist stable GPU identity (PCI BDF, IORegistryEntryPath, and NVUUID when present)
/// — NEVER raw `registryID` — and resolve to live `registryID` at launch time.
public struct GPUPreference: Codable, Hashable, Sendable {
    public let name: String
    public let location: String
    public let pciBdf: String?
    public let nvUuid: String?

    public init(name: String, location: String, pciBdf: String? = nil, nvUuid: String? = nil) {
        self.name = name
        self.location = location
        self.pciBdf = pciBdf?.isEmpty == true ? nil : pciBdf
        self.nvUuid = nvUuid?.isEmpty == true ? nil : nvUuid
    }

    public func matches(_ candidate: GPUPreference) -> Bool {
        if let uuid = nvUuid, let candUuid = candidate.nvUuid, !uuid.isEmpty, !candUuid.isEmpty {
            return uuid.caseInsensitiveCompare(candUuid) == .orderedSame
        }
        if !location.isEmpty && !candidate.location.isEmpty && location == candidate.location && name == candidate.name {
            return true
        }
        if let bdf = pciBdf, let candBdf = candidate.pciBdf, !bdf.isEmpty, !candBdf.isEmpty,
           bdf == candBdf && name == candidate.name {
            return true
        }
        return false
    }
}

public enum GPUSelectionError: Error {
    case unavailable, unverified
}

public struct LaunchGPU: Identifiable, Sendable {
    public let id: UInt64
    public let preference: GPUPreference
    public let lowPower: Bool
    public let removable: Bool
    public let unifiedMemory: Bool
    public let workingSet: UInt64
    public let support: DriverSupport
    public let verified: Bool
    public private(set) var vramMiB: Int?
    public private(set) var pciID: String?
    public let isNvidia: Bool

    public init(
        id: UInt64,
        preference: GPUPreference,
        lowPower: Bool,
        removable: Bool,
        unifiedMemory: Bool,
        workingSet: UInt64,
        support: DriverSupport,
        verified: Bool,
        vramMiB: Int? = nil,
        pciID: String? = nil,
        isNvidia: Bool = false
    ) {
        self.id = id
        self.preference = preference
        self.lowPower = lowPower
        self.removable = removable
        self.unifiedMemory = unifiedMemory
        self.workingSet = workingSet
        self.support = support
        self.verified = verified
        self.vramMiB = vramMiB
        self.pciID = pciID
        self.isNvidia = isNvidia
    }

    /// A per-process Metal override must be supported by every pinned adapter.
    public static func commonSupport(_ devices: [LaunchGPU], supportsGpuSelectionPolicy: Bool = false) -> DriverSupport {
        var keys = devices.first?.support.keys ?? []
        for device in devices.dropFirst() { keys.formIntersection(device.support.keys) }
        return DriverSupport(keys: keys, supportsGpuSelectionPolicy: supportsGpuSelectionPolicy)
    }

    public var registryIDHex: String {
        Self.formatHexRegistryID(id)
    }

    public static func formatHexRegistryID(_ id: UInt64) -> String {
        "0x" + String(id, radix: 16)
    }

    /// Formats one or more live Metal `registryID` values as `0x<hex>` comma-separated for `ALLOWED_GPU_IDS`.
    public static func formatAllowedGpuIDs(_ ids: [UInt64]) -> String {
        ids.map(formatHexRegistryID).joined(separator: ",")
    }

    public static func parseAllowedGpuIDs(_ raw: String) -> [UInt64]? {
        let parts = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var ids: [UInt64] = []
        for token in parts {
            let parsed: UInt64?
            if token.hasPrefix("0x") || token.hasPrefix("0X") {
                parsed = UInt64(token.dropFirst(2), radix: 16)
            } else {
                parsed = UInt64(token, radix: 10)
            }
            guard let val = parsed else { return nil }
            ids.append(val)
        }
        return ids
    }

    public static func resolve(_ preference: GPUPreference, in devices: [Self]) throws -> Self {
        // Priority 1: unique NVUUID match
        if let uuid = preference.nvUuid, !uuid.isEmpty {
            let byUuid = devices.filter {
                $0.preference.nvUuid?.caseInsensitiveCompare(uuid) == .orderedSame
            }
            if byUuid.count == 1, let device = byUuid.first, device.id != 0 {
                guard device.verified else { throw GPUSelectionError.unverified }
                return device
            }
            if byUuid.count > 1 { throw GPUSelectionError.unavailable }
        }

        // Priority 2: unique IORegistryEntryPath + name match
        let byLocation = devices.filter {
            $0.preference.location == preference.location && $0.preference.name == preference.name
        }
        if byLocation.count == 1, let device = byLocation.first, device.id != 0 {
            guard device.verified else { throw GPUSelectionError.unverified }
            return device
        }
        if byLocation.count > 1 { throw GPUSelectionError.unavailable }

        // Priority 3: unique PCI BDF + name match (survives ACPI rename / slot path edits)
        if let bdf = preference.pciBdf, !bdf.isEmpty {
            let byBdf = devices.filter {
                $0.preference.pciBdf == bdf && $0.preference.name == preference.name
            }
            if byBdf.count == 1, let device = byBdf.first, device.id != 0 {
                guard device.verified else { throw GPUSelectionError.unverified }
                return device
            }
        }

        throw GPUSelectionError.unavailable
    }

    public static func resolveAll(_ preferences: [GPUPreference], in devices: [Self]) throws -> [Self] {
        var resolved: [Self] = []
        var seen = Set<UInt64>()
        for pref in preferences {
            let target = try resolve(pref, in: devices)
            if seen.insert(target.id).inserted {
                resolved.append(target)
            }
        }
        return resolved
    }

    // Read only the accelerator and its own PCI parent, including for
    // non-NVIDIA devices. Metal's working-set recommendation is not VRAM.
    private static func registryDetails(_ device: MTLDevice) -> (location: String, pciBdf: String?, nvUuid: String?, vramMiB: Int?, pciID: String?) {
        let fallback = "Metal-\(device.location.rawValue)-\(device.locationNumber)"
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(device.registryID))
        guard service != 0 else { return (fallback, nil, nil, nil, nil) }
        defer { IOObjectRelease(service) }
        let path = IORegistryEntryCopyPath(service, kIOServicePlane)?.takeRetainedValue() as String?
        var info = NVDriverGpuInfo()
        var nvUuid: String?
        if let value = IORegistryEntryCreateCFProperty(service, "VRAM,totalMB" as CFString, kCFAllocatorDefault, 0) {
            NVDriverProbe.applyAcceleratorProperties(["VRAM,totalMB": value.takeRetainedValue()], to: &info)
        }
        if let uuidRaw = IORegistryEntryCreateCFProperty(service, "NVUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
            nvUuid = NVDriverProbe.asciiProperty(uuidRaw)
        } else if let nvClass = IORegistryEntryCreateCFProperty(service, "NVCLASS" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
                  let uuidRaw = nvClass["NVUUID"] {
            nvUuid = NVDriverProbe.asciiProperty(uuidRaw)
        }
        var pciBdf: String?
        var parent: io_registry_entry_t = 0
        if IORegistryEntryGetParentEntry(service, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 {
            defer { IOObjectRelease(parent) }
            if IOObjectConformsTo(parent, "IOPCIDevice") != 0 {
                var properties: [String: Any] = [:]
                for key in ["vendor-id", "device-id", "VRAM,totalMB", "pcidebug"] {
                    properties[key] = IORegistryEntryCreateCFProperty(parent, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                }
                NVDriverProbe.applyPciProperties(properties, to: &info)
                pciBdf = info.pcieAddress
            }
            if nvUuid == nil,
               let uuidRaw = IORegistryEntryCreateCFProperty(parent, "NVUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                nvUuid = NVDriverProbe.asciiProperty(uuidRaw)
            }
        }
        let vram = !device.hasUnifiedMemory && info.vramTotalMB > 0 ? info.vramTotalMB : nil
        return (path ?? fallback, pciBdf, nvUuid, vram, info.pciIdString == "—" ? nil : info.pciIdString)
    }

    public static func scan() async -> [Self] {
        let devices = MTLCopyAllDevices()
        guard !devices.isEmpty else { return [] }
        let nvIDs = Set(NVDriverProbe.listDetectedGpus().map(\.entryID))
        // A positive test alone would also succeed on a single-GPU system
        // whose Metal framework ignores ALLOWED_GPU_IDS entirely.
        let filters = await checkFilter(0)
        var results: [Self] = []
        for device in devices {
            guard !Task.isCancelled else { return [] }
            let id = device.registryID
            let isNv = nvIDs.contains(id)
            var support = DriverSupport()
            if isNv {
                let gpu = NVDriverProbe.readGpuHardwareInfo(includeMetal: false, preferredEntryID: id)
                if gpu.registryEntryID == id { support = DriverSupport.detect(gpu: gpu, loaded: []) }
            }
            let details = registryDetails(device)
            let key = GPUPreference(name: device.name, location: details.location, pciBdf: details.pciBdf, nvUuid: details.nvUuid)
            let verified = filters && id != 0 ? await checkFilter(id) : false
            results.append(Self(id: id, preference: key, lowPower: device.isLowPower,
                                removable: device.isRemovable, unifiedMemory: device.hasUnifiedMemory,
                                workingSet: device.recommendedMaxWorkingSetSize, support: support, verified: verified,
                                vramMiB: details.vramMiB, pciID: details.pciID, isNvidia: isNv))
        }
        return results
    }

    // Metal reads its process environment at initialization. Use a separate
    // instance of our executable, without starting the menu or window agent.
    private static func checkFilter(_ id: UInt64) async -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        let formatted = formatHexRegistryID(id)
        let result = await NVDriverProbe.runProcess(executable: "/usr/bin/env",
            arguments: ["ALLOWED_GPU_IDS=\(formatted)", executable.path, "--check-metal-filter"])
        return result.exitCode == 0 && result.stdout == "verified \(formatted)\n"
    }

    public static func checkCurrentProcess() {
        guard let raw = ProcessInfo.processInfo.environment["ALLOWED_GPU_IDS"],
              let requested = parseAllowedGpuIDs(raw),
              requested.count == 1, let id = requested.first else { return }
        let ids = MTLCopyAllDevices().map(\.registryID)
        let primary = MTLCreateSystemDefaultDevice()?.registryID
        if id == 0 ? (ids.isEmpty && primary == nil) : (ids == [id] && primary == id) {
            print("verified \(formatHexRegistryID(id))")
        }
    }
}
