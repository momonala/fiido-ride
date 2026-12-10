import Foundation

/// Hourly air temperature at one place, from Open-Meteo's historical forecast, which runs from 2022 up to now.
public struct TemperatureHistory: Equatable, Sendable {
    public struct Hour: Equatable, Sendable {
        public let time: Date
        public let celsius: Double
    }

    /// Oldest first, hours without a value left out.
    public let hours: [Hour]

    public init(json: Data) throws {
        let hourly = try JSONDecoder().decode(Response.self, from: json).hourly
        hours = zip(hourly.time, hourly.temperature_2m).compactMap { time, celsius in
            celsius.map { Hour(time: Date(timeIntervalSince1970: time), celsius: $0) }
        }
    }

    /// Whole UTC days from `start` to `end`, at a place rounded to about 10 km.
    public static func url(latitude: Double, longitude: Double, from start: Date, to end: Date) -> URL {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let day = { (date: Date) in
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        var components = URLComponents(string: "https://historical-forecast-api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.1f", latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.1f", longitude)),
            URLQueryItem(name: "hourly", value: "temperature_2m"),
            URLQueryItem(name: "start_date", value: day(start)),
            URLQueryItem(name: "end_date", value: day(end)),
            URLQueryItem(name: "timezone", value: "GMT"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
        ]
        return components.url!
    }

    /// Straight between the hours either side; nil outside the hours there are.
    public func celsius(at date: Date) -> Double? {
        guard let after = hours.firstIndex(where: { $0.time >= date }) else { return nil }
        let next = hours[after]
        guard next.time > date else { return next.celsius }
        guard after > 0 else { return nil }
        let previous = hours[after - 1]
        let share = date.timeIntervalSince(previous.time) / next.time.timeIntervalSince(previous.time)
        return previous.celsius + (next.celsius - previous.celsius) * share
    }

    private struct Response: Decodable {
        struct Hourly: Decodable {
            let time: [TimeInterval]
            let temperature_2m: [Double?]
        }

        let hourly: Hourly
    }
}
