import ClaudeMacKit
import Foundation
import Security

/// What each of the owner's own apps costs this Mac, kept for a day and left
/// in one small file that the apps read their own line from.
///
/// It adds up the processes the minute's history has already listed, so it
/// costs one path lookup a process and one small write. Only app names and
/// numbers go in the file: no script, project or argument.
struct CostBook {
    struct Use { var path: String; var seconds: Double; var bytes: UInt64 }
    static let hoursKept = 24

    private(set) var apps: [String: AppCost]
    private let folder: URL
    /// What is known about the bundle at a path, and the files it was read from.
    /// Another build can take the same place, and then it is read again.
    private struct Known { var from: [Date?]; var who: (id: String, name: String)? }
    private var known: [String: Known] = [:]

    init(folder: URL = AppCost.folder, now: Date = Date()) {
        self.folder = folder
        // A day survives a relaunch, however long ago the file was written.
        let old = AppCost.Sheet.read(from: folder, now: now, freshFor: 86_400)?.apps ?? []
        apps = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// The outermost app bundle a program belongs to, when it may be one of the
    /// owner's own: in their Applications folder, or kept out of sight by a tool.
    /// A copy in a project folder is a build being tried. It has the same id, and
    /// its use would be added to the app's own.
    static func bundle(of path: String, home: String = NSHomeDirectory()) -> String? {
        guard path.hasPrefix(home + "/"), let end = path.range(of: ".app/") else { return nil }
        let app = String(path[..<end.lowerBound]) + ".app"
        let inside = app.dropFirst(home.count + 1).split(separator: "/")
        guard let first = inside.first, first == "Applications" || first.hasPrefix("."), !inside.contains(where: { elsewhere.contains(String($0)) }) else { return nil }
        return app
    }

    private static let elsewhere: Set<String> = [".build", ".cache", ".Trash", "node_modules", "DerivedData"]

    /// Counts one minute. An app that is not running keeps the hours it had.
    mutating func add(_ uses: [Use], span: Double, now: Date = Date(), home: String = NSHomeDirectory(),
                      name: (String) -> (id: String, name: String)? = CostBook.read) {
        let hour = Int(now.timeIntervalSince1970) / 3600
        var sum: [String: (name: String, cpu: Double, widget: Double, bytes: UInt64)] = [:]
        var looked: Set<String> = []
        for u in uses {
            guard let app = Self.bundle(of: u.path, home: home) else { continue }
            if looked.insert(app).inserted {
                let from = Self.written(app)
                if known[app]?.from != from {
                    known[app] = Known(from: from, who: name(app))
                    if known[app]?.who == nil, let id = Self.info(app)?["CFBundleIdentifier"] as? String { apps[id] = nil }
                }
            }
            guard let who = known[app]?.who else { continue }
            var s = sum[who.id] ?? (who.name, 0, 0, 0)
            s.cpu += u.seconds
            if u.path.contains("/Contents/PlugIns/") { s.widget += u.seconds }
            s.bytes += u.bytes
            sum[who.id] = s
        }
        for (id, s) in sum {
            var a = apps[id] ?? AppCost(id: id, name: s.name, cpu: 0, mem: 0, hours: [])
            a.name = s.name
            var h = a.hours.last?.h == hour ? a.hours.removeLast() : .init(h: hour, c: 0, w: 0, s: 0)
            h.c = Self.round3(h.c + s.cpu)
            h.w = Self.round3(h.w + s.widget)
            h.s += span.rounded()
            a.hours.append(h)
            apps[id] = a
        }
        for id in apps.keys {
            apps[id]?.cpu = span > 0 ? Self.round5((sum[id]?.cpu ?? 0) / span) : 0
            apps[id]?.mem = Int((sum[id]?.bytes ?? 0) / 1_048_576)
            apps[id]?.hours.removeAll { $0.h <= hour - Self.hoursKept }
        }
        apps = apps.filter { !$0.value.hours.isEmpty }
    }

    func save(now: Date = Date()) {
        let sheet = AppCost.Sheet(at: Int(now.timeIntervalSince1970), apps: apps.values.sorted { ($0.day, $1.name) > ($1.day, $0.name) })
        guard let data = try? JSONEncoder().encode(sheet) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent("cost.json"), options: .atomic)
    }

    static func read(_ app: String) -> (id: String, name: String)? {
        guard let info = info(app), let id = info["CFBundleIdentifier"] as? String, !isPublished(app) else { return nil }
        return (id, info["CFBundleDisplayName"] as? String
                    ?? ((app as NSString).lastPathComponent as NSString).deletingPathExtension)
    }

    /// Read from the file each time. `Bundle` keeps its first answer for a path
    /// until this app quits.
    private static func info(_ app: String) -> [String: Any]? {
        (try? NSDictionary(contentsOf: URL(fileURLWithPath: app + "/Contents/Info.plist"), error: ())) as? [String: Any]
    }

    /// When the two files that say whose app this is were written.
    private static func written(_ app: String) -> [Date?] {
        ["Info.plist", "_CodeSignature/CodeResources"].map {
            (try? FileManager.default.attributesOfItem(atPath: "\(app)/Contents/\($0)"))?[.modificationDate] as? Date
        }
    }

    /// Signed by a registered developer, as anything downloaded is. An app
    /// built on this Mac is signed by nobody, or by its owner.
    static func isPublished(_ app: String) -> Bool {
        var code: SecStaticCode?, info: CFDictionary?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: app) as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return false }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil
    }

    private static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
    private static func round5(_ v: Double) -> Double { (v * 100_000).rounded() / 100_000 }
}
