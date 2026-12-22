import SwiftUI

/// One choice in a row of tabs.
struct TintTab<ID: Hashable>: Identifiable {
    let id: ID
    var label = ""
    var symbol: String?
    var tint: Color = .accentColor
    /// How high this tab's own metric is now, 0 to 1, drawn along its foot.
    var level: Double?
    /// Keeps its colour while it is not the chosen one, to be noticed.
    var alarm = false
    /// Said on hover, and by VoiceOver.
    var hint: String
}

/// A row of tabs with one lit surface that slides to the chosen tab and takes
/// its colour. Used for every either-or in the panel and in Settings, so they
/// all behave the same.
struct TintTabs<ID: Hashable>: View {
    let tabs: [TintTab<ID>]
    @Binding var selection: ID
    /// Share the width equally, or take only what the labels need.
    var fills = false
    var fontSize = 10.0
    var tall = 22.0
    /// The panel says hints in its foot line; a window shows a tooltip.
    var inWindow = false

    @State private var hovered: ID?
    @Namespace private var place

    var body: some View {
        HStack(spacing: 2.pt) {
            ForEach(tabs) { tab in button(tab) }
        }
        .padding(2.pt)
        .background(RoundedRectangle(cornerRadius: 7.pt, style: .continuous).fill(Color.primary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 7.pt, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        .fixedSize(horizontal: !fills, vertical: true)
        .animation(Motion.slow, value: selection)
        .animation(Motion.fast, value: hovered)
    }

    private func button(_ tab: TintTab<ID>) -> some View {
        let on = tab.id == selection, over = hovered == tab.id
        return Button { selection = tab.id } label: {
            HStack(spacing: 4.pt) {
                if let s = tab.symbol {
                    Image(systemName: s)
                        .font(.system(size: (fontSize - 0.5).pt, weight: .semibold))
                        .foregroundStyle(on || over || tab.alarm ? tab.tint : Color.secondary)
                }
                if !tab.label.isEmpty {
                    Text(tab.label)
                        .font(.system(size: fontSize.pt, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 7.pt)
            .frame(maxWidth: fills ? .infinity : nil)
            .frame(height: tall.pt)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 5.pt, style: .continuous)
                        .fill(LinearGradient(colors: [tab.tint.opacity(0.34), tab.tint.opacity(0.16)],
                                             startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 5.pt, style: .continuous)
                            .strokeBorder(tab.tint.opacity(0.55), lineWidth: 0.75))
                        .matchedGeometryEffect(id: "lit", in: place)
                } else if over {
                    RoundedRectangle(cornerRadius: 5.pt, style: .continuous).fill(tab.tint.opacity(0.12))
                }
            }
            .overlay(alignment: .bottom) {
                if let level = tab.level {
                    BarLayers(values: [level], colors: [NSColor(tab.tint).withAlphaComponent(on || over ? 1 : 0.55)],
                              radius: 1.pt, track: NSColor.secondaryLabelColor.withAlphaComponent(0.14))
                        .frame(height: 2.pt)
                        .padding(.horizontal, 6.pt)
                        .padding(.bottom, 2.pt)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .onHover { inside in if inside { hovered = tab.id } else if over { hovered = nil } }
        .modifier(Hint(text: tab.hint, inWindow: inWindow))
        .accessibilityLabel(tab.hint)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct Hint: ViewModifier {
        let text: String
        let inWindow: Bool
        func body(content: Content) -> some View {
            if inWindow { content.help(text) } else { content.explain(text) }
        }
    }
}
