import Foundation

extension MetricsSnapshot {
    /// CPU in use, 0 to 1, or nil before the first reading.
    var cpuLoad: Double? { if case .ok(let c) = cpu { return c.overall }; return nil }
    /// Memory in use, 0 to 1, or nil before the first reading.
    var memoryLoad: Double? {
        if case .ok(let m) = memory, m.totalBytes > 0 { return Double(m.usedBytes) / Double(m.totalBytes) }
        return nil
    }
}
