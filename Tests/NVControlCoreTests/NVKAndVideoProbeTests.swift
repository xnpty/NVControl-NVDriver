import Foundation
import MachO
import XCTest
@testable import NVControlCore

final class NVKAndVideoProbeTests: XCTestCase {
    private func fakeRuntime(
        bridge: Bool = true,
        vulkan: Bool = true,
        zink: Bool = true,
        wsiKeys: Set<String> = ["NVK_HUD", "NVK_MAILBOX", "NVK_MAILBOX_VSYNC"],
        root: String = "/Library/NVDriver/nvk"
    ) -> NVKRuntimeInfo {
        var runtime = NVKRuntimeInfo(
            bridgePresent: bridge,
            bridgeVersion: bridge ? 2 : nil,
            bridgeUserClient: bridge ? "NVSharedUserClient" : nil,
            rootPath: vulkan ? root : nil,
            vulkanIcdPath: vulkan ? "\(root)/icd.d/nvk_nvdriver_icd.json" : nil,
            vulkanApiVersion: vulkan ? "1.4.303" : nil,
            wsiLibraryPath: vulkan ? "\(root)/libnvk_nvdriver_wsi.dylib" : nil,
            wsiUUID: vulkan ? "11111111-2222-3333-4444-555555555555" : nil,
            wsiSupportedKeys: wsiKeys,
            rendererLibraryPath: vulkan ? "\(root)/libnvk_renderer.dylib" : nil,
            rendererUUID: vulkan ? "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE" : nil,
            rendererSupportedKeys: vulkan ? ["MESA_VK_ENABLE_SUBMIT_THREAD", "VK_EXT_descriptor_buffer", "VK_EXT_non_seamless_cube_map"] : [],
            zinkLibraryPath: zink ? "\(root)/libnvk_zink.dylib" : nil,
            zinkCglLibraryPath: zink ? "\(root)/libnvk_cgl.dylib" : nil,
            zinkInterposeLibraryPath: zink ? "\(root)/libnvk_zink_interpose.dylib" : nil,
            zinkUUID: zink ? "99999999-8888-7777-6666-555555555555" : nil,
            zinkSupportedKeys: zink ? ["NVKZINK_NO_ERROR", "NVKZINK_GLTHREAD", "NVKZINK_ASYNC_SWAP", "ZINK_DESCRIPTORS", "lazy", "msaaopt"] : [],
            vulkanLauncherPath: vulkan ? "\(root)/bin/run-vulkan-nvk" : nil,
            zinkLauncherPath: zink ? "\(root)/bin/run-opengl-zink" : nil
        )
        runtime.allHaveFullBAR = true
        return runtime
    }

    func testProfileRuntimeOverridesDoNotMixInstallations() throws {
        let rt = fakeRuntime(root: "/opt/Example Runtime")
        let options = NVKLaunchOptions(runtimeDirectory: rt.rootPath)
        let profile = AppOverrideProfile(appName: "Launcher", appPath: "/Applications/Launcher.app",
                                         bundleId: "", envOverrides: [:], graphicsBackend: .openglZink,
                                         nvkOptions: options)
        let saved = try JSONDecoder().decode(AppOverrideProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(saved.nvkOptions?.runtimeDirectory, rt.rootPath)
        let plan = try saved.launchPlan(using: [], nvkRuntime: rt)
        let env = Dictionary(uniqueKeysWithValues: plan.environment)
        XCTAssertEqual(env["NVK_RUNTIME_DIR"], rt.rootPath)
        XCTAssertEqual(env["DYLD_LIBRARY_PATH"], rt.rootPath)
        XCTAssertEqual(env["VK_DRIVER_FILES"], rt.vulkanIcdPath)
        XCTAssertThrowsError(try saved.launchPlan(using: [], nvkRuntime: fakeRuntime()))
        XCTAssertThrowsError(try saved.launchPlan(using: [], nvkRuntime: .empty))
        XCTAssertFalse(try rt.launchEnvironment(for: .openglZink).contains { $0.0 == "NVK_RUNTIME_DIR" })
    }

    func testZinkAsyncSwapRequiresOptInAndGLThread() throws {
        var rt = fakeRuntime()
        var options = try JSONDecoder().decode(NVKLaunchOptions.self, from: Data(#"{"glThread":true}"#.utf8))
        func swapValue(_ backend: AppGraphicsBackend = .openglZink) throws -> String? {
            try rt.launchEnvironment(for: backend, options: options).first { $0.0 == "NVKZINK_ASYNC_SWAP" }?.1
        }
        XCTAssertEqual(try swapValue(), "0")
        options.zinkAsyncSwap = true
        options = try JSONDecoder().decode(NVKLaunchOptions.self, from: JSONEncoder().encode(options))
        XCTAssertEqual(try swapValue(), "1")
        XCTAssertNil(try swapValue(.nativeVulkanNVK))
        options.glThread = false
        XCTAssertEqual(try swapValue(), "0")
        rt.zinkSupportedKeys.remove("NVKZINK_ASYNC_SWAP")
        XCTAssertNil(try swapValue())
    }

    func testAbsentRuntimeHidesBackendsAndRejectsNVKLaunch() {
        let absent = NVKRuntimeProbe.detect(searchRoots: ["/nonexistent/path/nvk"], kernelBridge: NVRMBridgeInfo())
        XCTAssertFalse(absent.hasAnyComponent)
        XCTAssertFalse(absent.isVulkanReady)
        XCTAssertFalse(absent.isZinkReady)
        XCTAssertNil(absent.lwjglJvmFlag)
        XCTAssertTrue(absent.supportsBackend(.systemDefault))
        XCTAssertFalse(absent.supportsBackend(.nativeVulkanNVK))
        XCTAssertFalse(absent.supportsBackend(.openglZink))
        XCTAssertFalse(absent.supportsBackend(.javaVulkanNVK))

        let profile = AppOverrideProfile(
            appName: "Game", appPath: "/Applications/Game.app", bundleId: "com.test.game",
            envOverrides: [:], graphicsBackend: .nativeVulkanNVK
        )
        XCTAssertFalse(profile.isCompatible(with: DriverSupport(), nvkRuntime: absent))
        XCTAssertThrowsError(try profile.launchArguments(using: [], nvkRuntime: absent))
    }

    func testBridgeWithoutUserspaceOrUserspaceWithoutBridgeNeverClaimsReady() {
        let bridgeOnly = fakeRuntime(bridge: true, vulkan: false, zink: false)
        XCTAssertTrue(bridgeOnly.hasAnyComponent)
        XCTAssertFalse(bridgeOnly.isVulkanReady)
        XCTAssertFalse(bridgeOnly.isZinkReady)
        XCTAssertFalse(bridgeOnly.supportsAnyAlternativeBackend)
        XCTAssertEqual(bridgeOnly.availableBackends, [.systemDefault])

        let userspaceOnly = fakeRuntime(bridge: false, vulkan: true, zink: true)
        XCTAssertTrue(userspaceOnly.hasAnyComponent)
        XCTAssertFalse(userspaceOnly.isVulkanReady)
        XCTAssertFalse(userspaceOnly.isZinkReady)
        XCTAssertFalse(userspaceOnly.supportsAnyAlternativeBackend)
        XCTAssertEqual(userspaceOnly.availableBackends, [.systemDefault])

        let vulkanOnly = fakeRuntime(bridge: true, vulkan: true, zink: false)
        XCTAssertTrue(vulkanOnly.supportsAnyAlternativeBackend)
        XCTAssertEqual(vulkanOnly.availableBackends, [.systemDefault, .nativeVulkanNVK, .javaVulkanNVK])
    }

    func testNativeVulkanAndZinkLaunchArgumentsRespectVerifiedWsiKeys() throws {
        let rt = fakeRuntime(bridge: true, vulkan: true, zink: true, wsiKeys: ["NVK_HUD", "NVK_MAILBOX"])

        let vkProfile = AppOverrideProfile(
            appName: "WineApp", appPath: "/Applications/Wine.app", bundleId: "com.test.wine",
            envOverrides: [:],
            graphicsBackend: .nativeVulkanNVK,
            nvkOptions: NVKLaunchOptions(hud: true, vramSpill: true, mailbox: false, mailboxVsync: true, glThread: true)
        )
        let vkArgs = try vkProfile.launchArguments(using: [], nvkRuntime: rt)
        XCTAssertTrue(vkArgs.contains("VK_DRIVER_FILES=/Library/NVDriver/nvk/icd.d/nvk_nvdriver_icd.json"))
        XCTAssertTrue(vkArgs.contains("MESA_SHADER_CACHE_MAX_SIZE=2G"))
        XCTAssertTrue(vkArgs.contains(where: { $0.hasPrefix("MESA_SHADER_CACHE_DIR=") }))
        XCTAssertTrue(vkArgs.contains("NVK_HUD=1"))
        XCTAssertTrue(vkArgs.contains("NVK_MAILBOX=0"))
        // NVK_MAILBOX_VSYNC is NOT in wsiKeys, so must never be emitted!
        XCTAssertFalse(vkArgs.contains(where: { $0.hasPrefix("NVK_MAILBOX_VSYNC=") }))

        let zinkProfile = AppOverrideProfile(
            appName: "GLGame", appPath: "/Applications/GLGame.app", bundleId: "com.test.gl",
            envOverrides: [:],
            graphicsBackend: .openglZink,
            nvkOptions: NVKLaunchOptions(hud: false, vramSpill: true, mailbox: true, mailboxVsync: false, glThread: true, zinkNoError: true, zinkDescriptorBuffer: true, asyncSubmitThread: true)
        )
        let zinkArgs = try zinkProfile.launchArguments(using: [], nvkRuntime: rt)
        XCTAssertFalse(zinkArgs.contains(where: { $0.hasPrefix("NVKZINK_PRESENT=") || $0.hasPrefix("NVKZINK_ASYNC_PRESENT=") }))
        XCTAssertTrue(zinkArgs.contains("NVKZINK_GLTHREAD=1"))
        XCTAssertTrue(zinkArgs.contains("ZINK_DEBUG=msaaopt"))
        XCTAssertTrue(zinkArgs.contains("NVKZINK_NO_ERROR=1"))
        XCTAssertTrue(zinkArgs.contains("ZINK_DESCRIPTORS=db"))
        XCTAssertTrue(zinkArgs.contains("MESA_VK_ENABLE_SUBMIT_THREAD=1"))
        XCTAssertFalse(zinkArgs.contains(where: { $0.hasPrefix("NVK_CMDMEM_RECYCLE=") }))
        XCTAssertTrue(zinkArgs.contains("MESA_SHADER_CACHE_MAX_SIZE=2G"))
        XCTAssertTrue(zinkArgs.contains("DYLD_LIBRARY_PATH=/Library/NVDriver/nvk"))
        XCTAssertTrue(zinkArgs.contains("DYLD_INSERT_LIBRARIES=/Library/NVDriver/nvk/libnvk_zink_interpose.dylib"))

        // When binary lacks ZINK_DESCRIPTORS / NVKZINK_NO_ERROR / MESA_VK_ENABLE_SUBMIT_THREAD, none may be emitted!
        var minimalRt = rt
        minimalRt.zinkSupportedKeys = []
        minimalRt.rendererSupportedKeys = []
        let minimalArgs = try zinkProfile.launchArguments(using: [], nvkRuntime: minimalRt)
        XCTAssertFalse(minimalArgs.contains(where: { $0.hasPrefix("ZINK_DESCRIPTORS=") }))
        XCTAssertFalse(minimalArgs.contains(where: { $0.hasPrefix("NVKZINK_NO_ERROR=") }))
        XCTAssertFalse(minimalArgs.contains(where: { $0.hasPrefix("MESA_VK_ENABLE_SUBMIT_THREAD=") }))
        XCTAssertFalse(minimalArgs.contains(where: { $0.hasPrefix("ZINK_DEBUG=") }))

        let javaProfile = AppOverrideProfile(
            appName: "Prism", appPath: "/Applications/Prism.app", bundleId: "org.prism",
            envOverrides: [:],
            graphicsBackend: .javaVulkanNVK
        )
        let javaArgs = try javaProfile.launchArguments(using: [], nvkRuntime: rt)
        XCTAssertTrue(javaArgs.contains("_JAVA_OPTIONS=-Dorg.lwjgl.vulkan.libname=/Library/NVDriver/nvk/libnvk_nvdriver_wsi.dylib"))
        let cli = try javaProfile.cliCommandPreview(using: [], nvkRuntime: rt)
        XCTAssertTrue(cli.contains("'_JAVA_OPTIONS=-Dorg.lwjgl.vulkan.libname=/Library/NVDriver/nvk/libnvk_nvdriver_wsi.dylib'") ||
                      cli.contains("_JAVA_OPTIONS=-Dorg.lwjgl.vulkan.libname=/Library/NVDriver/nvk/libnvk_nvdriver_wsi.dylib"))
    }

    func testBackwardCompatibilityWithLegacyAppProfileJson() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "appName": "Safari",
          "appPath": "/Applications/Safari.app",
          "bundleId": "com.apple.Safari",
          "envOverrides": {}
        }
        """
        let decoded = try JSONDecoder().decode(AppOverrideProfile.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.graphicsBackend)
        XCTAssertEqual(decoded.effectiveBackend, .systemDefault)
        XCTAssertFalse(decoded.isJarTarget)
        XCTAssertEqual(try decoded.launchArguments(using: []), ["-n", "/Applications/Safari.app"])
    }

    func testJarLauncherProfileAndLauncherCopyPresets() throws {
        let absent = NVKRuntimeInfo.empty
        XCTAssertFalse(absent.hasLauncherPresets)
        XCTAssertNil(absent.steamVulkanLaunchOption)
        XCTAssertNil(absent.steamZinkLaunchOption)
        XCTAssertNil(absent.prismVulkanWrapperCommand)
        XCTAssertNil(absent.prismZinkWrapperCommand)

        let rt = fakeRuntime(bridge: true, vulkan: true, zink: true, root: "/Library/My NVDriver/nvk")
        XCTAssertTrue(rt.hasLauncherPresets)
        XCTAssertEqual(rt.prismVulkanWrapperCommand, #""/Library/My NVDriver/nvk/bin/run-vulkan-nvk""#)
        XCTAssertEqual(rt.prismZinkWrapperCommand, #""/Library/My NVDriver/nvk/bin/run-opengl-zink""#)
        XCTAssertEqual(rt.steamVulkanLaunchOption, "'/Library/My NVDriver/nvk/bin/run-vulkan-nvk' %command%")
        XCTAssertEqual(rt.steamZinkLaunchOption, "'/Library/My NVDriver/nvk/bin/run-opengl-zink' %command%")

        let jarProfile = AppOverrideProfile(
            appName: "Game Launcher",
            appPath: "/Applications/Game Launcher/game.jar",
            bundleId: "",
            envOverrides: [:],
            graphicsBackend: .javaVulkanNVK
        )
        XCTAssertTrue(jarProfile.isJarTarget)
        XCTAssertTrue(jarProfile.isCompatible(with: DriverSupport(), nvkRuntime: rt))
        XCTAssertFalse(jarProfile.isCompatible(with: DriverSupport(), nvkRuntime: absent))

        let javaArgs = try jarProfile.javaLaunchArguments(nvkRuntime: rt)
        XCTAssertEqual(javaArgs, [
            "-Dorg.lwjgl.vulkan.libname=/Library/My NVDriver/nvk/libnvk_nvdriver_wsi.dylib",
            "-jar",
            "/Applications/Game Launcher/game.jar"
        ])
        let cli = try jarProfile.cliCommandPreview(using: [], nvkRuntime: rt)
        XCTAssertTrue(cli.contains("/java"))
        XCTAssertTrue(cli.contains("-jar '/Applications/Game Launcher/game.jar'"))
        XCTAssertFalse(cli.hasPrefix("open "))
    }

    func testPrismFlagsAndEnvAreSeparateAndCustomLWJGLWins() throws {
        let runtime = fakeRuntime(root: "/Library/Games & Apps/nvk")
        var profile = AppOverrideProfile(appName: "Prism", appPath: "/Applications/Prism.app", bundleId: "",
                                         envOverrides: [:], graphicsBackend: .javaVulkanNVK,
                                         jvmArguments: ["-Xmx768m", "-Dorg.lwjgl.glfw.libname=custom path"])
        let plan = try profile.launchPlan(using: [], nvkRuntime: runtime)
        XCTAssertEqual(try LaunchText.parseJVMFlags(plan.launcherFlags),
                       [try XCTUnwrap(runtime.lwjglJvmFlag)] + (profile.jvmArguments ?? []))
        let env = Dictionary(uniqueKeysWithValues: plan.environment)
        XCTAssertEqual(env["_JAVA_OPTIONS"], plan.launcherFlags)
        XCTAssertEqual(env["VK_DRIVER_FILES"], runtime.vulkanIcdPath)
        XCTAssertEqual(env["VK_ICD_FILENAMES"], runtime.vulkanIcdPath)
        XCTAssertNil(env["DYLD_INSERT_LIBRARIES"])
        XCTAssertFalse(plan.launcherEnvironment.contains("_JAVA_OPTIONS"))
        XCTAssertTrue(plan.launcherEnvironment.contains("VK_DRIVER_FILES=/Library/Games & Apps/nvk/"))
        XCTAssertFalse(plan.launcherFlags.contains("Prism.app"))
        profile.jvmArguments = ["-Dorg.lwjgl.vulkan.libname=custom"]
        XCTAssertEqual(try profile.jvmFlags(nvkRuntime: runtime), profile.jvmArguments)
        XCTAssertThrowsError(try profile.launchPlan(using: [], nvkRuntime: .empty))
        profile.graphicsBackend = nil
        XCTAssertEqual(try profile.launchPlan(using: []).launcherEnvironment, "")
    }

    func testMultipleAcceleratorsRejectLegacyAndRespectSmallOrUnknownBAR() throws {
        let full: [String: Any] = [
            "NVCLASS": ["NVKernelDarwinABIVersion": 2, "NVChipName": "Adapter"],
            "VRAM,totalMB": 12 * 1024, "NVBar1Length": UInt64(16) << 30
        ]
        let small: [String: Any] = [
            "NVKernelDarwinABIVersion": "2", "IOUserClientClass": "NVSharedUserClient",
            "VRAM,totalMB": 4 * 1024, "NVBar1Length": UInt64(256) << 20
        ]
        let legacy: [String: Any] = ["NVRMBridgeVersion": 2]
        XCTAssertFalse(NVKRuntimeProbe.kernelBridge([1: legacy, 2: ["NVKernelDarwinABIVersion": 1]]).present)
        XCTAssertFalse(NVKRuntimeProbe.kernelBridge([1: ["IOUserClientClass": "NVSharedUserClient"]]).present)
        XCTAssertFalse(NVKRuntimeProbe.kernelBridge([1: ["NVKernelDarwinABIVersion": 2]]).allHaveFullBAR)
        XCTAssertTrue(NVKRuntimeProbe.kernelBridge([2: full]).allHaveFullBAR)
        let bridge = NVKRuntimeProbe.kernelBridge([1: legacy, 2: full, 3: small, 4: ["NVKernelDarwinABIVersion": 1]])
        XCTAssertEqual(bridge.acceleratorIDs, [2, 3])
        XCTAssertEqual(bridge.version, 2)
        XCTAssertEqual(bridge.userClientClass, "NVSharedUserClient")
        XCTAssertFalse(bridge.allHaveFullBAR)
        var runtime = fakeRuntime()
        runtime.acceleratorIDs = bridge.acceleratorIDs
        runtime.allHaveFullBAR = bridge.allHaveFullBAR
        XCTAssertTrue(runtime.isZinkReady)
        XCTAssertFalse(runtime.supportsZinkDescriptorBuffer)
        let zink = try runtime.launchEnvironment(for: .openglZink, options: .init(zinkDescriptorBuffer: true))
        let env = Dictionary(uniqueKeysWithValues: zink)
        XCTAssertEqual(env["ZINK_DESCRIPTORS"], "lazy")
        XCTAssertFalse(env.keys.contains { $0.contains("BAR") || $0.contains("CMDMEM") })
        XCTAssertNil(env["NVK_VRAM_SPILL"])
        let devices = [1, 2, 3].map { id in
            LaunchGPU(id: UInt64(id), preference: GPUPreference(name: "Adapter", location: "slot-\(id)"),
                      lowPower: false, removable: false, unifiedMemory: false, workingSet: 0,
                      support: DriverSupport(keys: id == 2 ? ["NVMTL_ZCULL"] : []), verified: true)
        }
        var profile = AppOverrideProfile(appName: "Game", appPath: "/Game.app", bundleId: "", envOverrides: [:],
                                         gpu: devices[0].preference, graphicsBackend: .openglZink)
        XCTAssertThrowsError(try profile.launchPlan(using: devices, nvkRuntime: runtime))
        profile.setGpuTargets([devices[2].preference, devices[1].preference])
        let plan = try profile.launchPlan(using: devices.reversed(), nvkRuntime: runtime)
        XCTAssertTrue(plan.launcherEnvironment.contains("ALLOWED_GPU_IDS=0x3,0x2"))
        profile.envOverrides = ["NVMTL_ZCULL": "1"]
        XCTAssertThrowsError(try profile.launchPlan(using: devices, nvkRuntime: runtime))
    }

    func testZinkRejectsExplicitSystemJavaAndScriptWrappers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let wrapper = bin.appendingPathComponent("java")
        try "#!/bin/sh\nexit 0\n".write(to: wrapper, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
        for path in [JavaRuntime.stub, wrapper.path] {
            let profile = AppOverrideProfile(appName: "Game", appPath: "/Game.jar", bundleId: "",
                                             envOverrides: [:], graphicsBackend: .openglZink, javaPath: path)
            XCTAssertThrowsError(try profile.launchPlan(using: [], nvkRuntime: fakeRuntime())) { error in
                XCTAssertEqual(error as? JavaLaunchError, .invalidRuntime)
            }
        }
    }

    func testDefaultFlagsDoNotScaleWithArchitectureOrAssumeFullBAR() throws {
        for arch in [0x16, 0x17, 0x19, 0x1B] {
            for capacity in stride(from: 4, through: 24, by: 2) {
                let vram = UInt64(capacity) << 30
                for bar in [0, UInt64(256) << 20, vram] {
                    let bridge = NVKRuntimeProbe.kernelBridge([1: [
                        "NVArch": arch, "NVKernelDarwinABIVersion": 2,
                        "VRAM,totalMB": capacity * 1024, "NVBar1Length": bar
                    ]])
                    var runtime = fakeRuntime(wsiKeys: ["NVK_VRAM_SPILL"])
                    runtime.allHaveFullBAR = bridge.allHaveFullBAR
                    XCTAssertEqual(bridge.allHaveFullBAR, bar >= vram)
                    XCTAssertTrue(bridge.present)
                    let env = Dictionary(uniqueKeysWithValues: try runtime.launchEnvironment(for: .openglZink))
                    XCTAssertEqual(env["ZINK_DESCRIPTORS"], "lazy")
                    XCTAssertEqual(env["NVK_VRAM_SPILL"], "1")
                    XCTAssertNil(env["NVKZINK_NO_ERROR"])
                    XCTAssertNil(env["MESA_VK_ENABLE_SUBMIT_THREAD"])
                    XCTAssertTrue(env.keys.allSatisfy { !$0.contains("BAR") && !$0.contains("BUDGET") })
                }
            }
        }
    }

    /// A native Mach-O header with one LC_UUID, never loaded or executed.
    private func dylibHeader() -> Data {
        var header = mach_header_64()
        header.magic = MH_MAGIC_64
        #if arch(arm64)
        header.cputype = CPU_TYPE_ARM64
        #else
        header.cputype = CPU_TYPE_X86_64
        #endif
        header.filetype = UInt32(MH_DYLIB)
        header.ncmds = 1
        header.sizeofcmds = UInt32(MemoryLayout<uuid_command>.size)
        var command = uuid_command(cmd: UInt32(LC_UUID), cmdsize: header.sizeofcmds, uuid: UUID().uuid)
        var data = withUnsafeBytes(of: &header) { Data($0) }
        withUnsafeBytes(of: &command) { data.append(contentsOf: $0) }
        return data
    }

    func testPartialRootsBrokenICDAndMissingCGLCannotEnableZink() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("Test Runtime \(UUID())").resolvingSymlinksInPath()
        let first = dir.appendingPathComponent("partial")
        let second = dir.appendingPathComponent("complete")
        defer { try? fm.removeItem(at: dir) }
        let bridge = NVKRuntimeProbe.kernelBridge([1: ["NVKernelDarwinABIVersion": 2]])
        let wsi = "libnvk_nvdriver_wsi.dylib"
        let renderer = "libvulkan_nouveau.dylib"
        let interposer = second.appendingPathComponent("libnvk_zink_interpose.dylib")
        let icd = second.appendingPathComponent("icd.d/nvk_nvdriver_icd.json")
        func manifest(_ library: String) throws {
            try JSONSerialization.data(withJSONObject: [
                "file_format_version": "1.0.0", "ICD": ["library_path": library, "api_version": "1.4.0"]
            ]).write(to: icd)
        }
        func probe() -> NVKRuntimeInfo {
            NVKRuntimeProbe.detect(searchRoots: [first.path, second.path], kernelBridge: bridge)
        }
        try fm.createDirectory(at: first, withIntermediateDirectories: true)
        try fm.createDirectory(at: icd.deletingLastPathComponent(), withIntermediateDirectories: true)
        try dylibHeader().write(to: first.appendingPathComponent(wsi))
        try dylibHeader().write(to: second.appendingPathComponent(renderer))
        XCTAssertEqual(NVKRuntimeProbe.searchRoots(environment: ["NVK_RUNTIME_DIR": second.path]), [second.path])
        try manifest(first.appendingPathComponent(wsi).path)
        XCTAssertEqual(probe().availableBackends, [.systemDefault])
        try dylibHeader().write(to: second.appendingPathComponent(wsi))
        XCTAssertFalse(probe().isVulkanReady, "ICD points to another installation")
        try manifest("../\(renderer)")
        XCTAssertFalse(probe().isVulkanReady)
        try manifest("../\(wsi)")
        XCTAssertEqual(probe().rootPath, second.path)
        XCTAssertTrue(probe().isVulkanReady)
        XCTAssertFalse(probe().isZinkReady)
        try dylibHeader().write(to: second.appendingPathComponent("libnvk_zink.dylib"))
        try dylibHeader().write(to: interposer)
        try fm.createSymbolicLink(atPath: second.appendingPathComponent("libvulkan.1.dylib").path, withDestinationPath: wsi)
        XCTAssertFalse(probe().isZinkReady)
        try dylibHeader().write(to: second.appendingPathComponent("libnvk_cgl.dylib"))
        XCTAssertTrue(probe().isZinkReady)
        try Data("invalid".utf8).write(to: interposer)
        XCTAssertFalse(probe().isZinkReady)
        try Data("{}".utf8).write(to: icd)
        XCTAssertFalse(probe().isVulkanReady)
    }
}
