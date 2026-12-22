import Foundation

/// Runs one of the system's own commands and waits for what it prints, but
/// never past a limit. Never called on the main thread.
///
/// A command that hangs would otherwise stop whoever asked: for `ps` that is
/// the queue every reading comes from.
enum Command {
    struct Answer { let status: Int32, out: Data, err: Data
        var text: String { String(decoding: out, as: UTF8.self) }
    }

    /// Nil when it could not start or did not finish in time.
    static func run(_ path: String, _ args: [String], limit: TimeInterval) -> Answer? {
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        // The limit covers its end as well as its words: it may close both and stay.
        let said = Said(), work = DispatchGroup()
        work.enter()
        p.terminationHandler = { _ in work.leave() }
        guard (try? p.run()) != nil else { work.leave(); return nil }
        // Both are read while it runs: a full pipe would hold it for good.
        for (pipe, isError) in [(out, false), (err, true)] {
            DispatchQueue.global(qos: .userInitiated).async(group: work) {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if isError { said.err = data } else { said.out = data }
            }
        }
        guard work.wait(timeout: .now() + limit) == .success else {
            if p.isRunning { p.terminate() }
            // Only while it is still ours: a number that has ended can be given out again.
            if work.wait(timeout: .now() + 0.5) != .success, p.isRunning { kill(p.processIdentifier, SIGKILL) }
            return nil
        }
        return Answer(status: p.terminationStatus, out: said.out, err: said.err)
    }

    /// Each half is written by one reader, and read after both have ended.
    private final class Said: @unchecked Sendable { var out = Data(), err = Data() }
}
