import AppKit
import SwiftUI

/// The panel's tooltip surface. macOS never shows a real tooltip in this
/// non-activating panel, so each hoverable element publishes a one-line hint
/// here and the line at the foot of the panel says it.
///
/// Hovers nest (a whole header, then the value inside it), so the surface keeps
/// a stack: the innermost element wins, and leaving it hands the line back to
/// the one around it instead of going blank.
@MainActor
final class HoverHelp: ObservableObject {
    @Published private(set) var text: String?
    private var active: [(id: UUID, text: String)] = []

    func enter(_ id: UUID, _ text: String) {
        // New words for an element already pointed at keep its place, so an
        // outer one that updates does not cover the inner one.
        if let i = active.firstIndex(where: { $0.id == id }) { active[i].text = text }
        else { active.append((id, text)) }
        publish()
    }

    func leave(_ id: UUID) {
        active.removeAll { $0.id == id }
        publish()
    }

    private func publish() {
        let next = active.last?.text
        if next != text { text = next }
    }
}

struct HoverHelpKey: EnvironmentKey {
    static let defaultValue: HoverHelp? = nil
}

extension EnvironmentValues {
    /// A plain environment value, not an observed object: only the hint line
    /// redraws when the text changes, not every element that can say something.
    var hoverHelp: HoverHelp? {
        get { self[HoverHelpKey.self] }
        set { self[HoverHelpKey.self] = newValue }
    }
}

struct HoverHelpModifier: ViewModifier {
    @Environment(\.hoverHelp) private var help
    @State private var id = UUID()
    @State private var hovering = false
    let text: String

    @ViewBuilder func body(content: Content) -> some View {
        // A window has no hint line, and there a tooltip does appear.
        if help == nil { content.help(text) } else { hinted(content) }
    }

    private func hinted(_ content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                if inside { help?.enter(id, text) } else { help?.leave(id) }
            }
            .onChange(of: text) { next in
                if hovering { help?.enter(id, next) }
            }
            // A row that goes away under the pointer never sends the exit.
            .onDisappear {
                if hovering { hovering = false; help?.leave(id) }
            }
    }
}

extension View {
    /// Says `text` while the pointer is over this view: in the panel's hint line,
    /// where a tooltip never appears, and as a tooltip in a window.
    func explain(_ text: String) -> some View {
        modifier(HoverHelpModifier(text: text))
    }
}

/// The one-line hint at the foot of the panel. Observes the hint surface
/// itself, so a hover change redraws this line and not the whole panel.
struct HintLine: View {
    @ObservedObject var help: HoverHelp
    let resting: String

    var body: some View {
        Text(help.text ?? resting)
            .lineLimit(1)
            .truncationMode(.middle)
            .font(DesignTokens.numericFont(size: 10))
            .foregroundStyle(help.text == nil ? Color.secondary.opacity(0.85) : Color.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 13.pt)
            .accessibilityHidden(true)
    }
}
