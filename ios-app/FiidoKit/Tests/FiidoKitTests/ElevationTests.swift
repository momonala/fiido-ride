import Foundation
import Testing
@testable import FiidoKit

@Test func jitterOnFlatGroundIsNotClimb() {
    let flat = (0..<300).map { 40 + ($0.isMultiple(of: 2) ? 2.0 : -2.0) }

    let elevation = Elevation(altitudes: flat)

    #expect(elevation.climbMeters == 0)
    #expect(elevation.descentMeters == 0)
}

@Test func steadyHillCountsItsFullHeight() {
    let up = (0..<200).map { 30 + Double($0) * 0.1 }
    let down = (0..<200).map { 50 - Double($0) * 0.1 }

    let elevation = Elevation(altitudes: up + down)

    #expect(abs(elevation.climbMeters - 20) < 2)
    #expect(abs(elevation.descentMeters - 20) < 2)
}

@Test func coldStartAltitudeSlidingIntoPlaceIsUnsettled() {
    let start = Date(timeIntervalSince1970: 0)
    let sliding = (0..<60).map { 77 - Double($0) * 0.5 }
    let settled = (0..<240).map { _ in 47.0 }
    let fixes = (sliding + settled).enumerated().map { (time: start + Double($0.offset), altitude: $0.element) }

    #expect(Elevation.unsettledStartCount(fixes) == 40, "77 m falling 0.5 m a second is within 10 m of 47 at fix 40")
}

@Test func rideThatStartsSettledKeepsEveryFix() {
    let start = Date(timeIntervalSince1970: 0)
    let fixes = (0..<300).map { (time: start + Double($0), altitude: 40 + Double($0) * 0.05) }

    #expect(Elevation.unsettledStartCount(fixes) == 0)
}
