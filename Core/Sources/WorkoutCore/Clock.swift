import Foundation

/// Where the engine reads the time. The app passes `SystemClock`; tests pass `ManualClock`.
public protocol WorkoutClock: Sendable {
    var now: Date { get }
}

/// The device's wall clock. This is the only place `WorkoutCore` reads the real time.
public struct SystemClock: WorkoutClock {
    public init() {}

    public var now: Date { Date() }
}

/// A clock that only moves when told to, for tests of the engine and of anything built on it.
///
/// `@unchecked Sendable`: the one mutable value is read and written only while `lock` is held. Foundation's
/// `NSLock` is used because `WorkoutCore` imports Foundation only.
public final class ManualClock: WorkoutClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    public init(_ start: Date = Date(timeIntervalSinceReferenceDate: 0)) {
        self.current = start
    }

    public var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func set(_ date: Date) {
        lock.lock()
        defer { lock.unlock() }
        current = date
    }

    public func advance(by seconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        current = current.addingTimeInterval(seconds)
    }
}
