import Foundation
import VideoToolbox
import XCTest
@testable import NVControlCore

final class LaunchGPUTests: XCTestCase {
    private let first = GPUPreference(name: "GPU", location: "slot-a")
    private let second = GPUPreference(name: "GPU", location: "slot-b")
    private func device(_ id: UInt64, _ preference: GPUPreference, verified: Bool = true,
                        keys: Set<String> = []) -> LaunchGPU {
        LaunchGPU(id: id, preference: preference, lowPower: false, removable: false,
                  unifiedMemory: false, workingSet: 0, support: DriverSupport(keys: keys), verified: verified)
    }

    private var profile: AppOverrideProfile {
        AppOverrideProfile(appName: "Editor", appPath: "/Applications/Editor.app", bundleId: "test.editor",
                           envOverrides: [:], gpu: first)
    }

    func testOldProfilesAndMacOSDefaultNeverSetFilter() throws {
        var old = profile
        old.gpu = nil
        let data = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"gpu\""))
        let restored = try JSONDecoder().decode(AppOverrideProfile.self, from: data)
        XCTAssertEqual(try restored.launchArguments(using: []), ["-n", old.appPath])
    }

    func testIdenticalModelsReorderedAndRenumberedAfterBoot() throws {
        let restored = try JSONDecoder().decode(AppOverrideProfile.self, from: JSONEncoder().encode(profile))
        let old = [device(7, first), device(8, second)]
        let fresh = [device(7, second), device(0x1abcdef01, first)]
        XCTAssertEqual(try restored.launchArguments(using: old), ["-n", "--env", "ALLOWED_GPU_IDS=0x7", profile.appPath])
        XCTAssertEqual(try restored.launchArguments(using: fresh), ["-n", "--env", "ALLOWED_GPU_IDS=0x1abcdef01", profile.appPath])
    }

    func testMultiGpuPinningAndStableBdfOrUuidResolution() throws {
        let gpuA = GPUPreference(name: "Adapter A", location: "slot-a", pciBdf: "1:0:0", nvUuid: "GPU-AAAA")
        let gpuB = GPUPreference(name: "Adapter B", location: "slot-b", pciBdf: "2:0:0", nvUuid: "GPU-BBBB")
        let multi = AppOverrideProfile(
            appName: "Blender",
            appPath: "/Applications/Blender.app",
            bundleId: "org.blenderfoundation.blender",
            envOverrides: [:],
            gpuTargets: [gpuA, gpuB]
        )
        let restored = try JSONDecoder().decode(AppOverrideProfile.self, from: JSONEncoder().encode(multi))
        let liveA = GPUPreference(name: "Adapter A", location: "slot-a-renamed", pciBdf: "1:0:0", nvUuid: "GPU-AAAA")
        let liveB = GPUPreference(name: "Adapter B", location: "slot-b", pciBdf: "2:0:0", nvUuid: "GPU-BBBB")
        let liveDevices = [device(0x1abcdef01, liveA), device(0x1abcdef02, liveB)]
        let args = try restored.launchArguments(using: liveDevices)
        XCTAssertEqual(args, ["-n", "--env", "ALLOWED_GPU_IDS=0x1abcdef01,0x1abcdef02", multi.appPath])
        XCTAssertEqual(LaunchGPU.parseAllowedGpuIDs("0x1abcdef01,0x1abcdef02"), [0x1abcdef01, 0x1abcdef02])
        XCTAssertEqual(LaunchGPU.parseAllowedGpuIDs("7177367297"), [0x1abcdef01])
    }

    func testPersistentGpuPolicyStorePlistAndBundleFlag() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nvcontrol-policy-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("com.apple.gpu.plist")
        let appURL = dir.appendingPathComponent("Sample.app")
        try FileManager.default.createDirectory(at: appURL.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let infoPlist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.test.sample</string><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
        """
        try infoPlist.write(to: appURL.appendingPathComponent("Contents/Info.plist"), atomically: true, encoding: .utf8)

        let r1 = try GpuPolicyStore.applyPolicy(.preferNvidia, bundleId: "local.test.sample", appPath: appURL.path, plistURL: plistURL)
        XCTAssertTrue(r1.plistUpdated)
        XCTAssertTrue(r1.bundleFlagUpdated)
        XCTAssertEqual(GpuPolicyStore.readPolicy(forBundleId: "local.test.sample", plistURL: plistURL), .preferNvidia)
        XCTAssertEqual(GpuPolicyStore.readBundlePrefersExternalGPU(appPath: appURL.path), true)

        let r2 = try GpuPolicyStore.applyPolicy(.avoidDiscrete, bundleId: "local.test.sample", appPath: appURL.path, plistURL: plistURL)
        XCTAssertTrue(r2.plistUpdated)
        XCTAssertEqual(GpuPolicyStore.readPolicy(forBundleId: "local.test.sample", plistURL: plistURL), .avoidDiscrete)
        XCTAssertEqual(GpuPolicyStore.readBundlePrefersExternalGPU(appPath: appURL.path), false)

        let r3 = try GpuPolicyStore.applyPolicy(.automatic, bundleId: "local.test.sample", appPath: appURL.path, plistURL: plistURL)
        XCTAssertTrue(r3.plistUpdated)
        XCTAssertEqual(GpuPolicyStore.readPolicy(forBundleId: "local.test.sample", plistURL: plistURL), .automatic)
        XCTAssertTrue(GpuPolicyStore.readAllPolicies(plistURL: plistURL).isEmpty)
        XCTAssertEqual(GpuPolicyStore.readBundlePrefersExternalGPU(appPath: appURL.path), false)
    }

    func testActiveUserClientCreatorParsingAndRTCores() {
        let parsed = NVDriverProbe.parseUserClientCreator("pid 640, Cloudflare WARP")
        XCTAssertEqual(parsed?.pid, 640)
        XCTAssertEqual(parsed?.name, "Cloudflare WARP")
        XCTAssertNil(NVDriverProbe.parseUserClientCreator("invalid"))

        // Older drivers without NVRTCoreCount / NVFragmentInterlockCbuf must stay 0 (no overfitting).
        var legacy = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties(["NVSMVersion": 75, "NVTPCCount": 18], to: &legacy)
        XCTAssertEqual(legacy.rtCoreCount, 0)
        XCTAssertEqual(legacy.fragmentInterlockCbuf, 0)

        var info = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties(["NVRTCoreCount": 20, "NVFragmentInterlockCbuf": 8], to: &info)
        XCTAssertEqual(info.rtCoreCount, 20)
        XCTAssertEqual(info.fragmentInterlockCbuf, 8)
    }

    func testNoSilentFallbackForRemovedAmbiguousOrUnsupportedGPU() {
        for list in [[], [device(1, second)], [device(1, first), device(2, first)],
                     [device(1, first, verified: false)], [device(0, first)]] {
            XCTAssertThrowsError(try profile.launchArguments(using: list))
        }
    }

    func testOverridesCheckedAgainstChosenGPU() throws {
        var app = profile
        app.envOverrides = ["NVMTL_GDQ_DISABLE": "1"]
        let nv = device(8, second, keys: ["NVMTL_GDQ_DISABLE"])
        let devices = [device(1, first), nv]
        XCTAssertThrowsError(try app.launchArguments(using: devices))
        app.gpu = second
        XCTAssertEqual(try app.launchArguments(using: devices), [
            "-n", "--env", "ALLOWED_GPU_IDS=0x8", "--env", "NVMTL_GDQ_DISABLE=1", app.appPath
        ])
        app.envOverrides = ["ALLOWED_GPU_IDS": "1"]
        XCTAssertThrowsError(try app.launchArguments(using: devices))
    }

    func testLoginOnlySettingsCannotBeAppliedToOneApp() {
        var app = profile
        app.envOverrides = ["NVMTL_WS_COLOR_COMPRESSION": "1"]
        XCTAssertThrowsError(try app.launchArguments(using: [device(1, first, keys: ["NVMTL_WS_COLOR_COMPRESSION"])]))
    }

    func testNestedDriverDataAndExplicitFalseAreDistinctFromMissing() {
        var info = NVDriverGpuInfo()
        XCTAssertNil(info.reportedTgpMode)
        NVDriverProbe.applyAcceleratorProperties(["NVCLASS": ["NVHasTensorCores": true,
            "NVCompressionSupported": true, "NVSMVersion": 86], "NVCompressionSupported": false], to: &info)
        XCTAssertEqual(info.reportedTensor, true)
        XCTAssertEqual(info.reportedCompression, false)
        XCTAssertEqual(info.smVersion, 86)
        NVDriverProbe.applyPciProperties(["NVTgpModeActive": false], to: &info)
        XCTAssertEqual(info.reportedTgpMode, false)
        XCTAssertFalse(info.isMobileGpu)
        XCTAssertNil(info.reportedGsp)
    }

    func testEncoderAttributionRequiresMatchingIDAndHardwareFlag() {
        let type = kCMVideoCodecType_HEVC
        func entry(_ id: UInt64, _ hw: Bool) -> [String: Any] {
            ["CodecType": type, "GPURegistryID": id, "IsHardwareAccelerated": hw, "EncoderName": "Encoder \(id)"]
        }
        XCTAssertNil(NVDriverProbe.hardwareEncoder(for: type, entryID: 1, in: [entry(1, false)]))
        let list = [entry(1, true), entry(2, true)]
        XCTAssertEqual(NVDriverProbe.hardwareEncoder(for: type, entryID: 2, in: list)?.name, "Encoder 2")
        XCTAssertEqual(NVDriverProbe.hardwareEncoder(for: type, entryID: 3, in: list)?.selected, false)
    }

    func testSettingsDependOnOSAndDriverNotModel() {
        var info = NVDriverGpuInfo()
        info.driverDetected = true
        info.metalPlugin = "NVMTLDriver"
        let key = "NVMTL_MAC27_CA_GLASS_OPTS"
        for os in [13, 14, 15, 26, 27, 28] {
            XCTAssertEqual(DriverSupport.compatibleKeys([key], gpu: info, osMajorVersion: os).contains(key), os >= 27)
            XCTAssertTrue(DriverSupport.compatibleKeys([], gpu: info, osMajorVersion: os).isEmpty)
        }
    }
}
