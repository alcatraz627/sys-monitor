import AppKit
import ClaudeMacKit
import SwiftUI

/// zrecover's policy, as controls. zrecover keeps and checks every value; this
/// page collects changes and hands them over together, because each hand-over
/// starts its daemon again.
struct SafeguardPage: View {
    @ObservedObject private var model = SafeguardModel.shared
    @State private var askingToPause = false
    /// Changed here and not yet handed over, by zrecover's own names.
    @State private var numbers: [String: Double] = [:]
    @State private var profile: String?
    @State private var asking = false
    @State private var removing: String?
    @State private var adding = ""

    /// One limit: its name, how it is said, its range and which way is looser.
    private struct Limit: Identifiable {
        let id: String, words: String, title: String, symbol: String, unit: String, range: ClosedRange<Double>, step: Double, help: String
        var plural = true
    }
    private static let single: [Limit] = [
        .init(id: "warn_proc_gb", words: "memory process gigabytes", title: "Warn above", symbol: "bell", unit: "GB", range: 1...128, step: 1, help: "A notice, once for each process"),
        .init(id: "kill_proc_gb", words: "memory process kill gigabytes cap", title: "Stop above", symbol: "stop.circle", unit: "GB", range: 2...256, step: 1, help: "Unless a rule below sets its own"),
        .init(id: "cpu_demote_cores", words: "cpu cores priority", title: "Slow above", symbol: "tortoise", unit: "cores", range: 1...64, step: 0.5, help: "Moved to background priority"),
        .init(id: "cpu_demote_after_s", words: "cpu seconds slow", title: "Once it lasts", symbol: "timer", unit: "s", range: 10...900, step: 10, help: "How long it may use that many cores first"),
    ]
    /// The same limits for the settings search.
    static var findable: [SettingItem] {
        (single + whole).map { .init(id: "safeguard-" + $0.id, title: $0.title, page: .safeguard, words: "zrecover " + $0.words) }
    }
    private static let whole: [Limit] = [
        .init(id: "swap_warn_gb", words: "swap pressure", title: "Memory is short above", symbol: "memorychip", unit: "GB of swap", range: 1...64, step: 1, help: "Then the largest process that may be stopped is stopped"),
        .init(id: "freeze_load_ratio", words: "freeze load", title: "Overloaded above", symbol: "speedometer", unit: "waiting per core", range: 1...6, step: 0.1, help: "Then the busiest process is slowed, and stopped if that is not enough"),
        .init(id: "freeze_warn_s", words: "countdown seconds freeze", title: "Notice before a stop", symbol: "hourglass", unit: "s", range: 0...120, step: 5, help: "For CPU. Memory cannot wait"),
        .init(id: "grant_max_gb", words: "allow room grant", title: "Most that can be allowed", symbol: "plus.circle", unit: "GB", range: 8...256, step: 4, help: "The most memory a temporary allowance can give"),
    ]

    var body: some View {
        Group {
            state
            if let p = model.policy {
                if let held = model.status?.held, !held.isEmpty { closest(held) }
                limits("One process", Self.single, p)
                limits("The whole Mac", Self.whole, p)
                rules(p)
                kept(p)
                if let g = model.status?.grants, !g.isEmpty { given(g) }
                if !p.file.isEmpty {
                    Section {
                        LabeledContent("Policy file", "doc.text") {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.file)]) }
                        }
                    }
                }
            }
        }
    }

    // MARK: - State

    /// The dialogs hang on this one row: on the page they were made again for
    /// every section in it.
    private var state: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8.pt) {
                    if model.busy || model.status == nil && model.problem == nil { ProgressView().controlSize(.small) }
                    if case .paused = model.status?.state { Button("Resume") { model.tell([["resume"]]) } }
                    else if model.status?.state == .watching { Button("Pause for an hour") { askingToPause = true } }
                    else if model.status?.state == .off { Button("Start") { model.tell([["daemon", "start"]]) } }
                }
            } label: {
                Label(stateText, systemImage: "shield.lefthalf.filled").foregroundStyle(stateTint)
            }
            .setting("safeguard-state")
            .onAppear { model.ask(force: true) }
            .confirmationDialog("Allow more than now?", isPresented: $asking) {
                Button("Apply", role: .destructive) { apply() }
            } message: { Text(loosened.joined(separator: "\n")) }
            .confirmationDialog("Pause the safeguard?", isPresented: $askingToPause) {
                Button("Pause for an hour", role: .destructive) { model.tell([["pause", "--for", "1h"]]) }
            } message: { Text("Nothing is slowed or stopped until then") }
            if !model.profiles.isEmpty {
                Picker("Profile", "person.crop.circle", selection: Binding(get: { profile ?? model.policy?.profile ?? "" }, set: { profile = $0 == model.policy?.profile ? nil : $0 })) {
                    if model.policy?.profile == nil { Text("None").tag("") }
                    ForEach(model.profiles, id: \.self) { Text($0.capitalizedFirst).tag($0) }
                }
                .help(model.policy?.about ?? "")
                .setting("safeguard-profile")
            }
            if changed {
                HStack {
                    Text("Not applied yet").foregroundStyle(.orange)
                    Spacer()
                    Button("Discard") { numbers = [:]; profile = nil }
                    Button("Apply") { if loosened.isEmpty { apply() } else { asking = true } }
                        .keyboardShortcut(.defaultAction)
                }
                .disabled(model.busy)
            }
            if let p = model.problem { Label(p.says, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout).help(p.raw) }
        }
        .animation(Motion.fast, value: changed)
    }

    private var stateText: String {
        switch model.status?.state {
        case .watching: return "Watching"
        case .paused(let until?): return "Paused until \(DayDetail.clock(until, days: false))"
        case .paused(nil): return "Paused"
        case .off: return "Not running"
        case nil: return "zrecover"
        }
    }
    private var stateTint: Color {
        switch model.status?.state {
        case .watching: return .green
        case .paused: return .orange
        case .off: return .red
        case nil: return .secondary
        }
    }

    /// What runs now against the limits as set here, applied or not.
    private func closest(_ all: [Safeguard.Held]) -> some View {
        let shown = all.map { h -> Safeguard.Held in
            var h = h
            if h.general, let n = numbers["kill_proc_gb"] { h.limit = n }
            return h
        }.sorted { $0.share > $1.share }.prefix(5)
        return Section("Closest to a limit now") {
            VStack(spacing: 3.pt) { ForEach(Array(shown)) { HeldRow(held: $0) } }
                .animation(Motion.slow, value: numbers)
        }
    }

    // MARK: - Limits

    private func limits(_ title: String, _ list: [Limit], _ p: Safeguard.Policy) -> some View {
        Section(title) {
            ForEach(list) { l in
                let v = numbers[l.id] ?? p.number(l.id), edited = numbers[l.id] != nil
                LabeledContent(l.title, l.symbol) {
                    HStack(spacing: 6.pt) {
                        Text("\(v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v)) \(l.unit)").monospacedDigit()
                            .foregroundStyle(edited ? Color.orange : Color.secondary)
                        Stepper(l.title, value: Binding(get: { v }, set: { next in
                            let n = (next / l.step).rounded() * l.step
                            numbers[l.id] = abs(n - p.number(l.id)) < 0.001 ? nil : n
                        }), in: l.range, step: l.step).labelsHidden()
                    }
                }
                .help(l.help)
                .setting("safeguard-" + l.id)
            }
        }
    }

    private func rules(_ p: Safeguard.Policy) -> some View {
        Section("Rules for some apps") {
            ForEach(p.rules) { r in
                LabeledContent(Safeguard.ruleTitle(r.name), "slider.horizontal.3") {
                    HStack(spacing: 8.pt) {
                        if r.firstToGo {
                            Image(systemName: "arrow.up.to.line").font(.system(size: 10.pt)).help("Stopped before others when memory is short")
                        }
                        if let c = r.slowCores { Text("slow above \(Int(c)) cores") }
                        if let gb = r.stopGB { Text("stop above \(SizeText.limit(gb))") }
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        .setting("safeguard-rules")
    }

    private func kept(_ p: Safeguard.Policy) -> some View {
        Section("Never stopped") {
            Flow(spacing: 5.pt) {
                ForEach(p.neverStopped, id: \.self) { name in
                    HStack(spacing: 4.pt) {
                        Text(name)
                        Button { removing = name } label: { Image(systemName: "xmark").font(.system(size: 8.pt, weight: .bold)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Take it off the list").accessibilityLabel("Take \(name) off the list")
                    }
                    .font(.system(size: 11.pt))
                    .padding(.horizontal, 7.pt).padding(.vertical, 3.pt)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
            .setting("safeguard-kept")
            HStack {
                TextField("Add a program", text: $adding, prompt: Text("Program name")).onSubmit(add)
                Button("Add", action: add).disabled(adding.trimmingCharacters(in: .whitespaces).count < 3 || model.busy)
            }
            if !p.onlySlowed.isEmpty {
                LabeledContent("Only ever slowed", "tortoise", value: p.onlySlowed.contains { $0.hasPrefix("qemu") } ? "Android emulator" : p.onlySlowed.joined(separator: ", "))
            }
        }
        .confirmationDialog("Let the safeguard stop \(removing ?? "it")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Take off the list", role: .destructive) {
                if let r = removing { model.tell([["protect", "rm", r]], restart: true) }
                removing = nil
            }
        }
    }

    private func given(_ grants: [Safeguard.Grant]) -> some View {
        Section("Allowed for now") {
            ForEach(grants) { g in
                LabeledContent(g.who) {
                    HStack(spacing: 8.pt) {
                        Text("\(g.what), until \(DayDetail.clock(g.until, days: false))").foregroundStyle(.secondary)
                        Button("End") { model.tell([["revoke", g.id]]) }
                    }
                }
            }
        }
    }

    // MARK: - Handing over

    private var changed: Bool { !numbers.isEmpty || profile != nil }

    /// What the changes would let through that is stopped or slowed now. Only
    /// these are asked about; making it stricter is not.
    private var loosened: [String] {
        guard let p = model.policy else { return [] }
        var out = (Self.single + Self.whole).compactMap { l -> String? in
            guard let n = numbers[l.id], l.id == "freeze_warn_s" ? false : n > p.number(l.id) else { return nil }
            return "\(l.title): \(SizeText.limit(p.number(l.id)).replacingOccurrences(of: " GB", with: "")) to \(SizeText.limit(n).replacingOccurrences(of: " GB", with: "")) \(l.unit)"
        }
        if let profile { out.append("Profile: \(profile), with its own rules and lists") }
        return out
    }

    private func apply() {
        var commands = numbers.sorted { $0.key < $1.key }.map { ["config", "set", $0.key, $0.value == $0.value.rounded() ? "\(Int($0.value))" : String(format: "%.1f", $0.value)] }
        if let profile { commands.insert(["profile", "use", profile], at: 0) }
        let sent = (numbers, profile)
        model.tell(commands, restart: true) { ok in
            guard ok else { return }
            numbers = Self.unsent(numbers, after: sent.0)
            if profile == sent.1 { profile = nil }
        }
    }

    /// What was changed again while the last change was on its way.
    static func unsent(_ now: [String: Double], after sent: [String: Double]) -> [String: Double] {
        now.filter { sent[$0.key] != $0.value }
    }

    private func add() {
        let name = adding.trimmingCharacters(in: .whitespaces)
        guard name.count >= 3 else { return }
        model.tell([["protect", "add", name]], restart: true) { ok in if ok { adding = "" } }
    }
}

/// Lays its views out like words, starting a new line when one is full.
struct Flow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 400
        return CGSize(width: w, height: place(subviews, width: w).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, at) in zip(subviews, place(subviews, width: bounds.width).at) {
            v.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), proposal: .unspecified)
        }
    }

    private func place(_ views: Subviews, width: CGFloat) -> (at: [CGPoint], height: CGFloat) {
        var out: [CGPoint] = [], x = 0.0, y = 0.0, line = 0.0
        for v in views {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            out.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            line = max(line, s.height)
        }
        return (out, y + line)
    }
}

/// The apps and projects to be told about, on the Alerts page.
struct LimitList: View {
    @EnvironmentObject var settings: SettingsStore
    @StateObject private var history = HistoryModel()

    var body: some View {
        Section("Tell me when it passes") {
            ForEach(settings.appLimits) { l in
                LabeledContent {
                    HStack(spacing: 6.pt) {
                        Text(SizeText.limit(l.gb)).monospacedDigit().foregroundStyle(.secondary)
                        Stepper(l.name, value: Binding(get: { l.gb }, set: { n in
                            if let i = settings.appLimits.firstIndex(where: { $0.id == l.id }) { settings.appLimits[i].gb = n }
                        }), in: 1...512, step: 1).labelsHidden()
                        Button { settings.appLimits.removeAll { $0.id == l.id } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove").accessibilityLabel("Remove \(l.name)")
                    }
                } label: {
                    Label(l.name, systemImage: l.project ? "folder" : "app")
                }
            }
            Menu("Add an app or project") {
                Section("Apps") { choices(history.summary.users, project: false) }
                Section("Projects") { choices(history.summary.projects, project: true) }
            }
            .fixedSize()
            .disabled(history.minutes.isEmpty)
        }
        .onAppear { history.load() }
    }

    private func choices(_ users: [HistorySummary.User], project: Bool) -> some View {
        ForEach(users.filter { u in !settings.appLimits.contains { $0.name == u.name && $0.project == project } }.prefix(12)) { u in
            Button("\(u.name), up to \(DayDetail.megabytes(u.peakMB)) today") {
                settings.appLimits.append(AppLimit(name: u.name, project: project, gb: max(1, (Double(u.peakMB) / 1024 * 1.25).rounded(.up))))
            }
        }
    }
}
