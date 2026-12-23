import Foundation

/// What the alert system watches for and when it speaks up. All values are
/// user-tunable (Settings ▸ Alerts); the defaults are deliberately quiet —
/// alerts ship OFF, and when on, fire only on a *sustained* high reading,
/// not a one-tick spike.
public struct AlertConfig: Sendable, Equatable {
    /// Master switch. Off → the evaluator is inert and holds no state.
    public var enabled: Bool
    /// CPU / memory load (0…1) at or above which the metric is "high".
    public var cpuThreshold: Double
    public var memThreshold: Double
    /// How many consecutive ticks a metric must stay high before firing —
    /// the debounce that turns a transient spike into a real condition.
    public var sustainTicks: Int
    /// One notice for a busy stretch, however long it lasts. The next needs the
    /// Mac to have been calm for this long first.
    public var cooldownSeconds: Double
    /// Shorter than this and a busy evening, which dips every minute, would
    /// send one each time.
    static let leastCalm = 300.0
    var calm: Double { max(cooldownSeconds, Self.leastCalm) }

    public init(enabled: Bool, cpuThreshold: Double, memThreshold: Double,
                sustainTicks: Int, cooldownSeconds: Double) {
        self.enabled = enabled
        self.cpuThreshold = cpuThreshold
        self.memThreshold = memThreshold
        self.sustainTicks = sustainTicks
        self.cooldownSeconds = cooldownSeconds
    }

    public static let defaults = AlertConfig(
        enabled: false, cpuThreshold: 0.85, memThreshold: 0.90,
        sustainTicks: 5, cooldownSeconds: 300)
}

public enum AlertKind: String, Sendable {
    case cpu, memory, limit
}

/// One fired alert — kind plus the human line shown in the notification.
public struct AlertEvent: Sendable, Equatable {
    public let kind: AlertKind
    public let title: String
    public let body: String
    /// Tells notices of the same kind apart, so one does not replace another.
    public var tag = ""
    /// Where a click on it goes.
    var place: WidgetPlace?

    static func high(_ kind: AlertKind, _ load: Double) -> AlertEvent {
        AlertEvent(kind: kind, title: "\(kind == .cpu ? "CPU" : "Memory") \(Int((load * 100).rounded()))%", body: "",
                   place: kind == .cpu ? .day : .memory)
    }

    /// The same, named for the app behind it when there is one worth naming.
    func behind(_ apps: [AppUse]) -> AlertEvent {
        let who: AppUse?
        switch kind {
        case .cpu:    who = apps.max { $0.cores < $1.cores }.flatMap { $0.cores >= 0.5 ? $0 : nil }
        case .memory: who = apps.max { $0.bytes < $1.bytes }
        case .limit:  return self
        }
        guard let who else { return self }
        return AlertEvent(kind: kind, title: "\(kind == .cpu ? "CPU" : "Memory"): \(who.name)", body: title, tag: tag, place: .find(who.name))
    }
}

/// The alert decision core, as a pure value type: feed it one reading per
/// tick and it returns the alerts to post *right now* (usually none). It
/// owns no I/O and reads no clock — `now` is passed in — so the whole
/// debounce-and-cooldown behavior is exercisable in `--self-test`.
///
/// Per-metric it tracks a streak of consecutive high ticks and when it was last
/// high. A metric fires when its streak reaches `sustainTicks`, once until it has
/// been calm for long enough; dropping below the threshold (or going
/// unavailable) resets the streak.
public struct AlertEvaluator: Sendable {
    public var config: AlertConfig

    private var cpuStreak = 0
    private var memStreak = 0
    /// When each high stretch began.
    private var cpuSince: Double?
    private var memSince: Double?
    /// The last high reading of a stretch that has had its notice.
    private var cpuTold: Double?
    private var memTold: Double?

    public init(config: AlertConfig) { self.config = config }

    /// `cpuLoad` / `memLoad` are nil when that metric is unavailable this
    /// tick (which resets its streak — we don't alert on missing data).
    /// `now` is monotonic seconds. Returns the events to post this tick.
    /// `every` is how far apart the readings are that "for at least" is counted
    /// in. An open panel reads faster, and must not fire any sooner.
    public mutating func evaluate(cpuLoad: Double?, memLoad: Double?, now: Double, every: Double = 0) -> [AlertEvent] {
        let hold = Double(max(config.sustainTicks - 1, 0)) * every * 0.9
        func held(_ load: Double?, _ threshold: Double, _ since: inout Double?) -> Bool {
            guard let load, load >= threshold else { since = nil; return false }
            if since == nil { since = now }
            return now - (since ?? now) >= hold
        }
        let cpuHeld = held(cpuLoad, config.cpuThreshold, &cpuSince), memHeld = held(memLoad, config.memThreshold, &memSince)
        guard config.enabled else {
            cpuStreak = 0; memStreak = 0
            return []
        }
        // Copy thresholds into locals first so the static stepper takes
        // only value params — passing `&cpuStreak` into a method on `self`
        // would overlap `self`'s exclusive access.
        var events: [AlertEvent] = []
        if let e = Self.step(load: cpuLoad, threshold: config.cpuThreshold,
                             sustainTicks: config.sustainTicks, calm: config.calm,
                             streak: &cpuStreak, told: &cpuTold, now: now, held: cpuHeld, kind: .cpu) {
            events.append(e)
        }
        if let e = Self.step(load: memLoad, threshold: config.memThreshold,
                             sustainTicks: config.sustainTicks, calm: config.calm,
                             streak: &memStreak, told: &memTold, now: now, held: memHeld, kind: .memory) {
            events.append(e)
        }
        return events
    }

    private static func step(load: Double?, threshold: Double,
                             sustainTicks: Int, calm: Double,
                             streak: inout Int, told: inout Double?,
                             now: Double, held: Bool, kind: AlertKind) -> AlertEvent? {
        guard let load else { streak = 0; return nil }   // unavailable → reset
        guard load >= threshold else { streak = 0; return nil }

        streak += 1
        // The same stretch still, with no long enough calm since its notice.
        if let last = told, now - last < calm { told = now; return nil }
        guard streak >= sustainTicks, held else { return nil }
        told = now
        streak = 0

        return .high(kind, load)
    }
}
