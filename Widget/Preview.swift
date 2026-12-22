import AppKit
import SwiftUI
import WidgetKit

/// Draws the widget to image files, since macOS shows a widget only once a
/// person has added it: every size, dark and light, with a day of history, with
/// none, and with a day that ended hours ago.
@main
struct Preview {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "."
        let sizes: [(String, WidgetFamily, CGSize)] = [
            ("small", .systemSmall, CGSize(width: 170, height: 170)),
            ("medium", .systemMedium, CGSize(width: 364, height: 170)),
            ("large", .systemLarge, CGSize(width: 364, height: 382)),
        ]
        let live = WidgetReading.now()
        var day = live, none = live, stale = live
        day.minutes = made(until: live.date)
        none.minutes = []
        stale.minutes = made(until: live.date.addingTimeInterval(-5 * 3600))
        for (name, reading) in [("live", live), ("day", day), ("none", none), ("stale", stale)] {
            for (size, family, box) in sizes {
                for scheme in [ColorScheme.dark, .light] {
                    let view = SysMonitorWidgetView(family: family, reading: reading)
                        .padding(16).frame(width: box.width, height: box.height)
                        .background(scheme == .dark ? Color(white: 0.16) : Color(white: 0.95))
                        .environment(\.colorScheme, scheme)
                    let r = ImageRenderer(content: view)
                    r.scale = 2
                    guard let image = r.cgImage,
                          let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
                    let file = "\(out)/widget-\(name)-\(size)-\(scheme == .dark ? "dark" : "light").png"
                    try? png.write(to: URL(fileURLWithPath: file))
                    print(file)
                }
            }
        }
    }

    private static func made(until end: Date) -> [HistoryMinute] {
        let last = Int(end.timeIntervalSince1970)
        return stride(from: last - 86_000, through: last, by: 60).map { t in
            let x = Double(t % 86_400) / 86_400 * 2 * .pi
            let peak = (last - t) / 3600 == 6
            return HistoryMinute(t: t, cpu: peak ? 0.97 : 0.3 + 0.2 * sin(x * 3), mem: 0.6, swap: 0, down: 0, up: 0,
                                 read: 0, write: 0, bat: 80, queue: peak ? 3 : 0.4, hot: nil, span: 60,
                                 who: [.init(n: "Claude Code", c: 90, m: 3000), .init(n: "Google Chrome", c: 60, m: 4000),
                                       .init(n: "Android emulator", c: 40, m: 5000), .init(n: "Rust compiler", c: peak ? 200 : 0, m: 900),
                                       .init(n: "a-very-long-script-name-that-will-not-fit.py", c: 11, m: 90)])
        }
    }
}
