import Foundation

/// Where the engine reads the time. The app passes `SystemClock`; tests pass `ManualClock`.
public protocol WorkoutClock: Sendable {
    var now: Date { get }
}

/// The device's wall clock. `WorkoutCore` reads the real time only here and in `AnchoredClock`.
public struct SystemClock: WorkoutClock {
    public init() {}

    public var now: Date { Date() }
}

/// The wall clock, read once, then moved forward by a monotonic clock.
///
/// The player uses this, so that changing the phone's date, time or time zone during a workout moves
/// nothing: `now` is the wall time at creation plus the time that has really passed since. The monotonic
/// clock is `ContinuousClock`, which keeps counting while the phone sleeps. Make one per workout run.
public struct AnchoredClock: WorkoutClock {
    private let wallAtAnchor: Date
    private let anchor: ContinuousClock.Instant
    private let monotonic: @Sendable () -> ContinuousClock.Instant

    /// - Parameters:
    ///   - wall: the wall time now. Read once, here.
    ///   - monotonic: the monotonic reading. Tests pass their own.
    public init(
        wall: Date = Date(),
        monotonic: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.wallAtAnchor = wall
        self.monotonic = monotonic
        self.anchor = monotonic()
    }

    public var now: Date {
        let elapsed = anchor.duration(to: monotonic()).components
        return wallAtAnchor.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
    }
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
