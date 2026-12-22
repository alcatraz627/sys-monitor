import Foundation
import notify

/// How much macOS is slowing the Mac down to cool it.
public enum Heat: Int, Sendable, Comparable {
    case normal, warm, slowed, severe
    public static func < (a: Heat, b: Heat) -> Bool { a.rawValue < b.rawValue }

    var word: String {
        switch self {
        case .normal: return "normal"
        case .warm:   return "warm"
        case .slowed: return "hot"
        case .severe: return "very hot"
        }
    }
}

/// Reads the heat level macOS announces to every app. The reading is one word
/// of shared memory, so asking on every tick costs nothing.
///
/// The announcement's name is not documented. If macOS stops posting it, the
/// public reading stands in; that one is coarser and calls a slowed Mac "fair".
final class HeatSampler {
    private var token: Int32 = NOTIFY_TOKEN_INVALID

    init() {
        if notify_register_check("com.apple.system.thermalpressurelevel", &token) != NOTIFY_STATUS_OK {
            token = NOTIFY_TOKEN_INVALID
        }
    }

    deinit { if token != NOTIFY_TOKEN_INVALID { notify_cancel(token) } }

    func read() -> Heat {
        var level: UInt64 = 0
        if token != NOTIFY_TOKEN_INVALID, notify_get_state(token, &level) == NOTIFY_STATUS_OK {
            return Self.heat(level: level)
        }
        switch ProcessInfo.processInfo.thermalState {
        case .nominal:  return .normal
        case .fair:     return .warm
        case .serious:  return .slowed
        case .critical: return .severe
        @unknown default: return .normal
        }
    }

    /// The system's levels: nominal, moderate, heavy, trapping, sleeping.
    static func heat(level: UInt64) -> Heat {
        switch level {
        case 0:  return .normal
        case 1:  return .warm
        case 2:  return .slowed
        default: return .severe
        }
    }
}
