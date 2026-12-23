import Foundation
import XCTest

@testable import FootprintCore

final class CommandRunnerTests: XCTestCase {
    private func shell(_ script: String, timeout: Duration = .seconds(30)) async throws -> CommandResult {
        try await CommandRunner.run("/bin/sh", ["-c", script], timeout: timeout)
    }

    func testReturnsOutputErrorOutputAndExitCode() async throws {
        let result = try await shell("printf out; printf problem >&2; exit 3")
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(String(decoding: result.output, as: UTF8.self), "out")
        XCTAssertEqual(result.errorOutput, "problem")
    }

    func testArgumentsAreNotReadByAShell() async throws {
        let result = try await CommandRunner.run("/bin/echo", ["$HOME; exit 1"])
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(String(decoding: result.output, as: UTF8.self), "$HOME; exit 1\n")
    }

    func testLargeOutputOnBothStreams() async throws {
        // Fills the second pipe while the first is still open, which deadlocks a serial reader.
        let result = try await shell(
            "head -c 3000000 /dev/zero >&2; head -c 2000000 /dev/zero; head -c 1000000 /dev/zero >&2")
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(result.output.count, 2_000_000)
        XCTAssertEqual(result.errorOutput.utf8.count, 4_000_000)
    }

    func testSignalIsNotMistakenForAnExitCode() async throws {
        let result = try await shell("kill -KILL $$")
        XCTAssertEqual(result.status, 128 + 9)
    }

    func testDoesNotWaitForAChildThatKeepsThePipeOpen() async throws {
        #if os(Linux)
        throw XCTSkip("Foundation on Linux sees the exit only after every child has ended.")
        #endif
        let start = ContinuousClock.now
        let result = try await shell("sleep 20 & printf done")
        XCTAssertEqual(String(decoding: result.output, as: UTF8.self), "done")
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testTimeout() async {
        let start = ContinuousClock.now
        do {
            _ = try await CommandRunner.run("/bin/sleep", ["20"], timeout: .milliseconds(200))
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertEqual(error as? CommandError, .timedOut(executable: "/bin/sleep"))
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testTimeoutStopsAProcessThatIgnoresTheFirstSignal() async {
        let start = ContinuousClock.now
        do {
            _ = try await shell("trap '' TERM; while :; do sleep 0.1; done", timeout: .milliseconds(200))
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertEqual(error as? CommandError, .timedOut(executable: "/bin/sh"))
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testCancellationTerminatesTheProcess() async throws {
        let folder = try TemporaryFolder()
        let started = folder.path + "/started"
        let script = ": > '\(started)'; exec sleep 20"
        let task = Task { try await CommandRunner.run("/bin/sh", ["-c", script]) }
        while !PathTools.exists(started) { try await Task.sleep(for: .milliseconds(20)) }

        let start = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        // The call returns after the process has ended, so a short wait proves that it was stopped.
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10))
    }

    func testMissingExecutable() async {
        do {
            _ = try await CommandRunner.run("/no/such/program", [])
            XCTFail("Expected an error")
        } catch {
            guard case .notStarted(let executable, _)? = error as? CommandError else {
                return XCTFail("\(error)")
            }
            XCTAssertEqual(executable, "/no/such/program")
        }
    }
}
