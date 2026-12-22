import AppKit
import SwiftUI

/// Where the app lives and what it is, asked of the running copy.
enum AppFacts {
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
    static let repo = URL(string: "https://github.com/alcatraz627/sys-monitor")!

    static var places: [(name: String, symbol: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let id = Bundle.main.bundleIdentifier ?? "dev.sys-monitor.menubar"
        return [
            ("App", "app.dashed", Bundle.main.bundleURL),
            ("History", "chart.bar.xaxis", HistoryStore.defaultFolder),
            ("Settings", "gearshape", home.appendingPathComponent("Library/Preferences/\(id).plist")),
            ("Widget", "rectangle.on.rectangle", Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/SysMonitorWidget.appex")),
        ].filter { FileManager.default.fileExists(atPath: $0.2.path) }
    }

    static var chip: String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static var system: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }
}

/// The changelog that ships inside the app, read back into versions.
struct ReleaseNotes: Identifiable, Equatable {
    struct Group: Equatable { var title: String; var items: [String] }
    var version: String
    var date: String
    var groups: [Group] = []
    var id: String { version }

    static let bundled: [ReleaseNotes] = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }.map(parse) ?? []

    /// "## 1.2.1 (date)", then "### Fixed", then "- a line" that may run on.
    static func parse(_ text: String) -> [ReleaseNotes] {
        var out: [ReleaseNotes] = [], reading = false
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                let head = line.dropFirst(3).split(separator: " ", maxSplits: 1)
                reading = head.first?.first?.isNumber == true
                if reading {
                    out.append(.init(version: String(head[0]),
                                     date: head.count > 1 ? head[1].trimmingCharacters(in: CharacterSet(charactersIn: "() ")) : ""))
                }
            } else if !reading || out.isEmpty {
                continue
            } else if line.hasPrefix("### ") {
                out[out.count - 1].groups.append(.init(title: String(line.dropFirst(4)), items: []))
            } else if line.hasPrefix("- ") {
                if out[out.count - 1].groups.isEmpty { out[out.count - 1].groups.append(.init(title: "", items: [])) }
                let g = out[out.count - 1].groups.count - 1
                out[out.count - 1].groups[g].items.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("  "), let g = out[out.count - 1].groups.indices.last,
                      let i = out[out.count - 1].groups[g].items.indices.last {
                out[out.count - 1].groups[g].items[i] += " " + line.trimmingCharacters(in: .whitespaces)
            }
        }
        return out
    }
}

/// Asks GitHub for the newest release, only when someone presses the button.
@MainActor
final class UpdateCheck: ObservableObject {
    enum State: Equatable { case idle, checking, current, newer(String, URL), failed }
    @Published private(set) var state = State.idle

    func run() {
        guard state != .checking else { return }
        state = .checking
        var ask = URLRequest(url: URL(string: "https://api.github.com/repos/alcatraz627/sys-monitor/releases/latest")!)
        ask.timeoutInterval = 10
        Task {
            guard let (data, reply) = try? await URLSession.shared.data(for: ask),
                  (reply as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else { state = .failed; return }
            let page = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? AppFacts.repo
            state = Self.isNewer(tag, than: AppFacts.version) ? .newer(tag, page) : .current
        }
    }

    /// "v1.10.0" is newer than "1.9.2": compared by number, part by part.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.drop { !$0.isNumber }.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        var x = parts(a), y = parts(b)
        while x.count < y.count { x.append(0) }
        while y.count < x.count { y.append(0) }
        return y.lexicographicallyPrecedes(x)
    }
}

struct AboutPage: View {
    @EnvironmentObject var store: MetricsStore
    @StateObject private var update = UpdateCheck()
    @State private var open: Set<String> = []
    @State private var copied: String?
    let currentID: String?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18.pt) {
                    hero
                    figures
                    links
                    if !ReleaseNotes.bundled.isEmpty { notes.id("notes") }
                    places.id("places")
                    machine
                }
                .padding(.horizontal, 20.pt)
                .padding(.vertical, 12.pt)
            }
            .onAppear { if let currentID { proxy.scrollTo(currentID, anchor: .top) } }
            .onChange(of: currentID) { id in withAnimation(Motion.slow) { proxy.scrollTo(id, anchor: .top) } }
        }
        .font(.system(size: 13.pt))
        .onAppear { if let first = ReleaseNotes.bundled.first { open = [first.version] } }
    }

    private var hero: some View {
        HStack(spacing: 18.pt) {
            LiveIcon(snapshot: store.snapshot, side: 84.pt)
                .shadow(color: .black.opacity(0.25), radius: 8.pt, y: 3)
            VStack(alignment: .leading, spacing: 4.pt) {
                Text("sys-monitor").font(.system(size: 24.pt, weight: .bold))
                Text("How your Mac is doing, at a glance").foregroundStyle(.secondary)
                HStack(spacing: 8.pt) {
                    Text("Version \(AppFacts.version)").font(.system(size: 12.pt, weight: .medium)).monospacedDigit()
                    checker
                }
                .padding(.top, 4.pt)
            }
            Spacer(minLength: 0)
        }
        .padding(18.pt)
        .background(LoadWaves(cpu: store.snapshot.cpuLoad ?? 0.3, memory: store.snapshot.memoryLoad ?? 0.5))
        .modifier(Card())
    }

    @ViewBuilder private var checker: some View {
        switch update.state {
        case .idle:     Button("Check for updates") { update.run() }.controlSize(.small)
        case .checking: ProgressView().controlSize(.small)
        case .current:  Label("Up to date", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .newer(let v, let page):
            Link(destination: page) { Label("Get \(v)", systemImage: "arrow.down.circle.fill") }
        case .failed:
            Label("GitHub did not answer", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
            Button("Try again") { update.run() }.controlSize(.small)
        }
    }

    /// What the app itself takes, since that is the promise it makes.
    private var figures: some View {
        let up = ProcessIntrospection.details(for: getpid()).startDate.map { Date().timeIntervalSince($0) } ?? 0
        return HStack(spacing: 10.pt) {
            figure(String(format: "%.2f%%", OwnCost.averageCPU() * 100), "of one core", "cpu", DesignTokens.cpuTint)
            figure("\(currentProcessFootprintBytes() / 1_048_576) MB", "of memory", "memorychip", DesignTokens.memTint)
            figure(DayDetail.duration(up), "running", "clock", DesignTokens.netTint)
        }
    }

    private func figure(_ value: String, _ what: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3.pt) {
            Image(systemName: symbol).font(.system(size: 13.pt, weight: .semibold)).foregroundStyle(tint).frame(height: 17.pt)
            Text(value).font(.system(size: 18.pt, weight: .semibold)).monospacedDigit()
            Text(what).font(.system(size: 11.pt)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12.pt)
        .modifier(Card())
    }

    private var links: some View {
        HStack(spacing: 10.pt) {
            link("Source", "chevron.left.forwardslash.chevron.right", "")
            link("Releases", "shippingbox", "/releases")
            link("Report a problem", "exclamationmark.bubble", "/issues/new")
            link("Licence", "doc.text", "/blob/main/LICENSE")
        }
    }

    private func link(_ title: String, _ symbol: String, _ end: String) -> some View {
        Link(destination: URL(string: AppFacts.repo.absoluteString + end)!) {
            LinkTile(title: title, symbol: symbol)
        }
        .buttonStyle(PressStyle())
        .help("\(AppFacts.repo.host ?? "")\(AppFacts.repo.path)\(end)")
    }

    private var notes: some View {
        section("What's new") {
            ForEach(ReleaseNotes.bundled.prefix(5)) { r in
                let shown = open.contains(r.version)
                VStack(alignment: .leading, spacing: 8.pt) {
                    Button { if shown { open.remove(r.version) } else { open.insert(r.version) } } label: {
                        HStack(spacing: 8.pt) {
                            Text(r.version).font(.system(size: 13.pt, weight: .semibold)).monospacedDigit()
                            if r.version == AppFacts.version {
                                Text("Installed").font(.system(size: 10.pt, weight: .semibold))
                                    .padding(.horizontal, 6.pt).padding(.vertical, 1.pt)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                            }
                            Spacer()
                            Text(r.date).foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.system(size: 10.pt, weight: .semibold))
                                .foregroundStyle(.tertiary).rotationEffect(.degrees(shown ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if shown {
                        ForEach(Array(r.groups.enumerated()), id: \.offset) { _, g in
                            VStack(alignment: .leading, spacing: 5.pt) {
                                if !g.title.isEmpty {
                                    Text(g.title).font(.system(size: 11.pt, weight: .semibold)).foregroundStyle(Self.tint(g.title))
                                }
                                ForEach(Array(g.items.enumerated()), id: \.offset) { _, item in
                                    HStack(alignment: .firstTextBaseline, spacing: 7.pt) {
                                        Circle().fill(Self.tint(g.title).opacity(0.7)).frame(width: 4.pt, height: 4.pt)
                                            .offset(y: -3.pt)
                                        Text(LocalizedStringKey(item)).font(.system(size: 12.pt))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .transition(Motion.arrive)
                    }
                }
                .padding(.vertical, 9.pt)
                if r.id != ReleaseNotes.bundled.prefix(5).last?.id { Divider() }
            }
        }
        .animation(Motion.slow, value: open)
    }

    private static func tint(_ group: String) -> Color {
        group == "Added" ? .green : group == "Fixed" ? .orange : .blue
    }

    private var places: some View {
        section("On this Mac") {
            ForEach(AppFacts.places, id: \.name) { p in
                HStack(spacing: 10.pt) {
                    Image(systemName: p.symbol).foregroundStyle(.secondary).frame(width: 18.pt)
                    Text(p.name).frame(width: 60.pt, alignment: .leading)
                    Text((p.url.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11.pt, design: .monospaced)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .help(p.url.path)
                    Spacer(minLength: 4.pt)
                    icon(copied == p.name ? "checkmark" : "doc.on.doc", "Copy the path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(p.url.path, forType: .string)
                        copied = p.name
                        Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if copied == p.name { copied = nil } }
                    }
                    icon("magnifyingglass", "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([p.url]) }
                }
                .padding(.vertical, 6.pt)
            }
        }
    }

    private func icon(_ symbol: String, _ help: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 11.pt)).frame(width: 22.pt, height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.primary.opacity(0.07)))
        }
        .buttonStyle(PressStyle()).help(help).accessibilityLabel(help)
    }

    private var machine: some View {
        let cores = PanelRootView.clusters.map { "\($0.cores) \($0.name)" }.joined(separator: " + ")
        return Text([AppFacts.chip, cores, "\(ProcessInfo.processInfo.physicalMemory >> 30) GB", AppFacts.system]
            .filter { !$0.isEmpty }.joined(separator: "  \u{00B7}  "))
            .font(.system(size: 11.pt)).foregroundStyle(.secondary).textSelection(.enabled)
            .frame(maxWidth: .infinity)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6.pt) {
            Text(title).font(.system(size: 13.pt, weight: .semibold))
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 14.pt).padding(.vertical, 5.pt)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(Card())
        }
    }
}

/// The surface the About page and the previews sit on.
struct Card: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10.pt, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10.pt, style: .continuous).strokeBorder(Color.primary.opacity(0.09)))
    }
}

private struct LinkTile: View {
    let title: String
    let symbol: String
    @State private var over = false
    var body: some View {
        VStack(spacing: 6.pt) {
            Image(systemName: symbol).font(.system(size: 15.pt, weight: .medium)).foregroundStyle(Color.accentColor).frame(height: 20.pt)
            Text(title).font(.system(size: 11.pt, weight: .medium)).foregroundStyle(Color.primary).lineLimit(1)
        }
        .frame(maxWidth: .infinity).frame(height: 58.pt)
        .background(Color.accentColor.opacity(over ? 0.12 : 0))
        .modifier(Card())
        .onHover { over = $0 }
        .animation(Motion.fast, value: over)
    }
}
