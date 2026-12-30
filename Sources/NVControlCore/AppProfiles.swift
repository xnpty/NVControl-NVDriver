import AppKit
import Foundation

public struct AppOverrideProfile: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var appName: String
    public var appPath: String
    public var bundleId: String
    /// Legacy single-GPU pin field (kept synced with `gpuTargets.first` for backwards compatibility).
    public var gpu: GPUPreference?
    /// Exact GPU pinning targets persisted by stable identity (PCI BDF / IORegistryEntryPath / NVUUID).
    /// Supports pinning 1 or multiple GPUs (`ALLOWED_GPU_IDS=0x<hex>[,0x<hex>...]`).
    public var gpuTargets: [GPUPreference]?
    /// Persistent macOS GPU selection policy (`com.apple.gpu.plist` + `_NSURLApplicationPrefersExternalGPUKey`).
    public var macOSPolicy: MacOSGpuPolicy?
    public var envOverrides: [String: String]
    public var graphicsBackend: AppGraphicsBackend?
    public var nvkOptions: NVKLaunchOptions?
    public var javaPath: String?
    public var jvmArguments: [String]?
    /// For JAR launchers that start a second JVM. Native app launchers always use the environment.
    public var passJVMFlagsToChildren: Bool?
    public var jvmOptionsVariable: JVMOptionsVariable?

    public init(
        id: UUID = UUID(),
        appName: String,
        appPath: String,
        bundleId: String,
        envOverrides: [String: String],
        gpu: GPUPreference? = nil,
        gpuTargets: [GPUPreference]? = nil,
        macOSPolicy: MacOSGpuPolicy? = nil,
        graphicsBackend: AppGraphicsBackend? = nil,
        nvkOptions: NVKLaunchOptions? = nil,
        javaPath: String? = nil,
        jvmArguments: [String]? = nil,
        passJVMFlagsToChildren: Bool = false,
        jvmOptionsVariable: JVMOptionsVariable? = nil
    ) {
        let normalizedTargets: [GPUPreference] = {
            if let gpuTargets, !gpuTargets.isEmpty { return gpuTargets }
            if let gpu { return [gpu] }
            return []
        }()
        self.gpu = normalizedTargets.first
        self.gpuTargets = normalizedTargets.count > 1 ? normalizedTargets : nil
        self.macOSPolicy = (macOSPolicy == .automatic) ? nil : macOSPolicy
        self.id = id
        self.appName = appName
        self.appPath = appPath
        self.bundleId = bundleId
        self.envOverrides = envOverrides
        self.graphicsBackend = (graphicsBackend == .systemDefault) ? nil : graphicsBackend
        self.nvkOptions = (self.graphicsBackend == nil) ? nil : nvkOptions
        self.javaPath = javaPath?.isEmpty == false ? javaPath : nil
        self.jvmArguments = jvmArguments?.isEmpty == false ? jvmArguments : nil
        self.passJVMFlagsToChildren = passJVMFlagsToChildren ? true : nil
        self.jvmOptionsVariable = jvmOptionsVariable
    }

    public var effectiveGpuTargets: [GPUPreference] {
        if let gpuTargets, !gpuTargets.isEmpty { return gpuTargets }
        if let gpu { return [gpu] }
        return []
    }

    public mutating func setGpuTargets(_ targets: [GPUPreference]) {
        var unique: [GPUPreference] = []
        for t in targets where !unique.contains(t) {
            unique.append(t)
        }
        self.gpu = unique.first
        self.gpuTargets = unique.count > 1 ? unique : nil
    }

    public var effectiveMacOSPolicy: MacOSGpuPolicy {
        macOSPolicy ?? .automatic
    }

    public var effectiveBackend: AppGraphicsBackend {
        graphicsBackend ?? .systemDefault
    }

    public var effectiveNvkOptions: NVKLaunchOptions {
        nvkOptions ?? NVKLaunchOptions()
    }

    public var isJarTarget: Bool {
        appPath.lowercased().hasSuffix(".jar")
    }

    public func jvmFlags(nvkRuntime: NVKRuntimeInfo = .empty) throws -> [String] {
        var flags = jvmArguments ?? []
        try LaunchText.validate(flags)
        if effectiveBackend == .javaVulkanNVK {
            guard let lwjgl = nvkRuntime.lwjglJvmFlag else {
                throw ConfigurationError.unsupported(effectiveBackend.rawValue)
            }
            // A profile may deliberately supply its own LWJGL library.
            if !flags.contains(where: { $0.hasPrefix("-Dorg.lwjgl.vulkan.libname=") }) {
                flags.insert(lwjgl, at: 0)
            }
        }
        return flags
    }

    public func javaLaunchArguments(nvkRuntime: NVKRuntimeInfo = .empty) throws -> [String] {
        javaArguments(flags: try jvmFlags(nvkRuntime: nvkRuntime))
    }

    private func javaArguments(flags: [String]) -> [String] {
        (passJVMFlagsToChildren == true ? [] : flags) + ["-jar", appPath]
    }

    public func launchPlan(using devices: [LaunchGPU], nvkRuntime: NVKRuntimeInfo = .empty) throws -> AppLaunchPlan {
        guard appPath.hasPrefix("/"), !appPath.contains("\0") else { throw ConfigurationError.unsupported(appName) }
        var pairs: [(String, String)] = []
        if !effectiveGpuTargets.isEmpty {
            let resolved = try LaunchGPU.resolveAll(effectiveGpuTargets, in: devices)
            guard nvkRuntime.supportsBackend(effectiveBackend, on: resolved),
                  isCompatible(with: LaunchGPU.commonSupport(resolved), nvkRuntime: nvkRuntime) else {
                throw ConfigurationError.unsupported(appName)
            }
            pairs.append(("ALLOWED_GPU_IDS", LaunchGPU.formatAllowedGpuIDs(resolved.map(\.id))))
        }
        pairs += try nvkRuntime.launchEnvironment(for: effectiveBackend, options: effectiveNvkOptions)
        for (key, value) in envOverrides.sorted(by: { $0.key < $1.key }) {
            guard let descriptor = NVDriverCatalog.descriptor(forKey: key), descriptor.storage == .liveEnv,
                  descriptor.effect == .relaunchApp, descriptor.accepts(value) else {
                throw ConfigurationError.unsupported(key)
            }
            pairs.append((key, value))
        }

        let flags = try jvmFlags(nvkRuntime: nvkRuntime)
        var java: String?
        if isJarTarget || javaPath != nil {
            guard let bin = JavaRuntime.resolve(custom: javaPath) else { throw JavaLaunchError.invalidRuntime }
            if bin == JavaRuntime.stub {
                guard !pairs.contains(where: { $0.0.hasPrefix("DYLD_") }) else {
                    throw JavaLaunchError.requiresRealJava
                }
            } else {
                let home = URL(fileURLWithPath: bin).deletingLastPathComponent().deletingLastPathComponent()
                pairs.append(("JAVA_HOME", home.path))
            }
            if isJarTarget { java = bin }
        }
        if (!isJarTarget || passJVMFlagsToChildren == true) && !flags.isEmpty {
            let variable = jvmOptionsVariable ?? .javaOptions
            pairs.append((variable.rawValue, LaunchText.javaOptions(flags)))
        }
        return AppLaunchPlan(path: appPath, javaExecutable: java, environment: pairs, jvmFlags: flags,
                             arguments: isJarTarget ? javaArguments(flags: flags) : [])
    }

    public func launchEnvironment(using devices: [LaunchGPU], nvkRuntime: NVKRuntimeInfo = .empty) throws -> [(String, String)] {
        try launchPlan(using: devices, nvkRuntime: nvkRuntime).environment
    }

    public func launchArguments(using devices: [LaunchGPU], nvkRuntime: NVKRuntimeInfo = .empty) throws -> [String] {
        let plan = try launchPlan(using: devices, nvkRuntime: nvkRuntime)
        return isJarTarget ? plan.arguments : plan.openArguments
    }

    public func isCompatible(with support: DriverSupport, nvkRuntime: NVKRuntimeInfo = .empty) -> Bool {
        guard nvkRuntime.supportsBackend(effectiveBackend), (try? jvmFlags(nvkRuntime: nvkRuntime)) != nil else { return false }
        return envOverrides.allSatisfy { key, value in
            guard support.envKeys.contains(key), let item = NVDriverCatalog.descriptor(forKey: key) else { return false }
            return item.effect == .relaunchApp && item.accepts(value)
        }
    }

    public func cliCommandPreview(using devices: [LaunchGPU], nvkRuntime: NVKRuntimeInfo = .empty) throws -> String {
        try launchPlan(using: devices, nvkRuntime: nvkRuntime).cliCommand
    }
}

/// A single snapshot for Process, NSWorkspace, Terminal and the launcher clipboard.
public struct AppLaunchPlan: Sendable {
    public let path: String
    public let javaExecutable: String?
    public let environment: [(String, String)]
    public let jvmFlags: [String]
    public let arguments: [String]

    var openArguments: [String] {
        ["-n"] + environment.flatMap { ["--env", "\($0.0)=\($0.1)"] } + [path]
    }

    public var launcherFlags: String { LaunchText.launcherFlags(jvmFlags) }

    /// Launcher environment editors accept raw KEY=value rows. The JVM field already supplies flags.
    public var launcherEnvironment: String {
        environment.filter { JVMOptionsVariable(rawValue: $0.0) == nil }.map { "\($0.0)=\($0.1)" }.joined(separator: "\n")
    }

    private var directory: URL { URL(fileURLWithPath: path).deletingLastPathComponent() }

    // Ambient JVM options can override an explicit heap size or LWJGL library even
    // when supplied on the command line. Only isolate a directly managed JVM.
    private var clearedVariables: [String] {
        javaExecutable != nil && !jvmFlags.isEmpty ? ["_JAVA_OPTIONS", "JAVA_TOOL_OPTIONS", "JDK_JAVA_OPTIONS"] : []
    }

    public var cliCommand: String {
        let target = LaunchText.shellQuote(path, always: true)
        guard let javaExecutable else {
            let options = openArguments.dropLast().map { LaunchText.shellQuote($0) }
            return (["open"] + options + [target]).joined(separator: " ")
        }
        let assignments = environment.map { "\($0.0)=\(LaunchText.shellQuote($0.1))" }
        let args = arguments.dropLast().map { LaunchText.shellQuote($0) }
        let command = (assignments + [LaunchText.shellQuote(javaExecutable)] + args + [target]).joined(separator: " ")
        // The shell applies assignments directly to java. An intermediate /usr/bin/env can lose DYLD_*.
        let reset = clearedVariables.isEmpty ? "" : "unset " + clearedVariables.joined(separator: " ") + " && "
        return "(cd \(LaunchText.shellQuote(directory.path)) && \(reset)\(command))"
    }

    func run() async throws {
        let overrides = Dictionary(uniqueKeysWithValues: environment)
        if let javaExecutable {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: javaExecutable)
            process.arguments = arguments
            var inherited = ProcessInfo.processInfo.environment
            for variable in clearedVariables { inherited.removeValue(forKey: variable) }
            process.environment = inherited.merging(overrides) { _, override in override }
            process.currentDirectoryURL = directory
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
        } else {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = true
            if !overrides.isEmpty { config.environment = overrides }
            _ = try await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config)
        }
    }
}

public enum AppProfileStore {
    public static var fileURL: URL {
        ConfigEngine.supportDir.appendingPathComponent("app_profiles.json")
    }

    public static func load() -> [AppOverrideProfile] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([AppOverrideProfile].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ profiles: [AppOverrideProfile]) throws {
        try FileManager.default.createDirectory(at: ConfigEngine.supportDir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(profiles).write(to: fileURL, options: .atomic)
    }

    public static func resolveJavaExecutable(customPath: String? = nil) async -> String? {
        await Task.detached(priority: .userInitiated) { JavaRuntime.resolve(custom: customPath) }.value
    }

    public static func prepare(_ profile: AppOverrideProfile) async throws -> AppLaunchPlan {
        let roots = profile.effectiveNvkOptions.runtimeDirectory.map { [$0] }
        let runtime = profile.effectiveBackend == .systemDefault ? .empty : NVKRuntimeProbe.detect(searchRoots: roots)
        let targets = profile.effectiveGpuTargets
        if targets.isEmpty && !profile.envOverrides.isEmpty {
            let support = await DriverCommit.readCurrent().support
            guard profile.isCompatible(with: support, nvkRuntime: runtime) else {
                throw ConfigurationError.unsupported(profile.appName)
            }
        }
        let devices = targets.isEmpty ? [] : await LaunchGPU.scan()
        return try profile.launchPlan(using: devices, nvkRuntime: runtime)
    }

    public static func launch(_ profile: AppOverrideProfile) async throws {
        if profile.isJarTarget {
            let url = URL(fileURLWithPath: profile.appPath)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw ConfigurationError.unsupported(profile.appName)
            }
        } else {
            guard let bundle = Bundle(path: profile.appPath), bundle.executableURL != nil,
                  profile.bundleId.isEmpty || bundle.bundleIdentifier == profile.bundleId else {
                throw ConfigurationError.unsupported(profile.appName)
            }
        }
        let plan = try await prepare(profile)
        try await plan.run()
    }

    public static let quickTemplates: [(id: String, titleVI: String, titleEN: String, env: [String: String])] = [
        ("safe", "Safe Mode (Tắt DCC/ZCULL/GDQ)", "Safe Mode (Disable DCC/ZCULL/GDQ)", [
            "NVMTL_COLOR_COMPRESSION": "0",
            "NVMTL_ZCULL": "0",
            "NVMTL_COALESCE_ENCODERS": "0",
            "NVMTL_GDQ_DISABLE": "1"
        ]),
        ("gl-fix", "Fix OpenGL / ANGLE", "OpenGL / ANGLE Fix", [
            "NVMTL_ANGLE_METAL": "1",
            "NVMTL_GL_PROVOKING_VERTEX": "1"
        ]),
        ("webkit", "Safari / WebKit Video Fix", "Safari / WebKit Video Fix", [
            "NVMTL_WEBKIT_STABLE_VIDEO": "1",
            "NVMTL_IOSURF_CACHE": "1"
        ]),
        ("ai-tensor", "AI / Tensor Core Peak", "AI / Tensor Core Peak", [
            "NVMTL_NVCONV_FP16": "1",
            "NVMTL_NVGEMM": "1",
            "NVMTL_NVGEMM_FP32": "1"
        ])
    ]
}
