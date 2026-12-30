import Foundation
import Testing
@testable import FiidoKit

@Test func imperialShowsMilesFeetAndFahrenheit() {
    let units = Units.imperial

    #expect(abs(units.distance(km: 100) - 62.137) < 0.001)
    #expect(abs(units.speed(kmh: 25) - 15.534) < 0.001)
    #expect(abs(units.height(meters: 100) - 328.084) < 0.001)
    #expect(units.temperature(celsius: -40) == -40)
    #expect(units.temperature(celsius: 20) == 68)
    #expect(abs(units.perUnit(perKm: 2) - 3.2187) < 0.001, "a mile uses more battery than a km")
}

@Test func speedPickedInMphComesBackUnchanged() {
    #expect(abs(Units.imperial.speed(kmh: Units.imperial.kmh(speed: 13)) - 13) < 1e-9)
}

@Test func unitsDefaultToTheRegion() {
    #expect(Units(locale: Locale(identifier: "en_US")) == .imperial)
    #expect(Units(locale: Locale(identifier: "de_DE")) == .metric)
}
