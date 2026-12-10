import Foundation

/// Equivalent full battery cycles: every percent ever discharged, divided by 100.
/// Recorded rides count what they used. Km the app never saw (before the first ride,
/// between rides, since the last one) count at the rides' battery use per assisted km.
/// Km before the first ride use `beforeFirstRidePercentPerKm` instead, when given.
public struct CycleEstimate: Equatable, Sendable {
    public struct Ride: Equatable, Sendable {
        public let end: Date
        public let startOdometerKm: Double
        public let endOdometerKm: Double
        public let batteryUsed: Int
        public let assistKm: AssistKm

        public init(end: Date, startOdometerKm: Double, endOdometerKm: Double, batteryUsed: Int, assistKm: AssistKm) {
            self.end = end
            self.startOdometerKm = startOdometerKm
            self.endOdometerKm = endOdometerKm
            self.batteryUsed = batteryUsed
            self.assistKm = assistKm
        }
    }

    public struct AssistKm: Equatable, Sendable {
        public let ecoKm: Double
        public let normalKm: Double

        public init(ecoKm: Double, normalKm: Double) {
            self.ecoKm = ecoKm
            self.normalKm = normalKm
        }

        /// Each stretch between two readings goes to the level of the first. `samples` in time order.
        public init(_ samples: [(totalKm: Double, level: AssistLevel?)]) {
            var eco = 0.0
            var normal = 0.0
            for (previous, next) in zip(samples, samples.dropFirst()) {
                let km = max(0, next.totalKm - previous.totalKm)
                switch previous.level {
                case .eco?: eco += km
                case .normal?, .sport?, .turbo?, .turboPlus?: normal += km
                case .off?, nil: break
                }
            }
            self.init(ecoKm: eco, normalKm: normal)
        }

        var totalKm: Double { ecoKm + normalKm }
    }

    /// The running total at a point in time.
    public struct Point: Equatable, Sendable {
        public let time: Date
        public let cycles: Double

        public init(time: Date, cycles: Double) {
            self.time = time
            self.cycles = cycles
        }
    }

    public let measuredCycles: Double
    public let estimatedCycles: Double
    public let percentPerKm: Double
    /// One point at the end of each ride, and one at `current` when the bike has gone further since.
    public let timeline: [Point]
    public var cycles: Double { measuredCycles + estimatedCycles }

    /// Assisted km the rides need before there's an estimate.
    public static let minimumKm = 10.0

    /// `rides` oldest first, odometers as the display reads them; the bike's total is `odometerOffsetKm`
    /// plus that reading. `current` is the display's reading now and when it was taken, if known.
    public init?(rides: [Ride], odometerOffsetKm: Double, current: (odometerKm: Double, time: Date)?,
                 beforeFirstRidePercentPerKm: Double? = nil) {
        guard let perKm = Self.percentPerKm(rides) else { return nil }
        var measured = 0.0
        var estimated = 0.0
        var timeline: [Point] = []
        var odometerKm = -odometerOffsetKm
        for (index, ride) in rides.enumerated() {
            let gapPerKm = index == 0 ? beforeFirstRidePercentPerKm ?? perKm : perKm
            estimated += max(0, ride.startOdometerKm - odometerKm) * gapPerKm / 100
            measured += Double(ride.batteryUsed) / 100
            odometerKm = ride.endOdometerKm
            timeline.append(Point(time: ride.end, cycles: measured + estimated))
        }
        if let current, current.odometerKm > odometerKm {
            estimated += (current.odometerKm - odometerKm) * perKm / 100
            timeline.append(Point(time: current.time, cycles: measured + estimated))
        }

        percentPerKm = perKm
        measuredCycles = measured
        estimatedCycles = estimated
        self.timeline = timeline
    }

    private static func percentPerKm(_ rides: [Ride]) -> Double? {
        let assisted = rides.filter { $0.assistKm.totalKm > 0 }
        let assistedKm = assisted.map(\.assistKm.totalKm).reduce(0, +)
        guard assistedKm >= minimumKm else { return nil }
        return Double(assisted.map(\.batteryUsed).reduce(0, +)) / assistedKm
    }
}
