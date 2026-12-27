import Foundation

/// A value behind a lock, for the state that is read off the main actor.
///
/// Don't call out of `body`. The swizzled `Bundle` method takes this lock on threads that may
/// already hold a lock of the framework that called it.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func withLock<T>(_ body: (inout Value) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}
