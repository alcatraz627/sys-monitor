import Darwin
import Foundation

/// What a process is, in words a person can use.
///
/// The system names a process after its program file, so a busy Mac shows
/// seventy rows called "node" and a dozen called "claude". The name that helps
/// is one step further in: the script node is running, the project it runs in,
/// the job a background service does.
public struct ProcessIdentity: Sendable, Equatable {
    /// The row's name: "server.js", "Chrome tab", "Spotlight".
    public var title: String
    /// What it is doing or where it belongs: "node in versable-builder".
    public var detail: String?
    /// The app or job it counts towards when usage is added up.
    public var owner: String
    /// An SF Symbol for a process that has no app icon.
    public var symbol: String
    /// The repository it works in, or the one the process that started it
    /// works in. Nil for an app that belongs to no project.
    public var project: String?

    public init(_ title: String, detail: String? = nil, owner: String? = nil,
                symbol: String = "gearshape", project: String? = nil) {
        self.project = project
        self.title = title
        self.detail = detail
        self.owner = owner ?? title
        self.symbol = symbol
    }
}

/// Turns a process's program path and arguments into a `ProcessIdentity`.
///
/// Arguments can hold passwords and whole prompts. Only the parts named here
/// (a script's file name, a project folder, a short label) are ever kept.
public enum ProcessNaming {

    /// The facts the rules read. Everything but the name may be missing: the
    /// system does not show another user's arguments.
    public struct Facts: Sendable {
        public var name: String
        public var path: String?
        public var args: [String]
        /// The folder of the project the process works in, already reduced to
        /// its name.
        public var project: String?
        public init(name: String, path: String? = nil, args: [String] = [], project: String? = nil) {
            self.name = name; self.path = path; self.args = args; self.project = project
        }
    }

    public static func identify(_ f: Facts) -> ProcessIdentity {
        let program = programName(f)
        if let id = agent(program, f) { return id }
        if let id = browser(f) { return id }
        if let id = emulatorOrJVM(program, f) { return id }
        if let id = buildTool(program, f) { return id }
        if let id = interpreter(program, f) { return id }
        if let id = shell(program, f) { return id }
        if let known = SystemProcesses.known[program] ?? SystemProcesses.known[f.name] {
            return ProcessIdentity(known.title, detail: known.job, owner: known.title, symbol: "apple.logo")
        }
        if let id = appBundle(f) { return id }
        if let path = f.path, isSystem(path) {
            return ProcessIdentity(program, detail: systemDetail(path), owner: "macOS", symbol: "apple.logo")
        }
        return ProcessIdentity(program, detail: f.project, symbol: "terminal")
    }

    // MARK: - Rules, most specific first

    /// Coding agents. A session started with a name carries it.
    private static func agent(_ program: String, _ f: Facts) -> ProcessIdentity? {
        if program == "claude" || program.hasPrefix("claude ") || f.name == "claude" {
            if f.args.contains("bg-spare") || program.contains("bg-") {
                return ProcessIdentity("Claude Code, standing by", owner: "Claude Code", symbol: "sparkles")
            }
            if f.args.contains("stream-json") || f.args.contains("--print") || f.args.contains("-p") {
                return ProcessIdentity("Claude Code, run by a script", detail: f.project,
                                       owner: "Claude Code", symbol: "sparkles")
            }
            if let label = value(after: ["-n", "--name"], in: f.args), label.count <= 40 {
                return ProcessIdentity("Claude: \(label)", detail: f.project, owner: "Claude Code", symbol: "sparkles")
            }
            return ProcessIdentity("Claude Code", detail: f.project, symbol: "sparkles")
        }
        if program == "codex" {
            return ProcessIdentity("Codex", detail: f.project, symbol: "sparkles")
        }
        return nil
    }

    /// Chrome and everything built on it start one process per job, all with
    /// the same name; the job is in the `--type` argument.
    private static func browser(_ f: Facts) -> ProcessIdentity? {
        guard let path = f.path else { return nil }
        let isTest = path.contains("ms-playwright") || path.contains("puppeteer")
            || path.contains("chrome-headless-shell")
        let app = isTest ? "Test browser" : (outerApp(path) ?? "")
        guard !app.isEmpty else { return nil }
        guard let type = f.args.first(where: { $0.hasPrefix("--type=") })?.dropFirst(7) else {
            return isTest ? ProcessIdentity(app, detail: "Playwright", symbol: "globe") : nil
        }
        let isBrowser = isTest || ["Google Chrome", "Chromium", "Brave Browser", "Microsoft Edge", "Arc"].contains(app)
        let job: String
        switch type {
        case "renderer":         job = isBrowser ? "one tab or extension" : "its window"
        case "gpu-process":      job = "drawing"
        case "utility":          job = "network, sound or storage"
        case "crashpad-handler": job = "crash reports"
        default:                 job = String(type.prefix(24))
        }
        let short = app == "Google Chrome" ? "Chrome" : app
        return ProcessIdentity(type == "renderer" && isBrowser ? "\(short) tab" : short,
                               detail: job, owner: app, symbol: "globe")
    }

    private static func emulatorOrJVM(_ program: String, _ f: Facts) -> ProcessIdentity? {
        if program.hasPrefix("qemu-system") {
            return ProcessIdentity("Android emulator", detail: value(after: ["-avd"], in: f.args),
                                   symbol: "iphone")
        }
        guard program == "java" else { return nil }
        if f.args.contains(where: { $0.contains("GradleDaemon") || $0.contains("gradle") }) {
            return ProcessIdentity("Gradle", detail: "Android build", symbol: "hammer")
        }
        if let jar = value(after: ["-jar"], in: f.args) {
            return ProcessIdentity(base(jar), detail: "Java", symbol: "cup.and.saucer")
        }
        return ProcessIdentity("Java", detail: f.project, symbol: "cup.and.saucer")
    }

    private static let compilers: [String: String] = [
        "swift-frontend": "Swift compiler", "swift-driver": "Swift compiler", "swiftc": "Swift compiler",
        "swift-build": "Swift build", "rustc": "Rust compiler", "cargo": "Rust build",
        "clang": "C compiler", "clang++": "C++ compiler", "ld": "Linker", "cc1": "C compiler",
        "tsc": "TypeScript check", "esbuild": "esbuild", "git": "git", "rg": "Text search", "fd": "File search",
    ]

    private static func buildTool(_ program: String, _ f: Facts) -> ProcessIdentity? {
        guard let title = compilers[program] else { return nil }
        var detail = f.project
        if program == "rustc", let crate = value(after: ["--crate-name"], in: f.args) { detail = crate }
        // "-c name=value" and "-C folder" come before the verb, and a value can be a password.
        let given = zip(f.args, f.args.dropFirst()).filter { !["-c", "-C"].contains($0.0) }.map(\.1)
        if program == "git", let verb = given.first(where: { !$0.hasPrefix("-") }), verb.allSatisfy({ $0.isLetter || $0 == "-" }) {
            return ProcessIdentity("git \(verb.prefix(16))", detail: f.project, owner: "git", symbol: "arrow.triangle.branch")
        }
        return ProcessIdentity(title, detail: detail, symbol: "hammer")
    }

    /// node, python and friends run somebody else's script; name the script.
    private static func interpreter(_ program: String, _ f: Facts) -> ProcessIdentity? {
        // npm renames itself to "npm exec <package>", all in one word.
        let title = f.args.first ?? program
        if title.hasPrefix("npm exec ") || program.hasPrefix("npm exec ") {
            let line = title.hasPrefix("npm exec ") ? title : program
            let package = line.dropFirst(9).split(separator: " ").first.map(String.init) ?? "npm"
            return tool(package, runner: "npm", f)
        }
        if title.hasPrefix("next-server") { return ProcessIdentity("Next.js server", detail: f.project, symbol: "server.rack") }

        let lower = program.lowercased()
        let language: String
        switch true {
        case lower == "node":            language = "node"
        case lower == "bun":             language = "bun"
        case lower == "deno":            language = "deno"
        case lower.hasPrefix("python"):  language = "python"
        case lower == "ruby":            language = "ruby"
        case lower == "perl":            language = "perl"
        case lower == "osascript":       return ProcessIdentity("AppleScript", detail: f.project, symbol: "applescript")
        default: return nil
        }
        switch asked(language, f.args) {
        case .code:
            return ProcessIdentity(language, detail: f.project ?? "inline code", symbol: "curlybraces")
        case .module(let name):
            return ProcessIdentity(name, detail: place(language, f.project), symbol: "curlybraces")
        case .script(let script):
            if base(script) == "next" { return ProcessIdentity("Next.js server", detail: f.project, symbol: "server.rack") }
            return tool(base(script), runner: language, f)
        }
    }

    /// What an interpreter was told to run. Code stands for everything that is
    /// not a file or a module: it is never named, because it can hold anything.
    enum Asked: Equatable { case script(String), module(String), code }

    /// Reads as far as the first thing to run. Whatever follows belongs to the
    /// script, a password or a message included, and is not looked at.
    static func asked(_ language: String, _ args: [String]) -> Asked {
        var rest = args.dropFirst(), mayHaveVerb = language == "bun" || language == "deno"
        while let a = rest.popFirst() {
            guard a.hasPrefix("-"), a.count > 1 else {
                if mayHaveVerb, ["run", "x", "test", "serve"].contains(a) { mayHaveVerb = false; continue }
                return looksLikeFile(a) ? .script(a) : .code
            }
            switch option(a, language) {
            case .code: return .code
            case .takesValue: _ = rest.popFirst()
            case .alone: break
            case .module(let attached):
                let name = attached.isEmpty ? rest.popFirst() ?? "" : attached
                return !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || "._-".contains($0) } ? .module(name) : .code
            }
        }
        return .code
    }

    private enum Option { case code, module(String), takesValue, alone }

    /// One option of an interpreter. The short ones can be run together, as in
    /// "-lane", and the last of them may take what follows.
    private static func option(_ a: String, _ language: String) -> Option {
        guard ["python", "ruby", "perl"].contains(language) else {
            if ["-e", "-p", "-pe", "--eval", "--print"].contains(a) || a.hasPrefix("--eval=") || a.hasPrefix("--print=") { return .code }
            let values = ["-r", "--require", "--import", "--loader", "--experimental-loader", "-C", "--conditions", "--env-file", "--preload", "--cwd", "--config"]
            return values.contains(a) || (a == "-c" && language != "node") ? .takesValue : .alone
        }
        guard !a.hasPrefix("--") else { return .alone }
        var letters = a.dropFirst()
        while let letter = letters.popFirst() {
            switch (language, letter) {
            case ("python", "c"): return .code
            case ("python", "m"): return .module(String(letters))
            case ("python", "W"), ("python", "X"): return letters.isEmpty ? .takesValue : .alone
            case ("python", _): break
            case (_, "e"), (_, "E"): return .code
            case (_, "I"), (_, "C"), (_, "r"), (_, "M"), (_, "m"): return letters.isEmpty ? .takesValue : .alone
            case (_, "i"), (_, "F"), (_, "x"): return .alone
            default: break
            }
        }
        return .alone
    }

    /// Helper servers that coding agents start are named for what they reach.
    private static func tool(_ raw: String, runner: String, _ f: Facts) -> ProcessIdentity {
        var name = raw
        // "@playwright/mcp@latest" is the package "playwright/mcp".
        if name.hasPrefix("@") { name.removeFirst() }
        if let at = name.lastIndex(of: "@") { name = String(name[..<at]) }
        if name.lowercased().contains("mcp") || name.contains("modelcontextprotocol") {
            let what = name.replacingOccurrences(of: "modelcontextprotocol/server-", with: "")
                .replacingOccurrences(of: "mcp-server-", with: "")
                .replacingOccurrences(of: "/mcp", with: "")
                .replacingOccurrences(of: "-mcp", with: "")
            return ProcessIdentity("\(what) tools", detail: "an agent's helper", owner: "Agent helpers",
                                   symbol: "wrench.and.screwdriver")
        }
        return ProcessIdentity(name, detail: place(runner, f.project), symbol: "curlybraces")
    }

    private static func shell(_ program: String, _ f: Facts) -> ProcessIdentity? {
        guard ["zsh", "bash", "sh", "fish", "login", "sleep", "tmux"].contains(program) else { return nil }
        if program == "sleep" || program == "login" {
            return ProcessIdentity(program, detail: "waiting", owner: "Shells", symbol: "terminal")
        }
        // "-lc" is "-c" as well.
        let inline = f.args.contains("-c") || f.args.dropFirst().prefix { $0.hasPrefix("-") }.contains { !$0.hasPrefix("--") && $0.contains("c") }
        if let script = f.args.dropFirst().first(where: { !$0.hasPrefix("-") }), looksLikeFile(script), !inline {
            return ProcessIdentity(base(script), detail: place(program, f.project), symbol: "terminal")
        }
        return ProcessIdentity(program, detail: inline ? "running a command" : (f.project ?? "terminal"),
                               owner: "Shells", symbol: "terminal")
    }

    /// An app, or a helper that lives inside one.
    private static func appBundle(_ f: Facts) -> ProcessIdentity? {
        guard let path = f.path, let app = outerApp(path) else { return nil }
        let program = base(path)
        let own = path.hasSuffix("/\(app).app/Contents/MacOS/\(program)")
        return ProcessIdentity(app, detail: own ? nil : helperName(program, app: app), symbol: "app")
    }

    // MARK: - Small parts

    /// The program's own file name, or the name the system gave when the path
    /// is hidden or says only a version number.
    static func programName(_ f: Facts) -> String {
        guard let path = f.path else { return f.name }
        let b = base(path)
        if !isVersionLike(b) { return b }
        // A tool installed as ".../versions/2.1.162" is named by its folder.
        let skip: Set<String> = ["versions", "bin", "share", "lib", "local", "current", "dist", "releases"]
        for part in path.split(separator: "/").dropLast().reversed() {
            let s = String(part)
            if !skip.contains(s.lowercased()), !isVersionLike(s) { return s }
        }
        return f.name
    }

    /// The outermost app a path lies in, without its ".app".
    static func outerApp(_ path: String) -> String? {
        for part in path.split(separator: "/") where part.hasSuffix(".app") {
            return String(part.dropLast(4))
        }
        return nil
    }

    static func isVersionLike(_ s: String) -> Bool {
        var body = Substring(s)
        if body.first == "v" || body.first == "V" { body = body.dropFirst() }
        return !body.isEmpty && body.allSatisfy { $0.isNumber || $0 == "." }
    }

    private static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/libexec/", "/usr/sbin/", "/usr/bin/", "/sbin/", "/bin/", "/Library/Apple/"]
            .contains { path.hasPrefix($0) }
    }

    /// Which part of macOS a service belongs to, read from its framework.
    private static func systemDetail(_ path: String) -> String {
        for part in path.split(separator: "/") where part.hasSuffix(".framework") {
            return "macOS, \(part.dropLast(10))"
        }
        return "part of macOS"
    }

    private static func helperName(_ program: String, app: String) -> String {
        let rest = program.replacingOccurrences(of: app, with: "").trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? "helper" : String(rest.prefix(32))
    }

    private static func place(_ runner: String, _ project: String?) -> String {
        project.map { "\(runner) in \($0)" } ?? runner
    }

    /// A path, and not code or an address: those have quotes, brackets or a query.
    private static func looksLikeFile(_ s: String) -> Bool {
        s.count < 400 && (s.contains("/") || s.contains(".")) && !s.contains { $0.isWhitespace || "?=&'\"`;(){}<>$".contains($0) }
    }

    private static func base(_ path: String) -> String {
        let b = (path as NSString).lastPathComponent
        // An entry point called index.js says nothing; its folder does.
        if ["index.js", "main.js", "cli.js", "__main__.py", "index.mjs", "cli.mjs"].contains(b) {
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            if !parent.isEmpty, !["dist", "src", "bin", "lib", "build", "."].contains(parent) { return "\(parent)/\(b)" }
        }
        return b
    }

    private static func value(after flags: [String], in args: [String]) -> String? {
        guard let i = args.firstIndex(where: flags.contains), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
}

/// Reads the facts `ProcessNaming` needs and remembers the answer, since a
/// process's identity does not change while it lives. Used from one thread at
/// a time: the panel has its own and the history has its own.
final class ProcessNamer {
    private var known: [Int32: (name: String, id: ProcessIdentity)] = [:]
    private var projects: [String: Project?] = [:]

    /// A repository. A second checkout of it counts towards the same one and
    /// says which it is.
    struct Project { var name: String; var shown: String }

    /// `name` is part of the key because a process number is reused once its
    /// process ends.
    func identity(pid: Int32, name: String) -> ProcessIdentity {
        if let k = known[pid], k.name == name { return k.id }
        let own = Self.workingFolder(of: pid).flatMap(project(for:)), args = Self.arguments(of: pid)
        var id = ProcessNaming.identify(.init(
            name: name,
            path: Self.path(ProcessIntrospection.executablePath(for: pid), args),
            args: args,
            project: own?.shown))
        id.project = own?.name ?? inherited(by: pid, depth: 0)
            // A service started from nowhere still runs somebody's script.
            ?? args.dropFirst().prefix(3).first { $0.hasPrefix("/") && !$0.contains(" ") }
                .flatMap { project(for: ($0 as NSString).deletingLastPathComponent)?.name }
        known[pid] = (name, id)
        return id
    }

    /// The project of the nearest process above this one that has one: a
    /// helper that runs from the home folder still works for the session that
    /// started it. An app is started by macOS, so it has none above it.
    private func inherited(by pid: Int32, depth: Int) -> String? {
        guard depth < 12, let up = ProcessIntrospection.parent(of: pid), up > 1 else { return nil }
        if let k = known[up] { return k.id.project }
        return Self.workingFolder(of: up).flatMap(project(for:))?.name ?? inherited(by: up, depth: depth + 1)
    }

    func forget(except live: Set<Int32>) {
        known = known.filter { live.contains($0.key) }
        if projects.count > 400 { projects.removeAll() }
    }

    /// The repository a folder belongs to, by name, or nil outside one.
    private func project(for folder: String) -> Project? {
        if let cached = projects[folder] { return cached }
        let home = NSHomeDirectory()
        var dir = folder
        var found: Project?
        while dir.count > 1, dir != home {
            if access(dir + "/.git", F_OK) == 0 {
                let here = (dir as NSString).lastPathComponent
                // A folder in the main checkout, a one-line file in another.
                let link = (try? String(contentsOfFile: dir + "/.git", encoding: .utf8)).flatMap(Self.mainCheckout)
                let name = link ?? here
                found = Project(name: name, shown: here.hasPrefix(name) ? here : "\(name)/\(here)")
                break
            }
            dir = (dir as NSString).deletingLastPathComponent
        }
        projects[folder] = found
        return found
    }

    /// Where a process's program is, as a person would find it. Chrome runs from
    /// a hidden copy of itself so that an update cannot disturb it, and an app
    /// replaced while it runs has no path; both still say what they were started as.
    static func programPath(of pid: Int32) -> String? {
        let real = ProcessIntrospection.executablePath(for: pid)
        return real == nil || isHiddenCopy(real!) ? path(real, arguments(of: pid)) : real
    }

    static func path(_ real: String?, _ args: [String]) -> String? {
        guard real.map(isHiddenCopy) ?? true, let first = args.first, first.hasPrefix("/") else { return real }
        return first
    }

    private static func isHiddenCopy(_ path: String) -> Bool { path.contains(".code_sign_clone/") }

    /// The repository a second checkout belongs to, from "gitdir:
    /// /x/repo/.git/worktrees/name". Nil for anything else, a submodule included.
    static func mainCheckout(_ gitFile: String) -> String? {
        guard gitFile.hasPrefix("gitdir: /"), let cut = gitFile.range(of: "/.git/worktrees/") else { return nil }
        return (String(gitFile[gitFile.index(gitFile.startIndex, offsetBy: 8)..<cut.lowerBound]) as NSString).lastPathComponent
    }

    /// A process's arguments, the program first. Empty for a process owned by
    /// someone else. Never logged or stored whole.
    static func arguments(of pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        return parseArguments(buf[..<size])
    }

    /// The kernel's layout: a count, the program's path, padding, then each
    /// argument ended by a zero byte. The environment follows and is not read.
    static func parseArguments(_ raw: ArraySlice<UInt8>) -> [String] {
        let b = Array(raw)
        guard b.count > 4 else { return [] }
        let argc = Int(b[0]) | Int(b[1]) << 8 | Int(b[2]) << 16 | Int(b[3]) << 24
        var i = 4
        while i < b.count, b[i] != 0 { i += 1 }
        while i < b.count, b[i] == 0 { i += 1 }
        var out: [String] = []
        while out.count < min(argc, 64), i < b.count {
            var j = i
            while j < b.count, b[j] != 0 { j += 1 }
            // A prompt passed on the command line can be megabytes long.
            out.append(String(decoding: b[i..<min(j, i + 600)], as: UTF8.self))
            i = j + 1
        }
        return out
    }

    static func workingFolder(of pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let folder = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return folder.isEmpty || folder == "/" ? nil : folder
    }
}
