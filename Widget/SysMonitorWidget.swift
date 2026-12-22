import SwiftUI
import WidgetKit

// The desktop and Notification Centre widget: the past day, and who used it.
//
// macOS decides when a widget is redrawn and allows a few dozen times a day, so
// it shows only what is still true a quarter of an hour later. It runs no
// sampling loop and the app does nothing for it: the app already writes a line
// a minute, and this reads those lines when macOS asks.

/// Everything one redraw shows.
struct WidgetReading: TimelineEntry {
    let date: Date
    var minutes: [HistoryMinute] = []
    var memory: MemorySample?
    var storage: DiskSpaceSample?
    var battery: BatterySample?

    static let hours = 24.0

    static func now(_ date: Date = Date()) -> WidgetReading {
        let raw = try? MemorySampler().read()
        return WidgetReading(
            date: date,
            minutes: HistoryStore(folder: folder).load(since: date.addingTimeInterval(-hours * 3600), now: date),
            // One reading has no rate and no pressure level: an amount, not a verdict.
            memory: raw?.toSample(pressure: .normal, reclaim: nil),
            storage: DiskSpaceSampler().read(),
            battery: BatterySampler().read())
    }

    /// The app's own folder. Inside the sandbox "home" is the widget's private
    /// one, so the real home comes from the user record.
    private static var folder: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/sys-monitor/history")
    }

    /// The last recorded minute, unless the app has stopped recording.
    var latest: HistoryMinute? {
        minutes.last.flatMap { date.timeIntervalSince1970 - Double($0.t) < 600 ? $0 : nil }
    }

    var state: (word: String, color: Color) {
        guard let m = latest else { return (minutes.isEmpty ? "No history yet" : "Not recording", .secondary) }
        if m.cpuSeverity == .critical { return ("Overloaded", .red) }
        if m.hot == 1 { return ("Slowed by heat", .orange) }
        if m.cpuSeverity == .warn { return ("Busy", .orange) }
        return (m.cpu >= 0.5 ? "Working" : "Calm", .green)
    }
}

struct ReadingProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetReading { WidgetReading(date: Date()) }

    func getSnapshot(in context: Context, completion: @escaping (WidgetReading) -> Void) { completion(.now()) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetReading>) -> Void) {
        // The earliest macOS may redraw it, which is not a promise that it will.
        completion(Timeline(entries: [.now()], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

private let gold = Color(red: 0.93, green: 0.68, blue: 0.13)

/// The day as bars, taller where the Mac worked harder. An hour when work
/// queued is red and carries a dot, because macOS greys a desktop widget while
/// another window is in use.
private struct DayBars: View {
    let reading: WidgetReading
    let slots: Int

    var body: some View {
        let from = reading.date.addingTimeInterval(-WidgetReading.hours * 3600)
        let bars = HistorySummary.fold(reading.minutes, from: from, to: reading.date, slots: slots)
        GeometryReader { g in
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(Array(bars.enumerated()), id: \.offset) { _, m in
                    let queued = (m?.queue ?? 0) >= 1.5
                    VStack(spacing: 2) {
                        if queued { Circle().fill(Color.red).frame(width: 4, height: 4) }
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(m.map { queued ? Color.red.opacity(0.9) : gold.opacity(0.4 + 0.6 * $0.cpu) }
                                  ?? Color.primary.opacity(0.12))
                            // Room is left above every bar for the dot.
                            .frame(height: m.map { max(3, (g.size.height - 6) * (0.12 + 0.88 * $0.cpu)) } ?? 2)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .accessibilityLabel("CPU over the last 24 hours")
    }
}

/// Who used the CPU, longest first, each row filled by its share of the first.
private struct Apps: View {
    let users: [HistorySummary.User]

    var body: some View {
        VStack(spacing: 3) {
            ForEach(users) { u in
                HStack(spacing: 4) {
                    Text(u.name).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(Self.time(u.seconds)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 6).padding(.vertical, 2.5)
                .background(alignment: .leading) {
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 4).fill(gold.opacity(0.22))
                            .frame(width: g.size.width * u.seconds / max(users.first?.seconds ?? 1, 1))
                    }
                }
            }
        }
    }

    static func time(_ s: Double) -> String {
        let m = Int(s / 60)
        return m < 1 ? "<1m" : m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
    }
}

private struct Figure: View {
    let symbol: String
    let value: String
    let tint: Color
    let name: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).foregroundStyle(tint).font(.system(size: 10, weight: .semibold))
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 11, weight: .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(value)")
    }
}

struct SysMonitorWidgetView: View {
    let family: WidgetFamily
    let reading: WidgetReading

    private var summary: HistorySummary { HistorySummary(reading.minutes) }

    private var head: some View {
        HStack(spacing: 5) {
            Circle().fill(reading.state.color).frame(width: 8, height: 8)
            Text(reading.state.word).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            // The time it was read, so an old widget says so itself.
            Text(reading.date, style: .time).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
    }

    @ViewBuilder private var figures: some View {
        if let m = reading.memory, m.totalBytes > 0 {
            Figure(symbol: "memorychip", value: "\(Int((Double(m.usedBytes) / Double(m.totalBytes) * 100).rounded()))%",
                   tint: .teal, name: "Memory used")
        }
        if let d = reading.storage {
            Figure(symbol: "internaldrive", value: SizeText.gb(Double(d.freeBytes) / 1e9),
                   tint: d.severity == .normal ? .blue : d.severity == .warn ? .orange : .red, name: "Free storage")
        }
        if family == .systemLarge, let b = reading.battery {
            Figure(symbol: b.onAC ? "battery.100percent.bolt" : "battery.75percent", value: "\(b.percent)%",
                   tint: b.severity == .critical ? .red : b.severity == .warn ? .orange : .green, name: "Battery")
        }
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                VStack(alignment: .leading, spacing: 8) {
                    head
                    DayBars(reading: reading, slots: 24)
                    if let u = summary.users.first { Text(u.name).font(.system(size: 11, weight: .medium)).lineLimit(1) }
                    HStack(spacing: 8) { figures }
                }
            case .systemMedium:
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        head
                        DayBars(reading: reading, slots: 24)
                        HStack(spacing: 8) { figures }
                    }
                    if !summary.users.isEmpty {
                        VStack(spacing: 0) {
                            Apps(users: Array(summary.users.prefix(5)))
                            Spacer(minLength: 0)
                        }
                    }
                }
            default:
                VStack(alignment: .leading, spacing: 12) {
                    head
                    DayBars(reading: reading, slots: 48)
                    Apps(users: Array(summary.users.prefix(8)))
                    HStack(spacing: 14) { figures }
                }
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

private struct Sized: View {
    @Environment(\.widgetFamily) private var family
    let reading: WidgetReading
    var body: some View { SysMonitorWidgetView(family: family, reading: reading) }
}

struct SysMonitorWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "dev.sys-monitor.menubar.overview", provider: ReadingProvider()) { Sized(reading: $0) }
            .configurationDisplayName("The past day")
            .description("How hard this Mac worked, and what used it.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

#if !WIDGET_PREVIEW
@main
struct SysMonitorWidgets: WidgetBundle {
    var body: some Widget { SysMonitorWidget() }
}
#endif
