import CoreFoundation
import Foundation

/// Persistent macOS GPU selection policy stored in `~/Library/Preferences/com.apple.gpu.plist`
/// (`gpu-policies[<bundleID>].GPUSelectionPolicy`) and mirrored onto `.app` bundles via
/// `_NSURLApplicationPrefersExternalGPUKey` so strict App Sandbox apps also honor `preferRemovable`.
public enum MacOSGpuPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic = "auto"
    case preferNvidia = "preferRemovable"
    case avoidDiscrete = "avoidRemovable"

    public var id: String { rawValue }

    /// Value written under `gpu-policies[<bundleID>]["GPUSelectionPolicy"]`, or `nil` when removed.
    public var plistPolicyValue: String? {
        switch self {
        case .automatic: return nil
        case .preferNvidia: return "preferRemovable"
        case .avoidDiscrete: return "avoidRemovable"
        }
    }

    /// Value written to `_NSURLApplicationPrefersExternalGPUKey` on the `.app` bundle URL.
    public var prefersExternalGpuBundleFlag: Bool {
        self == .preferNvidia
    }
}

public struct GpuPolicyApplyResult: Equatable, Sendable {
    public let bundleId: String
    public let policy: MacOSGpuPolicy
    public let plistUpdated: Bool
    public let bundleFlagUpdated: Bool
    public let bundleFlagError: String?

    public init(
        bundleId: String,
        policy: MacOSGpuPolicy,
        plistUpdated: Bool,
        bundleFlagUpdated: Bool,
        bundleFlagError: String? = nil
    ) {
        self.bundleId = bundleId
        self.policy = policy
        self.plistUpdated = plistUpdated
        self.bundleFlagUpdated = bundleFlagUpdated
        self.bundleFlagError = bundleFlagError
    }
}

public enum GpuPolicyStore {
    public static let domainName = "com.apple.gpu"
    public static let policiesKey = "gpu-policies"
    public static let selectionPolicyKey = "GPUSelectionPolicy"
    public static let bundlePrefersExternalGPUKey = URLResourceKey(rawValue: "_NSURLApplicationPrefersExternalGPUKey")

    public static var defaultPlistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.apple.gpu.plist")
    }

    /// Reads all bundle GPU policies from `com.apple.gpu.plist` (or `CFPreferences` for the live domain).
    public static func readAllPolicies(plistURL: URL? = nil) -> [String: MacOSGpuPolicy] {
        let dict = readRawPoliciesDictionary(plistURL: plistURL)
        var result: [String: MacOSGpuPolicy] = [:]
        for (bundleId, rawEntry) in dict {
            guard let entry = rawEntry as? [String: Any],
                  let policyStr = entry[selectionPolicyKey] as? String,
                  let policy = MacOSGpuPolicy(rawValue: policyStr) else {
                continue
            }
            result[bundleId] = policy
        }
        return result
    }

    public static func readPolicy(forBundleId bundleId: String, plistURL: URL? = nil) -> MacOSGpuPolicy {
        guard !bundleId.isEmpty else { return .automatic }
        return readAllPolicies(plistURL: plistURL)[bundleId] ?? .automatic
    }

    public static func readBundlePrefersExternalGPU(appPath: String) -> Bool? {
        guard !appPath.isEmpty, FileManager.default.fileExists(atPath: appPath) else { return nil }
        let url = URL(fileURLWithPath: appPath) as NSURL
        var value: AnyObject?
        guard (try? url.getResourceValue(&value, forKey: bundlePrefersExternalGPUKey)) != nil,
              let num = value as? NSNumber else {
            return nil
        }
        return num.boolValue
    }

    /// Writes the persistent macOS GPU selection policy for `<bundleId>` and mirrors
    /// `_NSURLApplicationPrefersExternalGPUKey` on the `.app` bundle URL (best-effort for read-only bundles).
    @discardableResult
    public static func applyPolicy(
        _ policy: MacOSGpuPolicy,
        bundleId: String,
        appPath: String? = nil,
        plistURL: URL? = nil
    ) throws -> GpuPolicyApplyResult {
        let trimmed = bundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NVDriverSystemError.commandFailed("Bundle ID is required for persistent macOS GPU policy.")
        }

        var policies = readRawPoliciesDictionary(plistURL: plistURL)
        if let value = policy.plistPolicyValue {
            var entry = (policies[trimmed] as? [String: Any]) ?? [:]
            entry[selectionPolicyKey] = value
            policies[trimmed] = entry
        } else {
            policies.removeValue(forKey: trimmed)
        }

        try writeRawPoliciesDictionary(policies, plistURL: plistURL)

        var flagUpdated = false
        var flagError: String? = nil
        if let appPath, !appPath.isEmpty,
           appPath.lowercased().hasSuffix(".app"),
           FileManager.default.fileExists(atPath: appPath) {
            let nsURL = URL(fileURLWithPath: appPath) as NSURL
            do {
                try nsURL.setResourceValue(NSNumber(value: policy.prefersExternalGpuBundleFlag),
                                           forKey: bundlePrefersExternalGPUKey)
                flagUpdated = true
            } catch {
                // Read-only /System/Applications bundles or root-owned apps cannot be tagged via URL resource;
                // com.apple.gpu.plist still remains authoritative for non-strict-sandbox launch paths.
                flagError = error.localizedDescription
            }
        }

        return GpuPolicyApplyResult(
            bundleId: trimmed,
            policy: policy,
            plistUpdated: true,
            bundleFlagUpdated: flagUpdated,
            bundleFlagError: flagError
        )
    }

    private static func readRawPoliciesDictionary(plistURL: URL?) -> [String: Any] {
        if let plistURL {
            guard let data = try? Data(contentsOf: plistURL),
                  let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let policies = root[policiesKey] as? [String: Any] else {
                return [:]
            }
            return policies
        }
        // Live user domain: prefer CFPreferences (live cfprefsd view), falling back to disk plist.
        if let raw = CFPreferencesCopyAppValue(policiesKey as CFString, domainName as CFString) as? [String: Any] {
            return raw
        }
        guard let data = try? Data(contentsOf: defaultPlistURL),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let policies = root[policiesKey] as? [String: Any] else {
            return [:]
        }
        return policies
    }

    private static func writeRawPoliciesDictionary(_ policies: [String: Any], plistURL: URL?) throws {
        if let plistURL {
            var root: [String: Any] = [:]
            if let data = try? Data(contentsOf: plistURL),
               let existing = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                root = existing
            }
            if policies.isEmpty {
                root.removeValue(forKey: policiesKey)
            } else {
                root[policiesKey] = policies
            }
            try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return
        }

        // Live user domain: write through CFPreferences so cfprefsd and IOSurfaceCopyGPUPolicies()
        // observe changes immediately without logging out.
        let value: CFPropertyList? = policies.isEmpty ? nil : (policies as NSDictionary)
        CFPreferencesSetAppValue(policiesKey as CFString, value, domainName as CFString)
        guard CFPreferencesAppSynchronize(domainName as CFString) else {
            throw NVDriverSystemError.commandFailed("Failed to synchronize ~/Library/Preferences/com.apple.gpu.plist")
        }
    }
}
