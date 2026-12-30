import Foundation
import XCTest
@testable import NVControlCore

final class NVControlCoreTests: XCTestCase {
    func testParseAndRenderBootArgsPreservesUnrelatedTokens() {
        let raw = "-v alcid=11 -reycpupower keepsyms=1 nvrmboost=apps nvrmtgp=1 nvrmbar1=max -nvrmdbg"
        let parsed = ConfigEngine.parseBootArgs(raw)

        XCTAssertEqual(parsed.unmanagedTokens, ["-v", "alcid=11", "-reycpupower", "keepsyms=1"])
        XCTAssertEqual(parsed.managed["nvrmboost"], "apps")
        XCTAssertEqual(parsed.managed["nvrmtgp"], "1")
        XCTAssertEqual(parsed.managed["nvrmbar1"], "max")
        XCTAssertEqual(parsed.managed["-nvrmdbg"], "1")

        var updated = parsed.managed
        updated.removeValue(forKey: "nvrmboost")
        updated["-nvnoboost"] = "1"
        updated["nvrmtgp"] = "0" // should be omitted when rendered

        let rendered = ConfigEngine.renderBootArgs(unmanagedTokens: parsed.unmanagedTokens, managed: updated)
        XCTAssertEqual(rendered, "-v alcid=11 -reycpupower keepsyms=1 -nvnoboost nvrmbar1=max -nvrmdbg")
    }

    func testComputeDiffNormalizesEmptyStrings() {
        let curEnv = ["NVMTL_ZCULL": "1"]
        let draftEnv = [
            "NVMTL_ZCULL": "1",
            "NVMTL_COLOR_COMPRESSION": "0",
            "NVMTL_GDQ_DISABLE": ""
        ]
        let curBoot: [String: String] = [:]
        let draftBoot = ["nvrmtgp": "1"]

        let diff = ConfigEngine.computeDiff(
            currentEnv: curEnv,
            draftEnv: draftEnv,
            currentBoot: curBoot,
            draftBoot: draftBoot
        )

        XCTAssertEqual(diff.count, 2)
        XCTAssertTrue(diff.contains { $0.key == "NVMTL_COLOR_COMPRESSION" && $0.oldValue == nil && $0.newValue == "0" })
        XCTAssertTrue(diff.contains { $0.key == "nvrmtgp" && $0.oldValue == nil && $0.newValue == "1" })
    }

    func testRenderLaunchAgentPlistFiltersKeys() throws {
        XCTAssertNil(ConfigEngine.renderLaunchAgentPlist(envValues: [:]))
        XCTAssertNil(ConfigEngine.renderLaunchAgentPlist(envValues: ["UNKNOWN_ENV": "1"]))

        let data = try XCTUnwrap(ConfigEngine.renderLaunchAgentPlist(envValues: [
            "NVMTL_COLOR_COMPRESSION": "1",
            "NVMTL_NVGEMM": "1",
            "UNRELATED_VAR": "secret"
        ]))

        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        )
        XCTAssertEqual(plist["Label"] as? String, ConfigEngine.envAgentLabel)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(plist["LimitLoadToSessionType"] as? String, "Aqua")
        let args = try XCTUnwrap(plist["ProgramArguments"] as? [String])
        XCTAssertEqual(args.count, 3)
        XCTAssertTrue(args[2].contains("NVMTL_COLOR_COMPRESSION"))
        XCTAssertTrue(args[2].contains("NVMTL_NVGEMM"))
        XCTAssertFalse(args[2].contains("UNRELATED_VAR"))
    }

    func testApplyIORegistryPropertiesAndTelemetry() {
        var gpu = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVChipName": "NVIDIA GeForce Notebook Adapter",
            "NVArch": 0x19,
            "NVSMVersion": 89,
            "NVChipset": 0x190,
            "NVPMCBoot0": UInt64(0x19000000),
            "NVTPCCount": 10,
            "VRAM,totalMB": 4096,
            "NVBar1Length": UInt64(12) * 1024 * 1024 * 1024,
            "NVBar1WcRingCap": UInt64(4) * 1024 * 1024,
            "NVHasTensorCores": true,
            "NVCompressionSupported": true,
            "NVClassGpfifo": UInt64(0xC56F),
            "NVClassEng3D": UInt64(0xC997),
            "NVClassCompute": UInt64(0xC9C0),
            "NVClassCopy": UInt64(0xC9B5),
            "NVClassNvdec": UInt64(0xC9B0),
            "NVClassNvenc": UInt64(0xC9B7),
            "NVNvdecEngineCount": 1,
            "NVNvencEngineCount": 1
        ], to: &gpu)

        NVDriverProbe.applyPciProperties([
            "NVRMGspActive": true,
            "NVTgpModeActive": true,
            "NVDisplayConnectedMask": UInt64(0x1)
        ], to: &gpu)

        XCTAssertEqual(gpu.architecture, .ada)
        XCTAssertTrue(gpu.architecture.supportsHardwareAV1)
        XCTAssertEqual(gpu.smString, "SM 8.9")
        XCTAssertEqual(gpu.chipsetHex, "0x190")
        XCTAssertEqual(gpu.bar1MB, 12288)
        XCTAssertTrue(gpu.isFullReBAR)
        XCTAssertTrue(gpu.gspActive)
        XCTAssertTrue(gpu.tgpModeActive)
        XCTAssertEqual(gpu.shortName, "Notebook Adapter")

        var tel = NVDriverTelemetry()
        NVDriverProbe.applyPerformanceStatistics([
            "Temperature(C)": 46.0,
            "Total Power(mW)": 10688.0,
            "Power Limit(mW)": 105000.0,
            "Core Clock(MHz)": 2370,
            "Memory Clock(MHz)": 8001,
            "Performance State": 0,
            "Device Utilization %": 18,
            "Memory Utilization %": 9,
            "NVDEC Utilization %": 12,
            "NVENC Utilization %": 0,
            "vramUsedBytes": UInt64(1024) * 1024 * 1024,
            "vramFreeBytes": UInt64(3072) * 1024 * 1024,
            "gartUsedBytes": UInt64(256) * 1024 * 1024,
            "gartSizeBytes": UInt64(4096) * 1024 * 1024,
            "recoveryCount": UInt64(0),
            "nvDispPinFail": UInt64(0),
            "nvDispFlipFail": UInt64(0)
        ], to: &tel)

        XCTAssertTrue(tel.available)
        XCTAssertEqual(tel.temperatureC, 46.0)
        XCTAssertEqual(tel.totalPowerW ?? 0, 10.688, accuracy: 0.001)
        XCTAssertEqual(tel.powerLimitW ?? 0, 105.0, accuracy: 0.001)
        XCTAssertEqual(tel.pstateLabel, "P0")
        XCTAssertEqual(tel.nvdecUtilPct, 12)
        XCTAssertEqual(tel.vramUsedMB, 1024.0, accuracy: 0.01)
        XCTAssertEqual(tel.vramTotalMB, 4096.0, accuracy: 0.01)
        XCTAssertEqual(tel.displayErrorTotal, 0)
    }

    func testProfileExportImportStripsUnknownKeys() throws {
        let profile = ExportedProfile(
            envValues: [
                "NVMTL_ZCULL": "1",
                "NVK_FAKE_KEY": "999"
            ],
            bootValues: [
                "nvrmtgp": "1",
                "nvrm610_fake": "1"
            ],
            colorTone: LiveColorTone(gamma: 1.1, contrast: 1.05, warmth: 0.12)
        )
        let data = try ConfigEngine.encodeProfile(profile)
        let decoded = try ConfigEngine.decodeProfile(data)

        XCTAssertEqual(decoded.envValues, ["NVMTL_ZCULL": "1"])
        XCTAssertEqual(decoded.bootValues, ["nvrmtgp": "1"])
        XCTAssertEqual(decoded.colorTone, profile.colorTone)
    }

    func testComputeLUTTablesBoundsAndColorShift() {
        let neutral = LiveDisplayControl.computeLUTTables(tone: LiveColorTone(), entries: 256)
        XCTAssertEqual(neutral.r.count, 256)
        XCTAssertEqual(neutral.r[0], 0.0, accuracy: 0.0001)
        XCTAssertEqual(neutral.r[255], 1.0, accuracy: 0.0001)
        XCTAssertEqual(neutral.r[128], neutral.g[128], accuracy: 0.0001)
        XCTAssertEqual(neutral.g[128], neutral.b[128], accuracy: 0.0001)

        let warm = LiveDisplayControl.computeLUTTables(tone: LiveColorTone(gamma: 1.0, contrast: 1.0, warmth: 0.2), entries: 64)
        XCTAssertGreaterThan(warm.r[63], warm.b[63])
        XCTAssertTrue(warm.r.allSatisfy { $0 >= 0.0 && $0 <= 1.0 })
        XCTAssertTrue(warm.b.allSatisfy { $0 >= 0.0 && $0 <= 1.0 })

        let cool = LiveDisplayControl.computeLUTTables(tone: LiveColorTone(gamma: 1.0, contrast: 1.0, warmth: -0.2), entries: 64)
        XCTAssertGreaterThan(cool.b[63], cool.r[63])
    }

    func testSanitizeTextRedactsUserAndPrivateIPs() {
        let username = UUID().uuidString
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(username)
        let raw = "Path=\(home.path)/Desktop user=\(username) lan=192.168.1.42 vpn=10.8.0.5 corp=172.20.1.9 pub=1.1.1.1"
        let clean = ConfigEngine.sanitizeText(raw, username: username, home: home)

        XCTAssertFalse(clean.contains(username))
        XCTAssertFalse(clean.contains("192.168.1.42"))
        XCTAssertFalse(clean.contains("10.8.0.5"))
        XCTAssertFalse(clean.contains("172.20.1.9"))
        XCTAssertTrue(clean.contains("~/Desktop"))
        XCTAssertTrue(clean.contains("1.1.1.1"))
    }

    func testUniversalMultiGpuDetectionAcrossArchitectures() {
        // 1. Turing desktop (no Tensor Cores, no HW AV1)
        var gtx = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVChipName": "NVIDIA GeForce Desktop Adapter",
            "NVArch": 0x16,
            "NVSMVersion": 75,
            "VRAM,totalMB": 4096,
            "NVBar1Length": UInt64(256) * 1024 * 1024,
            "NVHasTensorCores": false
        ], to: &gtx)
        XCTAssertEqual(gtx.architecture, .turing)
        XCTAssertFalse(gtx.architecture.supportsHardwareAV1)
        XCTAssertFalse(gtx.hasTensorCores)
        XCTAssertFalse(gtx.isMobileGpu)
        XCTAssertFalse(gtx.isFullReBAR)

        // 2. Ampere workstation via SM fallback & PCI model fallback
        var ws = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVSMVersion": 86,
            "VRAM,totalMB": 16384,
            "NVHasTensorCores": true
        ], to: &ws)
        NVDriverProbe.applyPciProperties([
            "model": Data("NVIDIA Workstation GPU\0".utf8),
            "vendor-id": Data([0xDE, 0x10, 0x00, 0x00]),
            "device-id": Data([0xCD, 0xAB, 0x00, 0x00])
        ], to: &ws)
        XCTAssertEqual(ws.chipName, "NVIDIA Workstation GPU")
        XCTAssertEqual(ws.pciIdString, "10DE:ABCD")
        XCTAssertEqual(GpuArchitecture.fromSmVersion(ws.smVersion), .ampere)
        XCTAssertEqual(ws.architecture, .ampere)
        XCTAssertFalse(ws.isMobileGpu)

        // 3. Desktop Blackwell with a full BAR aperture
        var bw = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVChipName": "NVIDIA GeForce Compute Adapter",
            "NVArch": 0x1B,
            "NVSMVersion": 120,
            "VRAM,totalMB": 24576,
            "NVBar1Length": UInt64(24) * 1024 * 1024 * 1024,
            "NVHasTensorCores": true,
            "NVNvdecEngineCount": 2,
            "NVNvencEngineCount": 3
        ], to: &bw)
        XCTAssertEqual(bw.architecture, .blackwell)
        XCTAssertTrue(bw.architecture.supportsHardwareAV1)
        XCTAssertTrue(bw.isFullReBAR)
        XCTAssertFalse(bw.isMobileGpu)
        XCTAssertEqual(bw.nvdecEngineCount, 2)
        XCTAssertEqual(bw.nvencEngineCount, 3)
    }

    func testAppOverrideProfileCLIPreview() {
        let p = AppOverrideProfile(
            appName: "Safari",
            appPath: "/Applications/Safari.app",
            bundleId: "com.apple.Safari",
            envOverrides: [
                "NVMTL_WEBKIT_STABLE_VIDEO": "1",
                "NVMTL_IOSURF_CACHE": "1"
            ]
        )
        XCTAssertEqual(
            try p.cliCommandPreview(using: []),
            "open -n --env NVMTL_IOSURF_CACHE=1 --env NVMTL_WEBKIT_STABLE_VIDEO=1 '/Applications/Safari.app'"
        )
    }

    func testByteFormatCoversBytesKiBMiBGiB() {
        XCTAssertEqual(NVByteFormat.binary(512), "512 B")
        XCTAssertEqual(NVByteFormat.binary(4096), "4 KiB")
        XCTAssertEqual(NVByteFormat.binary(64 * 1024 * 1024), "64.0 MiB")
        XCTAssertEqual(NVByteFormat.binary(3 * 1024 * 1024 * 1024), "3.00 GiB")
        XCTAssertEqual(NVByteFormat.megabytes(512), "512 MiB")
        XCTAssertEqual(NVByteFormat.megabytes(2048), "2.00 GiB")
    }

    func testExtendedIORegistryPropertiesAndOptionalTelemetryFields() {
        var gpu = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVChipName": "NVIDIA GeForce Graphics Adapter",
            "NVArch": 0x19,
            "NVSMVersion": 89,
            "NVBar1StaticBytes": UInt64(512 * 1024 * 1024),
            "NVBacklightBackend": "none",
            "NVPMResumeGen": UInt64(2),
            "IOGLBundleName": "NVMTLDriver",
            "IODVDBundleName": "NVVADriver",
            "IOGVACodec": "NVDEC",
            "IOGVAHEVCDecodeCapabilities": [
                "VTSupportedProfileArray": [1, 2],
                "VTPerProfileDetails": [
                    "1": ["VTMaxDecodeLevel": 153],
                    "2": ["VTMaxDecodeLevel": 153]
                ]
            ],
            "IOGVAVP9DecodeCapabilities": [
                "VTSupportedProfileArray": [0, 2]
            ],
            "NVVideoAV1DecodeCapabilities": [
                "VTSupportedProfileArray": [0],
                "VTPerProfileDetails": [
                    "0": ["VTMaxDecodeLevel": 17]
                ]
            ]
        ], to: &gpu)
        NVDriverProbe.applyPciProperties([
            "rom-revision": Data("TEST-ROM\0".utf8),
            "pcidebug": "1:0:0",
            "NVAcpiLookup": "qualified-hit IOACPIPlane:/TestSlot"
        ], to: &gpu)

        XCTAssertFalse(gpu.isMobileGpu) // desktop with backlight="none"
        XCTAssertEqual(gpu.vbiosRevision, "TEST-ROM")
        XCTAssertEqual(gpu.pcieAddress, "1:0:0")
        XCTAssertEqual(gpu.bar1StaticBytes, 512 * 1024 * 1024)
        XCTAssertEqual(gpu.pmResumeGen, 2)
        XCTAssertEqual(gpu.hevcDecodeProfiles, [1, 2])
        XCTAssertEqual(gpu.hevcMaxDecodeLevel, 153)
        XCTAssertEqual(gpu.vp9DecodeProfiles, [0, 2])
        XCTAssertEqual(gpu.av1DecodeProfiles, [0])
        XCTAssertEqual(gpu.av1MaxDecodeLevel, 17)
        XCTAssertEqual(gpu.ioDvdBundle, "NVVADriver")

        // Absent fan sensors stay nil (never faked)
        var telNoFan = NVDriverTelemetry()
        NVDriverProbe.applyPerformanceStatistics(["Temperature(C)": 42.0], to: &telNoFan)
        XCTAssertNil(telNoFan.fanSpeedPct)
        XCTAssertNil(telNoFan.fanSpeedRPM)

        // Present fan sensors are parsed accurately
        var telWithFan = NVDriverTelemetry()
        NVDriverProbe.applyPerformanceStatistics([
            "Temperature(C)": 61.0,
            "Fan Speed(%)": 45,
            "Fan Speed(RPM)": 1850,
            "inUseVidMemoryBytes": UInt64(1_500_000_000),
            "inUseSysMemoryBytes": UInt64(250_000_000)
        ], to: &telWithFan)
        XCTAssertEqual(telWithFan.fanSpeedPct, 45)
        XCTAssertEqual(telWithFan.fanSpeedRPM, 1850)
        XCTAssertEqual(telWithFan.inUseVidMemoryBytes, 1_500_000_000)
        XCTAssertEqual(telWithFan.inUseSysMemoryBytes, 250_000_000)
    }

    func testBundleHealthInfoOptionalAndMatchedStatuses() {
        let optAbsent = BundleHealthInfo(
            id: "amdva", name: "AMDRadeonVADriver2.bundle", path: "/Library/GPUBundles/AMDRadeonVADriver2.bundle",
            exists: false, isSymlink: false, symlinkTarget: nil, sizeBytes: 0, modifiedAt: nil, isOptional: true
        )
        XCTAssertEqual(optAbsent.status, .optionalAbsent)

        let matched = BundleHealthInfo(
            id: "nvrm", name: "NVRMOpen.kext", path: "/Library/Extensions/NVRMOpen.kext",
            exists: true, isSymlink: false, symlinkTarget: nil, sizeBytes: 1024, modifiedAt: nil,
            version: "1.0", uuid: "ABCD", status: .matched
        )
        XCTAssertEqual(matched.status, .matched)

        XCTAssertNil(LiveDisplayControl.normalizedDisplayName("Unknown Display"))
        XCTAssertNil(LiveDisplayControl.normalizedDisplayName("  Display  "))
        XCTAssertEqual(LiveDisplayControl.normalizedDisplayName("DELL U2723QE"), "DELL U2723QE")
    }
}
