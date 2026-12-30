import Foundation
import os
import XCTest
@testable import NVControlCore

/// No test writes launchd, a login agent, the display or NVRAM.
final class DriverCommitTests: XCTestCase {
    private struct State: Sendable {
        var live = DriverConfiguration()
        var calls: [String] = []
    }

    private final class FakeMac: Sendable {
        let state: OSAllocatedUnfairLock<State>

        init() {
            var initial = State()
            initial.live.support = DriverSupport(keys: ["NVMTL_ZCULL", "NVMTL_NVCONV_FP16", "nvrmtgp"])
            initial.live.environment = ["NVMTL_NVCONV_FP16":"3"]
            initial.live.loginValues = [:]
            initial.live.savedBootArgs = "-v alcid=11"
            initial.live.runningBootArgs = "-v alcid=11"
            state = OSAllocatedUnfairLock(initialState: initial)
        }

        var live: DriverConfiguration { state.withLock { $0.live } }
        var calls: [String] { state.withLock { $0.calls } }
        var io: DriverCommit.IO {
            .init(read: { self.live },
                  backup: { _,_ in self.state.withLock { $0.calls.append("backup") } },
                  writeBoot: { raw in self.state.withLock { $0.calls.append("boot"); $0.live.savedBootArgs = raw } },
                  writeEnv: { edit in self.state.withLock {
                      $0.calls.append(edit.key)
                      $0.live.environment?[edit.key] = edit.newValue
                  } },
                  writeLogin: { plan in self.state.withLock { $0.calls.append("login"); $0.live.loginValues = plan } })
        }
    }

    private let env = ConfigChange(key: "NVMTL_ZCULL", storage: .liveEnv, oldValue: nil, newValue: "0")
    private let boot = ConfigChange(key: "nvrmtgp", storage: .bootArgValue, oldValue: nil, newValue: "1")

    @MainActor func testWriteAndReadBackOnlyRequestedKeys() async throws {
        let mac = FakeMac()
        let result = try await DriverCommit.apply([env, boot], expected: mac.live, keepAtLogin: true, io: mac.io)
        XCTAssertEqual(mac.calls, ["backup", "boot", "NVMTL_ZCULL", "login"])
        XCTAssertEqual(result.environment, ["NVMTL_NVCONV_FP16":"3","NVMTL_ZCULL":"0"])
        XCTAssertEqual(result.loginValues, ["NVMTL_ZCULL":"0"])
        XCTAssertEqual(result.savedBootArgs, "-v alcid=11 nvrmtgp=1")
        XCTAssertEqual(result.runningBootArgs, "-v alcid=11")
    }

    @MainActor func testCancelledAdminPromptDoesNotApplyOtherEdits() async {
        let mac = FakeMac()
        var io = mac.io
        io.writeBoot = { _ in throw NVDriverSystemError.cancelledByUser }
        do {
            _ = try await DriverCommit.apply([env,boot], expected: mac.live, keepAtLogin: true, io: io)
            XCTFail("Cancelled prompt was accepted")
        } catch NVDriverSystemError.cancelledByUser {
            XCTAssertEqual(mac.calls, ["backup"])
            XCTAssertNil(mac.live.environment?["NVMTL_ZCULL"])
        } catch { XCTFail(error.localizedDescription) }
    }

    @MainActor func testMissingReadbackAfterUnsetIsNotSuccess() async {
        let mac = FakeMac()
        var io = mac.io
        let clear = ConfigChange(key: "NVMTL_NVCONV_FP16", storage: .liveEnv, oldValue: "3", newValue: nil)
        io.writeEnv = { _ in mac.state.withLock { $0.live.environment = nil } }
        do {
            _ = try await DriverCommit.apply([clear], expected: mac.live, keepAtLogin: true, io: io)
            XCTFail("A failed read was interpreted as an unset variable")
        } catch {
            XCTAssertEqual(error as? ConfigurationError, .mismatch(clear.key))
        }
    }

    @MainActor func testDriverOrSessionChangedBeforeApply() async {
        let mac = FakeMac()
        let old = mac.live
        mac.state.withLock { $0.live.environment?["NVMTL_ZCULL"] = "1" }
        do {
            _ = try await DriverCommit.apply([env], expected: old, keepAtLogin: false, io: mac.io)
            XCTFail("Replaced another process’s settings")
        } catch {
            XCTAssertEqual(error as? ConfigurationError, .stale)
            XCTAssertTrue(mac.calls.isEmpty)
        }
    }

    @MainActor func testIgnoredNvramWriteCannotReportSuccess() async {
        let mac = FakeMac()
        var io = mac.io
        io.writeBoot = { _ in }
        do {
            _ = try await DriverCommit.apply([boot, env], expected: mac.live, keepAtLogin: true, io: io)
            XCTFail("Silent write failure was accepted")
        } catch {
            XCTAssertEqual(error as? ConfigurationError, .mismatch("NVRAM"))
            XCTAssertEqual(mac.calls, ["backup"])
        }
    }

    @MainActor func testBackupFailureStopsBeforeAnySettingIsWritten() async {
        let mac = FakeMac()
        var io = mac.io
        io.backup = { _,_ in throw ConfigurationError.unavailable("backup") }
        do {
            _ = try await DriverCommit.apply([boot, env], expected: mac.live, keepAtLogin: false, io: io)
            XCTFail("A missing backup was accepted")
        } catch {
            XCTAssertTrue(mac.calls.isEmpty)
        }
    }
}
