import Foundation
import Synchronization

/// Launches a process unless its task was cancelled, and stops it when it is.
/// `Process.terminate()` on a process that hasn't been launched throws an Objective-C exception, which aborts the app:
/// a cancellation that comes before the launch must only stop it from starting.
final class ProcessLauncher: Sendable {
    private struct State {
        var process: Process?
        var cancelled = false
    }
    private let state = Mutex(State())

    /// Runs `process`, or throws `CancellationError` if `cancel()` came first.
    func launch(_ process: Process) throws {
        try state.withLock { state in
            guard !state.cancelled else { throw CancellationError() }
            try process.run()
            state.process = process
        }
    }

    func cancel() {
        state.withLock { state in
            state.cancelled = true
            if let process = state.process, process.isRunning { process.terminate() }
        }
    }
}
