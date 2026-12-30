import Foundation
import XCTest
@testable import NVControlCore

final class DriverConfigurationTests: XCTestCase {
    private let allKeys = Set(NVDriverCatalog.all.map(\.key))
    private let fp16 = "NVMTL_NVCONV_FP16"
    private let legacy = "NVMTL_NVCONV_TF32"
    private let acc = "NVMTL_NVCONV_F16ACC"

    private var gpu: NVDriverGpuInfo {
        var hardware = NVDriverGpuInfo()
        hardware.driverDetected = true
        hardware.metalPlugin = "NVMTLDriver"
        hardware.chipName = "NVIDIA GeForce Notebook Adapter"
        hardware.backlightBackend = "nvkms"
        hardware.hasTensorCores = true
        hardware.smVersion = 89
        hardware.compressionSupported = true
        hardware.hasZcullInfo = true
        hardware.classCompute = 0xc9c0
        return hardware
    }

    private var example: DriverConfiguration {
        var item = DriverConfiguration()
        item.support = DriverSupport(keys: DriverSupport.compatibleKeys(allKeys, gpu: gpu))
        item.environment = [fp16: "3", acc: "1"]
        item.savedBootArgs = "-v alcid=11 nvrmbar1=max nvrmtgp=1"
        item.runningBootArgs = "-v alcid=11 nvrmbar1=max"
        item.loginValues = [:]
        item.otherLoginKeys = [fp16, acc]
        return item
    }

    func testEmptyDriverCannotCreateAnySwitch() {
        XCTAssertTrue(DriverSupport.compatibleKeys(allKeys, gpu: NVDriverGpuInfo()).isEmpty)
        XCTAssertTrue(DriverSupport.compatibleKeys([], gpu: gpu).isEmpty)
        var missingPlugin = gpu
        missingPlugin.metalPlugin = nil
        let actual = DriverSupport.compatibleKeys(["nvrmbar1", fp16], gpu: missingPlugin)
        XCTAssertEqual(actual, ["nvrmbar1"])
    }

    func testLaptopAndOlderDesktopUseDifferentOptions() {
        var other = gpu
        other.chipName = "GeForce Desktop Adapter"
        other.classCompute = 0xc5c0
        other.smVersion = 75
        other.backlightBackend = nil
        other.hasTensorCores = false
        other.hasZcullInfo = false
        other.compressionSupported = false
        let desktop = DriverSupport.compatibleKeys(allKeys, gpu: other)
        XCTAssertFalse(desktop.contains(fp16))
        XCTAssertFalse(desktop.contains("NVMTL_ZCULL"))
        XCTAssertFalse(desktop.contains("NVMTL_COLOR_COMPRESSION"))
        XCTAssertFalse(desktop.contains("NVMTL_GDQ_DISABLE"))
        XCTAssertFalse(desktop.contains("nvrmtgp"))
        XCTAssertTrue(desktop.contains("NVMTL_COALESCE_ENCODERS"))
        XCTAssertTrue(example.support.keys.contains("nvrmtgp"))
        XCTAssertTrue(example.support.keys.contains("NVMTL_GDQ_DISABLE"))
    }

    func testOnlyOneConvControlPerDriverBuild() throws {
        let modern = DriverSupport.compatibleKeys([fp16, legacy, acc], gpu: gpu)
        XCTAssertEqual(modern, [fp16, acc])
        XCTAssertEqual(DriverSupport.compatibleKeys([legacy, acc], gpu: gpu), [legacy])
        for key in [legacy, fp16] {
            let item = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: key))
            for level in ["0", "1", "2", "3"] { XCTAssertTrue(item.accepts(level)) }
            for level in ["4", "-1", "", "1 2"] { XCTAssertFalse(item.accepts(level)) }
        }
        XCTAssertEqual(example.environment?[fp16], "3")
        XCTAssertEqual(example.environment?[acc], "1")
    }

    func testUnavailableSourceIsDistinctFromAnEmptyOne() {
        var state = example
        state.environment = nil
        XCTAssertTrue(state.editableKeys.isDisjoint(with: NVDriverCatalog.liveEnvKeys))
        XCTAssertTrue(state.editableKeys.contains("nvrmtgp"))
        XCTAssertFalse(state.canExport)
        state.savedBootArgs = nil
        XCTAssertTrue(state.editableKeys.isEmpty)
        state.environment = [:]
        XCTAssertTrue(state.editableKeys.contains(fp16))
        XCTAssertFalse(state.editableKeys.contains("nvrmtgp"))
        state.savedBootArgs = ""
        XCTAssertTrue(state.editableKeys.contains("nvrmtgp"))
        state.runningBootArgs = nil
        XCTAssertFalse(state.editableKeys.contains("nvrmtgp"))
    }

    func testProfilesDoNotOverwriteIncompatibleOrMissingSettings() {
        var state = example
        state.support = DriverSupport(keys: [fp16, acc])
        let merged = state.merging([fp16: "4", legacy: "1", "nvrmtgp": "0", "UNKNOWN": "1"],
                                   into: state.environment!, environment: true)
        XCTAssertEqual(merged, [fp16: "3", acc: "1"])
        let good = state.merging([fp16: "2"], into: merged, environment: true)
        XCTAssertEqual(good, [fp16: "2", acc: "1"])
        let profile = AppOverrideProfile(appName: "Editor", appPath: "/Applications/Editor's.app",
                                         bundleId: "", envOverrides: [fp16: "3", acc: "1"])
        XCTAssertTrue(profile.isCompatible(with: state.support))
        XCTAssertFalse(profile.isCompatible(with: DriverSupport(keys: [acc])))
        XCTAssertTrue(try profile.launchArguments(using: []).contains("NVMTL_NVCONV_FP16=3"))
        XCTAssertEqual(try profile.launchArguments(using: []).filter { $0 == "--env" }.count, 2)
        XCTAssertTrue(try profile.cliCommandPreview(using: []).hasSuffix("'Editor's.app'") == false)
        XCTAssertTrue(try profile.cliCommandPreview(using: []).contains("'\\''"))
    }

    func testConfigChangesPreserveAllUneditedBootTokens() {
        let raw = #"-v other="quoted field" nvrmtgp=0 nvram-other=1 nvrmbar1=max -nvrmdbg"#
        let edit = ConfigChange(key: "nvrmbar1", storage: .bootArgValue, oldValue: "max", newValue: "512")
        XCTAssertEqual(ConfigEngine.updatingBootArgs(raw, changes: [edit]),
                       #"-v other="quoted field" nvrmtgp=0 nvram-other=1 -nvrmdbg nvrmbar1=512"#)
        XCTAssertEqual(ConfigEngine.updatingBootArgs(raw, changes: []), raw)
        XCTAssertNotEqual(example.runningBoot, example.currentBoot)
    }

    func testLoginAgentHasNoCompetingOrInvalidAssignments() throws {
        let change = ConfigChange(key: fp16, storage: .liveEnv, oldValue: "3", newValue: "1")
        let z = ConfigChange(key: "NVMTL_ZCULL", storage: .liveEnv, oldValue: nil, newValue: "1")
        let planned = example.loginPlan(changes: [change, z], keepAtLogin: true)
        XCTAssertEqual(planned, ["NVMTL_ZCULL": "1"])
        XCTAssertEqual(example.loginPlan(changes: [change,z], keepAtLogin: false), [:])
        XCTAssertNil(ConfigEngine.renderLaunchAgentPlist(envValues: [fp16: "4"]))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try XCTUnwrap(ConfigEngine.renderLaunchAgentPlist(envValues: [fp16: "3", acc: "1"]))
        try data.write(to: url)
        XCTAssertEqual(ConfigEngine.readLoginValues(at: url), [fp16: "3", acc: "1"])
        try Data("unrecognized plist".utf8).write(to: url)
        XCTAssertNil(ConfigEngine.readLoginValues(at: url))
    }

    func testInvalidFlagsCannotBecomeDraftWrites() {
        let invalid = [
            ConfigChange(key: "nvrmtgp", storage: .bootArgValue, oldValue: "1", newValue: "1 -nvnomtl"),
            ConfigChange(key: fp16, storage: .bootArgValue, oldValue: "3", newValue: "1"),
            ConfigChange(key: fp16, storage: .liveEnv, oldValue: "3", newValue: "25"),
            ConfigChange(key: "NVMTL_UNVERIFIED", storage: .liveEnv, oldValue: nil, newValue: "1")
        ]
        for change in invalid { XCTAssertThrowsError(try example.validate([change])) }
        XCTAssertThrowsError(try example.validate([
            ConfigChange(key: "nvrmboost", storage: .bootArgValue, oldValue: nil, newValue: "apps"),
            ConfigChange(key: "-nvnoboost", storage: .bootArgFlag, oldValue: nil, newValue: "1")
        ]))
    }

    func testAnimationSwitchRequiresAllPreferences() {
        XCTAssertEqual(MacAnimations.classify(nil), .unavailable)
        XCTAssertEqual(MacAnimations.classify([:]), .standard)
        var values: [String: NSNumber] = ["NSAutomaticWindowAnimationsEnabled": false]
        XCTAssertEqual(MacAnimations.classify(values), .custom)
        values["NSWindowResizeTime"] = 0.001
        values["expose-animation-duration"] = 0.12
        values["autohide-time-modifier"] = 0.15
        values["DisableAllAnimations"] = true
        XCTAssertEqual(MacAnimations.classify(values), .shortened)
        values["autohide-time-modifier"] = 0.28
        XCTAssertEqual(MacAnimations.classify(values), .custom)
    }

    func testColorToneIsRelativeToTheSelectedDisplaysActualTable() {
        let samples = (0...255).map { Float($0) / 255 }
        let table = LiveDisplayControl.Calibration.Table(r: samples, g: samples.map { $0 * 0.8 }, b: samples)
        XCTAssertEqual(table.adjusted(.init()), table)
        let adjusted = table.adjusted(.init(warmth: 0.2))
        XCTAssertFalse(table.matches(adjusted))
        XCTAssertLessThan(adjusted.b[255], table.b[255])
        XCTAssertLessThan(adjusted.g[255], 0.8)
        XCTAssertFalse(LiveColorTone(gamma: .nan).isValid)
    }

    func testMalformedImagesAreNeverViewedAsSupport() {
        for bytes in [Data(), Data("NVMTL_ZCULL\0".utf8), Data(repeating: 255, count: 600)] {
            XCTAssertNil(DriverImage.parse(bytes, candidates: ["NVMTL_ZCULL"]))
        }
    }

    func testMacOSVersionGatingIsStrictAcrossSequoiaTahoeAndMacOS27() {
        let glassKeys: Set<String> = ["NVMTL_MAC27_CA_GLASS_OPTS", "NVMTL_MAC27_CA_GLASS_STRICT", "NVMTL_ZCULL"]
        let mac15 = DriverSupport.compatibleKeys(glassKeys, gpu: gpu, osMajorVersion: 15)
        XCTAssertFalse(mac15.contains("NVMTL_MAC27_CA_GLASS_OPTS"))
        XCTAssertFalse(mac15.contains("NVMTL_MAC27_CA_GLASS_STRICT"))
        XCTAssertTrue(mac15.contains("NVMTL_ZCULL"))

        let mac26 = DriverSupport.compatibleKeys(glassKeys, gpu: gpu, osMajorVersion: 26)
        XCTAssertFalse(mac26.contains("NVMTL_MAC27_CA_GLASS_OPTS"))
        XCTAssertFalse(mac26.contains("NVMTL_MAC27_CA_GLASS_STRICT"))
        XCTAssertTrue(mac26.contains("NVMTL_ZCULL"))

        let mac27 = DriverSupport.compatibleKeys(glassKeys, gpu: gpu, osMajorVersion: 27)
        XCTAssertTrue(mac27.contains("NVMTL_MAC27_CA_GLASS_OPTS"))
        XCTAssertTrue(mac27.contains("NVMTL_MAC27_CA_GLASS_STRICT"))

        // Even on macOS 27, a stock build without those symbols never exposes them.
        let mac27Stock = DriverSupport.compatibleKeys(["NVMTL_ZCULL"], gpu: gpu, osMajorVersion: 27)
        XCTAssertFalse(mac27Stock.contains("NVMTL_MAC27_CA_GLASS_OPTS"))
        XCTAssertFalse(mac27Stock.contains("NVMTL_MAC27_CA_GLASS_STRICT"))
    }

    func testBlackwellAndNonCompressionGpusHideColorCompressionControls() {
        let dccKeys: Set<String> = ["NVMTL_COLOR_COMPRESSION", "NVMTL_WS_COLOR_COMPRESSION", "NVMTL_COALESCE_ENCODERS"]
        let ada = DriverSupport.compatibleKeys(dccKeys, gpu: gpu, osMajorVersion: 26)
        XCTAssertTrue(ada.contains("NVMTL_COLOR_COMPRESSION"))
        XCTAssertTrue(ada.contains("NVMTL_WS_COLOR_COMPRESSION"))

        var blackwell = gpu
        blackwell.chipName = "NVIDIA GeForce Compute Adapter"
        blackwell.smVersion = 120
        blackwell.compressionSupported = true
        let bw = DriverSupport.compatibleKeys(dccKeys, gpu: blackwell, osMajorVersion: 26)
        XCTAssertFalse(bw.contains("NVMTL_COLOR_COMPRESSION"))
        XCTAssertFalse(bw.contains("NVMTL_WS_COLOR_COMPRESSION"))
        XCTAssertTrue(bw.contains("NVMTL_COALESCE_ENCODERS"))
    }

    func testNewDriverControlPolaritiesAndNoShutdownBootFlag() throws {
        let webkit = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: "NVMTL_WEBKIT_DISABLE_FILTERS"))
        XCTAssertEqual(webkit.kind, .toggle(onValue: "0", offValue: "1"))

        let bufPool = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: "NVMTL_NO_BUFPOOL"))
        XCTAssertEqual(bufPool.kind, .toggle(onValue: "0", offValue: "1"))

        let noShut = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: "-nvrmnoshutdown"))
        XCTAssertEqual(noShut.storage, .bootArgFlag)
        let add = ConfigChange(key: "-nvrmnoshutdown", storage: .bootArgFlag, oldValue: nil, newValue: "1")
        let updated = ConfigEngine.updatingBootArgs("-v alcid=11", changes: [add])
        XCTAssertEqual(updated, "-v alcid=11 -nvrmnoshutdown")
        let remove = ConfigChange(key: "-nvrmnoshutdown", storage: .bootArgFlag, oldValue: "1", newValue: nil)
        XCTAssertEqual(ConfigEngine.updatingBootArgs(updated, changes: [remove]), "-v alcid=11")
    }

    func testUpstreamStockDriverShowsExactBinaryKeysAndDeduplicatesNoPreserve() {
        let upstreamOnly: Set<String> = ["nvrmbar1", "-nvrmnopreserve", "-nvrmdbg", "-nvnomtl", "-nvrmoff"]
        let resolvedUpstream = DriverSupport.compatibleKeys(upstreamOnly, gpu: gpu, osMajorVersion: 26)
        XCTAssertEqual(resolvedUpstream, upstreamOnly)
        let support = DriverSupport(keys: resolvedUpstream)
        XCTAssertTrue(support.envKeys.isEmpty)
        XCTAssertEqual(support.bootKeys, upstreamOnly)

        // When both upstream `-nvrmnopreserve` and alias `-nvnopreservevram` exist in the kext, show only canonical `-nvrmnopreserve`.
        let bothNoPreserve = DriverSupport.compatibleKeys(["-nvrmnopreserve", "-nvnopreservevram"], gpu: gpu, osMajorVersion: 27)
        XCTAssertEqual(bothNoPreserve, ["-nvrmnopreserve"])

        // When only `-nvnopreservevram` exists, preserve it.
        let legacyNoPreserve = DriverSupport.compatibleKeys(["-nvnopreservevram"], gpu: gpu, osMajorVersion: 27)
        XCTAssertEqual(legacyNoPreserve, ["-nvnopreservevram"])

        // NVMTL_NVCONV requires Tensor Cores and accepts both NVMTLDriver and NVMTLDriver.bundle metalPlugin names.
        var gtx = gpu
        gtx.hasTensorCores = false
        XCTAssertFalse(DriverSupport.compatibleKeys(["NVMTL_NVCONV"], gpu: gtx, osMajorVersion: 26).contains("NVMTL_NVCONV"))
        var bundleNamed = gpu
        bundleNamed.metalPlugin = "NVMTLDriver.bundle"
        XCTAssertTrue(DriverSupport.compatibleKeys(["NVMTL_NVCONV"], gpu: bundleNamed, osMajorVersion: 26).contains("NVMTL_NVCONV"))
    }
}
