import Foundation

/// Raised when the work it was given to is no longer wanted. Checked by long drawings between
/// their steps, also on the threads of `DispatchQueue.concurrentPerform`, where `Task.isCancelled`
/// does not reach.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() { lock.withLock { raised = true } }
}

/// Drawings asked for faster than they are made (a slider moving): one at a time, each to its end, then the newest one asked
/// meanwhile. Started again at every request, none would be finished until the requests stop.
@MainActor
final class NewestWaiting {
    private var isWorking = false
    private var waiting: (@MainActor () async -> Void)?

    func run(_ work: @escaping @MainActor () async -> Void) {
        waiting = work
        guard !isWorking else { return }
        isWorking = true
        Task {
            while let next = waiting {
                waiting = nil
                await next()
            }
            isWorking = false
        }
    }
}

enum Background {
    /// Runs `work` off the main actor and returns its result. When the calling task is cancelled
    /// (a view's task replaced by a newer one), the flag given to `work` is raised, so that a
    /// drawing no longer wanted stops at its next check instead of running to the end.
    static func run<T: Sendable>(priority: TaskPriority, _ work: @escaping @Sendable (StopFlag) -> T) async -> T {
        let stop = StopFlag()
        return await withTaskCancellationHandler {
            await Task.detached(priority: priority) { work(stop) }.value
        } onCancel: {
            stop.raise()
        }
    }
}
