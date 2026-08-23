import Foundation

/// Runs a subprocess to completion and collects its output.
///
/// Both pipes are drained on background queues while the process runs. Reading them only after
/// termination deadlocks as soon as either stream fills its buffer, which `xcodebuild` does
/// easily.
enum ProcessRunner {

    struct Result: Sendable {
        let terminationStatus: Int32
        let standardOutput: String
        let standardError: String
    }

    static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil
    ) async throws -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        }
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let collector = OutputCollector()
        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { collector.appendOut(data) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if !data.isEmpty { collector.appendErr(data) }
        }

        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { finished in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                // Drain whatever landed between the last callback and termination.
                collector.appendOut(outPipe.fileHandleForReading.availableData)
                collector.appendErr(errPipe.fileHandleForReading.availableData)

                continuation.resume(returning: Result(
                    terminationStatus: finished.terminationStatus,
                    standardOutput: collector.outString,
                    standardError: collector.errString
                ))
            }

            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    /// Thread-safe accumulator for the two pipe callbacks, which fire on separate queues.
    private final class OutputCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data()
        private var err = Data()

        func appendOut(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.lock(); out.append(data); lock.unlock()
        }

        func appendErr(_ data: Data) {
            guard !data.isEmpty else { return }
            lock.lock(); err.append(data); lock.unlock()
        }

        var outString: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: out, as: UTF8.self)
        }

        var errString: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: err, as: UTF8.self)
        }
    }
}
