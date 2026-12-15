import Foundation

/// One finished ride as uploaded to Incognita's Overland `/dump` endpoint: GPS fixes as Overland
/// `locations`, everything else under `fiido_ride`. Incognita keeps the body whole, one file per ride ID.
public struct RideUpload: Sendable {
    public struct Summary: Codable, Sendable {
        public let id: UUID
        public let start: Date
        public let end: Date
        public let startOdometerKm: Double
        public let endOdometerKm: Double
        public let startBattery: Int
        public let endBattery: Int
        public let maxSpeedKmh: Double
        /// Air temperature where and when the ride started; left out when it couldn't be looked up.
        public let temperatureC: Double?

        public init(id: UUID, start: Date, end: Date, startOdometerKm: Double, endOdometerKm: Double,
                    startBattery: Int, endBattery: Int, maxSpeedKmh: Double, temperatureC: Double?) {
            self.id = id
            self.start = start
            self.end = end
            self.startOdometerKm = startOdometerKm
            self.endOdometerKm = endOdometerKm
            self.startBattery = startBattery
            self.endBattery = endBattery
            self.maxSpeedKmh = maxSpeedKmh
            self.temperatureC = temperatureC
        }
    }

    public static let schema = 1

    public let summary: Summary
    public let frames: [StoredFrame]
    public let fixes: [GPSFix]

    public init(summary: Summary, frames: [StoredFrame], fixes: [GPSFix]) {
        self.summary = summary
        self.frames = frames
        self.fixes = fixes
    }

    public func encoded(appVersion: String) throws -> Data {
        let body = Body(
            locations: fixes.map { Feature($0, rideID: summary.id) },
            fiidoRide: Payload(schema: Self.schema, appVersion: appVersion, ride: summary, frames: frames.map(FrameRow.init))
        )
        return try Self.encoder.encode(body)
    }

    public static func decoded(from data: Data) throws -> RideUpload {
        let body = try decoder.decode(Body.self, from: data)
        guard body.fiidoRide.schema == schema else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "unknown schema \(body.fiidoRide.schema)"))
        }
        return RideUpload(summary: body.fiidoRide.ride,
                          frames: body.fiidoRide.frames.map(\.frame),
                          fixes: body.locations.map(\.fix))
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.exportTimestamp)
        }
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(decoder.singleValueContainer().decode(String.self))
        }
        return decoder
    }()
}

private struct Body: Codable {
    let locations: [Feature]
    let fiidoRide: Payload
}

private struct Payload: Codable {
    let schema: Int
    let appVersion: String
    let ride: RideUpload.Summary
    let frames: [FrameRow]
}

/// `[time, register, payload hex]`.
private struct FrameRow: Codable {
    let frame: StoredFrame

    init(_ frame: StoredFrame) {
        self.frame = frame
    }

    init(from decoder: any Decoder) throws {
        var row = try decoder.unkeyedContainer()
        let time = try row.decode(Date.self)
        let register = try row.decode(UInt8.self)
        let hex = try row.decode(String.self)
        guard let payload = [UInt8](hex: hex) else {
            throw DecodingError.dataCorruptedError(in: row, debugDescription: "payload is not hex: \(hex)")
        }
        frame = StoredFrame(time: time, register: register, payload: payload)
    }

    func encode(to encoder: any Encoder) throws {
        var row = encoder.unkeyedContainer()
        try row.encode(frame.time)
        try row.encode(frame.register)
        try row.encode(frame.payload.map { String(format: "%02X", $0) }.joined())
    }
}

/// An Overland location: whole-second `timestamp` and speed in m/s. `fiido_time` keeps the fix's exact time.
private struct Feature: Codable {
    struct Point: Codable {
        var type = "Point"
        let coordinates: [Double]
    }

    struct Properties: Codable {
        let timestamp: String
        let fiidoTime: Date
        let altitude: Double
        let speed: Double
        let course: Double
        let horizontalAccuracy: Double
        let verticalAccuracy: Double?
        let motion: [String]
        let fiidoRideId: UUID
    }

    var type = "Feature"
    let geometry: Point
    let properties: Properties

    init(_ fix: GPSFix, rideID: UUID) {
        geometry = Point(coordinates: [fix.longitude, fix.latitude])
        properties = Properties(
            timestamp: fix.time.exportTimestamp.prefix(19) + "Z",
            fiidoTime: fix.time,
            altitude: fix.altitude,
            speed: fix.speedKmh / 3.6,
            course: fix.course,
            horizontalAccuracy: fix.horizontalAccuracy,
            verticalAccuracy: fix.verticalAccuracy,
            motion: ["cycling"],
            fiidoRideId: rideID
        )
    }

    var fix: GPSFix {
        GPSFix(time: properties.fiidoTime, latitude: geometry.coordinates[1], longitude: geometry.coordinates[0],
               altitude: properties.altitude, speedKmh: properties.speed * 3.6, course: properties.course,
               horizontalAccuracy: properties.horizontalAccuracy, verticalAccuracy: properties.verticalAccuracy)
    }
}

extension [UInt8] {
    init?(hex: String) {
        guard hex.count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self = bytes
    }
}
