import SwiftUI

/// One tab of the docs: a Markdown file from `docs/guide`, which GitHub shows
/// too, so there is one text to keep right.
///
/// To add a tab, add a file. The number in its name gives its place, `symbol:`
/// at its top its icon, and its first heading its name.
struct GuideTopic: Identifiable, Equatable {
    enum Block: Equatable {
        case heading(String)
        case text(String)
        case list([String], numbered: Bool)
        /// The first row is the heading row.
        case table([[String]])
        case code(String)
        /// A figure the app draws itself. GitHub leaves it out.
        case live(String)
    }
    var id: String
    var title = ""
    var symbol = "doc.text"
    var blocks: [Block] = []

    static let all: [GuideTopic] = {
        var folder = Bundle.main.resourceURL?.appendingPathComponent("Guide")
        // A bare build has no bundle, and draws from the repo it was built in.
        if Bundle.main.bundleURL.pathExtension != "app" {
            folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("docs/guide")
        }
        let files = folder.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []
        return files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { f in
            (try? String(contentsOf: f, encoding: .utf8)).map { parse(id: f.deletingPathExtension().lastPathComponent, $0) }
        }
    }()

    func anchor(_ i: Int) -> String { "guide-\(id)-\(i)" }

    /// Each part of the guide as the settings search finds it, by its heading
    /// or by any word under it.
    var found: [SettingItem] {
        var out: [SettingItem] = []
        for (i, b) in blocks.enumerated() {
            guard case .heading(let h) = b else { continue }
            let under = blocks[(i + 1)...].prefix { if case .heading = $0 { return false } else { return true } }
            out.append(.init(id: anchor(i), title: h, page: .docs, words: ([title] + under.map(\.words)).joined(separator: " ")))
        }
        return out
    }

    static func parse(id: String, _ text: String) -> GuideTopic {
        var t = GuideTopic(id: id)
        var para: [String] = [], code: [String]?, head = false
        func flush() {
            if !para.isEmpty { t.blocks.append(.text(para.joined(separator: " "))); para = [] }
        }
        for (n, line) in text.components(separatedBy: "\n").enumerated() {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s == "---", n == 0 || head { head.toggle(); continue }
            if head {
                if s.hasPrefix("symbol:") { t.symbol = s.dropFirst(7).trimmingCharacters(in: .whitespaces) }
                continue
            }
            if s.hasPrefix("```") {
                if let c = code { t.blocks.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
                continue
            }
            if code != nil { code?.append(line); continue }
            if s.isEmpty { flush(); continue }
            if s.hasPrefix("# ") { t.title = String(s.dropFirst(2)); continue }
            if s.hasPrefix("## ") { flush(); t.blocks.append(.heading(String(s.dropFirst(3)))); continue }
            if s.hasPrefix("<!-- live: ") { flush(); t.blocks.append(.live(s.dropFirst(11).replacingOccurrences(of: " -->", with: ""))); continue }
            if s.hasPrefix("|") {
                flush()
                let cells = s.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast().map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { continue }
                if case .table(var rows) = t.blocks.last { rows.append(cells); t.blocks[t.blocks.count - 1] = .table(rows) }
                else { t.blocks.append(.table([cells])) }
                continue
            }
            let number = s.prefix { $0.isNumber }, numbered = !number.isEmpty && s.dropFirst(number.count).hasPrefix(". ")
            if s.hasPrefix("- ") || numbered {
                flush()
                let item = String(s.dropFirst(numbered ? number.count + 2 : 2))
                if case .list(var items, numbered) = t.blocks.last { items.append(item); t.blocks[t.blocks.count - 1] = .list(items, numbered: numbered) }
                else { t.blocks.append(.list([item], numbered: numbered)) }
                continue
            }
            if para.isEmpty, line.hasPrefix("  "), case .list(var items, let numbered) = t.blocks.last {
                items[items.count - 1] += " " + s
                t.blocks[t.blocks.count - 1] = .list(items, numbered: numbered)
                continue
            }
            para.append(s)
        }
        flush()
        return t
    }
}

extension GuideTopic.Block {
    /// Its text, for the search.
    var words: String {
        switch self {
        case .heading(let s), .text(let s), .code(let s): return s
        case .list(let items, _): return items.joined(separator: " ")
        case .table(let rows): return rows.joined().joined(separator: " ")
        case .live: return ""
        }
    }
}

struct DocsPage: View {
    @AppStorage("settings.docs") private var topicID = ""
    let currentID: String?

    private var topic: GuideTopic? { GuideTopic.all.first { $0.id == topicID } ?? GuideTopic.all.first }
    private func owner(of id: String?) -> String? { id.flatMap { id in GuideTopic.all.first { id.hasPrefix("guide-\($0.id)-") }?.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            TintTabs(tabs: GuideTopic.all.map { .init(id: $0.id, label: $0.title, symbol: $0.symbol, hint: $0.title) },
                     selection: Binding(get: { topic?.id ?? "" }, set: { topicID = $0 }), fills: true, inWindow: true, stacked: true)
                .padding(.horizontal, 20.pt).padding(.top, 8.pt).padding(.bottom, 4.pt)
            ZStack(alignment: .topLeading) {
            if let topic {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10.pt) {
                            ForEach(Array(topic.blocks.enumerated()), id: \.offset) { i, b in
                                BlockView(block: b).found(topic.anchor(i), currentID)
                            }
                        }
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20.pt).padding(.top, 8.pt).padding(.bottom, 24.pt)
                    }
                    .onAppear { go(proxy) }
                    .onChange(of: currentID) { _ in go(proxy) }
                }
                .id(topic.id)
                .transition(Motion.swap)
            }
            }
            .animation(Motion.fast, value: topicID)
        }
        .font(.system(size: 12.5.pt))
        .onAppear { if let o = owner(of: currentID) { topicID = o } }
        .onChange(of: currentID) { id in if let o = owner(of: id) { topicID = o } }
    }

    private func go(_ proxy: ScrollViewProxy) {
        guard let currentID, owner(of: currentID) != nil else { return }
        withAnimation(Motion.slow) { proxy.scrollTo(currentID, anchor: .top) }
    }
}

private struct BlockView: View {
    let block: GuideTopic.Block
    @State private var copied = false

    var body: some View {
        switch block {
        case .heading(let s):
            Text(s).font(.system(size: 14.pt, weight: .semibold)).padding(.top, 10.pt)
        case .text(let s):
            Text(Self.inline(s)).lineSpacing(2.pt).fixedSize(horizontal: false, vertical: true)
        case .list(let items, let numbered):
            VStack(alignment: .leading, spacing: 5.pt) {
                ForEach(Array(items.enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8.pt) {
                        Text(numbered ? "\(i + 1)" : "\u{2022}").foregroundStyle(.secondary).monospacedDigit()
                        Text(Self.inline(s)).lineSpacing(2.pt).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        case .table(let rows):
            table(rows)
        case .code(let s):
            HStack(alignment: .top) {
                Text(s).font(.system(size: 11.pt, design: .monospaced)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4.pt)
                IconAction(copied ? "checkmark" : "doc.on.doc", .secondary, "Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(s, forType: .string)
                    copied = true
                    Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copied = false }
                }
            }
            .padding(10.pt).modifier(Card())
        case .live(let name):
            LiveFigure(name: name).padding(12.pt).frame(maxWidth: .infinity, alignment: .leading).modifier(Card())
        }
    }

    private func table(_ rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { r, cells in
                HStack(alignment: .top, spacing: 12.pt) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { c, s in
                        Text(Self.inline(s))
                            .font(.system(size: (r == 0 ? 11 : 12).pt, weight: r == 0 ? .semibold : c == 0 ? .medium : .regular))
                            .foregroundStyle(r == 0 ? Color.secondary : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(width: c == 0 ? (cells.count > 2 ? 120 : 150).pt : nil, alignment: .leading)
                            .frame(maxWidth: c == 0 ? nil : .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 6.pt).padding(.horizontal, 12.pt)
                if r < rows.count - 1 { Divider().opacity(r == 0 ? 1 : 0.5) }
            }
        }
        .padding(.vertical, 2.pt)
        .modifier(Card())
    }

    /// Bold, code and links. A link to another file in the repo opens it on GitHub.
    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace),
                               baseURL: URL(string: AppFacts.repo.absoluteString + "/blob/main/docs/guide/"))) ?? AttributedString(s)
    }
}

/// Parts of the docs drawn from the app itself, so they cannot fall behind it.
struct LiveFigure: View {
    static let names = ["keys", "metrics", "states", "graphs", "bars", "cores"]
    let name: String
    @EnvironmentObject var settings: SettingsStore

    var body: some View {
        switch name {
        case "keys":
            VStack(spacing: 6.pt) {
                ForEach(PanelKeys.allCases) { k in
                    HStack { Text(k.shown.does); Spacer(); KeyCap(text: k == .open ? settings.hotkey.rawValue : k.shown.key) }
                }
            }
        case "metrics":
            row([("CPU", DesignTokens.cpuTint), ("Memory", DesignTokens.memTint), ("Network", DesignTokens.netTint),
                 ("Disk", DesignTokens.diskTint), ("Power", DesignTokens.powerTint)]) { tint in
                RoundedRectangle(cornerRadius: 4.pt, style: .continuous).fill(tint).frame(height: 22.pt)
            }
        case "states":
            row([("Calm, working", .green), ("Busy", .orange), ("Overloaded", .red)]) { tint in
                Circle().fill(tint).frame(width: 12.pt, height: 12.pt).frame(height: 22.pt)
            }
        case "graphs":
            looks(GraphLook.allCases, \.displayName) { GraphView(buffer: LookSample.buffer, height: 30, tint: DesignTokens.cpuTint, fixed: $0) }
        case "bars":
            looks(BarLook.allCases, \.displayName) { l in
                BarLayers(values: [0.74, 0.42, 0.9], colors: [DesignTokens.cpuTint, DesignTokens.memTint, DesignTokens.diskTint].map { NSColor($0) },
                          gap: 4, track: NSColor.secondaryLabelColor.withAlphaComponent(0.18), look: l)
            }
        case "cores":
            looks(CoreLook.allCases, \.displayName) { l in
                let plan = CorePlan(look: l, count: LookSample.cores.count)
                plan.drawing(LookSample.cores, .solid) { _ in NSColor(DesignTokens.cpuTint) }.frame(height: plan.height)
            }
        default: EmptyView()
        }
    }

    private func row<V: View>(_ items: [(String, Color)], @ViewBuilder _ mark: @escaping (Color) -> V) -> some View {
        HStack(spacing: 10.pt) {
            ForEach(items, id: \.0) { name, tint in
                VStack(spacing: 5.pt) { mark(tint); Text(name).font(.system(size: 11.pt)).foregroundStyle(.secondary) }.frame(maxWidth: .infinity)
            }
        }
    }

    private func looks<L: Hashable, V: View>(_ all: [L], _ name: @escaping (L) -> String, @ViewBuilder _ picture: @escaping (L) -> V) -> some View {
        HStack(spacing: 10.pt) {
            ForEach(all, id: \.self) { l in
                VStack(spacing: 5.pt) {
                    picture(l).frame(height: 30.pt)
                    Text(name(l)).font(.system(size: 11.pt)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
