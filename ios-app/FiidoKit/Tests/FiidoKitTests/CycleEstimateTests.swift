import Foundation
import Testing
@testable import FiidoKit

private func ride(from start: Double, eco: Double, normal: Double, used: Int) -> CycleEstimate.Ride {
    CycleEstimate.Ride(end: Date(timeIntervalSince1970: start), startOdometerKm: start, endOdometerKm: start + eco + normal, batteryUsed: used,
                       assistKm: CycleEstimate.AssistKm(ecoKm: eco, normalKm: normal))
}

@Test func rateIsBatteryUsedPerAssistedKm() throws {
    let rides = [
        ride(from: 100, eco: 10, normal: 0, used: 5),
        ride(from: 110, eco: 0, normal: 10, used: 15),
        ride(from: 120, eco: 5, normal: 5, used: 10),
    ]

    let estimate = try #require(CycleEstimate(rides: rides, odometerOffsetKm: 0, current: nil))

    #expect(estimate.percentPerKm == 1)
}

@Test func unseenKmAreEstimatedAndRidesMeasured() throws {
    let rides = [
        ride(from: 100, eco: 0, normal: 10, used: 20),
        ride(from: 130, eco: 0, normal: 10, used: 20),
    ]

    let now = Date(timeIntervalSince1970: 1000)
    let estimate = try #require(CycleEstimate(rides: rides, odometerOffsetKm: 400, current: (150, now)))

    #expect(estimate.percentPerKm == 2)
    #expect(estimate.measuredCycles == 0.4)
    // 400 offset + 100 before the first ride + 20 between rides + 10 since the last = 530 km at 2 %/km.
    #expect(abs(estimate.estimatedCycles - 10.6) < 1e-9)
    // 500 km then the first ride, 20 km then the second, 10 km since.
    let expected: [(Date, Double)] = [(Date(timeIntervalSince1970: 100), 10.2), (Date(timeIntervalSince1970: 130), 10.8), (now, 11)]
    #expect(estimate.timeline.count == expected.count)
    for (point, (time, cycles)) in zip(estimate.timeline, expected) {
        #expect(point.time == time)
        #expect(abs(point.cycles - cycles) < 1e-9)
    }
}

@Test func kmBeforeTheFirstRideUseTheirOwnRate() throws {
    let rides = [
        ride(from: 100, eco: 0, normal: 10, used: 20),
        ride(from: 130, eco: 0, normal: 10, used: 20),
    ]

    let estimate = try #require(CycleEstimate(rides: rides, odometerOffsetKm: 0, current: nil, beforeFirstRidePercentPerKm: 1))

    #expect(estimate.percentPerKm == 2)
    // 100 km before the first ride at 1 %/km, 20 km between rides at 2 %/km.
    #expect(abs(estimate.estimatedCycles - 1.4) < 1e-9)
}

@Test func ridesWithoutLevelsDoNotSkewTheAverage() throws {
    let rides = [
        ride(from: 0, eco: 0, normal: 10, used: 20),
        ride(from: 10, eco: 0, normal: 0, used: 30),
    ]

    let estimate = try #require(CycleEstimate(rides: rides, odometerOffsetKm: 0, current: nil))

    #expect(estimate.percentPerKm == 2)
    #expect(estimate.measuredCycles == 0.5)
}

@Test func tooFewKmGiveNoEstimate() {
    let rides = [ride(from: 0, eco: 2, normal: 3, used: 4)]

    #expect(CycleEstimate(rides: rides, odometerOffsetKm: 0, current: nil) == nil)
}

@Test func kmGoToTheLevelTheStretchStartedIn() {
    let km = CycleEstimate.AssistKm([(10, .eco), (11, .normal), (12, .sport), (13, .off), (14, .eco), (14.5, nil)])

    #expect(km == CycleEstimate.AssistKm(ecoKm: 1.5, normalKm: 2))
}
