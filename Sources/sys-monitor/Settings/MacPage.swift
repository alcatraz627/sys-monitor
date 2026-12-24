import SwiftUI

/// This Mac in 3D, in the Settings window: the same view as the panel's Sensors
/// tab, with more room and an eye of its own, so that neither turns the other's.
struct MacPage: View {
    @EnvironmentObject private var store: MetricsStore
    @EnvironmentObject private var settings: SettingsStore
    @StateObject private var stage = MacStage()
    @State private var cursor = GraphCursor()
    @State private var isSeen = false

    var body: some View {
        let levels = SensorReading.Levels(store.snapshot, unit: settings.throughputUnit)
        SensorsView(model: .shared, stage: stage, isSeen: isSeen, size: UISize.current, tallest: 430)
            .equatable()
            .environment(\.graphCursor, cursor)
            .onAppear { SensorModel.shared.levels = levels }
            .onChange(of: levels) { SensorModel.shared.levels = $0 }
            .background(WindowWatch { isSeen = $0 })
            .padding(.horizontal, 20.pt).padding(.vertical, 10.pt)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Says whether any of the window can be seen: not when it is closed, in the Dock or covered.
private struct WindowWatch: NSViewRepresentable {
    let tell: (Bool) -> Void
    func makeNSView(context: Context) -> Watcher { Watcher(tell) }
    func updateNSView(_ v: Watcher, context: Context) {}

    final class Watcher: NSView {
        private let tell: (Bool) -> Void
        private var token: NSObjectProtocol?, last: Bool?
        init(_ tell: @escaping (Bool) -> Void) { self.tell = tell; super.init(frame: .zero) }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        deinit { token.map(NotificationCenter.default.removeObserver) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            token.map(NotificationCenter.default.removeObserver)
            token = window.map { w in
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
            }
            look()
        }
        private func look() {
            // A window drawn for a test sits out of sight on purpose.
            let seen = window.map { $0.occlusionState.contains(.visible) || MacStage.isStaged } ?? false
            guard seen != last else { return }
            last = seen
            DispatchQueue.main.async { [tell] in tell(seen) }
        }
    }
}
