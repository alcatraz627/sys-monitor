import SwiftUI

/// One moment, pointed at in any graph and read in all of them.
///
/// Rest on a spike in the CPU graph and the memory, network and disk graphs
/// mark the same second, which is how you see what moved together. It is held
/// by the panel and watched only by the marks, so moving the pointer never
/// redraws the panel.
@MainActor
final class GraphCursor: ObservableObject {
    /// Seconds before the newest reading, or nil with the pointer elsewhere.
    @Published private(set) var ago: Double?
    /// The graph the pointer is in. It says the time; the rest say only a value.
    @Published private(set) var owner: UUID?

    func point(at seconds: Double, from id: UUID) {
        let next = max(0, seconds)
        if owner != id { owner = id }
        if ago != next { ago = next }
    }

    func leave(_ id: UUID) {
        guard owner == id else { return }
        owner = nil
        ago = nil
    }

    /// How long ago, as every graph says it.
    nonisolated static func age(_ s: Double) -> String {
        let s = Int(s.rounded())
        if s >= 3_600 { return "\(s / 3_600) h \(s % 3_600 / 60) min ago" }
        return s < 60 ? "\(s) s ago" : s % 60 == 0 ? "\(s / 60) min ago" : "\(s / 60)m \(s % 60)s ago"
    }

    /// The reading nearest a moment, or nil where there was none.
    nonisolated static func reading(in points: [HistoryPoint], ago: Double, end: Double? = nil, reach: Double = 6) -> HistoryPoint? {
        guard let last = points.last else { return nil }
        let t = (end ?? last.timestamp) - ago
        guard let near = points.min(by: { abs($0.timestamp - t) < abs($1.timestamp - t) }) else { return nil }
        // The closed panel reads every five seconds at most.
        return abs(near.timestamp - t) <= reach ? near : nil
    }
}

private struct GraphCursorKey: EnvironmentKey {
    static let defaultValue: GraphCursor? = nil
}

extension EnvironmentValues {
    /// Not an observed object, for the reason `GraphCursor` gives.
    var graphCursor: GraphCursor? {
        get { self[GraphCursorKey.self] }
        set { self[GraphCursorKey.self] = newValue }
    }
}

/// The line, the dot and the value drawn over a graph while a moment is
/// pointed at.
struct GraphMark: View {
    @ObservedObject var cursor: GraphCursor
    let buffer: RingBuffer
    /// When now is, if the newest reading is older than that.
    let end: Double?
    let range: ClosedRange<Double>
    let tint: Color
    let readout: (Double) -> String
    /// How far from a reading a moment may be and still be that reading.
    var reach = 6.0
    @State private var id = UUID()
    private static let hairline: CGFloat = 1

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let ago = cursor.ago, ago <= buffer.windowSeconds {
                    mark(ago, in: geo.size)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let p):
                    let x = min(max(p.x / max(geo.size.width, 1), 0), 1)
                    cursor.point(at: (1 - x) * buffer.windowSeconds, from: id)
                case .ended:
                    cursor.leave(id)
                }
            }
        }
        // A graph that goes away under the pointer never hears it leave.
        .onDisappear { cursor.leave(id) }
    }

    @ViewBuilder private func mark(_ ago: Double, in size: CGSize) -> some View {
        let x = (1 - ago / max(buffer.windowSeconds, 1)) * size.width
        let near = GraphCursor.reading(in: buffer.points, ago: ago, end: end, reach: reach)
        Rectangle().fill(Color.primary.opacity(0.45)).frame(width: Self.hairline, height: size.height).offset(x: x)
        if let near {
            let span = max(range.upperBound - range.lowerBound, 0.001)
            let v = (min(max(near.value, range.lowerBound), range.upperBound) - range.lowerBound) / span
            Circle().fill(tint)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1))
                .frame(width: 7.pt, height: 7.pt)
                .offset(x: x - 3.5.pt, y: (1 - v) * (size.height - 2) - 2.5.pt)
        }
        let says = near.map { readout($0.value) } ?? "No reading"
        Text(cursor.owner == id ? "\(says)  \(GraphCursor.age(ago))" : says)
            .font(DesignTokens.numericFont(size: 9, weight: .semibold))
            .foregroundStyle(near == nil ? Color.secondary : Color.primary)
            .padding(.horizontal, 5.pt)
            .frame(height: 13.pt)
            .background(RoundedRectangle(cornerRadius: 4.pt).fill(Color(nsColor: .windowBackgroundColor).opacity(0.92)))
            .overlay(RoundedRectangle(cornerRadius: 4.pt).strokeBorder(tint.opacity(0.6), lineWidth: 0.75))
            .fixedSize()
            // On whichever side of the line has the room.
            .alignmentGuide(.leading) { d in x > size.width / 2 ? d.width - x + 6.pt : -x - 6.pt }
            .offset(y: 1)
    }
}
