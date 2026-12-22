import AppKit
import SwiftUI

/// A metric section's header row: one hover shade, one hit target, one caret
/// position for all four sections.
///
/// The caret trails. Leading it was tried and reverted: nothing else in the
/// panel is indented, so a leading caret pushed CPU, MEM, NET and DISK right
/// of STORAGE, PROCESSES and every sparkline, giving the panel two left edges.
struct SectionHeader<Content: View>: View {
    let expanded: Bool
    let onTap: () -> Void
    @ViewBuilder var content: Content

    @State private var hovering = false

    var body: some View {
        HStack(spacing: DesignTokens.Space.s) {
            content
            SectionCaret(expanded: expanded)
        }
        .background(
            RoundedRectangle(cornerRadius: 4.pt)
                .fill(Color.primary.opacity(hovering ? 0.07 : 0))
                .padding(.horizontal, -4.pt)
                .padding(.vertical, -3.pt)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onTap)
        .animation(Motion.fast, value: hovering)
    }
}

/// What a section is called, with its metric's icon in its metric's colour, the
/// same pair the tabs below use.
struct SectionName: View {
    let name: String, symbol: String, tint: Color
    init(_ name: String, _ symbol: String, _ tint: Color) { self.name = name; self.symbol = symbol; self.tint = tint }

    var body: some View {
        HStack(spacing: 5.pt) {
            Image(systemName: symbol).font(.system(size: 10.pt, weight: .semibold)).foregroundStyle(tint).frame(width: 14.pt)
            Text(name).font(DesignTokens.numericFont(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }
}

struct SectionCaret: View {
    let expanded: Bool

    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9.pt, weight: .medium))
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(expanded ? 90 : 0))
            .animation(Motion.slow, value: expanded)
            .frame(width: 10.pt)
    }
}

/// The quiet words after a row's name: whole, or cut where they can still be
/// read, or left out.
struct RowDetail: View {
    let text: Text
    var body: some View {
        Readable(least: 40.pt) { text }.clipped()
        .font(DesignTokens.numericFont(size: 9))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

struct UsageBar: View {
    @Environment(\.looks) private var looks
    let load: Double
    let height: CGFloat
    let color: Color

    var body: some View {
        // No minimum width: an empty bar must read as empty.
        BarLayers(values: [load], colors: [NSColor(color)],
                  track: NSColor.secondaryLabelColor.withAlphaComponent(0.18), look: looks.bar)
        .frame(height: height.pt)
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .menu
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Gives its one view the room there is, or none when that is too little to
/// read. A layout and not a choice between views, so what it holds stays the
/// same view and moves with its row.
struct Readable: Layout {
    let least: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let v = subviews.first else { return .zero }
        let whole = v.sizeThatFits(.unspecified), room = proposal.width ?? whole.width
        return CGSize(width: whole.width <= room ? whole.width : room >= least ? room : 0, height: whole.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The click that wakes the panel also does what it was aimed at. A tap on a
/// plain row would otherwise be spent on taking the keyboard.
struct FirstClickCounts: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.allowsWindowActivationEvents(true) } else { content }
    }
}
