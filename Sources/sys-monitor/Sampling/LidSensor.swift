import Foundation
import IOKit
import IOKit.hid

/// How far a laptop's lid is open, from the sensor in its hinge.
///
/// One answer takes about a millisecond and asks the person for nothing. Macs
/// without the sensor, and those that do not answer, give nil. Not shared
/// between threads: whoever makes one keeps it on one queue.
final class LidSensor {
    private let device: IOHIDDevice

    init?() {
        // A tilt sensor among the Mac's own ones: "Sensor" page, "Orientation: hinge angle".
        guard let s = Registry.first("IOHIDDevice", with: ["PrimaryUsagePage": 0x20, "PrimaryUsage": 0x8A]) else { return nil }
        defer { IOObjectRelease(s) }
        guard let d = IOHIDDeviceCreate(kCFAllocatorDefault, s), IOHIDDeviceOpen(d, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return nil }
        device = d
    }
    deinit { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }

    /// Whole degrees: 0 is closed.
    func read() -> Double? {
        var bytes = [UInt8](repeating: 0, count: 8), n = bytes.count
        guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &bytes, &n) == kIOReturnSuccess else { return nil }
        return Self.degrees(Array(bytes.prefix(n)))
    }
    /// The answer is its own number, then the angle, low byte first.
    static func degrees(_ b: [UInt8]) -> Double? {
        guard b.count >= 3, b[0] == 1 else { return nil }
        let v = Int(b[1]) | Int(b[2]) << 8
        return v <= 180 ? Double(v) : nil
    }
}

/// The way from where the lid is drawn to where it is. The sensor counts in whole
/// degrees, so the steps between them are filled in, and one degree of unrest moves nothing.
struct LidPath: Equatable {
    enum Step { case rest, began, moving, ended }
    private(set) var shown: Double
    private(set) var isMoving = false
    private var quiet = 0

    init(_ degrees: Double) { shown = degrees }

    mutating func step(to goal: Double, jumps: Bool = false) -> Step {
        let far = abs(goal - shown)
        if !isMoving {
            guard far >= 1.5 else { return .rest }
            if jumps { shown = goal; return .ended }
            (isMoving, quiet) = (true, 0)
            shown += (goal - shown) * 0.3
            return .began
        }
        shown += (goal - shown) * 0.3
        quiet = far < 0.6 ? quiet + 1 : 0
        guard quiet >= 8 else { return .moving }
        (shown, isMoving) = (goal, false)
        return .ended
    }
}
