import Foundation

/// A value behind a lock, usable from any thread. It stands in for the standard library's `Mutex`,
/// which needs macOS 15. The lock is not recursive: `body` must not use the same value again.
final class Guarded<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: sending Value) { self.value = value }

    func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
