import Foundation

/// A ride from before the app, rebuilt from phone GPS by `imputation/` with its distance fitted to the odometer. It has
/// no battery or assist data, so it counts towards distance, time, climb and speed only. Odometer readings are the bike's
/// total, across both displays.
public struct RebuiltRide: Codable, Equatable, Sendable {
    public let start: Date
    public let end: Date
    public let startOdometerKm: Double
    public let endOdometerKm: Double
    public let climbMeters: Double?
    /// From GPS speed smoothed over 5 points, so less exact than a recorded ride's.
    public let maxSpeedKmh: Double
    /// Thinned GPS fixes as `[latitude, longitude]`, in time order.
    public let track: [[Double]]

    public var distanceKm: Double { endOdometerKm - startOdometerKm }
    public var duration: TimeInterval { end.timeIntervalSince(start) }

    public static func decoded(from data: Data) throws -> [RebuiltRide] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([RebuiltRide].self, from: data).sorted { $0.start < $1.start }
    }
}
