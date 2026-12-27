import Darwin
import Foundation

/// A single invocation. The CLI can block; the GUI runs the same wait on a GCD worker.
public final class MediaProcess: @unchecked Sendable {
    public struct Output: Sendable {
        public let status: Int32
        public let data: Data
        public let diagnostics: String
    }

    public enum Failure: Error { case timedOut, outputTooLarge }

    private let process = Process()
    private let finished = DispatchSemaphore(value: 0)
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var cancelled = false

    public init(executable: URL, arguments: [String], timeout: TimeInterval) {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        self.timeout = timeout
    }

    public func run() async throws -> Output {
        try Task.checkCancellation()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Output, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try self.runBlocking() })
                }
            }
        } onCancel: {
            self.lock.withLock { self.cancelled = true }
            self.finished.signal()
        }
        try Task.checkCancellation()
        return result
    }

    public func runBlocking() throws -> Output {
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { [finished] _ in finished.signal() }
        guard !lock.withLock({ cancelled }) else { throw CancellationError() }
        try process.run()

        // Drain both streams concurrently so a full diagnostics pipe cannot stall a frame.
        let output = Capture(stdout, limit: 256 * 1024 * 1024)
        let diagnostics = Capture(stderr, limit: 64 * 1024)
        let expired = finished.wait(timeout: .now() + timeout) == .timedOut
        let stopped = lock.withLock { cancelled }
        if expired || stopped {
            if process.isRunning {
                process.terminate()
                _ = finished.wait(timeout: .now() + 1)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            process.waitUntilExit()
            if stopped { throw CancellationError() }
            throw Failure.timedOut
        }
        let bytes = try output.result()
        let message = try diagnostics.result(allowTruncation: true)
        return Output(status: process.terminationStatus, data: bytes, diagnostics: String(decoding: message, as: UTF8.self))
    }

    private final class Capture: @unchecked Sendable {
        private let done = DispatchGroup()
        private var bytes = Data()
        private var truncated = false
        private var failure: Error?

        init(_ pipe: Pipe, limit: Int) {
            DispatchQueue.global(qos: .userInitiated).async(group: done) { [self] in
                let handle = pipe.fileHandleForReading
                defer { try? handle.close() }
                do {
                    while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
                        let space = limit - bytes.count
                        if chunk.count > space { truncated = true }
                        bytes.append(chunk.prefix(space))
                    }
                } catch {
                    failure = error
                }
            }
        }

        func result(allowTruncation: Bool = false) throws -> Data {
            done.wait()
            if let failure { throw failure }
            if truncated && !allowTruncation { throw Failure.outputTooLarge }
            return bytes
        }
    }
}
