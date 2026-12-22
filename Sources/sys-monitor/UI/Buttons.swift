import SwiftUI

/// The face of a small square button: a symbol on a faint chip of its colour.
private struct IconFace: View {
    let symbol: String, tint: Color
    /// Waiting for the second press.
    var armed = false
    /// No chip until the pointer is near, for buttons repeated down a list.
    var quiet = false
    @State private var over = false

    var body: some View {
        Image(systemName: symbol).font(.system(size: 11.pt, weight: .semibold)).foregroundStyle(armed ? .white : tint)
            .frame(width: 22.pt, height: 20.pt)
            .background(RoundedRectangle(cornerRadius: 4.pt).fill(tint.opacity(armed ? 0.85 : over ? 0.22 : quiet ? 0 : 0.12)))
            .contentShape(Rectangle())
            .onHover { over = $0 }
            .animation(Motion.fast, value: over)
            .animation(Motion.fast, value: armed)
    }
}

/// A square button with a symbol. Its words are in the panel's hint line, or in
/// a tooltip in a window.
struct IconAction: View {
    let symbol: String, tint: Color, hint: String, quiet: Bool, run: () -> Void
    init(_ symbol: String, _ tint: Color, _ hint: String, quiet: Bool = false, _ run: @escaping () -> Void) {
        self.symbol = symbol; self.tint = tint; self.hint = hint; self.quiet = quiet; self.run = run
    }

    var body: some View {
        Button(action: run) { IconFace(symbol: symbol, tint: tint, quiet: quiet) }
            .buttonStyle(PressStyle()).explain(hint).accessibilityLabel(hint)
    }
}

/// The same, pressed twice within three seconds.
struct ConfirmAction: View {
    let symbol: String, tint: Color, hint: String, armedHint: String, quiet: Bool, run: () -> Void
    @State private var armed = false
    init(_ symbol: String, _ tint: Color, _ hint: String, armed: String, quiet: Bool = false, _ run: @escaping () -> Void) {
        self.symbol = symbol; self.tint = tint; self.hint = hint; self.armedHint = armed; self.quiet = quiet; self.run = run
    }

    var body: some View {
        Button {
            guard armed else {
                armed = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    armed = false
                }
                return
            }
            armed = false
            run()
        } label: { IconFace(symbol: symbol, tint: tint, armed: armed, quiet: quiet) }
            .buttonStyle(PressStyle()).explain(armed ? armedHint : hint).accessibilityLabel(armed ? armedHint : hint)
    }
}

/// A small button with words, for a choice worth reading.
struct TextAction: View {
    let title: String, symbol: String, run: () -> Void
    @State private var over = false
    init(_ title: String, _ symbol: String, _ run: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.run = run }
    var body: some View {
        Button(action: run) {
            Label(title, systemImage: symbol).font(.system(size: 10.5.pt, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 8.pt).frame(height: 20.pt)
                .background(RoundedRectangle(cornerRadius: 5.pt).fill(Color.accentColor.opacity(over ? 0.28 : 0.16)))
        }
        .buttonStyle(PressStyle()).onHover { over = $0 }
    }
}
