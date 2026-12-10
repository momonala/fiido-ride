import Foundation

/// Time between two stats readings while moving, at the first reading's level and speed.
public struct MovingStretch: Equatable, Sendable {
    public let level: AssistLevel
    public let speedKmh: Double
    public let seconds: Double

    /// `samples` in time order. A longer gap between readings, when the bike went quiet, counts as `longestGapSeconds`.
    public static func stretches(_ samples: [(time: Date, speedKmh: Double, level: AssistLevel?)]) -> [MovingStretch] {
        zip(samples, samples.dropFirst()).compactMap { previous, next in
            guard previous.speedKmh > 0, let level = previous.level else { return nil }
            return MovingStretch(level: level, speedKmh: previous.speedKmh,
                                 seconds: min(next.time.timeIntervalSince(previous.time), longestGapSeconds))
        }
    }

    public static func secondsByLevel(_ stretches: [MovingStretch]) -> [AssistLevel: Double] {
        stretches.reduce(into: [:]) { $0[$1.level, default: 0] += $1.seconds }
    }

    private static let longestGapSeconds = 10.0
}
