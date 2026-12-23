import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct CommandResult: Sendable {
    /// The exit code. A command that a signal stopped has 128 plus the signal number.
    public let status: Int32
    public let output: Data
    public let errorOutput: String
}

public enum CommandError: LocalizedError, Sendable, Equatable {
    case notStarted(executable: String, reason: String)
    case timedOut(executable: String)

    public var errorDescription: String? {
        switch self {
        case .notStarted(let executable, let reason): "Could not start \(executable): \(reason)"
        case .timedOut(let executable): "\(executable) took too long and was stopped."
        }
    }
}

/// Runs a program without a shell, so no argument is ever read as a command.
public enum CommandRunner {
    public static func run(
        _ executable: String, _ arguments: [String], timeout: Duration = .seconds(30)
    ) async throws -> CommandResult {
        try Task.checkCancellation()
        let cancellation = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // The work blocks, so it must not use a thread of the Swift concurrency pool.
                Thread.detachNewThread {
                    continuation.resume(
                        with: Result {
                            try execute(executable, arguments, timeout: timeout, cancellation: cancellation)
                        })
                }
            }
        } onCancel: {
            cancellation.set()
        }
    }

    private static func execute(
        _ executable: String, _ arguments: [String], timeout: Duration, cancellation: CancellationFlag
    ) throws -> CommandResult {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            throw CommandError.notStarted(executable: executable, reason: error.localizedDescription)
        }
        // The end of the data only arrives when no process holds the write end.
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()

        var streams = [
            PipeReader(descriptor: output.fileHandleForReading.fileDescriptor),
            PipeReader(descriptor: errors.fileHandleForReading.fileDescriptor),
        ]
        let timedOut = supervise(process, &streams, timeout: timeout, cancellation: cancellation)
        process.waitUntilExit()

        if cancellation.isSet { throw CancellationError() }
        if timedOut { throw CommandError.timedOut(executable: executable) }
        let signalled = process.terminationReason == .uncaughtSignal
        return CommandResult(
            status: signalled ? 128 + process.terminationStatus : process.terminationStatus,
            output: streams[0].data,
            errorOutput: String(decoding: streams[1].data, as: UTF8.self))
    }

    /// Reads both pipes until the process ends. Returns `true` when the time limit stopped it.
    private static func supervise(
        _ process: Process, _ streams: inout [PipeReader], timeout: Duration, cancellation: CancellationFlag
    ) -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        var killTime: ContinuousClock.Instant?
        var abandonTime: ContinuousClock.Instant?
        var timedOut = false

        while process.isRunning || streams.contains(where: \.isOpen) {
            let now = clock.now
            if process.isRunning {
                if let time = killTime {
                    if now >= time { kill(process.processIdentifier, SIGKILL) }
                } else if cancellation.isSet || now >= deadline {
                    timedOut = !cancellation.isSet
                    process.terminate()
                    killTime = now.advanced(by: .seconds(1))
                }
            } else if let time = abandonTime {
                // A child of the command can keep a pipe open for ever. Do not wait for it.
                if now >= time { break }
            } else {
                abandonTime = now.advanced(by: .milliseconds(500))
            }
            readAvailable(&streams)
        }
        return timedOut
    }

    /// Waits a short time for data, then reads what is there.
    private static func readAvailable(_ streams: inout [PipeReader]) {
        var descriptors = streams.map {
            // `poll` ignores a negative descriptor.
            pollfd(fd: $0.isOpen ? $0.descriptor : -1, events: Int16(POLLIN), revents: 0)
        }
        guard poll(&descriptors, nfds_t(descriptors.count), 20) > 0 else { return }
        for index in descriptors.indices where descriptors[index].revents != 0 {
            streams[index].readChunk()
        }
    }
}

private struct PipeReader {
    let descriptor: Int32
    var data = Data()
    var isOpen = true

    init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    mutating func readChunk() {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        if count > 0 {
            data.append(contentsOf: buffer[0..<count])
        } else if count == 0 || (errno != EINTR && errno != EAGAIN) {
            isOpen = false
        }
    }
}

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        defer { lock.unlock() }
        value = true
    }
}
