import Foundation

/// Only reached from the confirmation sheet. Read the current device and
/// settings again before writing and once more before reporting success.
public enum DriverCommit {
    public static func readCurrent(preferredEntryID: UInt64? = nil) async -> DriverConfiguration {
        async let gpu = NVDriverProbe.readGpuHardwareInfo(includeMetal: false, preferredEntryID: preferredEntryID)
        async let kexts = NVDriverProbe.readLoadedKexts()
        return await DriverConfiguration.read(gpu: gpu, loaded: kexts)
    }

    public static func apply(_ changes: [ConfigChange], expected: DriverConfiguration,
                             keepAtLogin: Bool, preferredEntryID: UInt64? = nil) async throws -> DriverConfiguration {
        var io = IO.system
        if let preferredEntryID {
            io.read = { await DriverCommit.readCurrent(preferredEntryID: preferredEntryID) }
        }
        return try await apply(changes, expected: expected, keepAtLogin: keepAtLogin, io: io)
    }

    struct IO: Sendable {
        var read: @Sendable () async -> DriverConfiguration
        var backup: @Sendable (DriverConfiguration, Int) throws -> Void
        var writeBoot: @Sendable (String) async throws -> Void
        var writeEnv: @Sendable (ConfigChange) async throws -> Void
        var writeLogin: @Sendable ([String: String]) throws -> Void

        static let system = IO(
            read: { await DriverCommit.readCurrent() },
            backup: { snapshot, count in
                try ConfigEngine.saveBackup(
                    rawBootArgs: snapshot.savedBootArgs ?? "", envValues: snapshot.environment ?? [:],
                    note: "Before applying \(count) change(s)",
                    hasBootSnapshot: snapshot.savedBootArgs != nil, hasEnvironmentSnapshot: snapshot.environment != nil
                )
            },
            writeBoot: { try await DriverCommit.writeBoot($0) },
            writeEnv: { change in
                let args = change.newValue.map { ["setenv", change.key, $0] } ?? ["unsetenv", change.key]
                let result = await NVDriverProbe.runProcess(executable: "/bin/launchctl", arguments: args)
                guard result.exitCode == 0, result.stderr.isEmpty else {
                    throw ConfigurationError.mismatch(change.key)
                }
            },
            writeLogin: { try ConfigEngine.writeLaunchAgent(envValues: $0) }
        )
    }

    static func apply(_ changes: [ConfigChange], expected: DriverConfiguration, keepAtLogin: Bool,
                      io: IO) async throws -> DriverConfiguration {
        guard !changes.isEmpty else { return expected }
        let fresh = await io.read()
        guard fresh == expected else { throw ConfigurationError.stale }
        try fresh.validate(changes)
        let env = changes.filter { $0.storage == .liveEnv }
        let boot = changes.contains { $0.storage != .liveEnv }
        let plan = fresh.loginPlan(changes: env, keepAtLogin: keepAtLogin)
        if !env.isEmpty && keepAtLogin && plan == nil { throw ConfigurationError.unavailable("LaunchAgent") }
        let raw = ConfigEngine.updatingBootArgs(fresh.savedBootArgs ?? "", changes: changes)
        try Task.checkCancellation()
        try io.backup(fresh, changes.count)
        // If the admin prompt is cancelled, no session variables have changed.
        if boot {
            try await io.writeBoot(raw)
            let check = await io.read()
            guard check.savedBootArgs == raw else { throw ConfigurationError.mismatch("NVRAM") }
            if !env.isEmpty {
                guard check.environment == fresh.environment, check.loginValues == fresh.loginValues,
                      check.otherLoginKeys == fresh.otherLoginKeys, check.support == fresh.support else {
                    throw ConfigurationError.stale
                }
            }
        }
        for change in env { try await io.writeEnv(change) }
        let saved = await io.read()
        guard saved.support == fresh.support else { throw ConfigurationError.stale }
        if boot && saved.savedBootArgs != raw { throw ConfigurationError.mismatch("NVRAM") }
        for change in env {
            guard let values = saved.environment, values[change.key] == change.newValue else {
                throw ConfigurationError.mismatch(change.key)
            }
        }
        if let plan, plan != fresh.loginValues {
            guard saved.loginValues == fresh.loginValues, saved.otherLoginKeys == fresh.otherLoginKeys else {
                throw ConfigurationError.stale
            }
            try io.writeLogin(plan)
            let verified = await io.read()
            guard verified.loginValues == plan, verified.environment == saved.environment,
                  verified.savedBootArgs == saved.savedBootArgs else { throw ConfigurationError.mismatch("LaunchAgent") }
            return verified
        }
        return saved
    }

    private static func writeBoot(_ raw: String) async throws {
        // Pass the value as an argument so unrelated OpenCore tokens never
        // become AppleScript source or shell syntax.
        let script = """
        on run argv
            do shell script "/usr/sbin/nvram " & quoted form of ("boot-args=" & item 1 of argv) with administrator privileges
        end run
        """
        let result = await NVDriverProbe.runProcess(executable: "/usr/bin/osascript",
                                                   arguments: ["-e", script, raw], timeoutSeconds: 90)
        guard result.exitCode == 0 else {
            if result.stderr.contains("-128") { throw NVDriverSystemError.cancelledByUser }
            throw NVDriverSystemError.commandFailed(result.stderr.isEmpty ? "NVRAM" : result.stderr)
        }
    }
}
