import NVControlCore
import XCTest
@testable import NVControl

final class SelectionTests: XCTestCase {
    func testSwipeDirectionAndBounds() {
        XCTAssertEqual(SectionSwipe.destination(start: 0, count: 4, delta: -96), 1)
        XCTAssertEqual(SectionSwipe.destination(start: 2, count: 4, delta: 64), 1)
        XCTAssertEqual(SectionSwipe.destination(start: 1, count: 4, delta: -900), 2)
        XCTAssertEqual(SectionSwipe.destination(start: 1, count: 4, delta: 18), 1)
        XCTAssertEqual(SectionSwipe.destination(start: 3, count: 4, delta: -96), 3)
        XCTAssertEqual(SectionSwipe.destination(start: 0, count: 4, delta: 96), 0)
        XCTAssertEqual(SectionSwipe.destination(start: 0, count: 1, delta: -64), 0)
    }

    @MainActor func testSectionSurvivesNavigationAndAdaptsToAnotherDriver() {
        let model = AppViewModel()
        var local = DriverConfiguration()
        local.support = DriverSupport(keys: ["NVMTL_ZCULL", "NVMTL_NVCONV_FP16", "nvrmbar1"])
        local.environment = ["NVMTL_NVCONV_FP16": "3"]
        local.runningBootArgs = "nvrmbar1=max"
        local.savedBootArgs = local.runningBootArgs
        model.adoptConfiguration(local, keepingDraft: false)
        XCTAssertEqual(model.selectedSettingsGroup, .computeAI)
        XCTAssertEqual(model.settingsByGroup[.kernel]?.map(\.key), ["nvrmbar1"])

        model.selectedTab = .performance
        model.selectedSettingsGroup = .kernel
        model.selectedTab = .overview
        model.isMainWindowVisible = false
        local.environment?["NVMTL_NVCONV_FP16"] = "2"
        model.adoptConfiguration(local, keepingDraft: true)
        model.isMainWindowVisible = true
        model.selectedTab = .performance
        XCTAssertEqual(model.selectedSettingsGroup, .kernel)
        XCTAssertTrue(model.pendingChanges.isEmpty)

        local.support = DriverSupport(keys: ["NVMTL_ZCULL"])
        model.adoptConfiguration(local, keepingDraft: true)
        XCTAssertEqual(model.selectedSettingsGroup, .rendering)
        XCTAssertNil(model.settingsByGroup[.kernel])
        model.adoptConfiguration(DriverConfiguration(), keepingDraft: false)
        XCTAssertTrue(model.settingsByGroup.isEmpty)
        XCTAssertTrue(model.pendingChanges.isEmpty)
    }

    @MainActor func testSessionIsLoadedAsReadAndChangesStayInDraft() throws {
        let model = AppViewModel()
        var local = DriverConfiguration()
        local.support = DriverSupport(keys: ["NVMTL_NVCONV_FP16", "NVMTL_NVCONV_F16ACC"])
        local.environment = ["NVMTL_NVCONV_FP16": "3", "NVMTL_NVCONV_F16ACC": "1"]
        model.adoptConfiguration(local, keepingDraft: true)
        XCTAssertTrue(model.pendingChanges.isEmpty)
        let tier = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: "NVMTL_NVCONV_FP16"))
        XCTAssertEqual(model.draftValue(for: tier), "3")
        model.setDraftValue("2", for: tier)
        XCTAssertEqual(model.currentEnvValues[tier.key], "3")
        XCTAssertEqual(model.draftValue(for: tier), "2")
        model.adoptConfiguration(local, keepingDraft: true)
        XCTAssertEqual(model.pendingChanges.count, 1)
        local.environment?[tier.key] = "1"
        model.adoptConfiguration(local, keepingDraft: true)
        XCTAssertTrue(model.pendingChanges.isEmpty)
        XCTAssertEqual(model.draftValue(for: tier), "1")
        model.shutdown()
    }

    @MainActor func testPresetOnlyStagesCompatibleKeysAndPreservesForeignOverrides() throws {
        let model = AppViewModel()
        var local = DriverConfiguration()
        local.support = DriverSupport(keys: ["NVMTL_ZCULL", "nvrmbar1"])
        local.environment = ["NVMTL_NVCONV_FP16": "3", "NVMTL_FUTURE": "15"]
        local.savedBootArgs = "alcid=11 nvrmtgp=1"
        local.runningBootArgs = local.savedBootArgs
        model.adoptConfiguration(local, keepingDraft: false)
        let preset = try XCTUnwrap(NVDriverCatalog.presets.first { $0.id == "peak-gaming" })
        model.applyPreset(preset)
        XCTAssertEqual(model.draftEnvValues["NVMTL_FUTURE"], "15")
        XCTAssertEqual(model.draftEnvValues["NVMTL_NVCONV_FP16"], "3")
        XCTAssertEqual(model.draftBootValues["nvrmtgp"], "1")
        XCTAssertEqual(Set(model.pendingChanges.map(\.key)), ["NVMTL_ZCULL", "nvrmbar1"])
        XCTAssertEqual(model.currentEnvValues, local.environment)
        XCTAssertTrue(model.showReviewSheet)
        model.discardDraftChanges()
        XCTAssertTrue(model.pendingChanges.isEmpty)
    }

    @MainActor func testUnsupportedAndInvalidSelectionsCannotBeStaged() throws {
        let model = AppViewModel()
        let option = try XCTUnwrap(NVDriverCatalog.descriptor(forKey: "NVMTL_ZCULL"))
        model.setDraftValue("1", for: option)
        XCTAssertTrue(model.pendingChanges.isEmpty)
        var local = DriverConfiguration()
        local.support = DriverSupport(keys: [option.key])
        local.environment = [:]
        model.adoptConfiguration(local, keepingDraft: false)
        model.setDraftValue("3", for: option)
        XCTAssertTrue(model.pendingChanges.isEmpty)
        model.setDraftValue("0", for: option)
        XCTAssertEqual(model.pendingChanges.count, 1)
        model.setDraftValue(nil, for: option)
        XCTAssertTrue(model.pendingChanges.isEmpty)
    }

    @MainActor func testJavaProfilesRequireValidArgumentsAndAvailableBackend() {
        let model = AppViewModel()
        var profile = AppOverrideProfile(appName: "Game", appPath: "/Game.jar", bundleId: "",
                                         envOverrides: [:], jvmArguments: ["-XX:+UseG1GC"])
        XCTAssertTrue(model.canRun(profile))
        profile.graphicsBackend = .javaVulkanNVK
        XCTAssertFalse(model.canRun(profile))
        profile.graphicsBackend = .openglZink
        XCTAssertFalse(model.canRun(profile))
        profile.graphicsBackend = nil
        profile.jvmArguments = ["-jar"]
        XCTAssertFalse(model.canRun(profile))
    }
}
