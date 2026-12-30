import Foundation
import XCTest
@testable import NVControlCore

final class JavaLaunchTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Test's JVM $ \(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url.resolvingSymlinksInPath()
    }

    // Native fixture, never run as a JVM. No installed Java version is needed for these tests.
    private func installation(_ root: URL) throws -> URL {
        let bin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let java = bin.appendingPathComponent("java")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: java)
        return java
    }

    func testResolverOrderBundlesAndStubSymlink() throws {
        let dir = try temporaryRoot()
        let bundle = dir.appendingPathComponent("Vendor.jdk")
        let bundled = try installation(bundle.appendingPathComponent("Contents/Home"))
        let custom = try installation(dir.appendingPathComponent("Launcher Runtime"))
        let envHome = dir.appendingPathComponent("Home")
        let homeJava = try installation(envHome)
        let env = ["JAVA_HOME": envHome.path]
        XCTAssertEqual(JavaRuntime.resolve(custom: custom.path, environment: env, javaHome: { XCTFail(); return nil }), custom.path)
        XCTAssertEqual(JavaRuntime.resolve(environment: env, javaHome: { XCTFail(); return nil }), homeJava.path)
        XCTAssertEqual(JavaRuntime.resolve(environment: [:], javaHome: { envHome.path }, bundles: { XCTFail(); return [] }), homeJava.path)
        let alias = dir.appendingPathComponent("alias/bin/java")
        try FileManager.default.createDirectory(at: alias.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: JavaRuntime.stub)
        XCTAssertEqual(JavaRuntime.resolve(environment: ["JAVA_HOME": alias.path], javaHome: { nil }, bundles: { [bundle] }), bundled.path)
        XCTAssertNil(JavaRuntime.resolve(custom: alias.path, environment: env))
        XCTAssertNil(JavaRuntime.resolve(custom: "/missing/JDK", environment: env))
        let lastResort = JavaRuntime.resolve(environment: [:], javaHome: { nil }, bundles: { [] })
        XCTAssertEqual(lastResort, FileManager.default.isExecutableFile(atPath: JavaRuntime.stub) ? JavaRuntime.stub : nil)
    }

    func testJVMProfileRoundTripAndNoShellExpansion() throws {
        let java = try installation(temporaryRoot())
        let flags = try LaunchText.parseJVMFlags(#"-Xmx768m -XX:+UseG1GC -Dorg.lwjgl.glfw.libname="my library" '-Dopt=$HOME; $(echo x)' -Dquoted=\"name\""#)
        XCTAssertEqual(flags, ["-Xmx768m", "-XX:+UseG1GC", "-Dorg.lwjgl.glfw.libname=my library",
                               "-Dopt=$HOME; $(echo x)", "-Dquoted=\"name\""])
        XCTAssertEqual(try LaunchText.parseJVMFlags(LaunchText.launcherFlags(flags)), flags)
        let profile = AppOverrideProfile(appName: "Game", appPath: "/Game.JAR", bundleId: "", envOverrides: [:],
                                         javaPath: java.path, jvmArguments: flags)
        let decoded = try JSONDecoder().decode(AppOverrideProfile.self, from: JSONEncoder().encode(profile))
        XCTAssertEqual(decoded, profile)
        let plan = try decoded.launchPlan(using: [])
        XCTAssertEqual(plan.javaExecutable, java.path)
        XCTAssertEqual(plan.arguments, flags + ["-jar", "/Game.JAR"])
        XCTAssertFalse(plan.environment.contains { $0.0 == "_JAVA_OPTIONS" })
        XCTAssertFalse(plan.launcherFlags.contains("-jar"))
        XCTAssertEqual(plan.cliCommand, try decoded.cliCommandPreview(using: []))
    }

    func testInvalidFlagsCannotChangeTheTarget() {
        for text in ["-Dname=\"open", "-Dname=trailing\\", "-jar junk", "-m", "Main", "--module=Game", "@args", "-Dtest=\0"] {
            XCTAssertThrowsError(try LaunchText.parseJVMFlags(text), text)
        }
        let invalid = AppOverrideProfile(appName: "Game", appPath: "/Game.jar", bundleId: "", envOverrides: [:],
                                         jvmArguments: ["-jar", "another.jar"])
        XCTAssertThrowsError(try invalid.launchPlan(using: []))
        XCTAssertFalse(invalid.isCompatible(with: DriverSupport()))
    }

    func testShellPreviewRoundTripsLiteralPathsPropertiesAndEnvironment() throws {
        let root = try temporaryRoot()
        let java = try installation(root)
        let jar = root.appendingPathComponent("What's $HOME; $(echo wrong) & *.jar")
        let flags = ["-Dtitle=O'Brien $PATH", "-Dtest=$(echo wrong); *", "-Dquote=\"text\""]
        let profile = AppOverrideProfile(appName: "Game", appPath: jar.path, bundleId: "",
                                         envOverrides: ["NVMTL_ZCULL": "1"], javaPath: java.path, jvmArguments: flags)
        let plan = try profile.launchPlan(using: [])
        let preview = try profile.cliCommandPreview(using: [])
        XCTAssertTrue(preview.contains("unset _JAVA_OPTIONS JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS"))
        XCTAssertTrue(preview.contains("'\\''"))
        XCTAssertFalse(preview.contains("/usr/bin/env"))
        // Substitute a recorder for the executable only. Let a real shell interpret the rest.
        let recorder = #"record() { test -z "$_JAVA_OPTIONS$JAVA_TOOL_OPTIONS$JDK_JAVA_OPTIONS" || return 1; printf '%s\n' "$PWD" "$JAVA_HOME" "$NVMTL_ZCULL" "$@"; }"#
        let shell = Process()
        let pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.standardOutput = pipe
        shell.environment = ["_JAVA_OPTIONS": "old", "JAVA_TOOL_OPTIONS": "old", "JDK_JAVA_OPTIONS": "old"]
        shell.arguments = ["-c", recorder + "\n" + preview.replacingOccurrences(of: LaunchText.shellQuote(java.path), with: "record")]
        try shell.run()
        shell.waitUntilExit()
        let rows = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(shell.terminationStatus, 0)
        XCTAssertEqual(rows.split(separator: "\n").map(String.init), [root.path, root.path, "1"] + plan.arguments)
    }

    func testAppAndJarLauncherUseEnvironmentExactlyOnce() throws {
        let java = try installation(temporaryRoot())
        let flags = ["-Dorg.lwjgl.glfw.libname=Hello World", "-XX:+UseG1GC"]
        for path in ["/Launcher.app", "/Launcher.jar"] {
            let profile = AppOverrideProfile(appName: "Launcher", appPath: path, bundleId: "", envOverrides: [:],
                                             javaPath: java.path, jvmArguments: flags, passJVMFlagsToChildren: true)
            let plan = try profile.launchPlan(using: [])
            let env = Dictionary(uniqueKeysWithValues: plan.environment)
            XCTAssertEqual(env["_JAVA_OPTIONS"], #""-Dorg.lwjgl.glfw.libname=Hello World" -XX:+UseG1GC"#)
            XCTAssertEqual(try LaunchText.parseJVMFlags(plan.launcherFlags), flags)
            XCTAssertFalse(plan.launcherEnvironment.contains("_JAVA_OPTIONS"))
            XCTAssertTrue(plan.launcherEnvironment.contains("JAVA_HOME="))
            XCTAssertEqual(plan.arguments, profile.isJarTarget ? ["-jar", path] : [])
            XCTAssertEqual(plan.javaExecutable, profile.isJarTarget ? java.path : nil)
            XCTAssertEqual(plan.cliCommand, try profile.cliCommandPreview(using: []))
        }
    }

    func testAlternateEnvironmentForLaunchersThatClearJavaOptions() throws {
        let java = try installation(temporaryRoot())
        let flags = ["-Dprism.order=sw", "-Dlabel=Game Instance"]
        for target in ["/Game.jar", "/Game.app"] {
            var profile = AppOverrideProfile(appName: "Launcher", appPath: target, bundleId: "", envOverrides: [:],
                                              javaPath: java.path, jvmArguments: flags, passJVMFlagsToChildren: true,
                                              jvmOptionsVariable: .javaToolOptions)
            let decoded = try JSONDecoder().decode(AppOverrideProfile.self, from: JSONEncoder().encode(profile))
            XCTAssertEqual(decoded, profile)
            let plan = try decoded.launchPlan(using: [])
            let env = Dictionary(uniqueKeysWithValues: plan.environment)
            XCTAssertNil(env["_JAVA_OPTIONS"])
            XCTAssertEqual(env["JAVA_TOOL_OPTIONS"], #"-Dprism.order=sw "-Dlabel=Game Instance""#)
            XCTAssertTrue(plan.cliCommand.contains("JAVA_TOOL_OPTIONS="))
            XCTAssertFalse(plan.launcherEnvironment.contains("JAVA_TOOL_OPTIONS"))
            XCTAssertEqual(try LaunchText.parseJVMFlags(plan.launcherFlags), flags)
            if profile.isJarTarget {
                profile.passJVMFlagsToChildren = nil
                let direct = try profile.launchPlan(using: [])
                XCTAssertEqual(direct.arguments, flags + ["-jar", target])
                XCTAssertFalse(direct.environment.contains { $0.0 == "JAVA_TOOL_OPTIONS" })
            }
        }
    }
}
