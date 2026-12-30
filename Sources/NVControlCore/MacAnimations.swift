import Foundation

public enum MacAnimationState: Sendable, Equatable {
    case standard, shortened, custom, unavailable
}

/// A system utility, independent from both NVDriver and NVControl's own
/// transition animations. Preserve explicit preferences, including false/zero.
public enum MacAnimations {
    private enum Target: Int, CaseIterable {
        case windows, resize, expose, autohide, finder
        var domain: CFString {
            switch self {
            case .windows, .resize: return kCFPreferencesAnyApplication
            case .expose, .autohide: return "com.apple.dock" as CFString
            case .finder: return "com.apple.finder" as CFString
            }
        }
        var key: String {
            switch self {
            case .windows: return "NSAutomaticWindowAnimationsEnabled"
            case .resize: return "NSWindowResizeTime"
            case .expose: return "expose-animation-duration"
            case .autohide: return "autohide-time-modifier"
            case .finder: return "DisableAllAnimations"
            }
        }
        var value: NSNumber {
            switch self {
            case .windows: return false
            case .resize: return 0.001
            case .expose: return 0.12
            case .autohide: return 0.15
            case .finder: return true
            }
        }
    }

    private static var backupURL: URL { ConfigEngine.supportDir.appendingPathComponent("animation-preferences.plist") }

    private static func sync() -> Bool {
        for target in [Target.windows, .expose, .finder] {
            guard CFPreferencesSynchronize(target.domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
                return false
            }
        }
        return true
    }

    private static func read() -> [String: NSNumber]? {
        guard sync() else { return nil }
        var values: [String: NSNumber] = [:]
        for item in Target.allCases {
            guard let raw = CFPreferencesCopyValue(item.key as CFString, item.domain,
                                                   kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { continue }
            guard let number = raw as? NSNumber else { return nil }
            values[item.key] = number
        }
        return values
    }

    static func classify(_ values: [String: NSNumber]?) -> MacAnimationState {
        guard let values else { return .unavailable }
        if values.isEmpty { return .standard }
        return Target.allCases.allSatisfy { target in
            guard let number = values[target.key] else { return false }
            return abs(number.doubleValue - target.value.doubleValue) < 0.000001
        } ? .shortened : .custom
    }

    public static func state() -> MacAnimationState { classify(read()) }

    private static func write(_ values: [String: NSNumber]) -> Bool {
        for target in Target.allCases {
            CFPreferencesSetValue(target.key as CFString, values[target.key], target.domain,
                                  kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        return sync() && read() == values
    }

    public static func setShortened(_ enabled: Bool, expected: MacAnimationState) throws -> MacAnimationState {
        guard let previous = read(), classify(previous) == expected else { throw ConfigurationError.stale }
        if enabled == (expected == .shortened) { return expected }
        let next: [String: NSNumber]
        if enabled {
            let data = try PropertyListSerialization.data(fromPropertyList: previous, format: .binary, options: 0)
            try FileManager.default.createDirectory(at: ConfigEngine.supportDir, withIntermediateDirectories: true)
            try data.write(to: backupURL, options: .atomic)
            next = Dictionary(uniqueKeysWithValues: Target.allCases.map { ($0.key, $0.value) })
        } else if FileManager.default.fileExists(atPath: backupURL.path) {
            let data = try Data(contentsOf: backupURL)
            guard let old = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: NSNumber] else {
                throw ConfigurationError.unavailable("Animation preferences")
            }
            next = old
        } else {
            // Legacy versions did not save an animation preferences backup.
            next = [:]
        }
        guard write(next) else {
            _ = write(previous)
            throw ConfigurationError.mismatch("macOS")
        }
        if !enabled { try? FileManager.default.removeItem(at: backupURL) }
        return classify(next)
    }
}
