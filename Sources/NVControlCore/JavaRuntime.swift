import Foundation
import MachO

/// Some launchers filter one JVM option variable while passing the other to child processes.
public enum JVMOptionsVariable: String, Codable, Sendable, CaseIterable {
    case javaOptions = "_JAVA_OPTIONS"
    case javaToolOptions = "JAVA_TOOL_OPTIONS"
}

public enum JavaLaunchError: Error, Equatable, Sendable {
    case invalidArguments, invalidRuntime, requiresRealJava
}

/// Parsing is deliberately independent of the shell. No expansion, globbing or command substitution.
public enum LaunchText {
    public static func parseJVMFlags(_ input: String) throws -> [String] {
        var flags: [String] = []
        var token = ""
        var quote: Character?
        var escaped = false
        for char in input {
            if escaped {
                token.append(char)
                escaped = false
            } else if char == "\\" && quote != "'" {
                escaped = true
            } else if let delimiter = quote {
                if char == delimiter { quote = nil } else { token.append(char) }
            } else if char == "'" || char == "\"" {
                quote = char
            } else if char.isWhitespace {
                if !token.isEmpty { flags.append(token); token = "" }
            } else {
                token.append(char)
            }
        }
        guard !escaped, quote == nil else { throw JavaLaunchError.invalidArguments }
        if !token.isEmpty { flags.append(token) }
        try validate(flags)
        return flags
    }

    static func validate(_ flags: [String]) throws {
        for flag in flags {
            guard flag.hasPrefix("-"), !flag.contains("\0"), !flag.contains(where: \.isNewline),
                  !["-", "--", "-jar", "-m", "--module", "-cp", "-classpath", "--class-path"].contains(flag),
                  !flag.hasPrefix("--module=") else { throw JavaLaunchError.invalidArguments }
        }
    }

    /// A launcher text field takes a single line of JVM flags, without -jar or shell assignments.
    public static func launcherFlags(_ flags: [String]) -> String {
        flags.map { value in
            guard value.contains(where: { $0.isWhitespace || "\"'\\".contains($0) }) else { return value }
            let escaped = value.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }.joined(separator: " ")
    }

    /// HotSpot's environment parser strips matching quotes but treats backslashes literally.
    static func javaOptions(_ flags: [String]) -> String {
        flags.map { flag in
            guard flag.contains(where: { $0.isWhitespace || "\"'".contains($0) }) else { return flag }
            return "\"" + flag.replacingOccurrences(of: "\"", with: "\"'\"'\"") + "\""
        }.joined(separator: " ")
    }

    static func shellQuote(_ raw: String, always: Bool = false) -> String {
        if !always && !raw.isEmpty && raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_./=,:".contains($0)) }) {
            return raw
        }
        return "'\(raw.replacingOccurrences(of: "'", with: "'\\''"))'"
    }
}

enum JavaRuntime {
    static let stub = "/usr/bin/java"

    /// Accept a JDK bundle, JAVA_HOME or a launcher-managed bin/java.
    static func executable(in path: String) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), !expanded.contains("\0"), !expanded.contains(where: \.isNewline) else { return nil }
        let root = URL(fileURLWithPath: expanded)
        let candidates = [root, root.appendingPathComponent("bin/java"), root.appendingPathComponent("Contents/Home/bin/java")]
        for url in candidates {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            guard resolved.path != stub, resolved.lastPathComponent == "java",
                  resolved.deletingLastPathComponent().lastPathComponent == "bin",
                  FileManager.default.isExecutableFile(atPath: resolved.path),
                  (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let image = DriverImage.read(resolved, candidates: []), image.fileType == MH_EXECUTE else { continue }
            return resolved.path
        }
        return nil
    }

    static var installations: [URL] {
        let fm = FileManager.default
        var bundles: [URL] = []
        for library in fm.urls(for: .libraryDirectory, in: [.userDomainMask, .localDomainMask]) {
            let directory = library.appendingPathComponent("Java/JavaVirtualMachines")
            bundles += children(directory)
        }
        for prefix in ["/opt/homebrew", "/usr/local"] {
            let base = URL(fileURLWithPath: prefix)
            for formula in children(base.appendingPathComponent("opt"))
                where formula.lastPathComponent == "openjdk" || formula.lastPathComponent.hasPrefix("openjdk@") {
                bundles += [formula.appendingPathComponent("libexec/openjdk.jdk"), formula]
            }
            bundles.append(base)
        }
        return bundles
    }

    private static func children(_ directory: URL) -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                                   options: .skipsHiddenFiles)
        return (contents ?? []).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
    }

    private static func systemHome() -> String? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/libexec/java_home")
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { return nil }
        guard done.wait(timeout: .now() + 4) == .success else {
            process.terminate()
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func resolve(custom: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment,
                        javaHome: () -> String? = systemHome, bundles: () -> [URL] = { installations }) -> String? {
        // An explicit selection must not silently switch to another Java when moved or removed.
        if let custom, !custom.isEmpty { return executable(in: custom) }
        if let home = environment["JAVA_HOME"], let bin = executable(in: home) { return bin }
        if let home = javaHome(), let bin = executable(in: home) { return bin }
        for bundle in bundles() {
            if let bin = executable(in: bundle.path) { return bin }
        }
        return FileManager.default.isExecutableFile(atPath: stub) ? stub : nil
    }
}

public struct JavaInstallation: Sendable, Identifiable {
    public let id: String
    public let version: String?

    public static func discover() async -> [JavaInstallation] {
        await Task.detached(priority: .utility) {
            var seen = Set<String>()
            let system = JavaRuntime.resolve()
            let paths = [system].compactMap { $0 } + JavaRuntime.installations.compactMap { JavaRuntime.executable(in: $0.path) }
            return paths.compactMap { path in
                guard path != JavaRuntime.stub, seen.insert(path).inserted else { return nil }
                let release = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("release")
                let metadata = try? String(contentsOf: release, encoding: .utf8)
                let version = metadata?.split(whereSeparator: \.isNewline).first { $0.hasPrefix("JAVA_VERSION=") }
                    .map { String($0.dropFirst("JAVA_VERSION=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"")) }
                return JavaInstallation(id: path, version: version)
            }
        }.value
    }
}
