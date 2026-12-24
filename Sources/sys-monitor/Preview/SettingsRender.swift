import AppKit
import SwiftUI

/// Draws every Settings page to a file, so each can be looked at without a
/// window on anyone's screen. Returns 1 if any page did not reach the disk.
@MainActor
func renderSettings(into dir: String, dark: Bool, size: UISize = .medium) -> Int32 {
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    NSApplication.shared.setActivationPolicy(.prohibited)
    let suite = "probe.settings", defaults = ScratchDefaults.make(suite)
    let settings = SettingsStore(defaults: defaults)
    settings.barCells = [.cpu, .mem, .net, .battery]
    settings.alertConfig.enabled = true
    NoticesSwitch.preview = .listOnly
    settings.uiSize = size
    let box = NSSize(width: 780.pt, height: 680.pt)
    let store = MetricsStore()
    let coordinator = SamplingCoordinator(store: store, idleCadenceSeconds: 1)
    coordinator.configureIdleSamplers(net: true, disk: true)
    coordinator.startIdleTier()
    RunLoop.main.run(until: Date().addingTimeInterval(2.3))
    coordinator.shutdown()
    HistoryModel.fixture = PanelFixture.day()
    (SensorModel.fixture, SensorDay.fixture) = (PanelFixture.sensors(hot: true), PanelFixture.sensorDay())
    let kept = UserDefaults.standard.string(forKey: "settings.page")
    defer { UserDefaults.standard.set(kept, forKey: "settings.page") }

    var failed = false
    Safeguard.pretend = true
    SafeguardModel.fixture = PanelFixture.safeguard()
    settings.appLimits = [.init(name: "Google Chrome", project: false, gb: 12), .init(name: "web-shop", project: true, gb: 6)]
    let topic = UserDefaults.standard.string(forKey: "settings.docs")
    defer { UserDefaults.standard.set(topic, forKey: "settings.docs") }
    for (page, part) in SettingsPage.shown.flatMap({ p in p == .docs ? GuideTopic.all.map { (p, "-" + $0.id) } : [(p, "")] }) {
        if page == .docs { UserDefaults.standard.set(String(part.dropFirst()), forKey: "settings.docs") }
        UserDefaults.standard.set(page.rawValue, forKey: "settings.page")
        // The docs are drawn tall, so a whole tab can be read in one picture.
        let box = page == .docs ? NSSize(width: box.width, height: 1500.pt) : box
        let host = NSHostingController(rootView: SettingsView().environmentObject(settings).environmentObject(store))
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20000, y: -20000), size: box),
                         styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentViewController = host
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.setFrame(NSRect(origin: NSPoint(x: -20000, y: -20000), size: box), display: true)
        w.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        let path = "\(dir)/settings-\(page.rawValue)\(part)-\(dark ? "dark" : "light")\(size == .medium ? "" : "-" + size.rawValue).png"
        if let v = w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
            v.cacheDisplay(in: v.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]),
               (try? png.write(to: URL(fileURLWithPath: path))) != nil { print(path) } else { failed = true }
        } else { failed = true }
        w.orderOut(nil)
    }
    return failed ? 1 : 0
}
