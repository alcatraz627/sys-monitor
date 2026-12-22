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
        guard (try? p.run()) != nil else { return nil }
        // Both are read while it runs: a full pipe would hold it for good.
        let said = Said(), reading = DispatchGroup()
        for (pipe, isError) in [(out, false), (err, true)] {
            DispatchQueue.global(qos: .userInitiated).async(group: reading) {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                if isError { said.err = data } else { said.out = data }
            }
        }
        guard reading.wait(timeout: .now() + limit) == .success else {
            p.terminate()
            if reading.wait(timeout: .now() + 0.5) != .success { kill(p.processIdentifier, SIGKILL) }
            return nil
        }
        p.waitUntilExit()
        return Answer(status: p.terminationStatus, out: said.out, err: said.err)
    }

    /// Each half is written by one reader, and read after both have ended.
    private final class Said: @unchecked Sendable { var out = Data(), err = Data() }
}
