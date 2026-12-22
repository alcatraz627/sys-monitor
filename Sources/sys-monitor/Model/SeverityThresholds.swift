import Foundation

/// The CPU levels at which colour starts: how busy the Mac must be before a
/// queue counts, and how busy one core must be to look full. Both are set in
/// Settings. Memory has none, because its colour follows what the system
/// reports and not a percentage (`RateMath.memorySeverity`).
public struct SeverityThresholds: Sendable, Hashable, Codable {
    public var cpuWarn: Double
    public var cpuCritical: Double

    public init(cpuWarn: Double, cpuCritical: Double) {
        self.cpuWarn = cpuWarn
        self.cpuCritical = cpuCritical
    }

    public static let defaults = SeverityThresholds(cpuWarn: 0.60, cpuCritical: 0.85)
}
