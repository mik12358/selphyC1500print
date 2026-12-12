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
