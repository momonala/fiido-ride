import Foundation
import Testing
@testable import FiidoKit

private let start = Date(timeIntervalSince1970: 1_765_179_662.512)

private let upload = RideUpload(
    summary: .init(id: UUID(uuidString: "6F1C0E4A-1B2C-4D3E-8F90-112233445566")!, start: start,
                   end: start + 1485.25, startOdometerKm: 1834.2, endOdometerKm: 1841.9,
                   startBattery: 81, endBattery: 66, maxSpeedKmh: 26.4, temperatureC: 1.5),
    frames: [StoredFrame(time: start, register: 0x02, payload: [0x0A, 0x1B, 0xFF, 0x00])],
    fixes: [GPSFix(time: start + 0.75, latitude: 52.52, longitude: 13.405, altitude: 41.2,
                   speedKmh: 18.288, course: 92, horizontalAccuracy: 4.7, verticalAccuracy: 3.2)]
)

private func json(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

/// Times travel as ISO 8601 with milliseconds, like every other export.
private func sameMillisecond(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 0.0005 }

@Test func roundTripKeepsEveryField() throws {
    let decoded = try RideUpload.decoded(from: upload.encoded(appVersion: "0.4.1"))
    let summary = decoded.summary
    let expected = upload.summary

    #expect(summary.id == expected.id)
    #expect(sameMillisecond(summary.start, expected.start) && sameMillisecond(summary.end, expected.end))
    #expect(summary.startOdometerKm == expected.startOdometerKm && summary.endOdometerKm == expected.endOdometerKm)
    #expect(summary.startBattery == expected.startBattery && summary.endBattery == expected.endBattery)
    #expect(summary.maxSpeedKmh == expected.maxSpeedKmh)
    #expect(summary.temperatureC == 1.5)
    #expect(decoded.frames.count == 1 && sameMillisecond(decoded.frames[0].time, start))
    #expect(decoded.frames.map(\.register) == [0x02])
    #expect(decoded.frames.map(\.payload) == [[0x0A, 0x1B, 0xFF, 0x00]])

    let fix = try #require(decoded.fixes.first)
    #expect(sameMillisecond(fix.time, start + 0.75), "fiido_time keeps the milliseconds the Overland timestamp drops")
    #expect(fix.latitude == 52.52 && fix.longitude == 13.405)
    #expect(abs(fix.speedKmh - 18.288) < 1e-9)
    #expect(fix.altitude == 41.2 && fix.course == 92 && fix.horizontalAccuracy == 4.7 && fix.verticalAccuracy == 3.2)
}

@Test func locationsAreWhatIncognitaParses() throws {
    let body = try json(upload.encoded(appVersion: "0.4.1"))
    let locations = try #require(body["locations"] as? [[String: Any]])
    let properties = try #require(locations.first?["properties"] as? [String: Any])
    let geometry = try #require(locations.first?["geometry"] as? [String: Any])

    #expect(properties["timestamp"] as? String == "2025-12-08T07:41:03Z", "whole seconds, as the map's strptime format needs")
    #expect(abs((properties["speed"] as? Double ?? 0) - 5.08) < 1e-9, "Overland speed is m/s")
    #expect(properties["horizontal_accuracy"] as? Double == 4.7)
    #expect(properties["motion"] as? [String] == ["cycling"])
    #expect(geometry["coordinates"] as? [Double] == [13.405, 52.52], "GeoJSON is lon, lat")
}

@Test func wholeSecondTimestampAgreesWithTheMillisecondTime() throws {
    let justUnder = Date(timeIntervalSince1970: 1_765_179_675 - 1e-7)
    let single = RideUpload(summary: upload.summary, frames: [], fixes: [
        GPSFix(time: justUnder, latitude: 52.52, longitude: 13.405, altitude: 0, speedKmh: 0, course: 0, horizontalAccuracy: 5,
                verticalAccuracy: nil),
    ])
    let locations = try #require(try json(single.encoded(appVersion: "0.6.0"))["locations"] as? [[String: Any]])
    let properties = try #require(locations.first?["properties"] as? [String: Any])

    #expect(properties["fiido_time"] as? String == "2025-12-08T07:41:15.000Z")
    #expect(properties["timestamp"] as? String == "2025-12-08T07:41:15Z")
}

@Test func rideAndFramesTravelUnderFiidoRide() throws {
    let ride = try #require(try json(upload.encoded(appVersion: "0.4.1"))["fiido_ride"] as? [String: Any])

    #expect(ride["schema"] as? Int == 1)
    #expect(ride["app_version"] as? String == "0.4.1")
    #expect((ride["ride"] as? [String: Any])?["start_odometer_km"] as? Double == 1834.2)
    #expect((ride["ride"] as? [String: Any])?["temperature_c"] as? Double == 1.5, "the key Incognita reads")
    let frame = try #require((ride["frames"] as? [[Any]])?.first)
    #expect(frame[1] as? Int == 2)
    #expect(frame[2] as? String == "0A1BFF00")
}
