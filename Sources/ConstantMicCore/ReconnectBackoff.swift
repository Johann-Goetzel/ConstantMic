import Foundation

/// Gentle exponential backoff for Continuity Camera reconnects so we avoid
/// fighting the user or repeatedly triggering connection chimes while the iPhone
/// is unlocked or in use.
public struct ReconnectBackoff: Sendable, Equatable {
    public let schedule: [TimeInterval]
    public private(set) var attemptCount: Int = 0

    public init(schedule: [TimeInterval] = [2.0, 4.0, 8.0, 15.0, 30.0]) {
        self.schedule = schedule.isEmpty ? [5.0] : schedule
    }

    public mutating func nextDelay() -> TimeInterval {
        let index = min(attemptCount, schedule.count - 1)
        let delay = schedule[index]
        attemptCount += 1
        return delay
    }

    public mutating func reset() {
        attemptCount = 0
    }
}
