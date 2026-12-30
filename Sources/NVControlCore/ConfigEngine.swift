import Foundation

public struct ConfigChange: Identifiable, Equatable, Sendable {
    public let id: String
    public let key: String
    public let storage: SettingStorage
    public let oldValue: String?
    public let newValue: String?

    public init(key: String, storage: SettingStorage, oldValue: String?, newValue: String?) {
        self.id = "\(storage.rawValue):\(key)"
        self.key = key
        self.storage = storage
        self.oldValue = oldValue
        self.newValue = newValue
    }
}

public struct ExportedProfile: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    public var driverTarget: String = "NVDriver"
    public var exportedAt: Date = Date()
    public var envValues: [String: String]
    public var bootValues: [String: String]
    public var colorTone: LiveColorTone?

    public init(envValues: [String: String], bootValues: [String: String], colorTone: LiveColorTone? = nil) {
        self.envValues = envValues
        self.bootValues = bootValues
        self.colorTone = colorTone
    }
}

public struct BackupSnapshot: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var rawBootArgs: String
    public var envValues: [String: String]
    public var note: String
    public var hasBootSnapshot: Bool?
    public var hasEnvironmentSnapshot: Bool?

    public init(timestamp: Date = Date(), rawBootArgs: String, envValues: [String: String], note: String) {
        self.timestamp = timestamp
        self.rawBootArgs = rawBootArgs
        self.envValues = envValues
        self.note = note
    }
}

public enum ConfigEngine {
    public static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("NVControl-NVDriver", isDirectory: true)
    }()

    public static let backupsDir: URL = supportDir.appendingPathComponent("backups", isDirectory: true)

    public static let envAgentLabel = "io.github.xnpty.nvcontrol.nvdriver-env"

    public static var envAgentPlistURL: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/LaunchAgents/\(envAgentLabel).plist")
    }

    // MARK: - Boot-Args Parsing & Safe Merging

    /// Parses raw `boot-args` string into known NVDriver managed keys while returning
    /// every unrelated token verbatim so OpenCore / audio / CPU args are never touched.
    public static func parseBootArgs(_ raw: String) -> (managed: [String: String], unmanagedTokens: [String]) {
        let tokens = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let managedValueKeys = Set(NVDriverCatalog.all.filter { $0.storage == .bootArgValue }.map(\.key))
        let managedFlagKeys = Set(NVDriverCatalog.all.filter { $0.storage == .bootArgFlag }.map(\.key))

        var managed: [String: String] = [:]
        var unmanaged: [String] = []

        for tok in tokens {
            if managedFlagKeys.contains(tok) {
                managed[tok] = "1"
                continue
            }
            if let eq = tok.firstIndex(of: "=") {
                let k = String(tok[..<eq])
                let v = String(tok[tok.index(after: eq)...])
                if managedValueKeys.contains(k) {
                    if !v.isEmpty {
                        managed[k] = v
                    }
                    continue
                }
            }
            unmanaged.append(tok)
        }
        return (managed, unmanaged)
    }

    /// Reconstructs the `boot-args` string preserving every unrelated token in original order
    /// and appending only active NVDriver keys in deterministic order.
    public static func renderBootArgs(unmanagedTokens: [String], managed: [String: String]) -> String {
        var out = unmanagedTokens
        for desc in NVDriverCatalog.bootArgDescriptors {
            guard let val = managed[desc.key], !val.isEmpty else { continue }
            switch desc.storage {
            case .bootArgFlag:
                if val == "1" {
                    out.append(desc.key)
                }
            case .bootArgValue:
                if desc.key == "nvrmtgp" && val == "0" { continue }
                out.append("\(desc.key)=\(val)")
            case .liveEnv:
                break
            }
        }
        return out.joined(separator: " ")
    }

    /// Replace only explicitly changed boot arguments. In particular, do not
    /// regenerate every recognized token just because the catalog grew.
    public static func updatingBootArgs(_ raw: String, changes: [ConfigChange]) -> String {
        let edits = changes.filter { $0.storage != .liveEnv }
        guard !edits.isEmpty else { return raw }
        let keys = Set(edits.map(\.key))
        var parts: [String] = []
        var token = ""
        var quote: Character?
        var escaped = false
        func appendUnchanged() {
            guard !token.isEmpty else { return }
            let name = String(token.prefix { $0 != "=" })
            let isKnown = NVDriverCatalog.descriptor(forKey: name).map {
                $0.storage == .bootArgFlag ? name == token : name != token
            } ?? false
            if !keys.contains(name) || !isKnown { parts.append(token) }
            token = ""
        }
        for char in raw {
            if escaped {
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if let current = quote {
                if char == current { quote = nil }
            } else if char == "\"" || char == "'" {
                quote = char
            } else if char.isWhitespace {
                appendUnchanged()
                continue
            }
            token.append(char)
        }
        appendUnchanged()
        for edit in edits {
            guard let value = edit.newValue else { continue }
            parts.append(edit.storage == .bootArgFlag ? edit.key : "\(edit.key)=\(value)")
        }
        return parts.joined(separator: " ")
    }

    public static func computeDiff(
        currentEnv: [String: String],
        draftEnv: [String: String],
        currentBoot: [String: String],
        draftBoot: [String: String]
    ) -> [ConfigChange] {
        var changes: [ConfigChange] = []
        for desc in NVDriverCatalog.all {
            let cur: String?
            let next: String?
            if desc.storage == .liveEnv {
                cur = currentEnv[desc.key]
                next = draftEnv[desc.key]
            } else {
                cur = currentBoot[desc.key]
                next = draftBoot[desc.key]
            }
            let normCur = (cur?.isEmpty == true) ? nil : cur
            let normNext = (next?.isEmpty == true) ? nil : next
            if normCur != normNext {
                changes.append(ConfigChange(key: desc.key, storage: desc.storage, oldValue: normCur, newValue: normNext))
            }
        }
        return changes
    }

    // MARK: - LaunchAgent Persistence for Live NVMTL_* Env

    public static func renderLaunchAgentPlist(envValues: [String: String]) -> Data? {
        let clean = envValues
            .filter { key, value in
                guard let desc = NVDriverCatalog.descriptor(forKey: key) else { return false }
                return desc.storage == .liveEnv && desc.accepts(value)
            }
            .sorted { $0.key < $1.key }
        guard !clean.isEmpty else { return nil }

        let cmds = clean.map { key, val -> String in
            "/bin/launchctl setenv \(key) '\(val)'"
        }.joined(separator: " && ")

        let plist: [String: Any] = [
            "Label": envAgentLabel,
            "ProgramArguments": ["/bin/sh", "-c", cmds],
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua"
        ]
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    public static func writeLaunchAgent(envValues: [String: String]) throws {
        let fm = FileManager.default
        let url = envAgentPlistURL
        if let data = renderLaunchAgentPlist(envValues: envValues) {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } else if fm.fileExists(atPath: url.path) {
            try fm.removeItem(at: url)
        }
    }

    public static func isLaunchAgentInstalled() -> Bool {
        FileManager.default.fileExists(atPath: envAgentPlistURL.path)
    }

    // MARK: - Backups & Rollback

    @discardableResult
    public static func saveBackup(rawBootArgs: String, envValues: [String: String], note: String,
                                  hasBootSnapshot: Bool = true, hasEnvironmentSnapshot: Bool = true) throws -> BackupEntry {
        let fm = FileManager.default
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        let now = Date()
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let id = "backup-\(df.string(from: now))-\(Int.random(in: 100...999))"
        let url = backupsDir.appendingPathComponent("\(id).json")
        var snap = BackupSnapshot(timestamp: now, rawBootArgs: rawBootArgs, envValues: envValues, note: note)
        snap.hasBootSnapshot = hasBootSnapshot
        snap.hasEnvironmentSnapshot = hasEnvironmentSnapshot
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(snap)
        try data.write(to: url, options: .atomic)
        return BackupEntry(id: id, timestamp: now, path: url.path, summary: note)
    }

    public static func listBackups() -> [BackupEntry] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return urls
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> BackupEntry? in
                guard let data = try? Data(contentsOf: url),
                      let snap = try? dec.decode(BackupSnapshot.self, from: data) else { return nil }
                return BackupEntry(
                    id: url.deletingPathExtension().lastPathComponent,
                    timestamp: snap.timestamp,
                    path: url.path,
                    summary: snap.note
                )
            }
            .sorted { $0.timestamp > $1.timestamp }
    }

    public static func loadBackup(at path: String) throws -> BackupSnapshot {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(BackupSnapshot.self, from: data)
    }

    // MARK: - Profile JSON Export / Import

    public static func encodeProfile(_ profile: ExportedProfile) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(profile)
    }

    public static func decodeProfile(_ data: Data) throws -> ExportedProfile {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let raw = try dec.decode(ExportedProfile.self, from: data)
        let allowedEnv = Set(NVDriverCatalog.liveEnvKeys)
        let allowedBoot = Set(NVDriverCatalog.bootArgDescriptors.map(\.key))
        return ExportedProfile(
            envValues: raw.envValues.filter { allowedEnv.contains($0.key) && !$0.value.isEmpty },
            bootValues: raw.bootValues.filter { allowedBoot.contains($0.key) && !$0.value.isEmpty },
            colorTone: raw.colorTone
        )
    }

    // MARK: - Sanitization for Diagnostics

    public static func sanitizeText(_ text: String, username: String = NSUserName(),
                                    home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        var out = text.replacingOccurrences(of: home.path, with: "~")
        if !username.isEmpty {
            out = out.replacingOccurrences(of: username, with: "<user>")
        }
        // Redact RFC1918 IPv4 addresses
        if let re = try? NSRegularExpression(pattern: #"\b(10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b"#) {
            let range = NSRange(out.startIndex..<out.endIndex, in: out)
            out = re.stringByReplacingMatches(in: out, range: range, withTemplate: "<local-ip>")
        }
        return out
    }
}
