import Foundation
#if canImport(ClaudeMacKit)
import ClaudeMacKit   // The widget compiles the one file it needs of it instead.
#endif

// What the desktop widgets cannot find out for themselves, because macOS runs
// them in a sandbox that may not look at other processes. The widget compiles
// this file too, so it may use nothing from the app but the history.

/// Written by the app, and only for widgets a person has added.
struct WidgetState: Codable, Equatable, Sendable {
    struct Memory: Codable, Equatable, Sendable {
        /// macOS's own word for it: 1 normal, 2 short, 4 very short.
        var pressure: Int
        /// Who holds the most, largest first.
        var top: [HistoryUser]
    }
    struct Left: Codable, Equatable, Sendable, Identifiable {
        var title: String
        var detail: String?
        /// Seconds since 1970.
        var started: Int
        var mb: Int
        var id: String { "\(title)|\(detail ?? "")|\(started)" }
    }
    var memory: Memory?
    /// Nil until it has looked. Empty means it looked and found nothing.
    var left: [Left]?
    /// What is going on this minute, so the widget is redrawn when it starts and when it ends.
    var now: [Felt.Kind]?
    /// Nil until it has looked.
    var gone: [Felt.Gone]?

    /// What a person would act on. The widgets redraw at once when it changes.
    /// How often something was stopped changes all day, so only what it was is in here.
    var headline: String {
        let felt = (now ?? []).map(\.rawValue) + (gone ?? []).map { "\($0.kind.rawValue):\($0.name)" }.sorted()
        return "\(memory?.pressure ?? 0) \(left?.count ?? -1) \(gone == nil ? "-" : felt.joined(separator: ","))"
    }
}

/// What stands beside the picture of the Mac, in the words the app uses, and where both are kept.
struct MacCard: Codable, Equatable, Sendable {
    /// Seconds since 1970.
    var at: Int
    var cpu: String?, watts: String?, fans: String?
    var warmest: String?, degrees: String?, lid: String?
    /// macOS is slowing the Mac to cool it.
    var isHot = false

    static let folder = AppCost.folder.deletingLastPathComponent().appendingPathComponent("widget")
    static func picture(isDark: Bool) -> URL { folder.appendingPathComponent(isDark ? "mac-dark.png" : "mac-light.png") }
    private static let file = folder.appendingPathComponent("mac.json")
    static func read() -> MacCard? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(MacCard.self, from: $0) } }
    func write() -> Bool { (try? JSONEncoder().encode(self).write(to: Self.file, options: .atomic)) != nil }
    static func forget() { for f in [file, picture(isDark: true), picture(isDark: false)] { try? FileManager.default.removeItem(at: f) } }
}

enum WidgetKind {
    static let day = "dev.sys-monitor.menubar.overview", week = "dev.sys-monitor.menubar.week"
    static let memory = "dev.sys-monitor.menubar.memory", storage = "dev.sys-monitor.menubar.storage"
    static let apps = "dev.sys-monitor.menubar.apps", left = "dev.sys-monitor.menubar.left"
    static let mac = "dev.sys-monitor.menubar.mac", felt = "dev.sys-monitor.menubar.felt"
    /// These need the app to look at processes for them.
    static let served: Set<String> = [memory, left, felt]
}

/// Where a click on a widget goes. A link opens a place and does nothing else,
/// because any web page could hold the same link.
enum WidgetPlace: Equatable {
    case day, week, memory, storage, left, apps, sensors, find(String)
    /// The day, pointed at one moment: seconds since 1970.
    case at(Int)

    var url: URL {
        var c = URLComponents()
        c.scheme = "sysmonitor"
        switch self {
        case .day: c.host = "day"
        case .week: c.host = "week"
        case .memory: c.host = "memory"
        case .storage: c.host = "storage"
        case .left: c.host = "left"
        case .apps: c.host = "apps"
        case .sensors: c.host = "sensors"
        case .find(let name): c.host = "find"; c.path = "/" + name
        case .at(let t): c.host = "at"; c.path = "/\(t)"
        }
        return c.url ?? URL(string: "sysmonitor://day")!
    }

    init?(_ url: URL) {
        guard url.scheme == "sysmonitor" else { return nil }
        switch url.host {
        case "day": self = .day
        case "week": self = .week
        case "memory": self = .memory
        case "storage": self = .storage
        case "left": self = .left
        case "apps": self = .apps
        case "sensors": self = .sensors
        case "find":
            let name = String(url.path.dropFirst()).prefix(60)
            guard !name.isEmpty else { return nil }
            self = .find(String(name))
        case "at":
            guard let t = Int(url.path.dropFirst()), t > 0 else { return nil }
            self = .at(t)
        default: return nil
        }
    }
}

/// Seven days by hour: how hard the Mac worked in each.
struct WeekGrid: Equatable {
    struct Cell: Equatable { var cpu: Double; var queued: Bool }
    /// One row a day, oldest first, today last. Nil where nothing was recorded.
    var rows: [(day: Date, hours: [Cell?])] = []
    static func == (a: WeekGrid, b: WeekGrid) -> Bool { a.rows.map(\.day) == b.rows.map(\.day) && a.rows.map(\.hours) == b.rows.map(\.hours) }

    /// The little of a minute this needs, so a week reads quickly.
    struct Minute: Decodable, HistoryStamped { var t: Int; var cpu: Double; var queue: Double; var span: Int }

    init(_ minutes: [Minute], now: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        var sum: [Date: [Int: (cpu: Double, span: Double, queued: Double)]] = [:]
        for m in minutes {
            let at = Date(timeIntervalSince1970: Double(m.t)), day = calendar.startOfDay(for: at), h = calendar.component(.hour, from: at)
            var s = sum[day]?[h] ?? (0, 0, 0)
            s.cpu += m.cpu * Double(m.span); s.span += Double(m.span)
            if m.queue >= 1.5 { s.queued += Double(m.span) }
            sum[day, default: [:]][h] = s
        }
        rows = (0..<7).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { day in
                (day, (0..<24).map { h in
                    // Queued for a fifth of the hour, not for one bad minute.
                    sum[day]?[h].flatMap { $0.span > 0 ? Cell(cpu: $0.cpu / $0.span, queued: $0.queued >= $0.span * 0.2) : nil }
                })
            }
        }
    }

    /// The hour of the day that is hardest on average, over days that had it.
    var peakHour: Int? {
        let mean = (0..<24).compactMap { h -> (Int, Double)? in
            let c = rows.compactMap { $0.hours[h]?.cpu }
            return c.count >= 2 ? (h, c.reduce(0, +) / Double(c.count)) : nil
        }
        return mean.max { $0.1 < $1.1 }?.0
    }
}

/// Room left on the disk, a point a day, and where that is heading.
struct StorageTrend: Equatable {
    struct Minute: Decodable, HistoryStamped { var t: Int; var free: Int? }
    var points: [Minute] = []
    /// Gigabytes a day, below zero while it fills. Nil without four days to go on.
    var perDay: Double?

    static func == (a: StorageTrend, b: StorageTrend) -> Bool { a.points.map(\.t) == b.points.map(\.t) && a.perDay == b.perDay }

    init(_ all: [Minute]) {
        points = all.filter { $0.free != nil }
        guard let a = points.first, let b = points.last, points.count >= 4, b.t - a.t >= 3 * 86_400 else { return }
        // The middle one of every pair's slope, so one big clear-out or one big
        // download does not decide it.
        var slopes: [Double] = []
        for i in points.indices { for j in points.indices where j > i && points[j].t > points[i].t {
            slopes.append(Double((points[j].free ?? 0) - (points[i].free ?? 0)) / (Double(points[j].t - points[i].t) / 86_400))
        } }
        slopes.sort()
        if !slopes.isEmpty { perDay = slopes[slopes.count / 2] }
    }

    /// Days until nothing is left at this pace, when it is filling at all. `free`
    /// is the room there is now, in gigabytes; the last point can be days old.
    func daysLeft(free: Double?) -> Int? {
        guard let p = perDay, p <= -0.5, let free = free ?? points.last?.free.map(Double.init) else { return nil }
        return Int((free / -p).rounded())
    }
}

/// What several apps cost taken together.
enum Together {
    /// One hour of one app: seconds of CPU, and how long it was there to be read.
    typealias Hour = (h: Int, c: Double, s: Double)

    /// Their share of one core over the time any of them ran. Each app's own
    /// average covers only its own hours, so those averages do not add up.
    static func share(_ apps: [[Hour]]) -> Double {
        var used = 0.0, there: [Int: Double] = [:]
        for h in apps.joined() {
            used += h.c
            there[h.h] = max(there[h.h] ?? 0, h.s)
        }
        let time = there.values.reduce(0, +)
        return time > 0 ? used / time : 0
    }
}
