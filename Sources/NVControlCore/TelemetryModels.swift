import Foundation

public enum GpuArchitecture: String, Sendable, Codable {
    case turing = "Turing"
    case ampere = "Ampere"
    case ada = "Ada Lovelace"
    case hopper = "Hopper"
    case blackwell = "Blackwell"
    case unknown = "—"

    // NVDriver publishes NVArch and NVSMVersion separately. Keep the
    // original codes in the hardware report even for an unknown family.
    public static func fromNvArch(_ raw: Int) -> GpuArchitecture {
        switch raw {
        case 0x16: return .turing
        case 0x17: return .ampere
        case 0x18: return .hopper
        case 0x19: return .ada
        case 0x1A, 0x1B: return .blackwell
        default: return .unknown
        }
    }

    public static func fromSmVersion(_ sm: Int) -> GpuArchitecture {
        switch sm {
        case 75: return .turing
        case 80, 86, 87: return .ampere
        case 89: return .ada
        case 90: return .hopper
        case 100, 103, 120, 121: return .blackwell
        default: return .unknown
        }
    }

    static func resolve(archCode: Int, smVersion: Int, chipset: Int) -> Self {
        // NVDriver uses the upper bits of NVChipset as the architecture.
        // Conflicting evidence is left unresolved, never decided by a name.
        let families = [fromNvArch(archCode), fromSmVersion(smVersion),
                        fromNvArch(chipset >> 4)].filter { $0 != .unknown }
        guard let family = families.first, families.allSatisfy({ $0 == family }) else { return .unknown }
        return family
    }

    public var supportsHardwareAV1: Bool {
        switch self {
        case .ampere, .ada, .hopper, .blackwell: return true
        case .turing, .unknown: return false
        }
    }

    public var supportsGDQ: Bool {
        switch self {
        case .ampere, .ada, .hopper, .blackwell: return true
        case .turing, .unknown: return false
        }
    }
}

public enum NVByteFormat {
    public static func binary(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / (1024.0 * 1024.0 * 1024.0)
        if gib >= 1.0 {
            return String(format: "%.2f GiB", gib)
        }
        let mib = Double(bytes) / (1024.0 * 1024.0)
        if mib >= 1.0 {
            return String(format: "%.1f MiB", mib)
        }
        let kib = Double(bytes) / 1024.0
        if kib >= 1.0 {
            return String(format: "%.0f KiB", kib)
        }
        return "\(bytes) B"
    }

    public static func megabytes(_ mb: Double) -> String {
        if mb >= 1024.0 {
            return String(format: "%.2f GiB", mb / 1024.0)
        }
        return String(format: "%.0f MiB", mb)
    }
}

public struct NVDriverGpuInfo: Equatable, Sendable {
    public var registryEntryID: UInt64 = 0
    public var chipName: String = "NVIDIA GPU"
    public var architecture: GpuArchitecture {
        .resolve(archCode: archCode, smVersion: smVersion, chipset: chipset)
    }
    public var archCode: Int = 0
    public var smVersion: Int = 0
    public var chipset: Int = 0
    public var pmcBoot0: UInt32 = 0
    public var tpcCount: Int = 0
    public var rtCoreCount: Int = 0
    public var fragmentInterlockCbuf: Int = 0
    public var vramTotalMB: Int = 0
    public var bar1LengthBytes: UInt64 = 0
    public var bar1StaticBytes: UInt64 = 0
    public var bar1WcRingCapBytes: UInt64 = 0
    public var hasTensorCores: Bool = false
    public var compressionSupported: Bool = false
    public var supportsMetalRaytracing: Bool = false
    public var supportsRasterOrderGroups: Bool = false
    public var supportsMetalFXSpatial: Bool = false
    public var supportsMetalFXTemporal: Bool = false
    public var gspActive: Bool = false
    public var tgpModeActive: Bool = false
    public var displayConnectedMask: UInt32 = 0
    public var classGpfifo: UInt32 = 0
    public var classEng3D: UInt32 = 0
    public var classCompute: UInt32 = 0
    public var classCopy: UInt32 = 0
    public var classNvdec: UInt32 = 0
    public var classNvenc: UInt32 = 0
    public var nvdecEngineCount: Int = 0
    public var nvencEngineCount: Int = 0
    public var videoDecodeMask: UInt32 = 0
    public var videoEncodeMask: UInt32 = 0
    public var metalDetected: Bool = false
    public var metalDeviceName: String = ""
    public var driverDetected: Bool = false
    public var metalPlugin: String?
    public var ioGlBundle: String?
    public var ioDvdBundle: String?
    public var ioGvaCodec: String?
    public var hasZcullInfo = false
    public var reportedTgpMode: Bool?
    public var reportedGsp: Bool?
    public var reportedCompression: Bool?
    public var reportedTensor: Bool?
    public var pciVendorId: UInt16 = 0
    public var pciDeviceId: UInt16 = 0
    public var pcieLinkGen: Int = 0
    public var pcieLinkWidth: Int = 0
    public var pcieAddress: String?
    public var vbiosRevision: String?
    public var backlightBackend: String?
    public var backlightInfo: String?
    public var acpiLookup: String?
    public var pmResumeGen: UInt32?
    public var hevcDecodeProfiles: [Int] = []
    public var hevcMaxDecodeLevel: Int?
    public var hevcEncodeProfiles: [Int] = []
    public var hevcMaxEncodeLevel: Int?
    public var vp9DecodeProfiles: [Int] = []
    public var av1DecodeProfiles: [Int] = []
    public var av1MaxDecodeLevel: Int?
    public var detectedGpuCount: Int = 0

    public init() {}

    public var pciIdString: String {
        guard pciVendorId != 0 && pciDeviceId != 0 else { return "—" }
        return String(format: "%04X:%04X", pciVendorId, pciDeviceId)
    }

    public var pcieLinkString: String? {
        guard pcieLinkGen > 0 && pcieLinkWidth > 0 else { return nil }
        return "Gen\(pcieLinkGen) ×\(pcieLinkWidth)"
    }

    public var isMobileGpu: Bool {
        if tgpModeActive { return true }
        if let bl = backlightBackend, !bl.isEmpty, bl.lowercased() != "none" { return true }
        return false
    }

    public var bar1MB: Int {
        Int(bar1LengthBytes / (1024 * 1024))
    }

    public var isFullReBAR: Bool {
        bar1MB > 0 && vramTotalMB > 0 && bar1MB >= vramTotalMB
    }

    public var smString: String {
        smVersion > 0 ? "SM \(smVersion / 10).\(smVersion % 10)" : "—"
    }

    public var chipsetHex: String {
        chipset > 0 ? String(format: "0x%X", chipset) : "—"
    }

    public var shortName: String {
        chipName
            .replacingOccurrences(of: "NVIDIA GeForce ", with: "")
            .replacingOccurrences(of: "NVIDIA ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct ActiveGpuClient: Identifiable, Equatable, Sendable {
    public let pid: Int32
    public let processName: String
    public let displayName: String
    public let bundleId: String?
    public let appPath: String?
    public let contextCount: Int
    public let queueCount: Int
    public let isUserApp: Bool

    public var id: Int32 { pid }

    public init(
        pid: Int32,
        processName: String,
        displayName: String? = nil,
        bundleId: String? = nil,
        appPath: String? = nil,
        contextCount: Int,
        queueCount: Int,
        isUserApp: Bool = false
    ) {
        self.pid = pid
        self.processName = processName
        self.displayName = displayName ?? processName
        self.bundleId = bundleId
        self.appPath = appPath
        self.contextCount = contextCount
        self.queueCount = queueCount
        self.isUserApp = isUserApp
    }
}

public struct NVDriverTelemetry: Equatable, Sendable {
    public var available: Bool = false
    public var temperatureC: Double?
    public var totalPowerW: Double?
    public var powerLimitW: Double?
    public var fanSpeedPct: Int?
    public var fanSpeedRPM: Int?
    public var powerSourceAC: Bool?
    public var coreClockMHz: Int?
    public var memoryClockMHz: Int?
    public var performanceState: Int?
    public var gpuUtilPct: Int?
    public var memoryUtilPct: Int?
    public var nvdecUtilPct: Int?
    public var nvencUtilPct: Int?
    public var vramUsedBytes: UInt64?
    public var vramFreeBytes: UInt64?
    public var inUseVidMemoryBytes: UInt64 = 0
    public var inUseSysMemoryBytes: UInt64 = 0
    public var gartUsedBytes: UInt64 = 0
    public var gartSizeBytes: UInt64 = 0
    public var gartCacheBytes: UInt64 = 0
    public var textureCount: Int = 0
    public var iosurfaceTextureCount: Int = 0
    public var iosurfaceTextureBytes: UInt64 = 0
    public var gpuSubmissions: UInt64?
    public var channelResetGen: UInt32 = 0
    public var pmResumeGen: UInt32 = 0
    public var recoveryCount: UInt32 = 0
    public var dispPinFail: UInt32 = 0
    public var dispSurfFail: UInt32 = 0
    public var dispEvIncomplete: UInt32 = 0
    public var dispFlipFail: UInt32 = 0
    public var swapUsedMB: Double = 0
    public var swapTotalMB: Double = 0
    public var timestamp: Date = Date()

    public init() {}

    public var pstateLabel: String? {
        performanceState.map { "P\($0)" }
    }

    public var vramTotalBytes: UInt64 {
        guard let vramUsedBytes, let vramFreeBytes else { return 0 }
        let (sum, overflow) = vramUsedBytes.addingReportingOverflow(vramFreeBytes)
        return overflow ? 0 : sum
    }

    public var vramUsedMB: Double {
        Double(vramUsedBytes ?? 0) / (1024.0 * 1024.0)
    }

    public var vramTotalMB: Double {
        Double(vramTotalBytes) / (1024.0 * 1024.0)
    }

    public var vramFraction: Double {
        vramTotalBytes > 0 ? Double(vramUsedBytes ?? 0) / Double(vramTotalBytes) : 0
    }

    public var gartUsedMB: Double {
        Double(gartUsedBytes) / (1024.0 * 1024.0)
    }

    public var gartSizeMB: Double {
        Double(gartSizeBytes) / (1024.0 * 1024.0)
    }

    public var displayErrorTotal: UInt32 {
        dispPinFail + dispSurfFail + dispEvIncomplete + dispFlipFail
    }
}

public struct VideoCodecEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let fourCC: String
    public let direction: String // "Decode" or "Encode"
    public let backend: String   // "Native AppleAVD (NVDEC)", "AppleGVA (NVVADriver)", etc.
    public let supported: Bool
    public let detail: String

    public init(id: String, name: String, fourCC: String, direction: String, backend: String, supported: Bool, detail: String) {
        self.id = id
        self.name = name
        self.fourCC = fourCC
        self.direction = direction
        self.backend = backend
        self.supported = supported
        self.detail = detail
    }
}

public struct VideoCodecMatrix: Equatable, Sendable {
    public var appleAvdPublished: Bool = false
    public var appleAvdPublisher: String = ""
    public var entries: [VideoCodecEntry] = []
    public var lastTestedAt: Date? = nil
    public var av1SessionProbeOk: Bool? = nil
    public var av1SessionProbeDetail: String = ""
    public var h264LtrProbeOk: Bool? = nil
    public var h264LtrProbeDetail: String = ""
    public var hevcEncodeProbeOk: Bool? = nil
    public var hevcEncodeProbeDetail: String = ""

    public init() {}

    public var totalDecodeCount: Int {
        entries.filter { $0.direction == "Decode" }.count
    }

    public var totalEncodeCount: Int {
        entries.filter { $0.direction == "Encode" }.count
    }

    public var hwDecodeCount: Int {
        entries.filter { $0.direction == "Decode" && $0.supported }.count
    }

    public var hwEncodeCount: Int {
        entries.filter { $0.direction == "Encode" && $0.supported }.count
    }
}

public struct LoadedKextInfo: Identifiable, Equatable, Sendable {
    public let bundleId: String
    public let version: String
    public let uuid: String

    public var id: String { bundleId }

    public init(bundleId: String, version: String, uuid: String) {
        self.bundleId = bundleId
        self.version = version
        self.uuid = uuid
    }
}

public enum BundleInstallStatus: String, Equatable, Sendable {
    case matched        // On-disk UUID matches loaded kernel extension
    case installed      // Installed regular bundle / kext
    case symlink        // Active symlink pointing to valid target bundle
    case uuidMismatch   // On-disk kext UUID differs from currently loaded kernel copy
    case notLoaded      // Kext exists on disk but is not loaded in kernel
    case builtIn        // Handled natively inside another loaded kext (e.g. AppleAVD in NVGeForce)
    case optionalAbsent // Optional component not installed on this Mac (not an error)
    case missing        // Required component missing across all macOS search paths
}

public struct BundleHealthInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let exists: Bool
    public let isSymlink: Bool
    public let symlinkTarget: String?
    public let sizeBytes: Int64
    public let modifiedAt: Date?
    public let version: String?
    public let uuid: String?
    public let status: BundleInstallStatus
    public let isOptional: Bool

    public init(
        id: String,
        name: String,
        path: String,
        exists: Bool,
        isSymlink: Bool,
        symlinkTarget: String?,
        sizeBytes: Int64,
        modifiedAt: Date?,
        version: String? = nil,
        uuid: String? = nil,
        status: BundleInstallStatus? = nil,
        isOptional: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.exists = exists
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.sizeBytes = sizeBytes
        self.modifiedAt = modifiedAt
        self.version = version
        self.uuid = uuid
        self.isOptional = isOptional
        if let status {
            self.status = status
        } else if exists {
            self.status = isSymlink ? .symlink : .installed
        } else {
            self.status = isOptional ? .optionalAbsent : .missing
        }
    }
}

public struct ShaderCacheInfo: Equatable, Sendable {
    public var paths: [String] = []
    public var totalBytes: UInt64 = 0
    public var fileCount: Int = 0

    public init() {}

    public var totalMB: Double {
        Double(totalBytes) / (1024.0 * 1024.0)
    }
}

public struct TelemetrySample: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let tempC: Double
    public let powerW: Double
    public let gpuUtil: Double
    public let nvdecUtil: Double
    public let coreClockMHz: Double

    public init(id: UUID = UUID(), timestamp: Date = Date(), tempC: Double, powerW: Double, gpuUtil: Double, nvdecUtil: Double, coreClockMHz: Double) {
        self.id = id
        self.timestamp = timestamp
        self.tempC = tempC
        self.powerW = powerW
        self.gpuUtil = gpuUtil
        self.nvdecUtil = nvdecUtil
        self.coreClockMHz = coreClockMHz
    }
}

public enum MenuBarDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case iconOnly
    case tempOnly
    case tempAndUtil
    case tempAndPower

    public var id: String { rawValue }
}

public enum TelemetryPollMode: String, CaseIterable, Identifiable, Sendable {
    case responsive  // 1.0s foreground, 2.0s background
    case balanced    // 1.5s foreground, 3.0s background
    case onDemand    // 1.5s visible, paused when hidden/occluded (0% idle CPU)

    public var id: String { rawValue }

    public func windowInterval(visible: Bool) -> Duration? {
        switch self {
        case .responsive: return .seconds(visible ? 1 : 2)
        case .balanced: return .milliseconds(visible ? 1_500 : 3_000)
        case .onDemand: return visible ? .milliseconds(1_500) : nil
        }
    }

    public func menuInterval(mode: MenuBarDisplayMode, panelOpen: Bool) -> Duration? {
        if panelOpen { return .seconds(1) }
        guard mode != .iconOnly else { return nil }
        return .seconds(self == .responsive ? 2 : 3)
    }
}

public struct BackupEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let timestamp: Date
    public let path: String
    public let summary: String

    public init(id: String, timestamp: Date, path: String, summary: String) {
        self.id = id
        self.timestamp = timestamp
        self.path = path
        self.summary = summary
    }
}
