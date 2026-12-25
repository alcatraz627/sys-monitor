import AppIntents
import SwiftUI
import WidgetKit

// The widgets that each answer one question: when is this Mac busy, is memory
// tight, how long until the disk is full, what do my own apps cost, and what
// was left running. Every one reads files the app already writes, when macOS
// asks for a drawing, and does nothing in between.

let widgetApp = "dev.sys-monitor.menubar"
/// Without the app, what it last wrote may be days old and is not shown.
private var appRuns: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: widgetApp).isEmpty }
private let notRunning = "sys-monitor is not running"
private let store = HistoryStore(folder: WidgetFiles.support.appendingPathComponent("sys-monitor/history"))

/// The one button. It asks the app for a fresh reading and can do nothing else.
struct LookAgain: AppIntent {
    static let title: LocalizedStringResource = "Look again"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        Self.ask()
        // Time for the app to look and write before macOS draws this again.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        return .result()
    }

    static func ask() {
        DistributedNotificationCenter.default().postNotificationName(
            .init("\(widgetApp).widget.LookAgain"), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

private struct LookAgainButton: View {
    var body: some View {
        Button(intent: LookAgain()) {
            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 18)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .accessibilityLabel("Look again")
    }
}

/// One drawing's worth of something read from disk.
struct Drawn<Value>: TimelineEntry { let date: Date; var value: Value }

/// Reads when macOS asks, and not again before `minutes` have passed.
struct Reader<Value>: TimelineProvider {
    let minutes: Double
    let empty: Value
    let read: () -> Value

    func placeholder(in context: Context) -> Drawn<Value> { Drawn(date: Date(), value: empty) }
    func getSnapshot(in context: Context, completion: @escaping (Drawn<Value>) -> Void) { completion(Drawn(date: Date(), value: read())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Drawn<Value>>) -> Void) {
        completion(Timeline(entries: [Drawn(date: Date(), value: read())], policy: .after(Date().addingTimeInterval(minutes * 60))))
    }
}

/// Hands a view the size it is drawn at.
struct Sized<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @ViewBuilder let content: (WidgetFamily) -> Content
    var body: some View { content(family) }
}

private extension Color {
    static let work = Color(red: 0.93, green: 0.68, blue: 0.13)
}

private struct Nothing: View {
    let symbol: String, text: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.tertiary)
            Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - The week

struct WeekView: View {
    let family: WidgetFamily
    let at: Date
    let grid: WeekGrid
    let cost: AppCost?

    private var word: String { grid.peakHour.map { "Busiest around \(Self.hour($0))" } ?? "The week" }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 7) {
            WidgetHead(word: word, color: .work, at: at)
            if grid.rows.allSatisfy({ $0.hours.allSatisfy { $0 == nil } }) {
                Nothing(symbol: "square.grid.3x3", text: "No history yet")
            } else {
                VStack(spacing: family == .systemLarge ? 4 : 2) {
                    ForEach(grid.rows, id: \.day) { r in
                        HStack(spacing: family == .systemLarge ? 3 : 2) {
                            Text(r.day, format: .dateTime.weekday(.short)).font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.secondary).frame(width: 24, alignment: .leading)
                            ForEach(0..<24, id: \.self) { h in cell(r.hours[h]) }
                        }
                    }
                }
                HStack(spacing: 0) {
                    Color.clear.frame(width: 26, height: 1)
                    ForEach([0, 6, 12, 18], id: \.self) { h in
                        Text(Self.hour(h)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .font(.system(size: 9)).foregroundStyle(.secondary).frame(height: 10)
            }
            if family == .systemLarge { WidgetFoot(cost: cost) }
        }
        .widgetURL(WidgetPlace.week.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    /// An hour when work queued has a hole in it, so it reads without colour.
    private func cell(_ c: WeekGrid.Cell?) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(c.map { $0.queued ? Color.red.opacity(0.85) : Color.work.opacity(0.15 + 0.85 * min($0.cpu * 1.4, 1)) } ?? Color.primary.opacity(0.06))
            .overlay { if c?.queued == true { Circle().fill(Color.black.opacity(0.45)).frame(width: 3.5, height: 3.5) } }
    }

    static func hour(_ h: Int) -> String {
        Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()).map { $0.formatted(.dateTime.hour()) } ?? "\(h)"
    }
}

// MARK: - Memory

struct MemoryView: View {
    struct Value { var sample: MemorySample?; var state: WidgetState.Memory? }
    let family: WidgetFamily
    let at: Date
    let value: Value
    let cost: AppCost?
    var running = true

    private var used: Double { value.sample.map { Double($0.usedBytes) / Double(max($0.totalBytes, 1)) } ?? 0 }
    private var word: (String, Color) {
        switch value.state?.pressure {
        case 4: return ("Very short", .red)
        case 2: return ("Running short", .orange)
        case .some: return ("Enough memory", .green)
        // Without the app there is an amount, and no verdict on it.
        case nil: return ("Memory", .secondary)
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                WidgetHead(word: word.0, color: word.1, at: family == .systemSmall ? nil : at)
                if let s = value.sample {
                    HStack(spacing: 10) {
                        ring
                        VStack(alignment: .leading, spacing: 2) {
                            Text(SizeText.of(Double(s.usedBytes) / 1_073_741_824, (Double(s.totalBytes) / 1_073_741_824).rounded()))
                                .font(.system(size: 11, weight: .medium)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text("Swap \(SizeText.gb(Double(s.swapUsedBytes) / 1_073_741_824))")
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                HStack(spacing: 6) {
                    LookAgainButton()
                    if family == .systemSmall { Spacer(minLength: 0); Text(at, style: .time).font(.system(size: 10)).foregroundStyle(.secondary) } else { WidgetFoot(cost: cost) }
                }
            }
            if family != .systemSmall {
                if let top = value.state?.top, !top.isEmpty {
                    VStack(spacing: 3) {
                        ForEach(top, id: \.n) { u in
                            WidgetLink(to: WidgetPlace.find(u.n).url) {
                                WidgetRow(name: u.n, value: SizeText.gb(Double(u.m) / 1024), share: Double(u.m) / Double(max(top[0].m, 1)), tint: .teal)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                } else { Nothing(symbol: "memorychip", text: running ? "Not read yet" : notRunning) }
            }
        }
        .widgetURL(WidgetPlace.memory.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var ring: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: 7)
            Circle().trim(from: 0, to: used).stroke(Color.teal, style: StrokeStyle(lineWidth: 7, lineCap: .round)).rotationEffect(.degrees(-90))
            Text("\(Int((used * 100).rounded()))%").font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(3.5)
        .frame(width: 60, height: 60)
    }
}

// MARK: - Storage

struct StorageView: View {
    struct Value { var now: DiskSpaceSample?; var trend: StorageTrend }
    let family: WidgetFamily
    let at: Date
    let value: Value
    let cost: AppCost?

    private var word: (String, Color) {
        if value.now?.severity == .critical { return ("Nearly full", .red) }
        if value.now?.severity == .warn { return ("Low on room", .orange) }
        if let d = value.trend.daysLeft(free: value.now.map { Double($0.freeBytes) / 1e9 }), d <= 60 { return ("Full in about \(d) days", d <= 14 ? .orange : .blue) }
        guard let p = value.trend.perDay else { return ("Storage", .blue) }
        return (p <= -0.5 ? "Filling slowly" : p >= 0.5 ? "Freeing up" : "Steady", .blue)
    }
    private var pace: String {
        guard let p = value.trend.perDay else { return "Needs four days of history" }
        return abs(p) < 0.5 ? "About the same each day" : "\(p < 0 ? "\u{2212}" : "+")\(String(format: abs(p) < 10 ? "%.1f" : "%.0f", abs(p))) GB a day"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            WidgetHead(word: word.0, color: word.1, at: family == .systemSmall ? nil : at)
            if let d = value.now {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(SizeText.gb(Double(d.freeBytes) / 1e9)).font(.system(size: 22, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text("free").font(.system(size: 11)).foregroundStyle(.secondary)
                    if family != .systemSmall {
                        Spacer()
                        Text(pace).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
            }
            line
            if family == .systemSmall { Text(pace).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) } else { WidgetFoot(cost: cost) }
        }
        .widgetURL(WidgetPlace.storage.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    /// Room left, a point a day. It starts at zero, so a small change looks small.
    @ViewBuilder private var line: some View {
        let p = value.trend.points
        if p.count >= 2, let a = p.first, let b = p.last, b.t > a.t {
            let most = Double(p.compactMap(\.free).max() ?? 1) * 1.1
            GeometryReader { g in
                let at = p.map { CGPoint(x: g.size.width * Double($0.t - a.t) / Double(b.t - a.t), y: g.size.height * (1 - Double($0.free ?? 0) / max(most, 1))) }
                Path { q in
                    q.move(to: CGPoint(x: 0, y: g.size.height)); at.forEach { q.addLine(to: $0) }
                    q.addLine(to: CGPoint(x: g.size.width, y: g.size.height)); q.closeSubpath()
                }
                .fill(LinearGradient(colors: [word.1.opacity(0.4), word.1.opacity(0.08)], startPoint: .top, endPoint: .bottom))
                Path { q in q.addLines(at) }.stroke(word.1, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            .accessibilityLabel("Free storage over \(p.count) days")
        } else { Spacer(minLength: 0) }
    }
}

// MARK: - Your apps

struct AppsView: View {
    let family: WidgetFamily
    let at: Date
    let sheet: AppCost.Sheet?
    /// The app is there, whether or not it has measured anything.
    var running = false

    var body: some View {
        let apps = (sheet?.apps ?? []).filter { !$0.hours.isEmpty }.sorted { $0.day > $1.day }
        let all = Together.share(apps.map { $0.hours.map { ($0.h, $0.c, $0.s) } }), heavy = apps.filter(\.isHeavy).count
        let room = family == .systemLarge ? 9 : family == .systemMedium ? 4 : 3
        VStack(alignment: .leading, spacing: 5) {
            WidgetHead(word: apps.isEmpty ? "Your apps" : heavy == 0 ? "All light" : heavy == 1 ? "1 heavy app" : "\(heavy) heavy apps",
                       color: apps.isEmpty ? .secondary : heavy == 0 ? .green : .orange, at: family == .systemSmall ? nil : at)
            if apps.isEmpty { Nothing(symbol: "square.stack.3d.up", text: running ? "Measured while history is on" : notRunning) } else {
                VStack(spacing: family == .systemLarge ? 6 : 3) {
                    ForEach(apps.prefix(room)) { a in
                        WidgetLink(to: WidgetPlace.find(a.name).url) {
                            row(a, most: apps[0].day).frame(maxHeight: family == .systemLarge ? 42 : nil)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text(apps.count > room && family != .systemSmall ? "All \(apps.count)" : "All")
                    Spacer(minLength: 0)
                    Text("\(AppCost.percent(all)) CPU").monospacedDigit()
                    Text(SizeText.gb(Double(apps.reduce(0) { $0 + $1.mem }) / 1024)).monospacedDigit()
                }
                .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .widgetURL(WidgetPlace.apps.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func row(_ a: AppCost, most: Double) -> some View {
        HStack(spacing: 6) {
            WidgetRow(name: a.name, value: AppCost.percent(a.day), share: a.day / max(most, 0.0001), tint: a.isHeavy ? .orange : .green)
            if family != .systemSmall {
                bars(a).frame(width: 84, height: family == .systemLarge ? 24 : 15)
                Text(a.mem > 0 ? "\(a.mem) MB" : "Closed").font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8).frame(width: 50, alignment: .trailing)
            }
        }
    }

    /// The day by hour, each app against its own highest hour.
    private func bars(_ a: AppCost) -> some View {
        let b = a.bars(now: at), top = max(b.compactMap { $0 }.max() ?? 0, 0.001)
        let high: CGFloat = family == .systemLarge ? 24 : 15
        return HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(b.enumerated()), id: \.offset) { _, v in
                RoundedRectangle(cornerRadius: 1).fill(v == nil ? Color.primary.opacity(0.12) : Color.secondary.opacity(0.7))
                    .frame(height: v.map { max(2, high * $0 / top) } ?? 1)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

// MARK: - Left behind

struct LeftView: View {
    let family: WidgetFamily
    let at: Date
    let left: [WidgetState.Left]?
    let cost: AppCost?
    var running = true

    var body: some View {
        let list = left ?? []
        VStack(alignment: .leading, spacing: 5) {
            WidgetHead(word: left == nil ? "Left behind" : list.isEmpty ? "Nothing left behind" : "\(list.count) left behind",
                       color: left == nil ? .secondary : list.isEmpty ? .green : .orange, at: family == .systemSmall ? nil : at)
            if left == nil { Nothing(symbol: "moon.zzz", text: running ? "Has not looked yet" : notRunning) }
            else if list.isEmpty { Nothing(symbol: "checkmark.circle", text: "No forgotten servers or helpers") }
            else {
                VStack(spacing: 3) {
                    ForEach(list.prefix(family == .systemSmall ? 3 : 4)) { l in
                        WidgetRow(name: l.title + (family == .systemSmall ? "" : l.detail.map { "  \($0)" } ?? ""), value: value(l),
                                  share: Double(l.mb) / Double(max(list.map(\.mb).max() ?? 1, 1)), tint: .orange)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                LookAgainButton()
                if family == .systemSmall { Spacer(minLength: 0); Text("\(SizeText.gb(Double(list.reduce(0) { $0 + $1.mb }) / 1024))").font(.system(size: 10)).foregroundStyle(.secondary).opacity(list.isEmpty ? 0 : 1) }
                else { WidgetFoot(cost: cost) }
            }
        }
        // Opens the list. Quitting one is done there, by hand.
        .widgetURL(WidgetPlace.left.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func value(_ l: WidgetState.Left) -> String {
        let m = max(0, (Int(at.timeIntervalSince1970) - l.started) / 60)
        let age = m >= 1440 ? "\(m / 1440)d" : m >= 60 ? "\(m / 60)h" : "\(m)m"
        return family == .systemSmall ? age : "\(age)  \(l.mb) MB"
    }
}

// MARK: - What happened

/// What went wrong that a person here would have noticed, when, and what was behind it.
struct FeltView: View {
    struct Value { var felt: [Felt] = []; var minutes = 0; var isRecording = false }
    let family: WidgetFamily
    let at: Date
    let value: Value
    let cost: AppCost?
    var running = true

    private var head: (word: String, color: Color) {
        guard running, value.isRecording else { return ("What happened", .secondary) }
        // A missing app is a fact about today, not something going on.
        if let f = value.felt.first(where: { $0.isNow && $0.kind != .missing }) { return ("\(f.word) now", tint(f.kind)) }
        return (value.felt.isEmpty ? "Nothing happened" : "Fine now", .green)
    }
    private var room: Int { family == .systemSmall ? 2 : 4 }
    /// Up to three rows have space for how long and why. A fourth takes it.
    private var isRoomy: Bool { value.felt.count <= 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetHead(word: head.word, color: head.color, at: family == .systemSmall ? nil : at)
            if !running { Nothing(symbol: "clock.badge.questionmark", text: notRunning) }
            else if !value.isRecording { Nothing(symbol: "clock.badge.questionmark", text: "Needs history, in Settings") }
            else if value.felt.isEmpty { Nothing(symbol: "checkmark.circle", text: value.minutes >= 1_380 ? "Past 24 hours" : "Past \(max(1, value.minutes / 60)) h recorded") }
            else {
                VStack(alignment: .leading, spacing: family == .systemSmall || !isRoomy ? 12 : 8) {
                    ForEach(value.felt.prefix(room)) { f in WidgetLink(to: place(f).url) { row(f) } }
                }
                Spacer(minLength: 0)
            }
            // Three rows of two lines leave no space for it.
            if family == .systemMedium, value.felt.count < 3 { WidgetFoot(cost: cost) }
        }
        .widgetURL((value.felt.first.map(place) ?? .day).url)
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func place(_ f: Felt) -> WidgetPlace {
        // The middle of the last spell, where the chart shows it best.
        f.kind == .missing ? .apps : .at(f.spells.last.map { ($0.from + $0.to) / 2 } ?? 0)
    }

    @ViewBuilder private func row(_ f: Felt) -> some View {
        let who = f.who.joined(separator: ", ")
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) { mark(f); word(f); Spacer(minLength: 2); when(f) }
                Text(who.isEmpty ? more(f) : who).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 21)
            }
        case .systemMedium where !isRoomy:
            HStack(spacing: 6) {
                mark(f)
                word(f).frame(width: 84, alignment: .leading)
                Text(f.who.first ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                strip(f).frame(width: 64, height: 10)
                when(f).frame(width: 40, alignment: .trailing)
            }
        default:
            HStack(alignment: .top, spacing: 6) {
                mark(f).padding(.top, 1)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        word(f)
                        Text(who).font(.system(size: 11)).lineLimit(1)
                        Spacer(minLength: 2)
                        when(f)
                    }
                    HStack(spacing: 6) {
                        Text(more(f)).font(.system(size: 10)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Spacer(minLength: 6)
                        strip(f).frame(width: 110, height: 9)
                    }
                }
            }
        }
    }

    private func word(_ f: Felt) -> some View { Text(f.word).font(.system(size: 12, weight: .semibold)).lineLimit(1) }
    private func mark(_ f: Felt) -> some View {
        Image(systemName: symbol(f.kind)).font(.system(size: f.kind == .battery ? 8.5 : 11, weight: .semibold)).foregroundStyle(tint(f.kind)).frame(width: 16)
    }
    @ViewBuilder private func when(_ f: Felt) -> some View {
        let t = Date(timeIntervalSince1970: Double(f.last))
        Group { if f.isNow && f.kind != .missing { Text("now").fontWeight(.semibold) } else { Text(t, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)).foregroundStyle(.secondary) } }
            .font(.system(size: 10.5)).monospacedDigit().fixedSize()
    }

    /// "52 min in 3 spells", "too much memory, 222 times", "60 to 23% in 38 min".
    private func more(_ f: Felt) -> String {
        let m = max(1, f.minutes), long = m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
        let often = f.times > 1 ? "\(f.times) times" : f.detail == nil ? "once" : nil
        switch f.kind {
        case .stopped, .crashed, .froze: return [f.detail, often].compactMap { $0 }.joined(separator: ", ")
        case .missing: return "not back since the restart"
        case .battery: return (f.detail.map { "\($0) in " } ?? "") + "\(max(1, ((f.spells.last?.to ?? 0) - (f.spells.last?.from ?? 0)) / 60)) min"
        default: return [f.detail, long + (f.spells.count > 1 ? " in \(f.spells.count) spells" : "")].compactMap { $0 }.joined(separator: ", ")
        }
    }

    /// The past day from left to right, filled where it happened.
    private func strip(_ f: Felt) -> some View {
        GeometryReader { g in
            let end = at.timeIntervalSince1970, w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09)).frame(height: 3).frame(maxHeight: .infinity)
                ForEach(Array(f.spells.enumerated()), id: \.offset) { _, s in
                    let a = min(max(1 - (end - Double(s.from)) / 86_400, 0), 1), b = min(max(1 - (end - Double(s.to)) / 86_400, 0), 1)
                    let long = max(3, w * (b - a))
                    RoundedRectangle(cornerRadius: 1.5).fill(tint(f.kind)).frame(width: long).offset(x: min(w * a, w - long))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func symbol(_ k: Felt.Kind) -> String {
        switch k {
        case .slow: return "hourglass"
        case .memory: return "memorychip.fill"
        case .heat: return "fanblades.fill"
        case .battery: return "battery.25percent"
        case .stopped: return "stop.circle.fill"
        case .crashed: return "bolt.trianglebadge.exclamationmark.fill"
        case .froze: return "snowflake"
        case .missing: return "questionmark.app.fill"
        }
    }
    private func tint(_ k: Felt.Kind) -> Color {
        switch k {
        case .slow, .stopped, .crashed: return .red
        case .heat, .battery: return .orange
        case .memory: return .teal
        case .froze: return .blue
        case .missing: return .purple
        }
    }
}

struct FeltWidget: Widget {
    static func read(now: Date = Date()) -> FeltView.Value {
        let state = served()
        if state != nil, state?.gone == nil { LookAgain.ask() }
        let day = store.load(since: now.addingTimeInterval(-86_400), now: now), t = Int(now.timeIntervalSince1970)
        return .init(felt: Felt.all(day, gone: state?.gone ?? [], now: t), minutes: day.reduce(0) { $0 + $1.span } / 60,
                     isRecording: day.last.map { t - $0.t < 600 } ?? false)
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.felt, provider: Reader(minutes: 15, empty: .init(isRecording: true), read: { Self.read() })) { e in
            Sized { FeltView(family: $0, at: e.date, value: e.value, cost: WidgetFiles.cost(of: widgetApp), running: appRuns) }
        }
        .configurationDisplayName("What happened").description("What felt wrong today, when, and what was behind it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - The widgets

struct WeekWidget: Widget {
    static func read() -> WeekGrid {
        let now = Date(), from = Calendar.current.startOfDay(for: now.addingTimeInterval(-6 * 86_400))
        return WeekGrid(store.load(WeekGrid.Minute.self, since: from, now: now), now: now)
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.week, provider: Reader(minutes: 60, empty: WeekGrid([], now: Date()), read: Self.read)) { e in
            Sized { WeekView(family: $0, at: e.date, grid: e.value, cost: WidgetFiles.cost(of: widgetApp)) }
        }
        .configurationDisplayName("The week").description("Which hours this Mac works hardest.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

/// What the app wrote for the widgets. While it runs it keeps that true, however
/// long ago it last changed. Asks for it when there is nothing, which is how the
/// app learns a widget was added.
private func served() -> WidgetState? {
    guard let s = WidgetFiles.state("sys-monitor", as: WidgetState.self, while: widgetApp) else { LookAgain.ask(); return nil }
    return s.value
}

struct MemoryWidget: Widget {
    static func read() -> MemoryView.Value {
        let state = served()
        if state != nil, state?.memory == nil { LookAgain.ask() }
        return .init(sample: (try? MemorySampler().read())?.toSample(pressure: .normal, reclaim: nil), state: state?.memory)
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.memory, provider: Reader(minutes: 15, empty: .init(), read: Self.read)) { e in
            Sized { MemoryView(family: $0, at: e.date, value: e.value, cost: WidgetFiles.cost(of: widgetApp), running: appRuns) }
        }
        .configurationDisplayName("Memory").description("Whether memory is tight, and who holds it.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct StorageWidget: Widget {
    static func read() -> StorageView.Value { .init(now: DiskSpaceSampler().read(), trend: StorageTrend(store.lastOfEachDay(StorageTrend.Minute.self))) }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.storage, provider: Reader(minutes: 60, empty: .init(now: nil, trend: StorageTrend([])), read: Self.read)) { e in
            Sized { StorageView(family: $0, at: e.date, value: e.value, cost: WidgetFiles.cost(of: widgetApp)) }
        }
        .configurationDisplayName("Storage").description("Room left, and how long it will last at this pace.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct AppsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.apps, provider: Reader(minutes: 15, empty: nil) { AppCost.Sheet.read(freshFor: 1200) }) { e in
            Sized { AppsView(family: $0, at: e.date, sheet: e.value, running: appRuns) }
        }
        .configurationDisplayName("Your apps").description("What your own apps and their widgets cost this Mac.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct LeftWidget: Widget {
    static func read() -> [WidgetState.Left]? {
        let s = served()
        if s != nil, s?.left == nil { LookAgain.ask() }
        return s?.left
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.left, provider: Reader(minutes: 30, empty: nil, read: Self.read)) { e in
            Sized { LeftView(family: $0, at: e.date, left: e.value, cost: WidgetFiles.cost(of: widgetApp), running: appRuns) }
        }
        .configurationDisplayName("Left behind").description("Servers and helpers still running after their session closed.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - This Mac

/// The 3D Mac as it was a few minutes ago. The app draws the picture; this only shows it.
struct MacView: View {
    struct Value { var card: MacCard?; var dark: NSImage?; var light: NSImage? }
    let family: WidgetFamily
    let at: Date
    let value: Value
    let cost: AppCost?
    var running = true
    @Environment(\.colorScheme) private var scheme

    private func figure(_ name: String, _ v: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(v ?? "\u{2013}").font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }
    private func head(_ c: MacCard) -> some View {
        WidgetHead(word: c.isHot ? "Slowed by heat" : "This Mac", color: c.isHot ? .orange : .cyan, at: family == .systemSmall ? nil : Date(timeIntervalSince1970: Double(c.at)))
    }

    var body: some View {
        Group {
            if !running { Nothing(symbol: "laptopcomputer", text: notRunning) } else if let c = value.card, let i = scheme == .dark ? value.dark : value.light {
                let mac = Image(nsImage: i).resizable().interpolation(.high).scaledToFit().accessibilityLabel("This Mac, drawn with its sensors")
                switch family {
                case .systemSmall:
                    VStack(spacing: 2) {
                        mac.frame(maxHeight: .infinity)
                        HStack { Text(c.cpu.map { "CPU " + $0 } ?? ""); Spacer(); Text(c.watts ?? "") }.font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    }
                case .systemMedium:
                    HStack(spacing: 12) {
                        mac
                        VStack(alignment: .leading, spacing: 6) { head(c); figure("CPU", c.cpu); figure("Whole Mac", c.watts); figure("Fans", c.fans) }
                    }
                default:
                    VStack(alignment: .leading, spacing: 6) {
                        head(c)
                        mac.frame(maxWidth: .infinity, maxHeight: .infinity)
                        HStack(alignment: .top) {
                            figure("CPU", c.cpu); Spacer(); figure(c.warmest ?? "Warmest", c.degrees); Spacer()
                            figure("Whole Mac", c.watts); Spacer(); figure("Fans", c.fans); Spacer(); figure("Lid", c.lid)
                        }
                        WidgetFoot(cost: cost)
                    }
                }
            } else { Nothing(symbol: "laptopcomputer", text: "Reading") }
        }
        .overlay(alignment: .bottomTrailing) { if running, family == .systemMedium { LookAgainButton() } }
        .widgetURL(WidgetPlace.sensors.url)
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct MacWidget: Widget {
    static func read() -> MacView.Value {
        let card = MacCard.read()
        if card == nil { LookAgain.ask() }
        return .init(card: card, dark: NSImage(contentsOf: MacCard.picture(isDark: true)), light: NSImage(contentsOf: MacCard.picture(isDark: false)))
    }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.mac, provider: Reader(minutes: 15, empty: .init(), read: Self.read)) { e in
            Sized { MacView(family: $0, at: e.date, value: e.value, cost: WidgetFiles.cost(of: widgetApp), running: appRuns) }
        }
        .configurationDisplayName("This Mac").description("Your Mac in 3D with its heat, fans and watts, drawn again a few times an hour.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
