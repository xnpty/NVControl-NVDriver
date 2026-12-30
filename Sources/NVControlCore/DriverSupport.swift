import Foundation
import MachO

/// Start with an empty set on every machine. An entry in the editor catalog
/// alone does not establish that the local driver implements that setting.
public struct DriverSupport: Sendable, Equatable {
    public let keys: Set<String>
    public let metalVersion: String?
    public let hasConvFallback: Bool
    public let metalID: String?
    public let metalBundlePath: String?
    public let matchedKexts: Set<String>
    public let kextPaths: [String: String]
    public let supportsGpuSelectionPolicy: Bool

    public init(
        keys: Set<String> = [],
        metalVersion: String? = nil,
        hasConvFallback: Bool = false,
        metalID: String? = nil,
        metalBundlePath: String? = nil,
        matchedKexts: Set<String> = [],
        kextPaths: [String: String] = [:],
        supportsGpuSelectionPolicy: Bool = false
    ) {
        self.hasConvFallback = hasConvFallback
        self.keys = keys
        self.metalVersion = metalVersion
        self.metalID = metalID
        self.metalBundlePath = metalBundlePath
        self.matchedKexts = matchedKexts
        self.kextPaths = kextPaths
        self.supportsGpuSelectionPolicy = supportsGpuSelectionPolicy
    }

    public var descriptors: [SettingDescriptor] {
        NVDriverCatalog.all.filter { keys.contains($0.key) }
    }

    public var envKeys: Set<String> { keys.intersection(NVDriverCatalog.liveEnvKeys) }
    public var bootKeys: Set<String> { keys.subtracting(envKeys) }

    public static func detect(
        gpu: NVDriverGpuInfo,
        loaded: [LoadedKextInfo],
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
    ) -> DriverSupport {
        guard gpu.driverDetected else { return DriverSupport() }
        var found = Set<String>()
        var version: String?
        var pluginID: String?
        var metalPath: String?
        var matched = Set<String>()
        var foundKextPaths: [String: String] = [:]
        var hasGpuPolicySupport = false

        // Prefer the native image already loaded by Metal into this process,
        // and fall back cleanly to the installed NVMTLDriver.bundle on disk when
        // Metal selected another GPU (e.g. hybrid Intel + NVIDIA systems).
        let isNvMetalPlugin = gpu.metalPlugin == "NVMTLDriver" || gpu.metalPlugin == "NVMTLDriver.bundle"
        if isNvMetalPlugin,
           NVDriverProbe.metalDeviceName(for: gpu.registryEntryID) != nil {
            let candidates = NVDriverCatalog.liveEnvKeys + ["IOSurfaceCopyGPUPolicies"]
            var resolvedBundleURL: URL?
            var resolvedPlugin: DriverImage?

            if let loadedPlugin = DriverImage.loaded(named: "NVMTLDriver"),
               let plugin = DriverImage.read(loadedPlugin.url, candidates: candidates),
               plugin.uuid == loadedPlugin.uuid {
                resolvedBundleURL = loadedPlugin.url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                resolvedPlugin = plugin
            } else {
                let searchBundles = [
                    "/Library/GPUBundles/NVMTLDriver.bundle",
                    "/System/Library/Extensions/NVMTLDriver.bundle",
                    "/System/Library/CoreServices/CoreTypes.bundle/Contents/Library/NVMTLDriver.bundle"
                ]
                for path in searchBundles {
                    let bundleURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
                    let binURL = bundleURL.appendingPathComponent("Contents/MacOS/NVMTLDriver")
                    if let plugin = DriverImage.read(binURL, candidates: candidates) {
                        resolvedBundleURL = bundleURL
                        resolvedPlugin = plugin
                        break
                    }
                }
            }

            if let bundleURL = resolvedBundleURL, let plugin = resolvedPlugin {
                version = Bundle(url: bundleURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                pluginID = plugin.uuid
                metalPath = bundleURL.path
                hasGpuPolicySupport = plugin.keys.contains("IOSurfaceCopyGPUPolicies")
                found.formUnion(plugin.keys.subtracting(["IOSurfaceCopyGPUPolicies"]))
                if let compiler = DriverImage.loaded(named: "libnvair2nak.dylib"),
                   let image = DriverImage.read(compiler.url, candidates: NVDriverCatalog.liveEnvKeys),
                   image.uuid == compiler.uuid {
                    found.formUnion(image.keys)
                } else {
                    let compilerBin = bundleURL.appendingPathComponent("Contents/Frameworks/libnvair2nak.dylib")
                    if let image = DriverImage.read(compilerBin, candidates: NVDriverCatalog.liveEnvKeys) {
                        found.formUnion(image.keys)
                    }
                }
            }
        }

        let bootKeys = NVDriverCatalog.bootArgDescriptors.map(\.key)
        for name in ["NVRMOpen", "NVGeForce"] {
            guard let kext = loaded.first(where: { $0.bundleId == "com.lzhoang2801.\(name)" }) else { continue }
            for dir in ["/Library/Extensions", "/System/Library/Extensions"] {
                let kextURL = URL(fileURLWithPath: dir).appendingPathComponent("\(name).kext").resolvingSymlinksInPath()
                let binary = kextURL.appendingPathComponent("Contents/MacOS/\(name)")
                guard let image = DriverImage.read(binary, candidates: bootKeys),
                      image.uuid == kext.uuid else { continue }
                matched.insert(name)
                foundKextPaths[name] = kextURL.path
                found.formUnion(image.keys)
                break
            }
        }

        return DriverSupport(
            keys: compatibleKeys(found, gpu: gpu, osMajorVersion: osMajorVersion,
                                 internalNotebook: found.contains("nvrmtgp") && NVDriverProbe.isInternalNotebookDevice(gpu.registryEntryID)),
            metalVersion: version,
            hasConvFallback: found.isSuperset(of: ["NVMTL_NVCONV_TF32", "NVMTL_NVCONV_FP16"]),
            metalID: pluginID,
            metalBundlePath: metalPath,
            matchedKexts: matched,
            kextPaths: foundKextPaths,
            supportsGpuSelectionPolicy: hasGpuPolicySupport
        )
    }

    static func compatibleKeys(
        _ candidates: Set<String>,
        gpu: NVDriverGpuInfo,
        osMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
        internalNotebook: Bool = false
    ) -> Set<String> {
        guard gpu.driverDetected else { return [] }
        return Set(NVDriverCatalog.all.compactMap { setting in
            let key = setting.key
            guard candidates.contains(key) else { return nil }
            if setting.storage == .liveEnv && !(gpu.metalPlugin == "NVMTLDriver" || gpu.metalPlugin == "NVMTLDriver.bundle") { return nil }
            if setting.requiresTensorCores && !gpu.hasTensorCores { return nil }
            switch key {
            case "NVMTL_COLOR_COMPRESSION", "NVMTL_WS_COLOR_COMPRESSION":
                guard gpu.compressionSupported, (1..<100).contains(gpu.smVersion) else { return nil }
            case "NVMTL_ZCULL":
                guard gpu.hasZcullInfo else { return nil }
            case "NVMTL_GDQ_DISABLE":
                guard (0xc6c0..<0xcbc0).contains(gpu.classCompute) || gpu.classCompute >= 0xcdc0 else { return nil }
            case "NVMTL_NVCONV_TF32":
                // Newer builds read the old name only as a fallback for FP16.
                guard !candidates.contains("NVMTL_NVCONV_FP16") else { return nil }
            case "NVMTL_NVCONV_F16ACC":
                guard candidates.contains("NVMTL_NVCONV_FP16") else { return nil }
            case "-nvnopreservevram":
                // Prefer upstream canonical `-nvrmnopreserve` when both aliases exist in the kext.
                guard !candidates.contains("-nvrmnopreserve") else { return nil }
            case "NVMTL_MAC27_CA_GLASS_OPTS", "NVMTL_MAC27_CA_GLASS_STRICT":
                // Only applicable on macOS 27+ when present in the installed NVMTLDriver binary.
                guard osMajorVersion >= 27 else { return nil }
            case "nvrmtgp":
                guard gpu.isMobileGpu || internalNotebook else { return nil }
            default: break
            }
            return key
        })
    }
}

/// Inspect only the native slice's constant strings and UUID. Mapping the
/// image keeps the embedded firmware in NVRMOpen out of the app's heap.
/// Never load or run driver code to find configuration keys.
struct DriverImage {
    let uuid: String
    let fileType: UInt32
    let keys: Set<String>

    /// Read only the Mach-O header and load commands of an image that Metal
    /// has already loaded. A second copy or a missing UUID is ambiguous.
    static func loaded(named name: String) -> (url: URL, uuid: String)? {
        var result: (URL, String)?
        for i in 0..<_dyld_image_count() {
            guard let path = _dyld_get_image_name(i), String(cString: path).hasSuffix("/" + name) else { continue }
            guard result == nil, let header = _dyld_get_image_header(i), header.pointee.magic == MH_MAGIC_64 else { return nil }
            let length = MemoryLayout<mach_header_64>.size + Int(header.pointee.sizeofcmds)
            let commands = Data(bytes: header, count: length)
            guard let uuid = parse(commands, candidates: [])?.uuid else { return nil }
            result = (URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath(), uuid)
        }
        return result
    }

    static func read(_ url: URL, candidates: [String]) -> DriverImage? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        return parse(data, candidates: candidates)
    }

    static func readDylib(_ url: URL, candidates: [String] = []) -> DriverImage? {
        guard let image = read(url, candidates: candidates), image.fileType == MH_DYLIB else { return nil }
        return image
    }

    static func readUUID(_ url: URL) -> String? {
        read(url, candidates: [])?.uuid
    }

    static func parse(_ data: Data, candidates: [String]) -> DriverImage? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> DriverImage? in
            func read<T>(_ type: T.Type, _ offset: Int) -> T? {
                guard offset >= 0, offset <= bytes.count - MemoryLayout<T>.size else { return nil }
                return bytes.loadUnaligned(fromByteOffset: offset, as: T.self)
            }
            #if arch(arm64)
            let native = CPU_TYPE_ARM64
            #else
            let native = CPU_TYPE_X86_64
            #endif
            var base = 0
            var limit = bytes.count
            if let fat = read(fat_header.self, 0), fat.magic.bigEndian == FAT_MAGIC {
                let count = Int(fat.nfat_arch.bigEndian)
                guard count <= 128 else { return nil }
                for index in 0..<count {
                    let offset = MemoryLayout<fat_header>.size + index * MemoryLayout<fat_arch>.size
                    guard let arch = read(fat_arch.self, offset), arch.cputype.bigEndian == native else { continue }
                    base = Int(arch.offset.bigEndian)
                    limit = base + Int(arch.size.bigEndian)
                    break
                }
            }
            guard limit <= bytes.count, let header = read(mach_header_64.self, base),
                  header.magic == MH_MAGIC_64, header.cputype == native else { return nil }
            var offset = base + MemoryLayout<mach_header_64>.size
            let commandsEnd = offset + Int(header.sizeofcmds)
            guard commandsEnd <= limit else { return nil }
            var uuid: String?
            var found = Set<String>()
            for _ in 0..<header.ncmds {
                guard let command = read(load_command.self, offset),
                      command.cmdsize >= MemoryLayout<load_command>.size else { return nil }
                let end = offset + Int(command.cmdsize)
                guard end <= commandsEnd else { return nil }
                if command.cmd == LC_UUID, command.cmdsize >= MemoryLayout<uuid_command>.size,
                   let id = read(uuid_command.self, offset) {
                    uuid = UUID(uuid: id.uuid).uuidString
                }
                if !candidates.isEmpty, command.cmd == LC_SEGMENT_64, let segment = read(segment_command_64.self, offset) {
                    var pos = offset + MemoryLayout<segment_command_64>.size
                    for _ in 0..<segment.nsects {
                        guard pos + MemoryLayout<section_64>.size <= end,
                              let section = read(section_64.self, pos) else { return nil }
                        pos += MemoryLayout<section_64>.size
                        guard section.flags & UInt32(SECTION_TYPE) == S_CSTRING_LITERALS else { continue }
                        let start = base + Int(section.offset)
                        guard start <= limit, section.size <= UInt64(limit - start) else { return nil }
                        let range = start..<(start + Int(section.size))
                        for key in candidates {
                            let pattern = Data((key + "\0").utf8)
                            var from = start
                            while from < range.upperBound, let hit = data.range(of: pattern, in: from..<range.upperBound) {
                                if hit.lowerBound == start || bytes[hit.lowerBound - 1] == 0 {
                                    found.insert(key)
                                    break
                                }
                                from = hit.upperBound
                            }
                        }
                    }
                }
                offset = end
            }
            guard let uuid else { return nil }
            return DriverImage(uuid: uuid, fileType: header.filetype, keys: found)
        }
    }
}
