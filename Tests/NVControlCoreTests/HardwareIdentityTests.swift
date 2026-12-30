import Foundation
import XCTest
@testable import NVControlCore

final class HardwareIdentityTests: XCTestCase {
    func testNamesCannotSupplyArchitectureOrSettings() {
        for name in ["NVIDIA GeForce Notebook Adapter", "Workstation", "Unknown Model", "Adapter-X"] {
            var gpu = NVDriverGpuInfo()
            gpu.driverDetected = true
            NVDriverProbe.applyAcceleratorProperties(["NVChipName": name, "MetalPluginName": "NVMTLDriver"], to: &gpu)
            XCTAssertEqual(gpu.chipName, name)
            XCTAssertEqual(gpu.architecture, .unknown)
            XCTAssertFalse(gpu.isMobileGpu)
            XCTAssertTrue(DriverSupport.compatibleKeys(["nvrmtgp", "NVMTL_NVGEMM", "NVMTL_ZCULL",
                                                       "NVMTL_COLOR_COMPRESSION"], gpu: gpu).isEmpty)
        }
    }

    func testDifferentDevicesWithTheSameNameRetainIndividualReadings() {
        var first = NVDriverGpuInfo()
        var second = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties([
            "NVCLASS": ["NVChipName": Data("Custom GPU\0".utf8), "NVSMVersion": 86],
            "VRAM,totalMB": 12288
        ], to: &first)
        NVDriverProbe.applyAcceleratorProperties([
            "NVChipName": "Custom GPU", "NVArch": 0x19, "VRAM,totalMB": 16384
        ], to: &second)
        XCTAssertEqual(first.chipName, "Custom GPU")
        XCTAssertEqual(second.chipName, first.chipName)
        XCTAssertEqual(first.architecture, .ampere)
        XCTAssertEqual(second.architecture, .ada)
        XCTAssertEqual(first.vramTotalMB, 12288)
        XCTAssertEqual(second.vramTotalMB, 16384)
    }

    func testContradictoryAndUnknownHardwareCodesRemainUnresolved() {
        var gpu = NVDriverGpuInfo()
        NVDriverProbe.applyAcceleratorProperties(["NVArch": 0x17, "NVSMVersion": 89], to: &gpu)
        XCTAssertEqual(gpu.architecture, .unknown)
        XCTAssertEqual(gpu.archCode, 0x17)
        XCTAssertEqual(gpu.smVersion, 89)
        XCTAssertEqual(GpuArchitecture.resolve(archCode: 0, smVersion: 0, chipset: 0x1a0), .blackwell)
        XCTAssertEqual(GpuArchitecture.resolve(archCode: 0xfe, smVersion: 119, chipset: 0), .unknown)
    }

    func testVRAMTotalsRequireBothCountersFromOneSample() {
        var tel = NVDriverTelemetry()
        NVDriverProbe.applyPerformanceStatistics(["vramUsedBytes": 512], to: &tel)
        XCTAssertEqual(tel.vramTotalBytes, 0)
        NVDriverProbe.applyPerformanceStatistics(["vramFreeBytes": 1024], to: &tel)
        XCTAssertEqual(tel.vramTotalBytes, 0)
        NVDriverProbe.applyPerformanceStatistics(["vramUsedBytes": 0, "vramFreeBytes": 1024], to: &tel)
        XCTAssertEqual(tel.vramTotalBytes, 1024)
        NVDriverProbe.applyPerformanceStatistics(["vramUsedBytes": 512, "vramFreeBytes": 0], to: &tel)
        XCTAssertEqual(tel.vramFraction, 1)
        NVDriverProbe.applyPerformanceStatistics(["vramUsedBytes": -1, "vramFreeBytes": 256], to: &tel)
        XCTAssertEqual(tel.vramTotalBytes, 0)
        NVDriverProbe.applyPerformanceStatistics(["vramUsedBytes": UInt64.max, "vramFreeBytes": 1], to: &tel)
        XCTAssertEqual(tel.vramTotalBytes, 0)
    }

    func testNotebookSettingRequiresDriverAndHardwareEvidence() {
        var gpu = NVDriverGpuInfo()
        gpu.driverDetected = true
        XCTAssertTrue(DriverSupport.compatibleKeys([], gpu: gpu, internalNotebook: true).isEmpty)
        XCTAssertTrue(DriverSupport.compatibleKeys(["nvrmtgp"], gpu: gpu).isEmpty)
        XCTAssertEqual(DriverSupport.compatibleKeys(["nvrmtgp"], gpu: gpu, internalNotebook: true), ["nvrmtgp"])
        XCTAssertNil(gpu.reportedTgpMode)
    }
}
