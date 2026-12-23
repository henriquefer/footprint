import FootprintCore
import Foundation
import Observation

/// Runs one cancellable search and publishes its progress and result.
@MainActor
@Observable
final class ScanTask<Output: Sendable> {
    enum State {
        case idle
        /// The fraction that is complete, from 0 to 1.
        case running(Double)
        case finished
        case failed(String)
    }

    typealias Progress = @Sendable (_ completed: Int, _ total: Int) -> Void

    private(set) var state = State.idle
    private(set) var output: Output?
    /// The start of the search that gave the output.
    private(set) var date: Date?

    @ObservationIgnored private var task: Task<Void, Never>?
    /// The search can have read an item before the app deleted it.
    @ObservationIgnored private var removedDuringRun: [(paths: Set<String>, remove: Removal)] = []

    typealias Removal = (_ paths: Set<String>, _ output: inout Output) -> Void

    var isRunning: Bool {
        if case .running = state { return true }
        return false
    }

    func start(_ work: @escaping @Sendable (@escaping Progress) async throws -> Output) {
        guard !isRunning else { return }
        let previousState = state
        let start = Date.now
        state = .running(0)
        removedDuringRun = []
        task = Task {
            do {
                var result = try await work { [weak self] completed, total in
                    Task { @MainActor in self?.update(completed, total) }
                }
                for (paths, remove) in removedDuringRun {
                    // An app can already have made the item again.
                    remove(paths.filter { !PathTools.exists($0) }, &result)
                }
                output = result
                date = start
                state = .finished
            } catch is CancellationError {
                state = previousState
            } catch {
                state = .failed(error.localizedDescription)
            }
            task = nil
        }
    }

    func stop() {
        task?.cancel()
    }

    /// Removes items from the output, and also from the output of a search that still runs.
    func remove(_ paths: Set<String>, using remove: @escaping Removal) {
        if isRunning { removedDuringRun.append((paths, remove)) }
        if var current = output {
            remove(paths, &current)
            output = current
        }
    }

    private func update(_ completed: Int, _ total: Int) {
        // Updates can arrive late or out of order.
        guard case .running(let current) = state, total > 0 else { return }
        state = .running(max(current, min(1, Double(completed) / Double(total))))
    }
}
