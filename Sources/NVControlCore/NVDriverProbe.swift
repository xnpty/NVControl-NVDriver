import AppKit
import CoreMedia
import CoreVideo
import Darwin
import Foundation
import IOKit
import IOKit.kext
import Metal
import MetalFX
import VideoToolbox

public struct ProcessResult: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

public enum NVDriverSystemError: Error, LocalizedError, Sendable {
    case cancelledByUser
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cancelledByUser:
            return "Administrator authorization was cancelled."
        case let .commandFailed(msg):
            return msg
        }
    }
}

public struct DetectedGpuOption: Identifiable, Equatable, Sendable {
    public let entryID: UInt64
    public let name: String
    public let pcieAddress: String?

    public var id: UInt64 { entryID }

    public init(entryID: UInt64, name: String, pcieAddress: String?) {
        self.entryID = entryID
        self.name = name
        self.pcieAddress = pcieAddress
    }
}

public enum NVDriverProbe {
    public static let shaderCacheDirs: [String] = [
        (NSHomeDirectory() as NSString).appendingPathComponent("Library/Caches/com.lzhoang2801.NVMTLDriver")
    ]

    // MARK: - Direct Native IOKit GPU Discovery & Telemetry (Zero Subprocess)

    public static func metalDeviceName(for entryID: UInt64) -> String? {
        guard entryID != 0 else { return nil }
        return MTLCopyAllDevices().first { $0.registryID == entryID }?.name
    }

    public static func listDetectedGpus() -> [DetectedGpuOption] {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVAccelerator"), &iter) == KERN_SUCCESS,
              iter != 0 else { return [] }
        defer { IOObjectRelease(iter) }

        var list: [DetectedGpuOption] = []
        var entry = IOIteratorNext(iter)
        while entry != 0 {
            defer { IOObjectRelease(entry); entry = IOIteratorNext(iter) }
            var eid: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(entry, &eid) == KERN_SUCCESS, eid != 0 else { continue }
            var name = acceleratorName(copyPropertiesDict(entry) ?? [:]) ?? ""
            var pcie: String?
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 {
                defer { IOObjectRelease(parent) }
                if name.isEmpty,
                   let rawModel = IORegistryEntryCreateCFProperty(parent, "model" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                    name = asciiProperty(rawModel) ?? ""
                }
                if let dbg = IORegistryEntryCreateCFProperty(parent, "pcidebug" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                   !dbg.isEmpty {
                    pcie = dbg
                }
            }
            if name.isEmpty { name = "NVIDIA GPU" }
            list.append(DetectedGpuOption(entryID: eid, name: name, pcieAddress: pcie))
        }
        return list
    }

    public static func readGpuHardwareInfo(includeMetal: Bool = true, preferredEntryID: UInt64? = nil) -> NVDriverGpuInfo {
        var info = NVDriverGpuInfo()

        if let best = selectBestAcceleratorEntry(needsStatistics: false, preferredEntryID: preferredEntryID) {
            defer { IOObjectRelease(best.entry) }
            var eid: UInt64 = 0
            if IORegistryEntryGetRegistryEntryID(best.entry, &eid) == KERN_SUCCESS {
                info.registryEntryID = eid
            }
            info.driverDetected = true
            info.detectedGpuCount = best.totalCount
            let props = copyPropertiesDict(best.entry) ?? [:]
            applyAcceleratorProperties(props, to: &info)
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(best.entry, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 {
                defer { IOObjectRelease(parent) }
                if let pProps = copyPropertiesDict(parent) {
                    applyPciProperties(pProps, to: &info)
                }
            }
            if info.vramTotalMB == 0, let stats = props["PerformanceStatistics"] as? [String: Any] {
                // Registry capacity takes precedence. A single memory counter
                // cannot be interpreted as the size of the whole device.
                var tel = NVDriverTelemetry()
                applyPerformanceStatistics(stats, to: &tel)
                info.vramTotalMB = Int(tel.vramTotalBytes / (1024 * 1024))
            }
        }

        if includeMetal, let device = MTLCopyAllDevices().first(where: { $0.registryID == info.registryEntryID }) {
            info.metalDetected = true
            info.metalDeviceName = device.name
            if info.chipName == "NVIDIA GPU" { info.chipName = device.name }
            applyMetalCapabilities(device, to: &info)
        }
        if info.chipName == "NVIDIA GPU", info.pciDeviceId != 0 {
            info.chipName = "NVIDIA GPU (\(info.pciIdString))"
        }
        return info
    }

    public static func applyMetalCapabilities(_ device: MTLDevice, to info: inout NVDriverGpuInfo) {
        info.supportsMetalRaytracing = device.supportsRaytracing
        info.supportsRasterOrderGroups = device.areRasterOrderGroupsSupported
        info.supportsMetalFXSpatial = MTLFXSpatialScalerDescriptor.supportsDevice(device)
        info.supportsMetalFXTemporal = MTLFXTemporalScalerDescriptor.supportsDevice(device)
    }

    public static func probeMetalCapabilities(for entryID: UInt64, into info: inout NVDriverGpuInfo) {
        guard entryID != 0,
              let device = MTLCopyAllDevices().first(where: { $0.registryID == entryID }) else { return }
        info.metalDetected = true
        info.metalDeviceName = device.name
        applyMetalCapabilities(device, to: &info)
    }

    /// Parses `IOUserClientCreator` values of the form `"pid 640, Cloudflare WARP"`.
    public static func parseUserClientCreator(_ raw: String) -> (pid: Int32, name: String)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("pid ") else { return nil }
        let rest = trimmed.dropFirst(4)
        guard let comma = rest.firstIndex(of: ",") else { return nil }
        guard let pid = Int32(rest[..<comma].trimmingCharacters(in: .whitespaces)), pid > 0 else { return nil }
        let name = rest[rest.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        return (pid, name.isEmpty ? "PID \(pid)" : name)
    }

    /// Lightweight Sendable snapshot of a running GUI application captured on MainActor
    /// so background IORegistry active-client scans never read stale AppKit state.
    public struct RunningAppSnapshot: Sendable {
        public let pid: Int32
        public let localizedName: String?
        public let bundleIdentifier: String?
        public let bundlePath: String?
        public let isRegular: Bool

        public init(pid: Int32, localizedName: String?, bundleIdentifier: String?, bundlePath: String?, isRegular: Bool) {
            self.pid = pid
            self.localizedName = localizedName
            self.bundleIdentifier = bundleIdentifier
            self.bundlePath = bundlePath
            self.isRegular = isRegular
        }

        @MainActor
        public static func captureCurrent() -> [RunningAppSnapshot] {
            NSWorkspace.shared.runningApplications.map { app in
                RunningAppSnapshot(
                    pid: app.processIdentifier,
                    localizedName: app.localizedName,
                    bundleIdentifier: app.bundleIdentifier,
                    bundlePath: app.bundleURL?.standardizedFileURL.path,
                    isRegular: app.activationPolicy == .regular
                )
            }
        }
    }

    /// Inspects child user-client entries under `NVAccelerator` (`IOUserClientCreator`) to list
    /// PIDs and apps currently holding NVIDIA GPU contexts.
    public static func readActiveGpuClients(
        preferredEntryID: UInt64? = nil,
        runningApps: [RunningAppSnapshot]? = nil
    ) -> [ActiveGpuClient] {
        guard let best = selectBestAcceleratorEntry(needsStatistics: false, preferredEntryID: preferredEntryID) else {
            return []
        }
        defer { IOObjectRelease(best.entry) }

        var childIter: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(best.entry, kIOServicePlane, &childIter) == KERN_SUCCESS,
              childIter != 0 else { return [] }
        defer { IOObjectRelease(childIter) }

        struct Bucket {
            var rawName: String
            var contextCount: Int = 0
            var queueCount: Int = 0
        }

        var buckets: [Int32: Bucket] = [:]
        var child = IOIteratorNext(childIter)
        while child != 0 {
            defer { IOObjectRelease(child); child = IOIteratorNext(childIter) }
            guard let creator = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                  let parsed = parseUserClientCreator(creator) else {
                continue
            }
            let isQueue = IOObjectConformsTo(child, "NVCommandQueue") != 0
                || IOObjectConformsTo(child, "IOAccelCommandQueue") != 0
            var b = buckets[parsed.pid] ?? Bucket(rawName: parsed.name)
            b.contextCount += 1
            if isQueue { b.queueCount += 1 }
            buckets[parsed.pid] = b
        }

        let snapshots: [RunningAppSnapshot] = runningApps ?? NSWorkspace.shared.runningApplications.map { app in
            RunningAppSnapshot(
                pid: app.processIdentifier,
                localizedName: app.localizedName,
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: app.bundleURL?.standardizedFileURL.path,
                isRegular: app.activationPolicy == .regular
            )
        }
        let runningByPid: [Int32: RunningAppSnapshot] = Dictionary(
            snapshots.map { ($0.pid, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let runningByBundlePath: [String: RunningAppSnapshot] = Dictionary(
            snapshots.compactMap { app -> (String, RunningAppSnapshot)? in
                guard let path = app.bundlePath else { return nil }
                return (path, app)
            },
            uniquingKeysWith: { first, second in
                first.isRegular ? first : second
            }
        )

        func executablePath(for pid: Int32) -> String? {
            var buf = [UInt8](repeating: 0, count: 4096)
            let len = buf.withUnsafeMutableBytes { raw -> Int32 in
                guard let base = raw.baseAddress else { return 0 }
                return proc_pidpath(pid, base, UInt32(raw.count))
            }
            guard len > 0 else { return nil }
            return String(decoding: buf[..<Int(len)], as: UTF8.self)
        }

        /// Walks up from e.g. `/Applications/Microsoft Edge.app/Contents/Frameworks/.../Helper (GPU).app/Contents/MacOS/...`
        /// to the outermost user `.app` bundle `/Applications/Microsoft Edge.app`.
        func enclosingTopLevelAppPath(for path: String) -> String? {
            let comps = (path as NSString).pathComponents
            var built = ""
            for c in comps {
                if c == "/" {
                    built = "/"
                } else {
                    built = built == "/" ? "/\(c)" : "\(built)/\(c)"
                }
                if c.hasSuffix(".app") {
                    return built
                }
            }
            return nil
        }

        func isSystemPath(_ path: String) -> Bool {
            path.hasPrefix("/System/Library/")
                || path.hasPrefix("/usr/libexec/")
                || path.hasPrefix("/usr/sbin/")
                || path.hasPrefix("/sbin/")
                || path.hasPrefix("/Library/Apple/")
        }

        // Group helper GPU processes (Electron/Chromium/WebKit/App helpers) cleanly under their parent .app!
        struct ResolvedEntry {
            var pid: Int32
            var processName: String
            var displayName: String
            var bundleId: String?
            var appPath: String?
            var contextCount: Int
            var queueCount: Int
            var isUserApp: Bool
            var preferThisPid: Bool
        }

        var groupedByAppPath: [String: ResolvedEntry] = [:]
        var standaloneEntries: [ResolvedEntry] = []

        // Iterate deterministically by PID so helper-only apps keep a stable identity across polls.
        for pid in buckets.keys.sorted() {
            guard let b = buckets[pid] else { continue }
            let directApp = runningByPid[pid]
            let execPath = executablePath(for: pid)
            let directBundlePath = directApp?.bundlePath
            let topAppPath = directBundlePath.flatMap { enclosingTopLevelAppPath(for: $0) }
                ?? execPath.flatMap { enclosingTopLevelAppPath(for: $0) }
            let resolvedApp = (topAppPath.flatMap { runningByBundlePath[$0] }) ?? directApp

            var displayName = resolvedApp?.localizedName?.isEmpty == false ? resolvedApp!.localizedName! : b.rawName
            var bundleId = resolvedApp?.bundleIdentifier
            if let appPath = topAppPath, (bundleId == nil || displayName == b.rawName) {
                if let bundle = Bundle(path: appPath) {
                    if bundleId == nil { bundleId = bundle.bundleIdentifier }
                    if let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String),
                       !name.isEmpty {
                        displayName = name
                    }
                }
            }

            let isUserApp: Bool = {
                let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
                if resolvedApp?.isRegular == true { return true }
                if let appPath = topAppPath {
                    if isSystemPath(appPath) { return false }
                    if appPath.hasPrefix("/Applications/")
                        || appPath.hasPrefix("/System/Applications/")
                        || appPath.hasPrefix(home)
                        || appPath.hasPrefix("/Volumes/") {
                        return true
                    }
                }
                if let execPath, !isSystemPath(execPath) {
                    let base = URL(fileURLWithPath: execPath).lastPathComponent.lowercased()
                    if base == "java" || base.hasPrefix("wine") || execPath.hasPrefix(home) || execPath.hasPrefix("/Applications/") {
                        return true
                    }
                }
                return false
            }()

            let isPrimaryProcess = (directApp?.isRegular == true)
                || (directBundlePath != nil && directBundlePath == topAppPath)
            let canonicalPid: Int32 = {
                if let resolvedApp, resolvedApp.pid > 0, resolvedApp.bundlePath == topAppPath {
                    return resolvedApp.pid
                }
                return pid
            }()

            if let appPath = topAppPath, isUserApp {
                if var existing = groupedByAppPath[appPath] {
                    existing.contextCount += b.contextCount
                    existing.queueCount += b.queueCount
                    if isPrimaryProcess && !existing.preferThisPid {
                        existing.pid = canonicalPid
                        existing.processName = b.rawName
                        existing.preferThisPid = true
                    }
                    groupedByAppPath[appPath] = existing
                } else {
                    groupedByAppPath[appPath] = ResolvedEntry(
                        pid: canonicalPid,
                        processName: b.rawName,
                        displayName: displayName,
                        bundleId: bundleId,
                        appPath: appPath,
                        contextCount: b.contextCount,
                        queueCount: b.queueCount,
                        isUserApp: true,
                        preferThisPid: isPrimaryProcess || canonicalPid != pid
                    )
                }
            } else {
                standaloneEntries.append(ResolvedEntry(
                    pid: pid,
                    processName: b.rawName,
                    displayName: displayName,
                    bundleId: bundleId,
                    appPath: topAppPath,
                    contextCount: b.contextCount,
                    queueCount: b.queueCount,
                    isUserApp: isUserApp,
                    preferThisPid: isPrimaryProcess
                ))
            }
        }

        var clients: [ActiveGpuClient] = []
        clients.reserveCapacity(groupedByAppPath.count + standaloneEntries.count)
        for e in groupedByAppPath.values {
            clients.append(ActiveGpuClient(
                pid: e.pid,
                processName: e.processName,
                displayName: e.displayName,
                bundleId: e.bundleId,
                appPath: e.appPath,
                contextCount: e.contextCount,
                queueCount: e.queueCount,
                isUserApp: e.isUserApp
            ))
        }
        for e in standaloneEntries {
            clients.append(ActiveGpuClient(
                pid: e.pid,
                processName: e.processName,
                displayName: e.displayName,
                bundleId: e.bundleId,
                appPath: e.appPath,
                contextCount: e.contextCount,
                queueCount: e.queueCount,
                isUserApp: e.isUserApp
            ))
        }

        return clients.sorted { lhs, rhs in
            if lhs.isUserApp != rhs.isUserApp { return lhs.isUserApp && !rhs.isUserApp }
            if lhs.queueCount != rhs.queueCount { return lhs.queueCount > rhs.queueCount }
            if lhs.contextCount != rhs.contextCount { return lhs.contextCount > rhs.contextCount }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private static func acceleratorName(_ properties: [String: Any]) -> String? {
        let nested = properties["NVCLASS"] as? [String: Any]
        for value in [properties["NVChipName"], nested?["NVChipName"]] {
            if let name = asciiProperty(value), !name.isEmpty { return name }
        }
        return nil
    }

    static func isInternalNotebookDevice(_ entryID: UInt64) -> Bool {
        guard let device = MTLCopyAllDevices().first(where: { $0.registryID == entryID }),
              !device.isRemovable, device.location != .external else { return false }
        // Match the battery check in NVRMOpen's syncNotebookTgp path.
        let power = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMPowerSource"))
        guard power != 0 else { return false }
        defer { IOObjectRelease(power) }
        return IORegistryEntryCreateCFProperty(power, "BatteryInstalled" as CFString,
                                               kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool == true
    }

    public static func applyAcceleratorProperties(_ properties: [String: Any], to info: inout NVDriverGpuInfo) {
        // Some driver builds publish fields inside NVCLASS. Prefer live top-level values.
        let nested = properties["NVCLASS"] as? [String: Any] ?? [:]
        let props = nested.merging(properties) { _, direct in direct }
        if let name = acceleratorName(properties) { info.chipName = name }
        if let arch = intValue(props["NVArch"]) { info.archCode = arch }
        if let sm = intValue(props["NVSMVersion"]) { info.smVersion = sm }
        if let cs = intValue(props["NVChipset"]) { info.chipset = cs }
        if let boot0 = uint64Value(props["NVPMCBoot0"]) { info.pmcBoot0 = UInt32(truncatingIfNeeded: boot0) }
        if let tpc = intValue(props["NVTPCCount"]) { info.tpcCount = tpc }
        if let rtCores = intValue(props["NVRTCoreCount"]) { info.rtCoreCount = rtCores }
        if let interlock = intValue(props["NVFragmentInterlockCbuf"]) { info.fragmentInterlockCbuf = interlock }
        if let vramMB = intValue(props["VRAM,totalMB"]), vramMB > 0 { info.vramTotalMB = vramMB }
        if let bar1 = uint64Value(props["NVBar1Length"]) { info.bar1LengthBytes = bar1 }
        if let bar1Static = uint64Value(props["NVBar1StaticBytes"]) { info.bar1StaticBytes = bar1Static }
        if let wcCap = uint64Value(props["NVBar1WcRingCap"]) { info.bar1WcRingCapBytes = wcCap }
        info.metalPlugin = props["MetalPluginName"] as? String
        info.ioGlBundle = props["IOGLBundleName"] as? String
        info.ioDvdBundle = props["IODVDBundleName"] as? String
        info.ioGvaCodec = props["IOGVACodec"] as? String
        info.hasZcullInfo = (props["NVZcullInfo"] as? Data)?.count ?? 0 >= 40
        if let tc = props["NVHasTensorCores"] as? Bool { info.hasTensorCores = tc; info.reportedTensor = tc }
        if let comp = props["NVCompressionSupported"] as? Bool { info.compressionSupported = comp; info.reportedCompression = comp }
        if let gpfifo = uint64Value(props["NVClassGpfifo"]) { info.classGpfifo = UInt32(truncatingIfNeeded: gpfifo) }
        if let eng3d = uint64Value(props["NVClassEng3D"]) { info.classEng3D = UInt32(truncatingIfNeeded: eng3d) }
        if let compute = uint64Value(props["NVClassCompute"]) { info.classCompute = UInt32(truncatingIfNeeded: compute) }
        if let copy = uint64Value(props["NVClassCopy"]) { info.classCopy = UInt32(truncatingIfNeeded: copy) }
        if let nvdec = uint64Value(props["NVClassNvdec"]) { info.classNvdec = UInt32(truncatingIfNeeded: nvdec) }
        if let nvenc = uint64Value(props["NVClassNvenc"]) { info.classNvenc = UInt32(truncatingIfNeeded: nvenc) }
        if let ndCnt = intValue(props["NVNvdecEngineCount"]) { info.nvdecEngineCount = ndCnt }
        if let neCnt = intValue(props["NVNvencEngineCount"]) { info.nvencEngineCount = neCnt }
        if let dMask = uint64Value(props["NVVideoDecodeMask"]) { info.videoDecodeMask = UInt32(truncatingIfNeeded: dMask) }
        if let eMask = uint64Value(props["NVVideoEncodeMask"]) { info.videoEncodeMask = UInt32(truncatingIfNeeded: eMask) }
        if let pmGen = uint64Value(props["NVPMResumeGen"]) { info.pmResumeGen = UInt32(truncatingIfNeeded: pmGen) }

        if let hevcDec = props["IOGVAHEVCDecodeCapabilities"] as? [String: Any] {
            info.hevcDecodeProfiles = intArray(hevcDec["VTSupportedProfileArray"])
            info.hevcMaxDecodeLevel = maxProfileLevel(hevcDec, key: "VTMaxDecodeLevel")
        }
        if let hevcEnc = props["IOGVAHEVCEncodeCapabilities"] as? [String: Any] {
            info.hevcEncodeProfiles = intArray(hevcEnc["VTSupportedProfileArray"])
            info.hevcMaxEncodeLevel = maxProfileLevel(hevcEnc, key: "VTMaxEncodeLevel")
        }
        if let vp9Dec = props["IOGVAVP9DecodeCapabilities"] as? [String: Any] {
            info.vp9DecodeProfiles = intArray(vp9Dec["VTSupportedProfileArray"])
        }
        if let av1Dec = props["NVVideoAV1DecodeCapabilities"] as? [String: Any] {
            info.av1DecodeProfiles = intArray(av1Dec["VTSupportedProfileArray"])
            info.av1MaxDecodeLevel = maxProfileLevel(av1Dec, key: "VTMaxDecodeLevel")
        }
    }

    public static func applyPciProperties(_ props: [String: Any], to info: inout NVDriverGpuInfo) {
        if let gsp = props["NVRMGspActive"] as? Bool { info.gspActive = gsp; info.reportedGsp = gsp }
        if let tgp = props["NVTgpModeActive"] as? Bool { info.tgpModeActive = tgp; info.reportedTgpMode = tgp }
        if let mask = uint64Value(props["NVDisplayConnectedMask"]) {
            info.displayConnectedMask = UInt32(truncatingIfNeeded: mask)
        }
        if info.bar1LengthBytes == 0, let bar1MB = uint64Value(props["NVRMBar1SizeMiB"]) {
            info.bar1LengthBytes = bar1MB * 1024 * 1024
        }
        if info.bar1StaticBytes == 0, let bar1Static = uint64Value(props["NVBar1StaticBytes"]) {
            info.bar1StaticBytes = bar1Static
        }
        if info.vramTotalMB == 0, let vramMB = intValue(props["VRAM,totalMB"]), vramMB > 0 {
            info.vramTotalMB = vramMB
        }
        if let rom = asciiProperty(props["rom-revision"]), !rom.isEmpty {
            info.vbiosRevision = rom
        }
        if let dbg = props["pcidebug"] as? String, !dbg.isEmpty {
            info.pcieAddress = dbg
        }
        if let bl = props["NVBacklightBackend"] as? String, !bl.isEmpty {
            info.backlightBackend = bl
        }
        if let blInfo = props["NVBacklightInfo"] as? String, !blInfo.isEmpty {
            info.backlightInfo = blInfo
        }
        if let acpi = props["NVAcpiLookup"] as? String, !acpi.isEmpty {
            info.acpiLookup = acpi
        }
        if let vData = props["vendor-id"] as? Data, vData.count >= 2 {
            info.pciVendorId = UInt16(vData[0]) | (UInt16(vData[1]) << 8)
        } else if let vInt = uint64Value(props["vendor-id"]) {
            info.pciVendorId = UInt16(truncatingIfNeeded: vInt)
        }
        if let dData = props["device-id"] as? Data, dData.count >= 2 {
            info.pciDeviceId = UInt16(dData[0]) | (UInt16(dData[1]) << 8)
        } else if let dInt = uint64Value(props["device-id"]) {
            info.pciDeviceId = UInt16(truncatingIfNeeded: dInt)
        }
        if let linkStatus = uint64Value(props["IOPCIExpressLinkStatus"]) {
            let speed = Int(linkStatus & 0xF)
            let width = Int((linkStatus >> 4) & 0x3F)
            if speed >= 1 && speed <= 6 && width >= 1 && width <= 32 {
                info.pcieLinkGen = speed
                info.pcieLinkWidth = width
            }
        }
        if info.chipName == "NVIDIA GPU" || info.chipName.isEmpty {
            if let modelStr = asciiProperty(props["model"]), !modelStr.isEmpty {
                info.chipName = modelStr
            }
        }
    }

    public static func readLiveTelemetry(preferredEntryID: UInt64? = nil) -> NVDriverTelemetry {
        var tel = NVDriverTelemetry()
        tel.timestamp = Date()

        if let best = selectBestAcceleratorEntry(needsStatistics: true, preferredEntryID: preferredEntryID) {
            defer { IOObjectRelease(best.entry) }
            if let resetGen = IORegistryEntryCreateCFProperty(best.entry, "NVChannelResetGen" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
               let val = uint64Value(resetGen) {
                tel.channelResetGen = UInt32(truncatingIfNeeded: val)
            }
            if let pmGen = IORegistryEntryCreateCFProperty(best.entry, "NVPMResumeGen" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
               let val = uint64Value(pmGen) {
                tel.pmResumeGen = UInt32(truncatingIfNeeded: val)
            }
            if let agc = IORegistryEntryCreateCFProperty(best.entry, "AGCInfo" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any],
               let subs = uint64Value(agc["fSubmissionsSinceLastCheck"]) {
                tel.gpuSubmissions = subs
            }
            if let stats = best.statistics {
                applyPerformanceStatistics(stats, to: &tel)
            }
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            tel.swapUsedMB = Double(swap.xsu_used) / (1024.0 * 1024.0)
            tel.swapTotalMB = Double(swap.xsu_total) / (1024.0 * 1024.0)
        }
        return tel
    }

    public static func applyPerformanceStatistics(_ stats: [String: Any], to tel: inout NVDriverTelemetry) {
        if let t = doubleValue(stats["Temperature(C)"]) {
            tel.temperatureC = t
            tel.available = true
        }
        if let mw = doubleValue(stats["Total Power(mW)"]), mw > 0 {
            tel.totalPowerW = mw / 1000.0
            tel.available = true
        }
        if let lim = doubleValue(stats["Power Limit(mW)"]), lim > 0 {
            tel.powerLimitW = lim / 1000.0
        }
        if let fanPct = intValue(stats["Fan Speed(%)"]), (0...100).contains(fanPct) {
            tel.fanSpeedPct = fanPct
        }
        if let fanRpm = intValue(stats["Fan Speed(RPM)"]), fanRpm >= 0 {
            tel.fanSpeedRPM = fanRpm
        }
        if let ac = intValue(stats["PowerSourceAC"]) {
            tel.powerSourceAC = (ac != 0)
        }
        if let clk = intValue(stats["Core Clock(MHz)"]), clk > 0 {
            tel.coreClockMHz = clk
            tel.available = true
        }
        if let mclk = intValue(stats["Memory Clock(MHz)"]), mclk > 0 {
            tel.memoryClockMHz = mclk
        }
        if let ps = intValue(stats["Performance State"]) {
            tel.performanceState = ps
        }
        if let u = intValue(stats["Device Utilization %"]) {
            tel.gpuUtilPct = u
            tel.available = true
        }
        if let mu = intValue(stats["Memory Utilization %"]) { tel.memoryUtilPct = mu }
        if let dec = intValue(stats["NVDEC Utilization %"]) { tel.nvdecUtilPct = dec }
        if let enc = intValue(stats["NVENC Utilization %"]) { tel.nvencUtilPct = enc }
        tel.vramUsedBytes = uint64Value(stats["vramUsedBytes"])
        tel.vramFreeBytes = uint64Value(stats["vramFreeBytes"])
        if tel.vramUsedBytes != nil { tel.available = true }
        if let inUse = uint64Value(stats["inUseVidMemoryBytes"]) { tel.inUseVidMemoryBytes = inUse }
        if let inUseSys = uint64Value(stats["inUseSysMemoryBytes"]) { tel.inUseSysMemoryBytes = inUseSys }
        if let gUsed = uint64Value(stats["gartUsedBytes"]) { tel.gartUsedBytes = gUsed }
        if let gSize = uint64Value(stats["gartSizeBytes"]) { tel.gartSizeBytes = gSize }
        if let gCache = uint64Value(stats["gartCacheBytes"]) { tel.gartCacheBytes = gCache }
        if let tc = intValue(stats["textureCount"]) { tel.textureCount = tc }
        if let ic = intValue(stats["iosurfaceTextureCreationCount"]) { tel.iosurfaceTextureCount = ic }
        if let ib = uint64Value(stats["iosurfaceTextureCreationBytes"]) { tel.iosurfaceTextureBytes = ib }
        if let rc = uint64Value(stats["recoveryCount"]) { tel.recoveryCount = UInt32(truncatingIfNeeded: rc) }
        if let v = uint64Value(stats["nvDispPinFail"]) { tel.dispPinFail = UInt32(truncatingIfNeeded: v) }
        if let v = uint64Value(stats["nvDispSurfFail"]) { tel.dispSurfFail = UInt32(truncatingIfNeeded: v) }
        if let v = uint64Value(stats["nvDispEvIncomplete"]) { tel.dispEvIncomplete = UInt32(truncatingIfNeeded: v) }
        if let v = uint64Value(stats["nvDispFlipFail"]) { tel.dispFlipFail = UInt32(truncatingIfNeeded: v) }
    }

    // MARK: - Live VideoToolbox Hardware Codec Matrix & Self-Test

    /// The menu bar badge only indicates registry publication. Avoid loading
    /// the VideoToolbox decoder and encoder lists just to show that badge.
    private static func nvAVDPublisher() -> Bool {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleAVD"))
        guard entry != 0 else { return false }
        defer { IOObjectRelease(entry) }
        let props = copyPropertiesDict(entry)
        return (props?["IOPersonalityPublisher"] as? String ?? props?["CFBundleIdentifier"] as? String) == "com.lzhoang2801.NVGeForce"
    }

    public static func isAppleAVDPublished() -> Bool {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleAVD"))
        guard entry != 0 else { return false }
        IOObjectRelease(entry)
        return true
    }

    public static func readVideoCodecMatrix(gpu: NVDriverGpuInfo) -> VideoCodecMatrix {
        var matrix = VideoCodecMatrix()

        // Check AppleAVD publication in IORegistry
        var iter: io_iterator_t = 0
        if IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleAVD"), &iter) == KERN_SUCCESS,
           iter != 0 {
            defer { IOObjectRelease(iter) }
            if case let entry = IOIteratorNext(iter), entry != 0 {
                defer { IOObjectRelease(entry) }
                matrix.appleAvdPublished = true
                if let props = copyPropertiesDict(entry) {
                    if let pub = props["IOPersonalityPublisher"] as? String {
                        matrix.appleAvdPublisher = pub
                    } else if let bid = props["CFBundleIdentifier"] as? String {
                        matrix.appleAvdPublisher = bid
                    } else {
                        matrix.appleAvdPublisher = "AppleAVD"
                    }
                }
            }
        }

        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        let h264Dec = VTIsHardwareDecodeSupported(kCMVideoCodecType_H264)
        let hevcDec = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        let vp9Dec = VTIsHardwareDecodeSupported(kCMVideoCodecType_VP9)
        let av1Dec = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)

        // VideoToolbox reports system-wide support. Attribute an encoder
        // to the selected GPU only when VT provides the matching registry ID.
        var encListCF: CFArray?
        let status = VTCopyVideoEncoderList(nil, &encListCF)
        let encoders = status == noErr ? encListCF as? [[String: Any]] : nil
        func decode(_ id: String, _ name: String, _ code: String, _ hw: Bool) -> VideoCodecEntry {
            VideoCodecEntry(id: "dec-" + id, name: name, fourCC: code, direction: "Decode",
                            backend: "VideoToolbox", supported: hw, detail: "macOS")
        }
        func encode(_ id: String, _ name: String, _ code: String, _ type: CMVideoCodecType) -> VideoCodecEntry {
            let match = hardwareEncoder(for: type, entryID: gpu.registryEntryID, in: encoders ?? [])
            return VideoCodecEntry(id: "enc-" + id, name: name, fourCC: code, direction: "Encode",
                                   backend: match?.name ?? "VideoToolbox", supported: match != nil,
                                   detail: match?.selected == true ? gpu.chipName : "macOS")
        }
        matrix.entries = [
            decode("av1", "AV1", "av01", av1Dec),
            decode("hevc", "HEVC / H.265", "hvc1", hevcDec),
            decode("vp9", "VP9", "vp09", vp9Dec),
            decode("h264", "H.264 / AVC", "avc1", h264Dec),
            encode("hevc", "HEVC / H.265", "hvc1", kCMVideoCodecType_HEVC),
            encode("h264", "H.264 / AVC", "avc1", kCMVideoCodecType_H264)
        ]
        matrix.lastTestedAt = Date()
        return matrix
    }

    static func hardwareEncoder(for type: CMVideoCodecType, entryID: UInt64,
                                in list: [[String: Any]]) -> (name: String, selected: Bool)? {
        var other: String?
        for item in list {
            guard item[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool == true,
                  uint64Value(item[kVTVideoEncoderList_CodecType as String]) == UInt64(type) else { continue }
            let name = item[kVTVideoEncoderList_EncoderName as String] as? String ?? "VideoToolbox"
            if entryID != 0, uint64Value(item[kVTVideoEncoderList_GPURegistryID as String]) == entryID {
                return (name, true)
            }
            other = other ?? name
        }
        return other.map { ($0, false) }
    }

    /// A session creation test does not identify the GPU or decode any frames.
    public static func probeLiveAV1HardwareSession() -> (ok: Bool, detail: String) {
        guard VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) else {
            return (false, "VTIsHardwareDecodeSupported('av01') == 0")
        }
        // Minimal valid AV1 Sequence Header OBU (Main Profile, 8-bit 4:2:0, 1920x1080) inside av1C box.
        let av1cBytes: [UInt8] = [
            0x81, 0x08, 0x0C, 0x00,
            0x0A, 0x0B, 0x00, 0x00, 0x00, 0x42, 0xAB, 0xBF, 0xC3, 0x77, 0x6B, 0xE4, 0x01
        ]
        let av1cData = Data(av1cBytes) as CFData
        let atoms: CFDictionary = ["av1C": av1cData] as CFDictionary
        let exts: CFDictionary = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: atoms
        ] as CFDictionary

        var fmt: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: kCMVideoCodecType_AV1,
            width: 1920,
            height: 1080,
            extensions: exts,
            formatDescriptionOut: &fmt
        )
        guard fmtStatus == noErr, let fmt else {
            return (false, "CMVideoFormatDescriptionCreate failed (\(fmtStatus))")
        }

        let spec: CFDictionary = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: kCFBooleanTrue!
        ] as CFDictionary
        let dstAttrs: CFDictionary = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
        ] as CFDictionary

        var session: VTDecompressionSession?
        let st = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: fmt,
            decoderSpecification: spec,
            imageBufferAttributes: dstAttrs,
            outputCallback: nil,
            decompressionSessionOut: &session
        )
        guard st == noErr, let session else {
            return (false, "VTDecompressionSessionCreate failed (\(st))")
        }
        var rawVal: Unmanaged<CFTypeRef>?
        let propStatus = withUnsafeMutablePointer(to: &rawVal) { ptr in
            VTSessionCopyProperty(
                session,
                key: kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,
                allocator: kCFAllocatorDefault,
                valueOut: ptr
            )
        }
        defer { VTDecompressionSessionInvalidate(session) }
        let isHw: Bool
        if propStatus == noErr, let cfVal = rawVal?.takeRetainedValue() {
            isHw = (cfVal as? Bool) ?? CFEqual(cfVal, kCFBooleanTrue)
        } else {
            return (false, "Hardware session status unknown (\(propStatus))")
        }
        return (isHw, isHw ? "1920×1080 HW Session OK (UsingHardwareAcceleratedVideoDecoder = 1)" : "Session fell back to software")
    }

    private final class VTProbeBox<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Minimal H.264 RBSP reader used solely to locate and flip `long_term_reference_flag` (0 -> 1)
    /// on a freshly encoded 64×64 IDR frame for live hardware AirPlay LTR decode verification.
    private static func flipH264IdrLongTermFlag(
        nal: [UInt8], log2MaxFrame: Int, pocType: Int, log2MaxPoc: Int, bottomPocPresent: Bool
    ) -> [UInt8]? {
        guard nal.count > 4, (nal[0] & 0x1F) == 5 else { return nil }
        var rbsp: [UInt8] = []
        var rbspToNal: [Int] = []
        rbsp.reserveCapacity(nal.count)
        rbspToNal.reserveCapacity(nal.count)
        var i = 1
        while i < nal.count {
            if i >= 3, nal[i] == 3, nal[i - 1] == 0, nal[i - 2] == 0 {
                i += 1
                continue
            }
            rbsp.append(nal[i])
            rbspToNal.append(i)
            i += 1
        }
        var bit = 0
        func getBit() -> Int? {
            let byteIdx = bit / 8
            guard byteIdx < rbsp.count else { return nil }
            let val = Int((rbsp[byteIdx] >> (7 - (bit & 7))) & 1)
            bit += 1
            return val
        }
        func getBits(_ n: Int) -> Int? {
            var v = 0
            for _ in 0..<n {
                guard let b = getBit() else { return nil }
                v = (v << 1) | b
            }
            return v
        }
        func ue() -> Int? {
            var zeros = 0
            while let b = getBit(), b == 0 {
                zeros += 1
                if zeros > 30 { return nil }
            }
            guard zeros > 0 else { return 0 }
            guard let tail = getBits(zeros) else { return nil }
            return ((1 << zeros) - 1) + tail
        }
        func se() -> Int? {
            guard let u = ue() else { return nil }
            return (u & 1) != 0 ? (u + 1) / 2 : -(u / 2)
        }
        guard ue() != nil,                    // first_mb_in_slice
              let sliceType = ue(),           // slice_type
              (sliceType % 5) == 2,           // I slice
              ue() != nil,                    // pic_parameter_set_id
              getBits(log2MaxFrame) != nil,   // frame_num
              ue() != nil                     // idr_pic_id
        else { return nil }
        if pocType == 0 {
            guard getBits(log2MaxPoc) != nil else { return nil }
            if bottomPocPresent {
                guard se() != nil else { return nil }
            }
        }
        guard getBit() != nil else { return nil } // no_output_of_prior_pics_flag
        let ltrBitPos = bit
        let byteIdx = ltrBitPos / 8
        guard byteIdx < rbspToNal.count else { return nil }
        let nalIdx = rbspToNal[byteIdx]
        var out = nal
        out[nalIdx] |= UInt8(1 << (7 - (ltrBitPos & 7)))
        return out
    }

    private static func parseH264SpsBasic(_ sps: [UInt8]) -> (log2MaxFrame: Int, pocType: Int, log2MaxPoc: Int)? {
        guard sps.count > 4 else { return nil }
        var rbsp: [UInt8] = []
        var i = 1
        while i < sps.count {
            if i >= 3, sps[i] == 3, sps[i - 1] == 0, sps[i - 2] == 0 { i += 1; continue }
            rbsp.append(sps[i])
            i += 1
        }
        var bit = 0
        func getBit() -> Int? {
            guard bit / 8 < rbsp.count else { return nil }
            let v = Int((rbsp[bit / 8] >> (7 - (bit & 7))) & 1)
            bit += 1
            return v
        }
        func getBits(_ n: Int) -> Int? {
            var v = 0
            for _ in 0..<n { guard let b = getBit() else { return nil }; v = (v << 1) | b }
            return v
        }
        func ue() -> Int? {
            var z = 0
            while let b = getBit(), b == 0 { z += 1; if z > 30 { return nil } }
            guard z > 0 else { return 0 }
            guard let tail = getBits(z) else { return nil }
            return ((1 << z) - 1) + tail
        }
        guard let profile = getBits(8), getBits(16) != nil, ue() != nil else { return nil }
        let highProfiles: Set<Int> = [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135]
        if highProfiles.contains(profile) {
            guard let chroma = ue() else { return nil }
            if chroma == 3 { _ = getBit() }
            guard ue() != nil, ue() != nil, getBit() != nil, let scaling = getBit() else { return nil }
            if scaling != 0 { return nil }
        }
        guard let log2FrameMinus4 = ue(), let pocType = ue() else { return nil }
        var log2Poc = 4
        if pocType == 0 {
            guard let log2PocMinus4 = ue() else { return nil }
            log2Poc = log2PocMinus4 + 4
        }
        return (log2FrameMinus4 + 4, pocType, log2Poc)
    }

    private static func parseH264PpsBottomPoc(_ pps: [UInt8]) -> Bool {
        guard pps.count > 2 else { return false }
        var rbsp: [UInt8] = []
        var i = 1
        while i < pps.count {
            if i >= 3, pps[i] == 3, pps[i - 1] == 0, pps[i - 2] == 0 { i += 1; continue }
            rbsp.append(pps[i])
            i += 1
        }
        var bit = 0
        func getBit() -> Int? {
            guard bit / 8 < rbsp.count else { return nil }
            let v = Int((rbsp[bit / 8] >> (7 - (bit & 7))) & 1)
            bit += 1
            return v
        }
        func ue() -> Int? {
            var z = 0
            while let b = getBit(), b == 0 { z += 1; if z > 30 { return nil } }
            guard z > 0 else { return 0 }
            var tail = 0
            for _ in 0..<z { guard let b = getBit() else { return nil }; tail = (tail << 1) | b }
            return ((1 << z) - 1) + tail
        }
        guard ue() != nil, ue() != nil, getBit() != nil, let bottom = getBit() else { return false }
        return bottom != 0
    }

    /// Live hardware verification of H.264 Long-Term Reference (AirPlay Screen Mirroring) decode.
    /// Encodes a tiny 64×64 IDR frame in software, sets `long_term_reference_flag = 1`, decodes it
    /// with hardware VideoToolbox, and checks actual luma output (`Y > 32`) to rule out green frames.
    public static func probeLiveH264LTRHardwareDecode() -> (ok: Bool, detail: String) {
        guard VTIsHardwareDecodeSupported(kCMVideoCodecType_H264) else {
            return (false, "VTIsHardwareDecodeSupported('avc1') == 0")
        }
        let width = 640, height = 360
        var srcPB: CVPixelBuffer?
        let pbStatus = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary, &srcPB
        )
        guard pbStatus == kCVReturnSuccess, let srcPB else {
            return (false, "CVPixelBufferCreate failed (\(pbStatus))")
        }
        CVPixelBufferLockBaseAddress(srcPB, [])
        if let yPtr = CVPixelBufferGetBaseAddressOfPlane(srcPB, 0) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(srcPB, 0)
            memset(yPtr, 140, bpr * height)
        }
        if let uvPtr = CVPixelBufferGetBaseAddressOfPlane(srcPB, 1) {
            let bpr = CVPixelBufferGetBytesPerRowOfPlane(srcPB, 1)
            memset(uvPtr, 128, bpr * (height / 2))
        }
        CVPixelBufferUnlockBaseAddress(srcPB, [])

        var encSession: VTCompressionSession?
        let encSpec: CFDictionary = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanFalse!
        ] as CFDictionary
        let encStatus = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_H264, encoderSpecification: encSpec,
            imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &encSession
        )
        guard encStatus == noErr, let encSession else {
            return (false, "SW H.264 probe encoder failed (\(encStatus))")
        }
        defer { VTCompressionSessionInvalidate(encSession) }
        VTSessionSetProperty(encSession, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Baseline_AutoLevel)
        VTSessionSetProperty(encSession, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTCompressionSessionPrepareToEncodeFrames(encSession)

        let encodedBox = VTProbeBox<CMSampleBuffer?>(nil)
        let encFrameSt = VTCompressionSessionEncodeFrame(
            encSession, imageBuffer: srcPB, presentationTimeStamp: CMTime(value: 0, timescale: 30),
            duration: CMTime(value: 1, timescale: 30), frameProperties: [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary,
            infoFlagsOut: nil
        ) { st, _, sample in
            if st == noErr, let sample { encodedBox.value = sample }
        }
        VTCompressionSessionCompleteFrames(encSession, untilPresentationTimeStamp: .invalid)
        guard encFrameSt == noErr, let sample = encodedBox.value,
              let fmt = CMSampleBufferGetFormatDescription(sample),
              let block = CMSampleBufferGetDataBuffer(sample) else {
            return (false, "SW H.264 IDR encode produced no sample")
        }

        var spsPtr: UnsafePointer<UInt8>?
        var spsLen = 0
        var ppsPtr: UnsafePointer<UInt8>?
        var ppsLen = 0
        var nalHeaderLen: Int32 = 4
        guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsLen, parameterSetCountOut: nil, nalUnitHeaderLengthOut: &nalHeaderLen) == noErr,
              CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsLen, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
              let spsPtr, let ppsPtr else {
            return (false, "Failed to read H.264 SPS/PPS")
        }
        let sps = Array(UnsafeBufferPointer(start: spsPtr, count: spsLen))
        let pps = Array(UnsafeBufferPointer(start: ppsPtr, count: ppsLen))
        guard let spsInfo = parseH264SpsBasic(sps) else {
            return (false, "Failed to parse H.264 SPS header")
        }
        let bottomPoc = parseH264PpsBottomPoc(pps)

        let totalBytes = CMBlockBufferGetDataLength(block)
        var raw = [UInt8](repeating: 0, count: totalBytes)
        guard CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: totalBytes, destination: &raw) == kCMBlockBufferNoErr else {
            return (false, "CMBlockBufferCopyDataBytes failed")
        }

        // Flip long_term_reference_flag = 1 on every IDR slice NAL in the AVCC sample
        var modified = [UInt8]()
        modified.reserveCapacity(raw.count)
        let hdrLen = max(1, Int(nalHeaderLen))
        var offset = 0
        var flippedSlices = 0
        while offset + hdrLen <= raw.count {
            var nalLen = 0
            for k in 0..<hdrLen { nalLen = (nalLen << 8) | Int(raw[offset + k]) }
            offset += hdrLen
            guard nalLen > 0, offset + nalLen <= raw.count else { break }
            var nal = Array(raw[offset..<(offset + nalLen)])
            offset += nalLen
            if (nal[0] & 0x1F) == 5 {
                if let patched = flipH264IdrLongTermFlag(
                    nal: nal, log2MaxFrame: spsInfo.log2MaxFrame,
                    pocType: spsInfo.pocType, log2MaxPoc: spsInfo.log2MaxPoc, bottomPocPresent: bottomPoc
                ) {
                    nal = patched
                    flippedSlices += 1
                }
            }
            for k in stride(from: hdrLen - 1, through: 0, by: -1) {
                modified.append(UInt8((nal.count >> (k * 8)) & 0xFF))
            }
            modified.append(contentsOf: nal)
        }
        guard flippedSlices > 0 else {
            return (false, "Could not set long_term_reference_flag on IDR slice")
        }

        var modBlock: CMBlockBuffer?
        let mkBlock = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: modified.count,
            blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: modified.count, flags: 0, blockBufferOut: &modBlock
        )
        guard mkBlock == kCMBlockBufferNoErr, let modBlock,
              CMBlockBufferReplaceDataBytes(with: modified, blockBuffer: modBlock, offsetIntoDestination: 0, dataLength: modified.count) == kCMBlockBufferNoErr else {
            return (false, "Failed to build LTR CMBlockBuffer")
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sampleSize = modified.count
        var ltrSample: CMSampleBuffer?
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault, dataBuffer: modBlock, formatDescription: fmt,
            sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
            sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize, sampleBufferOut: &ltrSample
        ) == noErr, let ltrSample else {
            return (false, "Failed to create LTR CMSampleBuffer")
        }

        let decSpec: CFDictionary = [
            kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder: kCFBooleanTrue!
        ] as CFDictionary
        let dstAttrs: CFDictionary = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary
        ] as CFDictionary
        var decSession: VTDecompressionSession?
        let decSt = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault, formatDescription: fmt,
            decoderSpecification: decSpec, imageBufferAttributes: dstAttrs,
            outputCallback: nil, decompressionSessionOut: &decSession
        )
        guard decSt == noErr, let decSession else {
            return (false, "HW H.264 decoder session failed (\(decSt))")
        }
        defer { VTDecompressionSessionInvalidate(decSession) }

        let resultBox = VTProbeBox<(OSStatus, Int)>((noErr, -1))
        var infoFlags = VTDecodeInfoFlags()
        let decodeCallSt = VTDecompressionSessionDecodeFrame(
            decSession, sampleBuffer: ltrSample, flags: [], infoFlagsOut: &infoFlags
        ) { status, _, imageBuffer, _, _ in
            if status != noErr {
                resultBox.value = (status, -1)
                return
            }
            guard let pb = imageBuffer else {
                resultBox.value = (-1, -1)
                return
            }
            CVPixelBufferLockBaseAddress(pb, .readOnly)
            var centerY = 0
            if let yPtr = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self) {
                let bpr = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                let h = CVPixelBufferGetHeightOfPlane(pb, 0)
                let w = CVPixelBufferGetWidthOfPlane(pb, 0)
                centerY = Int(yPtr[(h / 2) * bpr + (w / 2)])
            }
            CVPixelBufferUnlockBaseAddress(pb, .readOnly)
            resultBox.value = (noErr, centerY)
        }
        VTDecompressionSessionWaitForAsynchronousFrames(decSession)

        guard decodeCallSt == noErr else {
            return (false, "H.264 LTR HW decode returned err=\(decodeCallSt)")
        }
        let (cbSt, centerY) = resultBox.value
        if cbSt != noErr {
            return (false, "H.264 LTR HW callback err=\(cbSt)")
        }
        if centerY <= 32 {
            return (false, "H.264 LTR decoded blank/green frame (Y=\(centerY))")
        }
        return (true, "H.264 AirPlay LTR HW Decode OK (LTR=1, Y=\(centerY))")
    }

    /// Live hardware verification of VideoToolbox HEVC encode (catches broken AMDRadeonVADriver2 bridge).
    public static func probeLiveHEVCHardwareEncode() -> (ok: Bool, detail: String) {
        let width = 640, height = 360
        let spec: CFDictionary = [
            kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: kCFBooleanTrue!,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: kCFBooleanTrue!
        ] as CFDictionary
        var session: VTCompressionSession?
        let st = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height),
            codecType: kCMVideoCodecType_HEVC, encoderSpecification: spec,
            imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session
        )
        guard st == noErr, let session else {
            return (false, "HEVC HW Encoder failed (\(st))")
        }
        defer { VTCompressionSessionInvalidate(session) }
        var rawVal: Unmanaged<CFTypeRef>?
        let propStatus = withUnsafeMutablePointer(to: &rawVal) { ptr in
            VTSessionCopyProperty(
                session, key: kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder,
                allocator: kCFAllocatorDefault, valueOut: ptr
            )
        }
        let isHw: Bool
        if propStatus == noErr, let cfVal = rawVal?.takeRetainedValue() {
            isHw = (cfVal as? Bool) ?? CFEqual(cfVal, kCFBooleanTrue)
        } else {
            isHw = false
        }
        guard isHw else { return (false, "HEVC encoder fell back to software") }

        var pb: CVPixelBuffer?
        let pbSt = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as NSDictionary] as CFDictionary, &pb
        )
        guard pbSt == kCVReturnSuccess, let pb else {
            return (false, "CVPixelBufferCreate failed (\(pbSt))")
        }
        CVPixelBufferLockBaseAddress(pb, [])
        if let yPtr = CVPixelBufferGetBaseAddressOfPlane(pb, 0) {
            memset(yPtr, 140, CVPixelBufferGetBytesPerRowOfPlane(pb, 0) * height)
        }
        if let uvPtr = CVPixelBufferGetBaseAddressOfPlane(pb, 1) {
            memset(uvPtr, 128, CVPixelBufferGetBytesPerRowOfPlane(pb, 1) * (height / 2))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        VTCompressionSessionPrepareToEncodeFrames(session)
        let outBox = VTProbeBox<(OSStatus, Int)>((noErr, 0))
        let encSt = VTCompressionSessionEncodeFrame(
            session, imageBuffer: pb, presentationTimeStamp: .zero,
            duration: CMTime(value: 1, timescale: 30), frameProperties: nil, infoFlagsOut: nil
        ) { status, _, sample in
            let len = sample.flatMap { CMSampleBufferGetDataBuffer($0) }.map { CMBlockBufferGetDataLength($0) } ?? 0
            outBox.value = (status, len)
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        guard encSt == noErr, outBox.value.0 == noErr, outBox.value.1 > 0 else {
            return (false, "HEVC HW encode frame failed (st=\(encSt)/\(outBox.value.0), bytes=\(outBox.value.1))")
        }
        return (true, "HEVC HW Encode OK (\(width)×\(height), \(outBox.value.1) B)")
    }

    // MARK: - Live Env, Boot-Args, Kexts, Bundles & Shader Cache

    public static func readLoadedKexts() async -> [LoadedKextInfo] {
        // Dynamically inspect loaded extensions so any NVDriver / graphics companion
        // kext on this Mac is recognized without hardcoding a single setup.
        let keys = ["OSBundleUUID", "CFBundleVersion"] as CFArray
        let raw: [String: [String: Any]]
        if let all = KextManagerCopyLoadedKextInfo(nil, keys)?.takeRetainedValue() as? [String: [String: Any]] {
            raw = all
        } else {
            let fallback = [
                "com.lzhoang2801.NVRMOpen",
                "com.lzhoang2801.NVGeForce",
                "com.xnpty.NVAV1",
                "as.vit9696.Lilu",
                "com.b00t0x.AMFIAnchor",
                "as.vit9696.AMFIPass",
                "as.vit9696.WhateverGreen"
            ]
            raw = (KextManagerCopyLoadedKextInfo(fallback as CFArray, keys)?.takeRetainedValue() as? [String: [String: Any]]) ?? [:]
        }

        func isRelevantKext(_ id: String) -> Bool {
            if id.hasPrefix("com.apple.") { return false }
            let low = id.lowercased()
            return low.contains("nvrm")
                || low.contains("nvgeforce")
                || low.contains("nvdriver")
                || low.contains("nvav1")
                || low.contains("nvwebkit")
                || low.contains("lilu")
                || low.contains("amfi")
                || low.contains("whatevergreen")
        }

        func sortRank(_ id: String) -> Int {
            switch id {
            case "com.lzhoang2801.NVRMOpen": return 0
            case "com.lzhoang2801.NVGeForce": return 1
            case "com.xnpty.NVAV1": return 2
            default:
                let low = id.lowercased()
                if low.contains("nv") { return 3 }
                if low.contains("lilu") { return 4 }
                return 5
            }
        }

        return raw.keys
            .filter(isRelevantKext)
            .sorted { a, b in
                let ra = sortRank(a), rb = sortRank(b)
                return ra != rb ? ra < rb : a < b
            }
            .compactMap { id -> LoadedKextInfo? in
                guard let entry = raw[id] else { return nil }
                let uuid = (entry["OSBundleUUID"] as? Data).flatMap { bytes -> String? in
                    guard bytes.count == 16 else { return nil }
                    return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)).uuidString }
                }
                return LoadedKextInfo(bundleId: id, version: entry["CFBundleVersion"] as? String ?? "—", uuid: uuid ?? "—")
            }
    }

    public static func inspectDriverBundles() -> [BundleHealthInfo] {
        inspectDriverBundles(loadedKexts: [], appleAvdPublished: isAppleAVDPublished())
    }

    public static func inspectDriverBundles(
        loadedKexts: [LoadedKextInfo],
        appleAvdPublished: Bool
    ) -> [BundleHealthInfo] {
        let fm = FileManager.default
        let loadedById = Dictionary(uniqueKeysWithValues: loadedKexts.map { ($0.bundleId, $0) })

        let kextRoots = ["/Library/Extensions", "/System/Library/Extensions"]
        let gpuBundleRoots = [
            "/Library/GPUBundles",
            "/System/Library/Extensions",
            "/System/Library/CoreServices/CoreTypes.bundle/Contents/Library"
        ]

        func resolveItem(
            id: String,
            name: String,
            fileName: String,
            roots: [String],
            bundleId: String? = nil,
            executableName: String? = nil,
            isOptional: Bool = false,
            builtInWhenAbsent: Bool = false
        ) -> BundleHealthInfo {
            let candidatePaths = roots.map { ($0 as NSString).appendingPathComponent(fileName) }
            if let path = candidatePaths.first(where: { fm.fileExists(atPath: $0) }) {
                let symTarget = try? fm.destinationOfSymbolicLink(atPath: path)
                let isSym = symTarget != nil
                let resolvedURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
                let resolvedPath = resolvedURL.path
                let attrs = try? fm.attributesOfItem(atPath: resolvedPath)
                let mod = attrs?[.modificationDate] as? Date
                let size = directorySize(atPath: resolvedPath)
                let bundle = Bundle(url: resolvedURL)
                let version = (bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
                    ?? (bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
                let execURL = executableName.map { resolvedURL.appendingPathComponent("Contents/MacOS/\($0)") }
                    ?? bundle?.executableURL
                let diskUUID = execURL.flatMap { DriverImage.readUUID($0) }

                let status: BundleInstallStatus
                if let bundleId {
                    if let loaded = loadedById[bundleId] {
                        if let diskUUID, loaded.uuid != "—" {
                            status = (diskUUID == loaded.uuid) ? .matched : .uuidMismatch
                        } else {
                            status = .matched
                        }
                    } else if !loadedKexts.isEmpty {
                        status = .notLoaded
                    } else {
                        status = isSym ? .symlink : .installed
                    }
                } else {
                    status = isSym ? .symlink : .installed
                }

                return BundleHealthInfo(
                    id: id,
                    name: name,
                    path: path,
                    exists: true,
                    isSymlink: isSym,
                    symlinkTarget: symTarget,
                    sizeBytes: size,
                    modifiedAt: mod,
                    version: version,
                    uuid: diskUUID,
                    status: status,
                    isOptional: isOptional
                )
            }

            let status: BundleInstallStatus = builtInWhenAbsent ? .builtIn : (isOptional ? .optionalAbsent : .missing)
            return BundleHealthInfo(
                id: id,
                name: name,
                path: candidatePaths[0],
                exists: false,
                isSymlink: false,
                symlinkTarget: nil,
                sizeBytes: 0,
                modifiedAt: nil,
                version: nil,
                uuid: nil,
                status: status,
                isOptional: isOptional
            )
        }

        var results: [BundleHealthInfo] = [
            resolveItem(id: "nvrm", name: "NVRMOpen.kext", fileName: "NVRMOpen.kext", roots: kextRoots,
                        bundleId: "com.lzhoang2801.NVRMOpen", executableName: "NVRMOpen"),
            resolveItem(id: "nvgf", name: "NVGeForce.kext", fileName: "NVGeForce.kext", roots: kextRoots,
                        bundleId: "com.lzhoang2801.NVGeForce", executableName: "NVGeForce"),
            resolveItem(id: "nvmtl", name: "NVMTLDriver.bundle", fileName: "NVMTLDriver.bundle", roots: gpuBundleRoots),
            resolveItem(id: "nvva", name: "NVVADriver.bundle", fileName: "NVVADriver.bundle", roots: gpuBundleRoots),
            resolveItem(id: "nvav1", name: "NVAV1.kext (Standalone)", fileName: "NVAV1.kext", roots: kextRoots,
                        bundleId: "com.xnpty.NVAV1", executableName: "NVAV1",
                        isOptional: true, builtInWhenAbsent: appleAvdPublished && nvAVDPublisher())
        ]

        // Verify AMDRadeonVADriver2.bundle HEVC encode bridge honestly:
        // AppleGVAHEVCEncoder requires Contents/MacOS/AMDRadeonVADriver2 to resolve to a readable native binary.
        let amdvaPath = "/Library/GPUBundles/AMDRadeonVADriver2.bundle"
        if fm.fileExists(atPath: amdvaPath) || ((try? fm.destinationOfSymbolicLink(atPath: amdvaPath)) != nil) {
            let execPath = (amdvaPath as NSString).appendingPathComponent("Contents/MacOS/AMDRadeonVADriver2")
            let execSym = try? fm.destinationOfSymbolicLink(atPath: execPath)
            let dirSym = try? fm.destinationOfSymbolicLink(atPath: amdvaPath)
            let resolvedExec = URL(fileURLWithPath: execPath).resolvingSymlinksInPath()
            let diskUUID = fm.fileExists(atPath: resolvedExec.path) ? DriverImage.readUUID(resolvedExec) : nil
            let attrs = try? fm.attributesOfItem(atPath: resolvedExec.path)
            let mod = attrs?[.modificationDate] as? Date
            let validBridge = diskUUID != nil
            results.insert(BundleHealthInfo(
                id: "amdva",
                name: "AMDRadeonVADriver2.bundle (HEVC Bridge)",
                path: validBridge ? execPath : amdvaPath,
                exists: validBridge,
                isSymlink: execSym != nil || dirSym != nil,
                symlinkTarget: execSym ?? dirSym,
                sizeBytes: validBridge ? directorySize(atPath: resolvedExec.path) : 0,
                modifiedAt: mod,
                version: nil,
                uuid: diskUUID,
                status: validBridge ? (execSym != nil ? .symlink : .installed) : .missing,
                isOptional: true
            ), at: 4)
        } else {
            results.insert(BundleHealthInfo(
                id: "amdva",
                name: "AMDRadeonVADriver2.bundle (HEVC Bridge)",
                path: amdvaPath,
                exists: false,
                isSymlink: false,
                symlinkTarget: nil,
                sizeBytes: 0,
                modifiedAt: nil,
                status: .optionalAbsent,
                isOptional: true
            ), at: 4)
        }

        // Optional Native Vulkan NVK / OpenGL Zink userspace runtime (hidden when absent)
        let nvk = NVKRuntimeProbe.detect()
        if let root = nvk.rootPath {
            let attrs = try? fm.attributesOfItem(atPath: root)
            let mod = attrs?[.modificationDate] as? Date
            results.append(BundleHealthInfo(
                id: "nvk-runtime",
                name: nvk.isZinkReady ? "Mesa NVK Vulkan + OpenGL Zink Runtime" : "Mesa NVK Vulkan Runtime",
                path: root,
                exists: nvk.isVulkanReady,
                isSymlink: false,
                symlinkTarget: nil,
                sizeBytes: directorySize(atPath: root),
                modifiedAt: mod,
                version: nvk.vulkanApiVersion,
                uuid: nvk.wsiUUID,
                status: nvk.isVulkanReady ? .installed : .missing,
                isOptional: true
            ))
        }

        // Include legacy CoreTypes links ONLY when actually present on this macOS installation.
        let coreTypesRoot = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Library"
        for (id, label, file) in [
            ("ct-mtl", "CoreTypes -> NVMTLDriver", "NVMTLDriver.bundle"),
            ("ct-va", "CoreTypes -> NVVADriver", "NVVADriver.bundle")
        ] {
            let full = (coreTypesRoot as NSString).appendingPathComponent(file)
            if fm.fileExists(atPath: full) {
                results.append(resolveItem(id: id, name: label, fileName: file, roots: [coreTypesRoot], isOptional: true))
            }
        }

        return results
    }

    public static func inspectShaderCache() -> ShaderCacheInfo {
        let fm = FileManager.default
        var info = ShaderCacheInfo()
        for dir in shaderCacheDirs where fm.fileExists(atPath: dir) {
            info.paths.append(dir)
            if let enumerator = fm.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
                for case let url as URL in enumerator {
                    if let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                       vals.isRegularFile == true {
                        info.fileCount += 1
                        info.totalBytes += UInt64(max(vals.fileSize ?? 0, 0))
                    }
                }
            }
        }
        return info
    }

    public static func clearShaderCache() -> Int {
        let fm = FileManager.default
        var removed = 0
        for dir in shaderCacheDirs where fm.fileExists(atPath: dir) {
            if let items = try? fm.contentsOfDirectory(atPath: dir) {
                for item in items {
                    let full = (dir as NSString).appendingPathComponent(item)
                    if (try? fm.removeItem(atPath: full)) != nil {
                        removed += 1
                    }
                }
            }
        }
        return removed
    }

    // MARK: - Sanitized Diagnostics Export

    public static func buildSanitizedDiagnosticsReport(
        gpu: NVDriverGpuInfo,
        tel: NVDriverTelemetry,
        codecs: VideoCodecMatrix,
        kexts: [LoadedKextInfo],
        bundles: [BundleHealthInfo],
        rawBootArgs: String?,
        runningBootArgs: String? = nil,
        liveEnv: [String: String]?,
        nvkRuntime: NVKRuntimeInfo? = nil
    ) async -> String {
        let osVer = ProcessInfo.processInfo.operatingSystemVersionString
        let logRes = await runProcess(
            executable: "/usr/bin/log",
            arguments: [
                "show", "--last", "10m", "--style", "compact", "--predicate",
                "eventMessage CONTAINS \"NVRM\" OR eventMessage CONTAINS \"NVGeForce\" OR eventMessage CONTAINS \"AppleAVD\" OR eventMessage CONTAINS \"NVAV1\""
            ],
            timeoutSeconds: 8.0
        )

        var lines: [String] = []
        lines.append("=== NVControl Diagnostics for NVDriver ===")
        lines.append("Generated: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("macOS: \(osVer)")
        lines.append("")
        lines.append("--- GPU & NVDriver ---")
        lines.append("Chip: \(gpu.chipName) (\(gpu.architecture.rawValue), \(gpu.smString), Chipset \(gpu.chipsetHex), TPC=\(gpu.tpcCount))")
        if let vbios = gpu.vbiosRevision {
            lines.append("VBIOS: \(vbios) | PCI: \(gpu.pciIdString) \(gpu.pcieAddress.map { "(\($0))" } ?? "") | Link: \(gpu.pcieLinkString ?? "—")")
        }
        let barKind = gpu.vramTotalMB > 0 && gpu.bar1MB > 0 ? (gpu.isFullReBAR ? "Full ReBAR" : "Small-BAR") : "unknown"
        lines.append("VRAM: \(gpu.vramTotalMB) MiB | BAR1: \(gpu.bar1MB) MiB (\(barKind)) | GSP-RM: \(gpu.reportedGsp.map(String.init) ?? "unknown")")
        if let bl = gpu.backlightBackend {
            lines.append("Backlight: \(bl)\(gpu.backlightInfo.map { " (\($0))" } ?? "")")
        }
        if let acpi = gpu.acpiLookup {
            lines.append("ACPI Lookup: \(acpi)")
        }
        lines.append("Tensor Cores: \(gpu.reportedTensor.map(String.init) ?? "unknown") | Compression support: \(gpu.reportedCompression.map(String.init) ?? "unknown") | TGP active: \(gpu.reportedTgpMode.map(String.init) ?? "unknown")")
        lines.append(String(format: "Classes: GPFIFO=0x%X 3D=0x%X Compute=0x%X Copy=0x%X NVDEC=0x%X(%d) NVENC=0x%X(%d)",
                            gpu.classGpfifo, gpu.classEng3D, gpu.classCompute, gpu.classCopy,
                            gpu.classNvdec, gpu.nvdecEngineCount, gpu.classNvenc, gpu.nvencEngineCount))
        lines.append("")
        lines.append("--- Live Telemetry ---")
        var tempPwr = "Temp: \(tel.temperatureC.map { String(format: "%.0f C", $0) } ?? "N/A") | Power: \(tel.totalPowerW.map { String(format: "%.1f W", $0) } ?? "N/A") / \(tel.powerLimitW.map { String(format: "%.0f W", $0) } ?? "N/A")"
        if let fan = tel.fanSpeedPct {
            tempPwr += " | Fan: \(fan)%"
        }
        lines.append(tempPwr)
        lines.append("Clocks: Core \(tel.coreClockMHz.map { "\($0) MHz" } ?? "N/A") | Mem \(tel.memoryClockMHz.map { "\($0) MHz" } ?? "N/A") | P-State: \(tel.pstateLabel ?? "N/A")")
        lines.append("Util: GPU \(tel.gpuUtilPct.map { "\($0)%" } ?? "N/A") | Mem \(tel.memoryUtilPct.map { "\($0)%" } ?? "N/A") | NVDEC \(tel.nvdecUtilPct.map { "\($0)%" } ?? "N/A") | NVENC \(tel.nvencUtilPct.map { "\($0)%" } ?? "N/A")")
        lines.append(String(format: "VRAM Used: %.0f / %.0f MiB (Active: %@) | GART Used: %.0f / %.0f MiB | ResetGen=%u Recovery=%u DispErr=%u",
                            tel.vramUsedMB, tel.vramTotalMB, NVByteFormat.binary(tel.inUseVidMemoryBytes),
                            tel.gartUsedMB, tel.gartSizeMB,
                            tel.channelResetGen, tel.recoveryCount, tel.displayErrorTotal))
        lines.append("")
        lines.append("--- VideoToolbox Hardware Codecs ---")
        lines.append("AppleAVD Published: \(codecs.appleAvdPublished) (\(codecs.appleAvdPublisher))")
        for c in codecs.entries {
            lines.append("  [\(c.supported ? "HW" : "--")] \(c.direction) \(c.name) (\(c.fourCC)): \(c.detail)")
        }
        if let nvk = nvkRuntime, nvk.hasAnyComponent {
            lines.append("")
            lines.append("--- Native Vulkan NVK & OpenGL Zink ---")
            lines.append("Kernel NVK ABI: \(nvk.bridgePresent) (v\(nvk.bridgeVersion.map(String.init) ?? "?"), \(nvk.bridgeUserClient ?? "—"))")
            lines.append("Runtime Root: \(nvk.rootPath ?? "—") | Vulkan Ready: \(nvk.isVulkanReady) (\(nvk.vulkanApiVersion ?? "—")) | Zink Ready: \(nvk.isZinkReady)")
            lines.append("WSI Keys: \(nvk.wsiSupportedKeys.sorted().joined(separator: ", "))")
        }
        lines.append("")
        lines.append("--- Boot-Args & Live NVMTL Env ---")
        lines.append("kern.bootargs: \(runningBootArgs ?? "(unreadable)")")
        lines.append("nvram boot-args: \(rawBootArgs ?? "(unreadable)")")
        if let liveEnv {
            if liveEnv.isEmpty { lines.append("NVMTL env: no known overrides") }
            for k in liveEnv.keys.sorted() {
                lines.append("  \(k)=\(liveEnv[k] ?? "")")
            }
        }
        lines.append("")
        if liveEnv == nil { lines.append("NVMTL env: unreadable") }
        lines.append("--- Loaded Kexts ---")
        for k in kexts {
            lines.append("  \(k.bundleId) (\(k.version)) UUID=\(k.uuid)")
        }
        lines.append("")
        lines.append("--- Driver Bundles ---")
        for b in bundles {
            let sym = b.isSymlink ? " -> \(b.symlinkTarget ?? "")" : ""
            let ver = b.version.map { " v\($0)" } ?? ""
            lines.append("  [\(b.status.rawValue)] \(b.path)\(sym)\(ver)")
        }
        lines.append("")
        lines.append("--- Recent NVDriver Logs (last 10m, tail 80 lines) ---")
        let tailLogs = logRes.stdout.split(separator: "\n").suffix(80).joined(separator: "\n")
        lines.append(tailLogs.isEmpty ? "(no recent log entries)" : tailLogs)

        return ConfigEngine.sanitizeText(lines.joined(separator: "\n"))
    }

    // MARK: - Helpers

    public static func runProcess(executable: String, arguments: [String], timeoutSeconds: Double = 5.0) async -> ProcessResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe

                do {
                    try proc.run()
                } catch {
                    cont.resume(returning: ProcessResult(exitCode: -1, stdout: "", stderr: error.localizedDescription))
                    return
                }

                let sem = DispatchSemaphore(value: 0)
                proc.terminationHandler = { _ in sem.signal() }
                if sem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
                    proc.terminate()
                    _ = sem.wait(timeout: .now() + 0.5)
                }

                let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                cont.resume(returning: ProcessResult(
                    exitCode: proc.terminationStatus,
                    stdout: String(data: outData, encoding: .utf8) ?? "",
                    stderr: String(data: errData, encoding: .utf8) ?? ""
                ))
            }
        }
    }

    private static func selectBestAcceleratorEntry(
        needsStatistics: Bool = true,
        preferredEntryID: UInt64? = nil
    ) -> (entry: io_registry_entry_t, totalCount: Int, statistics: [String: Any]?)? {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("NVAccelerator"), &iter) == KERN_SUCCESS,
              iter != 0 else { return nil }
        defer { IOObjectRelease(iter) }

        func statistics(of entry: io_registry_entry_t) -> [String: Any]? {
            IORegistryEntryCreateCFProperty(
                entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? [String: Any]
        }

        var candidate = IOIteratorNext(iter)
        guard candidate != 0 else { return nil }
        var next = IOIteratorNext(iter)
        // One accelerator is the common polling path. It needs no PCI parent,
        // display mask or chip name lookup to choose the active GPU.
        guard next != 0 else {
            if let preferredEntryID {
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(candidate, &id) == KERN_SUCCESS, id == preferredEntryID else {
                    IOObjectRelease(candidate)
                    return nil
                }
            }
            return (candidate, 1, needsStatistics ? statistics(of: candidate) : nil)
        }

        var bestEntry: io_registry_entry_t = 0
        var bestStatistics: [String: Any]?
        var bestScore = -1
        var count = 0

        while candidate != 0 {
            count += 1
            var score = 0
            var eid: UInt64 = 0
            if let preferredEntryID {
                guard IORegistryEntryGetRegistryEntryID(candidate, &eid) == KERN_SUCCESS, eid == preferredEntryID else {
                    IOObjectRelease(candidate)
                    candidate = next
                    if candidate != 0 { next = IOIteratorNext(iter) }
                    continue
                }
            }
            let sample = statistics(of: candidate)
            if sample != nil { score += 4 }
            if IORegistryEntryCreateCFProperty(candidate, "NVChipName" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() != nil {
                score += 2
            }
            var parent: io_registry_entry_t = 0
            if IORegistryEntryGetParentEntry(candidate, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 {
                defer { IOObjectRelease(parent) }
                if let mObj = IORegistryEntryCreateCFProperty(parent, "NVDisplayConnectedMask" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                   let mask = uint64Value(mObj), mask != 0 {
                    score += 3
                }
            }
            if score > bestScore {
                if bestEntry != 0 { IOObjectRelease(bestEntry) }
                bestEntry = candidate
                bestStatistics = needsStatistics ? sample : nil
                bestScore = score
            } else {
                IOObjectRelease(candidate)
            }
            candidate = next
            if candidate != 0 { next = IOIteratorNext(iter) }
        }
        guard bestEntry != 0 else { return nil }
        return (bestEntry, count, bestStatistics)
    }

    static func asciiProperty(_ raw: Any?) -> String? {
        if let s = raw as? String {
            return s.trimmingCharacters(in: CharacterSet.controlCharacters.union(.whitespacesAndNewlines))
        }
        if let d = raw as? Data {
            let trimmed = d.prefix { $0 != 0 }
            return String(data: trimmed, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    private static func copyPropertiesDict(_ entry: io_registry_entry_t) -> [String: Any]? {
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private static func intArray(_ raw: Any?) -> [Int] {
        guard let arr = raw as? [Any] else { return [] }
        return arr.compactMap { intValue($0) }
    }

    private static func maxProfileLevel(_ dict: [String: Any], key: String) -> Int? {
        var best = intValue(dict[key])
        if let details = dict["VTPerProfileDetails"] as? [String: Any] {
            for val in details.values {
                if let sub = val as? [String: Any], let lvl = intValue(sub[key]) {
                    best = best.map { max($0, lvl) } ?? lvl
                }
            }
        }
        return best
    }

    public static func formatHevcLevel(_ level: Int) -> String {
        // HEVC level_idc is 30 * level (e.g. 153 -> 5.1, 156 -> 5.2, 180 -> 6.0)
        let major = level / 30
        let minor = (level % 30) / 3
        return "\(major).\(minor)"
    }

    public static func formatAv1Level(_ seqLevelIdx: Int) -> String {
        // AV1 seq_level_idx: 0..23 -> major = 2 + (idx >> 2), minor = idx & 3 (e.g. 17 -> 6.1)
        guard (0...23).contains(seqLevelIdx) else { return "\(seqLevelIdx)" }
        let major = 2 + (seqLevelIdx >> 2)
        let minor = seqLevelIdx & 3
        return "\(major).\(minor)"
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let n = raw as? NSNumber { return n.intValue }
        if let i = raw as? Int { return i }
        return nil
    }

    private static func uint64Value(_ raw: Any?) -> UInt64? {
        if let n = raw as? NSNumber { return n.compare(0) == .orderedAscending ? nil : n.uint64Value }
        if let u = raw as? UInt64 { return u }
        return nil
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber { return n.doubleValue }
        if let d = raw as? Double { return d }
        return nil
    }

    private static func directorySize(atPath path: String) -> Int64 {
        let fm = FileManager.default
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolved, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return (try? fm.attributesOfItem(atPath: resolved)[.size] as? Int64) ?? 0
        }
        var total: Int64 = 0
        if let en = fm.enumerator(atPath: resolved) {
            while let rel = en.nextObject() as? String {
                let full = (resolved as NSString).appendingPathComponent(rel)
                if let sz = (try? fm.attributesOfItem(atPath: full)[.size] as? Int64) {
                    total += sz
                }
            }
        }
        return total
    }
}
