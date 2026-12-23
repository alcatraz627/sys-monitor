import Foundation

/// Finds which folders in the home directory are using the disk, so a nearly
/// full drive comes with somewhere to look.
///
/// A scan measures each top-level folder in turn with `du` and publishes the
/// running result, largest first, so the big ones show up as they are found.
/// It runs only when asked, at low priority, and a finished scan is kept for a
/// day, across launches: measuring a home folder reads every file's metadata,
/// which can take minutes, and folders do not change size much in an afternoon.
///
/// macOS asks the user before an app may look inside Desktop, Documents and
/// Downloads. A folder the user declines is left out of the result.
@MainActor
final class DiskUsageScanner: ObservableObject {

    struct Entry: Identifiable, Equatable {
        let path: String
        let name: String
        let bytes: UInt64
        var id: String { path }
    }

    /// The list on screen. On a first scan it grows as folders finish; on a
    /// re-scan the previous list stays until the new one is complete.
    @Published private(set) var entries: [Entry] = []
    /// True while a scan is running.
    @Published private(set) var scanning = false
    /// Name of the folder being measured, or nil before the first is known.
    @Published private(set) var currentFolder: String?
    /// Folders measured so far and folders to measure, for the progress line.
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    /// A scan that has run past ten seconds, which is when the user is told
    /// how long this can take.
    @Published private(set) var slow = false
    /// True when `entries` holds every folder, not a first scan stopped early.
    @Published private(set) var complete = false
    @Published private(set) var finishedAt: Date?

    /// True while a re-scan runs and the old list is still what is shown.
    var refreshingOldList: Bool { scanning && !streaming }

    private var generation = 0
    private var streaming = true
    private var staging: [Entry] = []
    /// Shared so that quitting the app can stop a measurement part-way.
    nonisolated static let runningScan = RunningProcess()
    private let running = DiskUsageScanner.runningScan
    private let queue = DispatchQueue(label: "sys-monitor.disk-usage", qos: .utility)

    /// Set by the render probe so a picture of the panel shows fixed folders
    /// and never starts a real scan of the home directory.
    static var fixture: [Entry]?

    /// A scan frozen part-way, for the render probe: what the section looks
    /// like while it reads, with no real scan started.
    struct Preview {
        var entries: [Entry]
        var folder: String
        var done: Int
        var total: Int
        var keepsOldList: Bool
        var slow: Bool
        /// A scan that ended with nothing read, rather than one in progress.
        var finishedEmpty = false
    }
    static var preview: Preview?

    /// A finished scan as it is stored.
    private struct Saved: Codable {
        struct Folder: Codable { var path: String; var bytes: UInt64 }
        var at: Date
        var folders: [Folder]
    }
    private static let key = "largestFolders"

    private func restore() {
        guard entries.isEmpty, finishedAt == nil, let data = UserDefaults.standard.data(forKey: Self.key),
              let s = try? JSONDecoder().decode(Saved.self, from: data), !s.folders.isEmpty else { return }
        entries = s.folders.map { Entry(path: $0.path, name: ($0.path as NSString).lastPathComponent, bytes: $0.bytes) }
        finishedAt = s.at
        complete = true
    }

    private func save() {
        guard let at = finishedAt, !entries.isEmpty else { return }
        let s = Saved(at: at, folders: entries.prefix(12).map { .init(path: $0.path, bytes: $0.bytes) })
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: Self.key)
    }

    /// Start a scan unless one is running or the last one can be reused. Without
    /// `mayStart` it only brings back the last list, however old.
    func scanIfStale(maxAge: TimeInterval = 24 * 3600, mayStart: Bool = true) {
        if let p = Self.preview {
            entries = p.entries
            streaming = !p.keepsOldList
            complete = p.keepsOldList || p.finishedEmpty
            scanning = !p.finishedEmpty
            currentFolder = p.folder
            done = p.done
            total = p.total
            slow = p.slow
            return
        }
        if let fixture = Self.fixture {
            entries = fixture
            complete = true
            finishedAt = Date()
            return
        }
        if scanning { return }
        restore()
        guard mayStart else { return }
        if let done = finishedAt, !entries.isEmpty, Date().timeIntervalSince(done) < maxAge { return }
        generation += 1
        let gen = generation
        // A list that is already on screen stays until the new one replaces it
        // whole; the first scan fills in as folders finish.
        streaming = entries.isEmpty
        if streaming { complete = false }
        staging = []
        finishedAt = nil
        scanning = true
        currentFolder = nil
        done = 0
        total = 0
        slow = false
        let home = FileManager.default.homeDirectoryForCurrentUser
        let running = self.running
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.generation == gen, self.scanning else { return }
            self.slow = true
        }
        queue.async { [weak self] in
            let folders = Self.topLevelFolders(of: home)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen else { return }
                self.total = folders.count
            }
            for (i, folder) in folders.enumerated() {
                let stillWanted = DispatchQueue.main.sync { [weak self] () -> Bool in
                    guard let self, self.generation == gen else { return false }
                    self.currentFolder = folder.lastPathComponent
                    self.done = i
                    return true
                }
                guard stillWanted else { return }
                guard let bytes = Self.measure(folder, holder: running), bytes > 0 else { continue }
                let entry = Entry(path: folder.path, name: folder.lastPathComponent, bytes: bytes)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == gen else { return }
                    self.staging = (self.staging + [entry]).sorted { $0.bytes > $1.bytes }
                    if self.streaming { self.entries = self.staging }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen else { return }
                self.entries = self.staging
                self.complete = true
                self.scanning = false
                self.currentFolder = nil
                self.finishedAt = Date()
                self.save()
            }
        }
    }

    /// The line under the folder list. Says what is happening while a scan
    /// runs, what the list is when it is done, and what to do when it found
    /// nothing, so the line never sits on a finished label over a part-way list.
    nonisolated static func statusText(scanning: Bool, folder: String?, done: Int, total: Int,
                                       hasEntries: Bool, complete: Bool) -> String {
        if scanning {
            guard let folder else { return "Reading your home folder" }
            return total > 0 ? "Reading ~/\(folder), \(min(done + 1, total)) of \(total)"
                             : "Reading ~/\(folder)"
        }
        if !complete {
            return hasEntries ? "Stopped early. Reopen Storage to read the rest" : "Not measured yet"
        }
        if !hasEntries { return "No folders could be read. Reopen Storage to retry" }
        return "Largest folders in your home"
    }

    /// A second line under the status, for what to do or how long to wait.
    /// Each line stays on one row: wrapped text in the panel makes its measured
    /// minimum height tall and the window then grows to match.
    nonisolated static func statusDetail(scanning: Bool, slow: Bool,
                                         hasEntries: Bool, complete: Bool) -> String? {
        if scanning { return slow ? "Can take a few minutes" : nil }
        if complete && !hasEntries { return "Allow sys-monitor in Settings > Files and Folders" }
        return nil
    }

    /// Stop a scan in progress. What it found so far is kept on screen, marked
    /// as partial, and the next request starts again from the beginning.
    func cancel() {
        guard scanning else { return }
        generation += 1
        scanning = false
        currentFolder = nil
        slow = false
        // A first scan stopped part-way keeps what it found, marked partial.
        // A re-scan stopped part-way keeps the complete list it was replacing.
        running.terminate()
    }

    /// The home directory's own folders, hidden ones included, since caches
    /// and package stores live in dot-folders. Symlinks are skipped so a
    /// linked volume is not counted as part of home.
    nonisolated static func topLevelFolders(of home: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let children = (try? FileManager.default.contentsOfDirectory(
            at: home, includingPropertiesForKeys: keys, options: [])) ?? []
        let folders = children.filter { url in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return v?.isDirectory == true && v?.isSymbolicLink != true
        }
        // macOS stops the scan to ask before letting an app into these, so they
        // come last and an unanswered question holds up nothing else.
        let asks: Set<String> = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures"]
        return folders.filter { !asks.contains($0.lastPathComponent) } + folders.filter { asks.contains($0.lastPathComponent) }
    }

    /// Bytes a folder occupies on disk, or nil if it could not be measured.
    nonisolated static func measure(_ folder: URL, holder: RunningProcess) -> UInt64? {
        let du = Process()
        du.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        // -k reports kilobytes; -x stays on this volume.
        du.arguments = ["-skx", folder.path]
        let out = Pipe()
        du.standardOutput = out
        du.standardError = FileHandle.nullDevice
        do { try du.run() } catch { return nil }
        holder.set(du)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        du.waitUntilExit()
        holder.set(nil)
        // du exits non-zero when it could not read part of a folder but still
        // prints what it measured, so the output decides, not the status.
        return parse(String(data: data, encoding: .utf8) ?? "")
    }

    /// Read the size from one line of `du -sk` output: kilobytes, a tab, the path.
    nonisolated static func parse(_ line: String) -> UInt64? {
        guard let first = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).first,
              let kb = UInt64(first) else { return nil }
        return kb * 1024
    }
}

/// Holds the `du` process a scan is waiting on, so a cancel from the main
/// thread can stop it.
final class RunningProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    var isRunning: Bool { lock.withLock { process?.isRunning == true } }

    func set(_ p: Process?) {
        lock.lock(); process = p; lock.unlock()
    }

    func terminate() {
        lock.lock(); let p = process; lock.unlock()
        if p?.isRunning == true { p?.terminate() }
    }
}
