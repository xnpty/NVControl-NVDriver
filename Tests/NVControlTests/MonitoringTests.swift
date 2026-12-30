import NVControlCore
import XCTest
@testable import NVControl

final class MonitoringTests: XCTestCase {
    func testChartsRetainOnlyTheLastMinuteAtOneSamplePerSecond() {
        var history = DashboardHistory()
        var sample = NVDriverTelemetry()
        history.append(sample)
        XCTAssertTrue(history.isEmpty)
        sample.available = true
        for i in 0..<420 {
            sample.temperatureC = Double(i)
            sample.totalPowerW = i.isMultiple(of: 2) ? Double(i) : nil
            sample.gpuUtilPct = i % 100
            history.append(sample)
        }
        XCTAssertEqual(history.temperature.count, 60)
        XCTAssertEqual(history.temperature[0], 360)
        XCTAssertEqual(history.temperature[59], 419)
        XCTAssertEqual(history.power.count, 60)
        XCTAssertEqual(history.power[58], 418)
        XCTAssertNil(history.power[59])
        XCTAssertEqual(history.load.count, 60)
        XCTAssertEqual(history.load[40], 0)
        XCTAssertEqual(history.load[59], 19)
        history.reset()
        XCTAssertTrue(history.isEmpty)
        XCTAssertTrue(history.power.isEmpty)
        XCTAssertTrue(history.load.isEmpty)
    }

    @MainActor
    func testUnchangedReadingAdvancesHistoryWithoutReplacingGauges() {
        let model = AppViewModel()
        var sample = NVDriverTelemetry()
        sample.available = true
        sample.temperatureC = 57
        sample.totalPowerW = nil
        model.updateTelemetry(sample)
        let first = model.telemetry
        sample.timestamp.addTimeInterval(1)
        model.updateTelemetry(sample)
        XCTAssertEqual(model.telemetry, first)
        XCTAssertEqual(model.history.temperature, [57, 57])
        XCTAssertEqual(model.history.power, [nil, nil])
        sample.totalPowerW = 0
        model.updateTelemetry(sample)
        XCTAssertEqual(model.history.power, [nil, nil, 0])
        XCTAssertEqual(model.telemetry, sample)
    }

    @MainActor
    func testPageChangesKeepPendingEditsUntilDiscarded() {
        let model = AppViewModel()
        model.draftEnvValues["NVMTL_ZCULL"] = "1"
        model.draftBootValues["nvrmboost"] = "apps"
        for tab in SidebarTab.allCases {
            model.selectedTab = tab
            XCTAssertTrue(model.hasPendingBootChanges)
            XCTAssertTrue(model.hasPendingEnvChanges)
        }
        model.discardDraftChanges()
        XCTAssertTrue(model.pendingChanges.isEmpty)
    }

    func testPollingRespectsWindowVisibility() {
        XCTAssertNil(TelemetryPollMode.onDemand.windowInterval(visible: false))
        XCTAssertEqual(TelemetryPollMode.onDemand.windowInterval(visible: true), .milliseconds(1_500))
        XCTAssertEqual(TelemetryPollMode.responsive.windowInterval(visible: true), .seconds(1))
        XCTAssertEqual(TelemetryPollMode.responsive.windowInterval(visible: false), .seconds(2))
        XCTAssertEqual(TelemetryPollMode.balanced.windowInterval(visible: true), .milliseconds(1_500))
        XCTAssertEqual(TelemetryPollMode.balanced.windowInterval(visible: false), .seconds(3))
    }

    func testMenuPollsOnlyForVisibleReadings() {
        for polling in TelemetryPollMode.allCases {
            XCTAssertNil(polling.menuInterval(mode: .iconOnly, panelOpen: false))
            for mode in MenuBarDisplayMode.allCases {
                XCTAssertEqual(polling.menuInterval(mode: mode, panelOpen: true), .seconds(1))
                if mode != .iconOnly {
                    XCTAssertEqual(polling.menuInterval(mode: mode, panelOpen: false), .seconds(polling == .responsive ? 2 : 3))
                }
            }
        }
    }
}
