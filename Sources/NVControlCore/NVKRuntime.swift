import Foundation
import IOKit

/// Per-application graphics backend selection.
/// Never modifies global macOS Metal (NVMTLDriver), WindowServer, or default system OpenGL.
public enum AppGraphicsBackend: String, Codable, CaseIterable, Identifiable, Sendable {
    case systemDefault
    case nativeVulkanNVK
    case openglZink
    case javaVulkanNVK

    public var id: String { rawValue }
}

/// Optional per-app runtime flags for Native Mesa NVK Vulkan / OpenGL Zink launches.
/// Only keys verified in the installed WSI / Zink / renderer binaries are emitted on launch.
public struct NVKLaunchOptions: Codable, Equatable, Hashable, Sendable {
    public var hud: Bool
    public var vramSpill: Bool
    public var mailbox: Bool
    public var mailboxVsync: Bool
    public var glThread: Bool
    public var runtimeDirectory: String?
    public var zinkAsyncSwap: Bool
    public var zinkNoError: Bool
    public var zinkDescriptorBuffer: Bool
    public var asyncSubmitThread: Bool

    public init(
        hud: Bool = false,
        vramSpill: Bool = true,
        mailbox: Bool = true,
        mailboxVsync: Bool = false,
        glThread: Bool = true,
        runtimeDirectory: String? = nil,
        zinkAsyncSwap: Bool = false,
        zinkNoError: Bool = false,
        zinkDescriptorBuffer: Bool = false,
        asyncSubmitThread: Bool = false
    ) {
        self.hud = hud
        self.vramSpill = vramSpill
        self.mailbox = mailbox
        self.mailboxVsync = mailboxVsync
        self.glThread = glThread
        self.runtimeDirectory = runtimeDirectory
        self.zinkAsyncSwap = zinkAsyncSwap
        self.zinkNoError = zinkNoError
        self.zinkDescriptorBuffer = zinkDescriptorBuffer
        self.asyncSubmitThread = asyncSubmitThread
    }

    private enum CodingKeys: String, CodingKey {
        case hud, vramSpill, mailbox, mailboxVsync, glThread
        case runtimeDirectory, zinkAsyncSwap, zinkNoError, zinkDescriptorBuffer, asyncSubmitThread
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hud = try c.decodeIfPresent(Bool.self, forKey: .hud) ?? false
        vramSpill = try c.decodeIfPresent(Bool.self, forKey: .vramSpill) ?? true
        mailbox = try c.decodeIfPresent(Bool.self, forKey: .mailbox) ?? true
        mailboxVsync = try c.decodeIfPresent(Bool.self, forKey: .mailboxVsync) ?? false
        glThread = try c.decodeIfPresent(Bool.self, forKey: .glThread) ?? true
        runtimeDirectory = try c.decodeIfPresent(String.self, forKey: .runtimeDirectory)
        zinkAsyncSwap = try c.decodeIfPresent(Bool.self, forKey: .zinkAsyncSwap) ?? false
        zinkNoError = try c.decodeIfPresent(Bool.self, forKey: .zinkNoError) ?? false
        zinkDescriptorBuffer = try c.decodeIfPresent(Bool.self, forKey: .zinkDescriptorBuffer) ?? false
        asyncSubmitThread = try c.decodeIfPresent(Bool.self, forKey: .asyncSubmitThread) ?? false
    }
}

public struct NVRMBridgeInfo: Equatable, Sendable {
    public let present: Bool
    public let version: Int?
    public let userClientClass: String?
    public let chipName: String?
    public let acceleratorIDs: Set<UInt64>
    public let allHaveFullBAR: Bool

    public init(present: Bool = false, version: Int? = nil, userClientClass: String? = nil, chipName: String? = nil,
                acceleratorIDs: Set<UInt64> = [], allHaveFullBAR: Bool = false) {
        self.present = present
        self.version = version
        self.userClientClass = userClientClass
        self.chipName = chipName
        self.acceleratorIDs = acceleratorIDs
        self.allHaveFullBAR = allHaveFullBAR
    }
}

public struct NVKLiveProbeResult: Equatable, Sendable {
    public let ok: Bool
    public let deviceSummary: String
    public let vulkanVersion: String?
    public let detail: String

    public init(ok: Bool, deviceSummary: String = "", vulkanVersion: String? = nil, detail: String) {
        self.ok = ok
        self.deviceSummary = deviceSummary
        self.vulkanVersion = vulkanVersion
        self.detail = detail
    }
}

/// Live, machine-probed state of an optional parallel Mesa NVK Vulkan + Zink OpenGL runtime.
/// Never hardcoded to any single macOS release or hardware model: discovers bridge & binaries dynamically.
public struct NVKRuntimeInfo: Equatable, Sendable {
    public var bridgePresent: Bool
    public var bridgeVersion: Int?
    public var bridgeUserClient: String?
    public var bridgeChipName: String?
    public var acceleratorIDs: Set<UInt64> = []
    public var allHaveFullBAR = false

    public var rootPath: String?
    public var vulkanIcdPath: String?
    public var vulkanApiVersion: String?
    public var wsiLibraryPath: String?
    public var wsiUUID: String?
    public var wsiSupportedKeys: Set<String>
    public var rendererLibraryPath: String?
    public var rendererUUID: String?
    public var rendererSupportedKeys: Set<String>

    public var zinkLibraryPath: String?
    public var zinkCglLibraryPath: String?
    public var zinkInterposeLibraryPath: String?
    public var zinkUUID: String?
    public var zinkSupportedKeys: Set<String>

    public var probeBinaryPath: String?
    public var vulkanLauncherPath: String?
    public var zinkLauncherPath: String?
    public var minecraftLauncherPath: String?

    public static let empty = NVKRuntimeInfo()

    public init(
        bridgePresent: Bool = false,
        bridgeVersion: Int? = nil,
        bridgeUserClient: String? = nil,
        bridgeChipName: String? = nil,
        rootPath: String? = nil,
        vulkanIcdPath: String? = nil,
        vulkanApiVersion: String? = nil,
        wsiLibraryPath: String? = nil,
        wsiUUID: String? = nil,
        wsiSupportedKeys: Set<String> = [],
        rendererLibraryPath: String? = nil,
        rendererUUID: String? = nil,
        rendererSupportedKeys: Set<String> = [],
        zinkLibraryPath: String? = nil,
        zinkCglLibraryPath: String? = nil,
        zinkInterposeLibraryPath: String? = nil,
        zinkUUID: String? = nil,
        zinkSupportedKeys: Set<String> = [],
        probeBinaryPath: String? = nil,
        vulkanLauncherPath: String? = nil,
        zinkLauncherPath: String? = nil,
        minecraftLauncherPath: String? = nil
    ) {
        self.bridgePresent = bridgePresent
        self.bridgeVersion = bridgeVersion
        self.bridgeUserClient = bridgeUserClient
        self.bridgeChipName = bridgeChipName
        self.rootPath = rootPath
        self.vulkanIcdPath = vulkanIcdPath
        self.vulkanApiVersion = vulkanApiVersion
        self.wsiLibraryPath = wsiLibraryPath
        self.wsiUUID = wsiUUID
        self.wsiSupportedKeys = wsiSupportedKeys
        self.rendererLibraryPath = rendererLibraryPath
        self.rendererUUID = rendererUUID
        self.rendererSupportedKeys = rendererSupportedKeys
        self.zinkLibraryPath = zinkLibraryPath
        self.zinkCglLibraryPath = zinkCglLibraryPath
        self.zinkInterposeLibraryPath = zinkInterposeLibraryPath
        self.zinkUUID = zinkUUID
        self.zinkSupportedKeys = zinkSupportedKeys
        self.probeBinaryPath = probeBinaryPath
        self.vulkanLauncherPath = vulkanLauncherPath
        self.zinkLauncherPath = zinkLauncherPath
        self.minecraftLauncherPath = minecraftLauncherPath
    }

    public var isVulkanReady: Bool {
        bridgePresent && (bridgeVersion ?? 0) >= 2 && bridgeUserClient == "NVSharedUserClient"
            && rootPath != nil && vulkanIcdPath != nil && wsiLibraryPath != nil && wsiUUID != nil
            && rendererLibraryPath != nil && rendererUUID != nil
    }

    public var isZinkReady: Bool {
        isVulkanReady && zinkLibraryPath != nil && zinkCglLibraryPath != nil && zinkInterposeLibraryPath != nil && zinkUUID != nil
    }

    public var supportsZinkDescriptorBuffer: Bool {
        // A Metal filter does not constrain Vulkan enumeration. Keep the conservative
        // descriptor mode if any accelerator has a small or unknown BAR aperture.
        isZinkReady && allHaveFullBAR
            && zinkSupportedKeys.contains("ZINK_DESCRIPTORS")
            && rendererSupportedKeys.contains("VK_EXT_descriptor_buffer")
            && rendererSupportedKeys.contains("VK_EXT_non_seamless_cube_map")
    }

    public var supportsZinkNoError: Bool {
        isZinkReady && zinkSupportedKeys.contains("NVKZINK_NO_ERROR")
    }

    public var supportsAsyncSubmitThread: Bool {
        isVulkanReady && rendererSupportedKeys.contains("MESA_VK_ENABLE_SUBMIT_THREAD")
    }

    public var hasAnyComponent: Bool {
        bridgePresent || rootPath != nil
    }

    /// True ONLY when this Mac's driver + runtime genuinely supports launching apps on NVK Vulkan or OpenGL Zink.
    public var supportsAnyAlternativeBackend: Bool {
        isVulkanReady || isZinkReady
    }

    /// Only backends actually supported by the installed driver & runtime on this Mac.
    public var availableBackends: [AppGraphicsBackend] {
        var result: [AppGraphicsBackend] = [.systemDefault]
        if isVulkanReady {
            result.append(.nativeVulkanNVK)
            result.append(.javaVulkanNVK)
        }
        if isZinkReady {
            result.append(.openglZink)
        }
        return result
    }

    public func supportsBackend(_ backend: AppGraphicsBackend, on devices: [LaunchGPU]) -> Bool {
        guard supportsBackend(backend) else { return false }
        return backend == .systemDefault || devices.isEmpty || devices.contains { acceleratorIDs.contains($0.id) }
    }

    public var lwjglJvmFlag: String? {
        guard isVulkanReady, let wsi = wsiLibraryPath else { return nil }
        return "-Dorg.lwjgl.vulkan.libname=\(wsi)"
    }

    public var prismVulkanWrapperCommand: String? {
        guard isVulkanReady, let launcher = vulkanLauncherPath else { return nil }
        return LaunchText.launcherFlags([launcher])
    }

    public var prismZinkWrapperCommand: String? {
        guard isZinkReady, let launcher = zinkLauncherPath else { return nil }
        return LaunchText.launcherFlags([launcher])
    }

    public var steamVulkanLaunchOption: String? {
        guard isVulkanReady, let launcher = vulkanLauncherPath else { return nil }
        return "\(LaunchText.shellQuote(launcher)) %command%"
    }

    public var steamZinkLaunchOption: String? {
        guard isZinkReady, let launcher = zinkLauncherPath else { return nil }
        return "\(LaunchText.shellQuote(launcher)) %command%"
    }

    public var hasLauncherPresets: Bool {
        lwjglJvmFlag != nil || prismVulkanWrapperCommand != nil || prismZinkWrapperCommand != nil
    }

    public func supportsBackend(_ backend: AppGraphicsBackend) -> Bool {
        switch backend {
        case .systemDefault: return true
        case .nativeVulkanNVK, .javaVulkanNVK: return isVulkanReady
        case .openglZink: return isZinkReady
        }
    }

    private static var mesaShaderCacheDir: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/NVK-MesaShaderCache").path
    }

    public var supportsVramSpill: Bool {
        wsiSupportedKeys.contains("NVK_VRAM_SPILL") || rendererSupportedKeys.contains("NVK_VRAM_SPILL")
    }

    public func launchEnvironment(for backend: AppGraphicsBackend, options: NVKLaunchOptions = NVKLaunchOptions()) throws -> [(String, String)] {
        guard backend != .systemDefault else { return [] }
        guard supportsBackend(backend), let root = rootPath, let icd = vulkanIcdPath,
              let renderer = rendererLibraryPath else {
            throw ConfigurationError.unsupported(backend.rawValue)
        }

        // Match the fork's ICD and WSI. Leave allocation sizes and BAR budgets to nvkmd_darwin.
        var pairs = [
            ("VK_DRIVER_FILES", icd), ("VK_ICD_FILENAMES", icd),
            ("MESA_SHADER_CACHE_DIR", Self.mesaShaderCacheDir),
            ("MESA_SHADER_CACHE_MAX_SIZE", "2G")
        ]
        if let directory = options.runtimeDirectory {
            guard directory.hasPrefix("/"), !directory.contains("\0"),
                  URL(fileURLWithPath: directory).standardizedFileURL.resolvingSymlinksInPath().path == root else {
                throw ConfigurationError.unsupported(directory)
            }
            pairs.append(("NVK_RUNTIME_DIR", root))
        }
        if wsiSupportedKeys.contains("NVK_WSI_BACKEND_LIB") {
            pairs.append(("NVK_WSI_BACKEND_LIB", renderer))
        }
        if supportsVramSpill {
            pairs.append(("NVK_VRAM_SPILL", options.vramSpill ? "1" : "0"))
        }
        if backend == .openglZink, let interpose = zinkInterposeLibraryPath, let cgl = zinkCglLibraryPath {
            pairs += [("DYLD_LIBRARY_PATH", root), ("DYLD_INSERT_LIBRARIES", interpose)]
            if zinkSupportedKeys.contains("NVK_ZINK_CGL_LIB") {
                pairs.append(("NVK_ZINK_CGL_LIB", cgl))
            }
            if zinkSupportedKeys.contains("NVKZINK_GLTHREAD") {
                pairs.append(("NVKZINK_GLTHREAD", options.glThread ? "1" : "0"))
            }
            // Only enqueue swaps on GLThread when explicitly requested.
            if zinkSupportedKeys.contains("NVKZINK_ASYNC_SWAP") {
                pairs.append(("NVKZINK_ASYNC_SWAP", options.glThread && options.zinkAsyncSwap ? "1" : "0"))
            }
            if zinkSupportedKeys.contains("msaaopt") {
                pairs.append(("ZINK_DEBUG", "msaaopt"))
            }
            if options.zinkNoError && supportsZinkNoError {
                pairs.append(("NVKZINK_NO_ERROR", "1"))
            }
            if options.zinkDescriptorBuffer && supportsZinkDescriptorBuffer {
                pairs.append(("ZINK_DESCRIPTORS", "db"))
            } else if zinkSupportedKeys.isSuperset(of: ["ZINK_DESCRIPTORS", "lazy"]) {
                pairs.append(("ZINK_DESCRIPTORS", "lazy"))
            }
        }
        appendWsiOptions(&pairs, options: options)
        return pairs
    }

    private func appendWsiOptions(_ pairs: inout [(String, String)], options: NVKLaunchOptions) {
        if options.hud && wsiSupportedKeys.contains("NVK_HUD") {
            pairs.append(("NVK_HUD", "1"))
        }
        if !options.mailbox && wsiSupportedKeys.contains("NVK_MAILBOX") {
            pairs.append(("NVK_MAILBOX", "0"))
        }
        if options.mailbox && options.mailboxVsync && wsiSupportedKeys.contains("NVK_MAILBOX_VSYNC") {
            pairs.append(("NVK_MAILBOX_VSYNC", "1"))
        }
        if options.asyncSubmitThread && supportsAsyncSubmitThread {
            pairs.append(("MESA_VK_ENABLE_SUBMIT_THREAD", "1"))
        }
    }
}

public enum NVKRuntimeProbe {
    public static let knownWsiKeys: [String] = [
        "NVK_WSI_BACKEND_LIB", "NVK_VRAM_SPILL",
        "NVK_HUD",
        "NVK_MAILBOX",
        "NVK_MAILBOX_VSYNC",
        "NVK_ASYNC_PRESENT",
        "NVK_WSI_PRESENT_MODE"
    ]

    public static let knownRendererKeys: [String] = [
        "NVK_VRAM_SPILL", "MESA_VK_ENABLE_SUBMIT_THREAD",
        "VK_EXT_descriptor_buffer",
        "VK_EXT_non_seamless_cube_map"
    ]

    public static let knownZinkKeys: [String] = [
        "NVKZINK_GLTHREAD", "NVKZINK_ASYNC_SWAP", "lazy", "NVKZINK_NO_ERROR",
        "ZINK_DESCRIPTORS",
        "msaaopt"
    ]

    public static var defaultSearchRoots: [String] {
        searchRoots(environment: ProcessInfo.processInfo.environment)
    }

    static func searchRoots(environment: [String: String]) -> [String] {
        if let custom = environment["NVK_RUNTIME_DIR"], !custom.isEmpty {
            return [(custom as NSString).expandingTildeInPath]
        }
        return ["/Library/NVDriver/nvk", "/usr/local/lib/nvk"]
    }

    public static func detectKernelBridge() -> NVRMBridgeInfo {
        var entries: [UInt64: [String: Any]] = [:]
        for name in ["IOAccelerator", "NVAccelerator"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS,
                  iterator != 0 else { continue }
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                var id: UInt64 = 0
                var properties: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS, entries[id] == nil,
                      IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                      let dict = properties?.takeRetainedValue() as? [String: Any] else { continue }
                entries[id] = dict
            }
        }
        return kernelBridge(entries)
    }

    static func kernelBridge(_ entries: [UInt64: [String: Any]]) -> NVRMBridgeInfo {
        var ids = Set<UInt64>()
        var version = 0
        var chip: String?
        var fullBAR = true
        for id in entries.keys.sorted() {
            guard id != 0, let dict = entries[id] else { continue }
            let nested = dict["NVCLASS"] as? [String: Any] ?? [:]
            // NVAccelerator publishes the ABI on the service. Its shared client
            // is created on demand and need not appear as a separate service.
            let raw = dict["NVKernelDarwinABIVersion"] ?? nested["NVKernelDarwinABIVersion"]
            let client = NVDriverProbe.asciiProperty(dict["IOUserClientClass"] ?? nested["IOUserClientClass"])
            guard let abi = (raw as? NSNumber)?.intValue ?? (raw as? String).flatMap(Int.init), abi >= 2,
                  client == nil || client == "NVSharedUserClient" || client?.hasPrefix("IOAccel") == true else { continue }
            var gpu = NVDriverGpuInfo()
            NVDriverProbe.applyAcceleratorProperties(dict, to: &gpu)
            ids.insert(id)
            fullBAR = fullBAR && gpu.isFullReBAR
            if abi > version {
                version = abi
                chip = NVDriverProbe.asciiProperty(dict["NVChipName"] ?? nested["NVChipName"] ?? dict["model"])
            }
        }
        guard !ids.isEmpty else { return NVRMBridgeInfo() }
        return NVRMBridgeInfo(present: true, version: version, userClientClass: "NVSharedUserClient",
                              chipName: chip, acceleratorIDs: ids, allHaveFullBAR: fullBAR)
    }

    public static func detect(
        searchRoots: [String]? = nil,
        kernelBridge: NVRMBridgeInfo? = nil
    ) -> NVKRuntimeInfo {
        let bridge = kernelBridge ?? detectKernelBridge()
        var base = NVKRuntimeInfo(
            bridgePresent: bridge.present,
            bridgeVersion: bridge.version,
            bridgeUserClient: bridge.userClientClass,
            bridgeChipName: bridge.chipName
        )

        base.acceleratorIDs = bridge.acceleratorIDs
        base.allHaveFullBAR = bridge.allHaveFullBAR
        var partial: NVKRuntimeInfo?
        let fm = FileManager.default
        let roots = searchRoots ?? defaultSearchRoots

        for root in roots where root.hasPrefix("/") {
            var info = base
            let rootURL = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
            guard !rootURL.path.contains(":"), !rootURL.path.contains(where: \.isNewline) else { continue }
            let wsiURL = rootURL.appendingPathComponent("libnvk_nvdriver_wsi.dylib")
            let rendererCandidates = [
                rootURL.appendingPathComponent("libvulkan_nouveau.dylib"),
                rootURL.appendingPathComponent("libnvk_renderer.dylib")
            ]
            guard fm.fileExists(atPath: wsiURL.path) || rendererCandidates.contains(where: { fm.fileExists(atPath: $0.path) }) else {
                continue
            }

            info.rootPath = rootURL.path

            if fm.fileExists(atPath: wsiURL.path),
               let wsiImage = DriverImage.readDylib(wsiURL, candidates: knownWsiKeys) {
                info.wsiLibraryPath = wsiURL.path
                info.wsiUUID = wsiImage.uuid
                info.wsiSupportedKeys = wsiImage.keys
            }

            for candidate in rendererCandidates where fm.fileExists(atPath: candidate.path) {
                if let rImg = DriverImage.readDylib(candidate, candidates: knownRendererKeys) {
                    info.rendererLibraryPath = candidate.path
                    info.rendererUUID = rImg.uuid
                    info.rendererSupportedKeys = rImg.keys
                    break
                }
            }

            // Parse ICD JSON genuinely from disk instead of assuming API version.
            let icdCandidates = [
                rootURL.appendingPathComponent("icd.d/nvk_nvdriver_icd.json"),
                rootURL.appendingPathComponent("icd.d/nouveau_icd.json")
            ]
            for icdURL in icdCandidates where fm.fileExists(atPath: icdURL.path) {
                if let parsed = parseICD(at: icdURL, fileManager: fm),
                   URL(fileURLWithPath: parsed.libraryPath).resolvingSymlinksInPath() == wsiURL.resolvingSymlinksInPath() {
                    info.vulkanIcdPath = icdURL.path
                    info.vulkanApiVersion = parsed.apiVersion
                    break
                }
            }

            // Zink OpenGL-on-NVK requires all three verified native libraries.
            let zinkURL = rootURL.appendingPathComponent("libnvk_zink.dylib")
            let cglURL = rootURL.appendingPathComponent("libnvk_cgl.dylib")
            let interposeURL = rootURL.appendingPathComponent("libnvk_zink_interpose.dylib")
            if fm.fileExists(atPath: zinkURL.path),
               fm.fileExists(atPath: cglURL.path),
               fm.fileExists(atPath: interposeURL.path),
               let zinkImg = DriverImage.readDylib(zinkURL, candidates: knownZinkKeys),
               DriverImage.readDylib(cglURL) != nil,
               let interpose = DriverImage.readDylib(interposeURL, candidates: ["NVK_ZINK_CGL_LIB"]),
               rootURL.appendingPathComponent("libvulkan.1.dylib").resolvingSymlinksInPath() == wsiURL.resolvingSymlinksInPath() {
                info.zinkLibraryPath = zinkURL.path
                info.zinkCglLibraryPath = cglURL.path
                info.zinkInterposeLibraryPath = interposeURL.path
                info.zinkUUID = zinkImg.uuid
                info.zinkSupportedKeys = zinkImg.keys.union(interpose.keys)
            }

            let binDir = rootURL.appendingPathComponent("bin")
            for probeName in ["nvkmd_darwin_stage1_test", "nvk_probe"] {
                let candidate = binDir.appendingPathComponent(probeName).path
                if fm.isExecutableFile(atPath: candidate) {
                    info.probeBinaryPath = candidate
                    break
                }
            }
            let vkLauncher = binDir.appendingPathComponent("run-vulkan-nvk").path
            if fm.isExecutableFile(atPath: vkLauncher) { info.vulkanLauncherPath = vkLauncher }
            let zinkLauncher = binDir.appendingPathComponent("run-opengl-zink").path
            if fm.isExecutableFile(atPath: zinkLauncher) { info.zinkLauncherPath = zinkLauncher }
            let mcLauncher = binDir.appendingPathComponent("run-minecraft-nvk").path
            if fm.isExecutableFile(atPath: mcLauncher) { info.minecraftLauncherPath = mcLauncher }
            if info.isVulkanReady { return info }
            if partial == nil { partial = info }
        }
        return partial ?? base
    }

    private static func parseICD(at url: URL, fileManager fm: FileManager) -> (libraryPath: String, apiVersion: String?)? {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let icd = json["ICD"] as? [String: Any],
              let libPath = icd["library_path"] as? String,
              !libPath.isEmpty, !libPath.contains("\0"),
              let api = icd["api_version"] as? String, validVersion(api),
              let format = json["file_format_version"] as? String, validVersion(format) else { return nil }
        let resolvedLib: String
        if libPath.hasPrefix("/") {
            resolvedLib = libPath
        } else {
            resolvedLib = url.deletingLastPathComponent().appendingPathComponent(libPath).standardizedFileURL.path
        }
        guard fm.fileExists(atPath: resolvedLib) else { return nil }
        return (resolvedLib, api)
    }

    private static func validVersion(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { UInt32($0) != nil }
    }

    public static func runLiveProbe(runtime: NVKRuntimeInfo) async -> NVKLiveProbeResult {
        guard runtime.isVulkanReady else {
            return NVKLiveProbeResult(ok: false, detail: "NVSharedUserClient ABI v2 or NVK runtime unavailable")
        }
        guard let probeBin = runtime.probeBinaryPath else {
            return NVKLiveProbeResult(ok: false, detail: "NVK probe binary not found in runtime")
        }
        let res = await NVDriverProbe.runProcess(executable: probeBin, arguments: [], timeoutSeconds: 10.0)
        let combined = [res.stdout, res.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        let lines = combined.split(separator: "\n").map(String.init)
        let gpuLine = lines.first(where: { $0.contains("GPU[0]:") || $0.trimmingCharacters(in: .whitespaces).hasPrefix("GPU:") })?
            .trimmingCharacters(in: .whitespaces) ?? ""
        var vkVer = runtime.vulkanApiVersion
        if let range = gpuLine.range(of: "Vulkan ") {
            let tail = gpuLine[range.upperBound...]
            let token = tail.split(whereSeparator: { $0 == " " || $0 == "|" }).first
            if let token { vkVer = String(token) }
        }
        let passed = res.exitCode == 0 && (combined.contains("ALL STAGE 1 TESTS PASSED") || combined.contains("NVK_PROBE_ALL_PASS"))
        if passed {
            let tag = combined.contains("ALL STAGE 1 TESTS PASSED") ? "NVKMD_DARWIN_PASS" : "NVK_PROBE_ALL_PASS"
            let detail = gpuLine.isEmpty ? tag : gpuLine
            return NVKLiveProbeResult(ok: true, deviceSummary: gpuLine, vulkanVersion: vkVer, detail: detail)
        }
        let errLine = lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "exit=\(res.exitCode)"
        return NVKLiveProbeResult(ok: false, deviceSummary: gpuLine, vulkanVersion: vkVer, detail: errLine)
    }
}
