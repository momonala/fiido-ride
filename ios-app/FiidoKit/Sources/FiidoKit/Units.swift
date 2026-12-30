import Foundation

/// How readings are shown. Everything is stored and exported in metric.
public enum Units: String, CaseIterable, Sendable {
    case metric, imperial

    private static let kmPerMile = 1.609344
    private static let feetPerMeter = 1 / 0.3048

    public init(locale: Locale) {
        self = locale.measurementSystem == .us ? .imperial : .metric
    }

    public var name: String { self == .metric ? "Metric" : "Imperial" }
    public var distanceUnit: String { self == .metric ? "km" : "mi" }
    public var speedUnit: String { self == .metric ? "km/h" : "mph" }
    public var heightUnit: String { self == .metric ? "m" : "ft" }
    public var temperatureUnit: String { self == .metric ? "°C" : "°F" }

    public func distance(km: Double) -> Double { self == .metric ? km : km / Self.kmPerMile }
    public func speed(kmh: Double) -> Double { distance(km: kmh) }
    public func kmh(speed: Double) -> Double { self == .metric ? speed : speed * Self.kmPerMile }
    public func height(meters: Double) -> Double { self == .metric ? meters : meters * Self.feetPerMeter }
    public func temperature(celsius: Double) -> Double { self == .metric ? celsius : celsius * 9 / 5 + 32 }

    /// A rate per km, or per km/h, as a rate per shown unit.
    public func perUnit(perKm rate: Double) -> Double { self == .metric ? rate : rate * Self.kmPerMile }
}
