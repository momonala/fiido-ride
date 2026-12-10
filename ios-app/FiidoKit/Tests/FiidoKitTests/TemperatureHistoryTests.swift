import Foundation
import Testing
@testable import FiidoKit

private let json = """
{"hourly":{"time":[1765324800,1765328400,1765332000],"temperature_2m":[2.0,4.0,null]}}
"""

@Test func temperatureBetweenHoursIsInterpolated() throws {
    let history = try TemperatureHistory(json: Data(json.utf8))

    #expect(history.celsius(at: Date(timeIntervalSince1970: 1_765_324_800)) == 2)
    #expect(history.celsius(at: Date(timeIntervalSince1970: 1_765_324_800 + 900)) == 2.5)
}

@Test func noTemperatureOutsideTheHoursWithValues() throws {
    let history = try TemperatureHistory(json: Data(json.utf8))

    #expect(history.celsius(at: Date(timeIntervalSince1970: 1_765_324_000)) == nil)
    #expect(history.celsius(at: Date(timeIntervalSince1970: 1_765_330_000)) == nil)
}

@Test func requestCoversWholeUtcDaysAtAboutTenKilometres() throws {
    let url = TemperatureHistory.url(latitude: 52.517_389, longitude: 13.388_861,
                                     from: Date(timeIntervalSince1970: 1_765_324_800),
                                     to: Date(timeIntervalSince1970: 1_765_324_800 + 2 * 86_400))
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let value = { (name: String) in items.first { $0.name == name }?.value }

    #expect(value("latitude") == "52.5")
    #expect(value("longitude") == "13.4")
    #expect(value("start_date") == "2025-12-10")
    #expect(value("end_date") == "2025-12-12")
}
