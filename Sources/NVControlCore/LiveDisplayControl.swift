import CoreGraphics
import Darwin
import Foundation
import IOKit
import IOKit.graphics

public struct DisplayInfo: Identifiable, Hashable, Sendable {
    public let id: CGDirectDisplayID
    public let name: String
    public let isMain: Bool
    public let isBuiltin: Bool
    public let currentWidth: Int
    public let currentHeight: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshHz: Int
    public let colorSpaceName: String?
    public let modes: [DisplayModeOption]

    public var isHiDPI: Bool { pixelWidth > currentWidth }

    public init(
        id: CGDirectDisplayID,
        name: String,
        isMain: Bool,
        isBuiltin: Bool,
        currentWidth: Int,
        currentHeight: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        refreshHz: Int,
        colorSpaceName: String? = nil,
        modes: [DisplayModeOption]
    ) {
        self.id = id
        self.name = name
        self.isMain = isMain
        self.isBuiltin = isBuiltin
        self.currentWidth = currentWidth
        self.currentHeight = currentHeight
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshHz = refreshHz
        self.colorSpaceName = colorSpaceName
        self.modes = modes
    }
}

public struct DisplayModeOption: Identifiable, Hashable, Sendable {
    public let id: String
    public let width: Int
    public let height: Int
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let refreshHz: Int
    public let exactRefreshHz: Double
    public let isHiDPI: Bool
    public let isCurrent: Bool

    public var resolutionLabel: String {
        isHiDPI ? "\(width) × \(height) (HiDPI)" : "\(width) × \(height)"
    }
}

public struct LiveColorTone: Equatable, Codable, Sendable {
    public var gamma: Double = 1.0      // 0.70 ... 1.50
    public var contrast: Double = 1.0   // 0.75 ... 1.35
    public var warmth: Double = 0.0     // -0.25 ... +0.25

    public init(gamma: Double = 1.0, contrast: Double = 1.0, warmth: Double = 0.0) {
        self.gamma = gamma
        self.contrast = contrast
        self.warmth = warmth
    }

    public var isValid: Bool {
        (0.70...1.50).contains(gamma) && (0.75...1.35).contains(contrast) && (-0.25...0.25).contains(warmth)
    }

    public var isNeutral: Bool {
        abs(gamma - 1.0) < 0.005 && abs(contrast - 1.0) < 0.005 && abs(warmth) < 0.005
    }
}

public enum LiveDisplayControl {
    public static func computeLUTTables(
        tone: LiveColorTone,
        entries: Int = 256
    ) -> (r: [CGGammaValue], g: [CGGammaValue], b: [CGGammaValue]) {
        let count = max(entries, 16)
        var r = [CGGammaValue](repeating: 0, count: count)
        var g = [CGGammaValue](repeating: 0, count: count)
        var b = [CGGammaValue](repeating: 0, count: count)

        let invGamma = 1.0 / min(max(tone.gamma, 0.5), 2.5)
        let contrast = min(max(tone.contrast, 0.5), 1.8)
        let warmth = min(max(tone.warmth, -0.35), 0.35)

        let rScale = warmth >= 0 ? 1.0 : (1.0 + warmth * 0.65)
        let gScale = 1.0 - abs(warmth) * 0.14
        let bScale = warmth <= 0 ? 1.0 : (1.0 - warmth * 0.75)

        for i in 0..<count {
            let x = Double(i) / Double(count - 1)
            let centered = (x - 0.5) * contrast + 0.5
            let clamped = min(max(centered, 0.0), 1.0)
            let base = pow(clamped, invGamma)

            r[i] = CGGammaValue(min(max(base * rScale, 0.0), 1.0))
            g[i] = CGGammaValue(min(max(base * gScale, 0.0), 1.0))
            b[i] = CGGammaValue(min(max(base * bScale, 0.0), 1.0))
        }
        return (r, g, b)
    }

    /// Tuning is relative to this display's actual ColorSync table. Capture
    /// it again when a new mode, a profile or a different utility changes it.
    public struct Calibration: Sendable {
        public struct Table: Equatable, Sendable {
            let r, g, b: [CGGammaValue]

            func matches(_ other: Table) -> Bool {
                guard r.count == other.r.count, g.count == other.g.count, b.count == other.b.count else { return false }
                let tolerance = CGGammaValue(1.1 / 255)
                for i in r.indices {
                    if abs(r[i] - other.r[i]) > tolerance || abs(g[i] - other.g[i]) > tolerance
                        || abs(b[i] - other.b[i]) > tolerance { return false }
                }
                return true
            }

            func adjusted(_ tone: LiveColorTone) -> Table {
                guard !tone.isNeutral else { return self }
                let lut = LiveDisplayControl.computeLUTTables(tone: tone, entries: r.count)
                func remap(_ base: [CGGammaValue], by values: [CGGammaValue]) -> [CGGammaValue] {
                    values.map { value in
                        let index = Double(value) * Double(base.count - 1)
                        let lo = Int(index)
                        let hi = min(lo + 1, base.count - 1)
                        return base[lo] + (base[hi] - base[lo]) * CGGammaValue(index - Double(lo))
                    }
                }
                return Table(r: remap(r, by: lut.r), g: remap(g, by: lut.g), b: remap(b, by: lut.b))
            }

            static func read(_ id: CGDirectDisplayID) -> Table? {
                let capacity = CGDisplayGammaTableCapacity(id)
                guard (16...65_536).contains(capacity) else { return nil }
                var r = [CGGammaValue](repeating: 0, count: Int(capacity))
                var g = r, b = r
                var n: UInt32 = 0
                guard CGGetDisplayTransferByTable(id, capacity, &r, &g, &b, &n) == .success,
                      n >= 16, n <= capacity else { return nil }
                return Table(r: Array(r.prefix(Int(n))), g: Array(g.prefix(Int(n))), b: Array(b.prefix(Int(n))))
            }

            func write(_ id: CGDirectDisplayID) -> Bool {
                CGSetDisplayTransferByTable(id, UInt32(r.count), r, g, b) == .success
            }
        }
        public let id: CGDirectDisplayID
        private let original: Table
        private var last: Table
        public private(set) var tone = LiveColorTone()

        public init?(id: CGDirectDisplayID) {
            guard let table = Table.read(id) else { return nil }
            self.id = id
            original = table
            last = table
        }

        public var isCurrent: Bool {
            guard let current = Table.read(id) else { return false }
            return current == last
        }

        public mutating func apply(_ proposed: LiveColorTone) -> Bool {
            guard isCurrent, proposed.isValid else { return false }
            let target = original.adjusted(proposed)
            guard target.write(id) else { return false }
            guard let actual = Table.read(id), actual.matches(target) else {
                _ = last.write(id)
                return false
            }
            last = actual
            tone = proposed
            return true
        }
    }

    // MARK: - Dynamic Hardware Brightness (Built-in / Supported Displays Only)

    private struct DisplayServicesBridge: @unchecked Sendable {
        typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
        typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

        let getBrightness: GetFn?
        let setBrightness: SetFn?

        static let shared = DisplayServicesBridge()

        private init() {
            guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) else {
                getBrightness = nil
                setBrightness = nil
                return
            }
            getBrightness = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: GetFn.self) }
            setBrightness = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: SetFn.self) }
        }
    }

    /// Reads real hardware brightness in 0.0...1.0 when supported by this display.
    /// Returns nil for monitors without readable hardware brightness control.
    public static func readBrightness(for displayID: CGDirectDisplayID) -> Double? {
        if let fn = DisplayServicesBridge.shared.getBrightness {
            var level: Float = -1
            if fn(displayID, &level) == 0, level.isFinite, (0.0...1.0).contains(level) {
                return Double(level)
            }
        }
        if let service = matchingDisplayService(for: displayID) {
            defer { IOObjectRelease(service) }
            var level: Float = -1
            if IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &level) == kIOReturnSuccess,
               level.isFinite, (0.0...1.0).contains(level) {
                return Double(level)
            }
        }
        return nil
    }

    /// Writes hardware brightness and verifies readback. Never fakes success.
    public static func setBrightness(_ value: Double, for displayID: CGDirectDisplayID) -> Double? {
        guard value.isFinite else { return nil }
        let clamped = Float(min(max(value, 0.01), 1.0))
        var wrote = false
        if let fn = DisplayServicesBridge.shared.setBrightness, fn(displayID, clamped) == 0 {
            wrote = true
        } else if let service = matchingDisplayService(for: displayID) {
            defer { IOObjectRelease(service) }
            if IODisplaySetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, clamped) == kIOReturnSuccess {
                wrote = true
            }
        }
        guard wrote else { return nil }
        return readBrightness(for: displayID)
    }

    // MARK: - Displays & Modes

    public static func activeDisplays() -> [DisplayInfo] {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &displayIDs, &count) == .success, count > 0 else { return [] }
        let mainID = CGMainDisplayID()

        return (0..<Int(count)).map { idx in
            let id = displayIDs[idx]
            let isBuiltin = CGDisplayIsBuiltin(id) != 0
            let isMain = (id == mainID)
            let current = CGDisplayCopyDisplayMode(id)
            let cw = current?.width ?? Int(CGDisplayPixelsWide(id))
            let ch = current?.height ?? Int(CGDisplayPixelsHigh(id))
            let pw = current?.pixelWidth ?? cw
            let ph = current?.pixelHeight ?? ch
            var hz = Int((current?.refreshRate ?? 0).rounded())
            if hz == 0 {
                hz = nominalRefreshHz(for: id)
            }
            let edidName = displayProductName(for: id)
            let label = edidName ?? (isBuiltin ? "Built-in Display" : "External Display \(idx + 1)")
            let colorSpace = (CGDisplayCopyColorSpace(id).name as String?)
                .map { cleanColorSpaceName($0) }
            return DisplayInfo(
                id: id,
                name: label,
                isMain: isMain,
                isBuiltin: isBuiltin,
                currentWidth: cw,
                currentHeight: ch,
                pixelWidth: pw,
                pixelHeight: ph,
                refreshHz: hz,
                colorSpaceName: colorSpace,
                modes: availableModes(for: id, fallbackHz: hz)
            )
        }
    }

    public static func availableModes(for displayID: CGDirectDisplayID, fallbackHz: Int = 0) -> [DisplayModeOption] {
        let opts: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let rawModes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else {
            return []
        }
        let current = CGDisplayCopyDisplayMode(displayID)

        var seen: Set<String> = []
        var list: [DisplayModeOption] = []

        for m in rawModes {
            guard m.isUsableForDesktopGUI() else { continue }
            let w = m.width
            let h = m.height
            let pw = m.pixelWidth
            let ph = m.pixelHeight
            let exactHz = m.refreshRate
            let rawHz = Int(exactHz.rounded())
            let hz = rawHz > 0 ? rawHz : fallbackHz
            let isHiDPI = pw > w
            let key = "\(w)x\(h)-\(pw)x\(ph)-\(hz)"
            if seen.contains(key) { continue }
            seen.insert(key)

            let isCurr: Bool
            if let current {
                let cRawHz = Int(current.refreshRate.rounded())
                let cHz = cRawHz > 0 ? cRawHz : fallbackHz
                isCurr = (current.width == w && current.height == h && current.pixelWidth == pw && current.pixelHeight == ph && cHz == hz)
            } else {
                isCurr = false
            }

            list.append(DisplayModeOption(
                id: key,
                width: w,
                height: h,
                pixelWidth: pw,
                pixelHeight: ph,
                refreshHz: hz,
                exactRefreshHz: exactHz > 0 ? exactHz : Double(hz),
                isHiDPI: isHiDPI,
                isCurrent: isCurr
            ))
        }

        return list.sorted { a, b in
            if a.width != b.width { return a.width > b.width }
            if a.height != b.height { return a.height > b.height }
            if a.isHiDPI != b.isHiDPI { return a.isHiDPI && !b.isHiDPI }
            return a.refreshHz > b.refreshHz
        }
    }

    public static func applyDisplayMode(displayID: CGDirectDisplayID, option: DisplayModeOption) -> Bool {
        let opts: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        guard let rawModes = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] else {
            return false
        }
        let fallbackHz = nominalRefreshHz(for: displayID)
        guard let target = rawModes.first(where: { m in
            let rawHz = Int(m.refreshRate.rounded())
            let hz = rawHz > 0 ? rawHz : fallbackHz
            return m.width == option.width
                && m.height == option.height
                && m.pixelWidth == option.pixelWidth
                && m.pixelHeight == option.pixelHeight
                && hz == option.refreshHz
        }) else {
            return false
        }

        var cfg: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&cfg) == .success, let cfg else { return false }
        let err = CGConfigureDisplayWithDisplayMode(cfg, displayID, target, nil)
        guard err == .success else {
            CGCancelDisplayConfiguration(cfg)
            return false
        }
        guard CGCompleteDisplayConfiguration(cfg, .permanently) == .success,
              let actual = CGDisplayCopyDisplayMode(displayID) else { return false }
        let actualRawHz = Int(actual.refreshRate.rounded())
        let actualHz = actualRawHz > 0 ? actualRawHz : fallbackHz
        return actual.width == option.width && actual.height == option.height &&
            actual.pixelWidth == option.pixelWidth && actual.pixelHeight == option.pixelHeight &&
            actualHz == option.refreshHz
    }

    // MARK: - Private IOKit / CoreVideo Helpers

    private static func matchingDisplayService(for displayID: CGDirectDisplayID) -> io_service_t? {
        let targetVendor = CGDisplayVendorNumber(displayID)
        let targetProduct = CGDisplayModelNumber(displayID)
        let targetSerial = CGDisplaySerialNumber(displayID)
        let isBuiltin = CGDisplayIsBuiltin(displayID) != 0

        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iter) == KERN_SUCCESS,
              iter != 0 else { return nil }
        defer { IOObjectRelease(iter) }

        var fallbackService: io_service_t = 0
        var service = IOIteratorNext(iter)
        while service != 0 {
            let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName)).takeRetainedValue() as NSDictionary
            let v = (info[kDisplayVendorID] as? NSNumber)?.uint32Value ?? 0
            let p = (info[kDisplayProductID] as? NSNumber)?.uint32Value ?? 0
            let s = (info[kDisplaySerialNumber] as? NSNumber)?.uint32Value ?? 0
            if v == targetVendor && p == targetProduct && (targetSerial == 0 || s == targetSerial) {
                if fallbackService != 0 { IOObjectRelease(fallbackService) }
                return service
            }
            if isBuiltin && fallbackService == 0 {
                var lvl: Float = -1
                if IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &lvl) == kIOReturnSuccess {
                    fallbackService = service
                    service = IOIteratorNext(iter)
                    continue
                }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iter)
        }
        return fallbackService != 0 ? fallbackService : nil
    }

    private static func displayProductName(for displayID: CGDirectDisplayID) -> String? {
        guard let service = matchingDisplayService(for: displayID) else { return nil }
        defer { IOObjectRelease(service) }
        let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayOnlyPreferredName)).takeRetainedValue() as NSDictionary
        guard let names = info[kDisplayProductName] as? [String: String], !names.isEmpty else { return nil }
        let preferred = names["en_US"] ?? names["en"] ?? names.values.first
        return normalizedDisplayName(preferred)
    }

    static func normalizedDisplayName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let lower = trimmed.lowercased()
        if lower == "unknown display" || lower == "display" || lower == "unknown" {
            return nil
        }
        return trimmed
    }

    private static func nominalRefreshHz(for displayID: CGDirectDisplayID) -> Int {
        if let mode = CGDisplayCopyDisplayMode(displayID), mode.refreshRate > 0 {
            return Int(mode.refreshRate.rounded())
        }
        let opts: CFDictionary = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        if let all = CGDisplayCopyAllDisplayModes(displayID, opts) as? [CGDisplayMode] {
            let curW = Int(CGDisplayPixelsWide(displayID))
            let curH = Int(CGDisplayPixelsHigh(displayID))
            if let match = all.first(where: { $0.width == curW && $0.height == curH && $0.refreshRate > 0 }) {
                return Int(match.refreshRate.rounded())
            }
            if let any = all.max(by: { $0.refreshRate < $1.refreshRate }), any.refreshRate > 0 {
                return Int(any.refreshRate.rounded())
            }
        }
        return 0
    }

    private static func cleanColorSpaceName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "kCGColorSpace", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
