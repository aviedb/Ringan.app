import Foundation

nonisolated struct MagickError: LocalizedError {
    /// A short sentence in plain words. This is what the window shows.
    let message: String
    /// What the tool itself printed, when `message` is a plain version of it. Only for Copy details.
    var details: String? = nil
    var errorDescription: String? { message }
}

nonisolated struct ProcessResult {
    let status: Int32
    let stdout: String
    let stderr: String
}

/// Small mutable box so background reader threads can hand data back.
private nonisolated final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Lets a cancelled task end the tool it started, also when the two happen at the same moment.
private nonisolated final class StoppableProcess: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var isStopped = false

    func start(_ process: Process) throws {
        lock.lock()
        defer { lock.unlock() }
        if isStopped { throw CancellationError() }
        try process.run()
        self.process = process
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        isStopped = true
        if let process, process.isRunning { process.terminate() }
    }
}

/// Runs a command-line tool (magick, jpegoptim, pngquant) with an argument ARRAY, never a shell string,
/// so filenames with spaces, quotes or leading dashes can't be misinterpreted.
nonisolated struct MagickRunner {
    let executable: URL
    /// For work nobody is waiting for: runs at low priority, and stops as soon as its task is cancelled.
    var inBackground = false

    /// Tools call helper programs through PATH. A double-clicked Mac app has a minimal PATH,
    /// so we add the Homebrew directories.
    static func processEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin"]
        let existing = (env["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
            .filter { !extra.contains($0) }
        env["PATH"] = (extra + existing).joined(separator: ":")
        return env
    }

    /// Runs the tool and returns its exit status and output. Throws only if it can't be launched.
    func execute(_ arguments: [String]) async throws -> ProcessResult {
        let exe = executable
        let env = MagickRunner.processEnvironment()
        guard inBackground else { return try await launch(exe, arguments, env, StoppableProcess()) }

        let process = StoppableProcess()
        return try await withTaskCancellationHandler {
            try await launch(exe, arguments, env, process)
        } onCancel: {
            process.stop()
        }
    }

    private func launch(_ exe: URL, _ arguments: [String], _ env: [String: String],
                        _ stoppable: StoppableProcess) async throws -> ProcessResult {
        let inBackground = inBackground
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ProcessResult, Error>) in
            DispatchQueue.global(qos: inBackground ? .utility : .userInitiated).async {
                let process = Process()
                if inBackground { process.qualityOfService = .utility }
                process.executableURL = exe
                process.arguments = arguments
                process.environment = env
                process.standardInput = FileHandle.nullDevice

                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe

                do {
                    try stoppable.start(process)
                } catch is CancellationError {
                    continuation.resume(throwing: CancellationError())
                    return
                } catch {
                    continuation.resume(throwing: MagickError(
                        message: "Couldn't start \(exe.lastPathComponent): \(error.localizedDescription)"))
                    return
                }

                // Read both pipes concurrently so a chatty process can't block on a full pipe.
                let outBox = DataBox()
                let errBox = DataBox()
                let group = DispatchGroup()

                group.enter()
                DispatchQueue.global().async {
                    outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                group.enter()
                DispatchQueue.global().async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }

                process.waitUntilExit()
                group.wait()

                let out = String(decoding: outBox.data, as: UTF8.self)
                let err = String(decoding: errBox.data, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continuation.resume(returning: ProcessResult(status: process.terminationStatus, stdout: out, stderr: err))
            }
        }
    }

    /// Returns stdout. Throws `MagickError` (in plain words, with the tool's stderr as its details) when the tool failed.
    @discardableResult
    func run(_ arguments: [String]) async throws -> String {
        let result = try await execute(arguments)
        let tool = executable.lastPathComponent
        // qpdf ends with 3 when it wrote the file but had small faults in the original to repair on the way.
        guard result.status == 0 || (tool == "qpdf" && result.status == 3) else {
            throw MagickError(tool: tool, output: result.stderr, status: result.status)
        }
        return result.stdout
    }
}
