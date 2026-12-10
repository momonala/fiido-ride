import Foundation

/// Equivalent full battery cycles: every percent ever discharged, divided by 100.
/// Recorded rides count what they used. Km the app never saw (before the first ride,
/// between rides, since the last one) count at the rides' battery use per assisted km.
public struct CycleEstimate: Equatable, Sendable {
    public struct Ride: Equatable, Sendable {
        public let startOdometerKm: Double
        public let endOdometerKm: Double
        public let batteryUsed: Int
        public let assistKm: AssistKm

        public init(startOdometerKm: Double, endOdometerKm: Double, batteryUsed: Int, assistKm: AssistKm) {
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

    public let measuredCycles: Double
    public let estimatedCycles: Double
    public let percentPerKm: Double
    public var cycles: Double { measuredCycles + estimatedCycles }

    /// Assisted km the rides need before there's an estimate.
    public static let minimumKm = 10.0

    /// `rides` oldest first, odometers as the display reads them; the bike's total is `odometerOffsetKm`
    /// plus that reading. `odometerKm` is the display now, if known.
    public init?(rides: [Ride], odometerOffsetKm: Double, odometerKm: Double?) {
        guard let first = rides.first, let last = rides.last,
              let perKm = Self.percentPerKm(rides) else { return nil }
        let gapsKm = zip(rides, rides.dropFirst()).map { max(0, $1.startOdometerKm - $0.endOdometerKm) }.reduce(0, +)
        let sinceLastKm = odometerKm.map { max(0, $0 - last.endOdometerKm) } ?? 0
        let unseenKm = odometerOffsetKm + first.startOdometerKm + gapsKm + sinceLastKm

        percentPerKm = perKm
        measuredCycles = Double(rides.map(\.batteryUsed).reduce(0, +)) / 100
        estimatedCycles = unseenKm * perKm / 100
    }

    private static func percentPerKm(_ rides: [Ride]) -> Double? {
        let assisted = rides.filter { $0.assistKm.totalKm > 0 }
        let assistedKm = assisted.map(\.assistKm.totalKm).reduce(0, +)
        guard assistedKm >= minimumKm else { return nil }
        return Double(assisted.map(\.batteryUsed).reduce(0, +)) / assistedKm
    }
}
