import Foundation
import NVControlCore

/// Keep synchronous driver calls off the main actor, with at most one read in
/// flight per process. The window and menu bar run in separate processes.
actor TelemetryReader {
    static let shared = TelemetryReader()

    func sample(preferredEntryID: UInt64? = nil) -> NVDriverTelemetry {
        autoreleasepool { NVDriverProbe.readLiveTelemetry(preferredEntryID: preferredEntryID) }
    }
}

extension NVDriverTelemetry {
    /// A fresh timestamp alone has no visible effect on the gauges or menu.
    func hasSameReadings(as other: Self) -> Bool {
        var previous = other
        previous.timestamp = timestamp
        return self == previous
    }
}

/// Each row holds one point per poll. A missing sensor leaves a gap on the
/// same time axis as the other charts. Only the three plotted values are kept.
struct DashboardHistory {
    static let capacity = 60
    private(set) var temperature: [Double?] = []
    private(set) var power: [Double?] = []
    private(set) var load: [Double?] = []
    var isEmpty: Bool { temperature.isEmpty }

    mutating func reset() {
        temperature.removeAll()
        power.removeAll()
        load.removeAll()
    }

    mutating func append(_ reading: NVDriverTelemetry) {
        guard reading.available else { return }
        Self.push(reading.temperatureC, into: &temperature)
        Self.push(reading.totalPowerW, into: &power)
        Self.push(reading.gpuUtilPct.map(Double.init), into: &load)
    }

    private static func push(_ value: Double?, into points: inout [Double?]) {
        if points.count == capacity { points.removeFirst() }
        points.append(value)
    }
}
