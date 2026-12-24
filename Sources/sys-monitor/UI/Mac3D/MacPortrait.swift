import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Draws the 3D Mac for its desktop widget, as a picture that stands still.
///
/// macOS shows a widget as a picture and lets it draw nothing by itself, so the
/// app reads the sensors and draws one, dark and light, about as often as macOS
/// looks. It does so only while such a widget is on a desktop, and not while the
/// Mac is locked, asleep or saving power.
@MainActor
final class MacPortrait {
    static let every: TimeInterval = 900
    private static let side = (w: 660, h: 580)
    private var timer: Timer?, isBusy = false
    /// The first picture is there, for a widget that was placed before it.
    var onFirst: () -> Void = {}

    /// Starts and stops with the widget. `now` is a person's press on its button.
    func serve(_ isPlaced: Bool, now: Bool = false) {
        guard isPlaced else {
            guard timer != nil else { return }
            timer?.invalidate()
            timer = nil
            MacCard.forget()
            return
        }
        if timer == nil {
            let t = Timer(timeInterval: Self.every, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.draw() } }
            t.tolerance = 60
            RunLoop.main.add(t, forMode: .common)
            timer = t
            draw(first: true)
        } else if now { draw(asked: true) }
    }

    private func draw(first: Bool = false, asked: Bool = false) {
        guard !isBusy, first || asked || ![.away, .lowPower, .battery].contains(SensorKeeper.shared.report.reason) else { return }
        isBusy = true
        Task { [weak self] in
            let done = await Self.make()
            self?.isBusy = false
            if first, done { self?.onFirst() }
        }
    }

    /// Reads, draws and writes once. False when there was nothing to read.
    static func make() async -> Bool {
        guard let r = await Task.detached(priority: .utility, operation: { read() }).value else { return false }
        let looks = [true, false].map { (isDark: $0, model: MacModel(r, isDark: $0)) }, isLaptop = r.isLaptop
        let lid = r.levels.links.lid.map { Float($0) * .pi / 180 } ?? MacStage.usual
        let camera = MacCamera.rest.fitted(MacModel.corners(isLaptop: isLaptop, lid: lid), aspect: Float(side.w) / Float(side.h))
        // The CPU has a figure of its own beside it, so this is the warmest of the rest.
        let warmest = r.heat.compactMap { p, h in p == .cpu ? nil : h.average.map { (p, $0) } }.max { SensorsView.warmth($0.0, $0.1) < SensorsView.warmth($1.0, $1.1) }
        let card = MacCard(at: Int(Date().timeIntervalSince1970), cpu: r.heat[.cpu]?.average.map { SensorsView.degrees($0) }, watts: r.draw.map(SensorsView.watts),
                           fans: r.fans.compactMap(\.rpm).max().map { $0 < 1 ? "Off" : "\(Int(($0 / 10).rounded()) * 10) rpm" },
                           warmest: warmest.map { SensorSpot.part($0.0).name }, degrees: warmest.map { SensorsView.degrees($0.1) },
                           lid: r.levels.links.lid.map { $0 > 3 ? "\(Int($0))\u{00B0}" : "Closed" }, isHot: ProcessInfo.processInfo.thermalState.rawValue >= 2)
        return await Task.detached(priority: .utility) {
            // Made for this picture and let go with it, so nothing is held in between.
            guard let renderer = MacRenderer() else { return false }
            for l in looks {
                let m = MacMoment(camera: camera, lid: lid, seconds: 2, turns: [0.4, 0.9], pulse: 0.3, isDark: l.isDark)
                guard let i = renderer.picture(l.model.shapes, m, width: side.w, height: side.h), write(i, to: MacCard.picture(isDark: l.isDark)) else { return false }
            }
            return card.write()
        }.value
    }

    private nonisolated static func read() -> SensorReading? {
        let cpu = CPUSampler(), before = try? cpu.read().perCore
        guard var r = SensorDesk.shared.whole(again: false).reading, !r.heat.isEmpty || !r.fans.isEmpty else { return nil }
        r.levels.links = LinkReader().read()
        r.levels.graphics = LinkReader.graphics()
        r.levels.charge = BatterySampler().read()?.percent
        if let m = try? MemorySampler().read() { r.levels.pools = .init(app: Double(m.appBytes), wired: Double(m.wiredBytes), squeezed: Double(m.compressedBytes), all: Double(max(m.physicalTotalBytes, 1))) }
        Thread.sleep(forTimeInterval: 0.2)
        if let before, let after = try? cpu.read().perCore { r.levels.cores = RateMath.cpuPerCore(prev: before, now: after) }
        return r
    }

    private nonisolated static func write(_ i: CGImage, to file: URL) -> Bool {
        let data = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(d, i, nil)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return CGImageDestinationFinalize(d) && (try? (data as Data).write(to: file, options: .atomic)) != nil
    }
}
