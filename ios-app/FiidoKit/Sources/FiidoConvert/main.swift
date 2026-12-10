import FiidoKit
import Foundation
import SQLite3

/// Converts a folder of uploaded rides (one `.json` body per ride, as sent to Incognita) into a plain SQLite file:
/// `fiido-convert <ride folder> <fiido.sqlite>`. Prints row counts as JSON.

struct ConvertError: Error, CustomStringConvertible {
    let description: String
}

nonisolated(unsafe) private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class Database {
    private var handle: OpaquePointer?

    init(creating path: String) throws {
        guard sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            throw ConvertError(description: "open \(path): \(String(cString: sqlite3_errmsg(handle)))")
        }
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw error(sql) }
    }

    func insert(into table: String, columns: [String], rows: [[ExportValue?]]) throws {
        let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ",")
        let statement = try prepare("INSERT INTO \(table) (\(columns.joined(separator: ","))) VALUES (\(placeholders))")
        defer { sqlite3_finalize(statement) }
        for values in rows {
            sqlite3_reset(statement)
            for (index, value) in values.enumerated() {
                let position = Int32(index + 1)
                switch value {
                case nil: sqlite3_bind_null(statement, position)
                case .int(let number): sqlite3_bind_int64(statement, position, Int64(number))
                case .double(let number): sqlite3_bind_double(statement, position, number)
                case .bool(let flag): sqlite3_bind_int64(statement, position, flag ? 1 : 0)
                case .text(let text): sqlite3_bind_text(statement, position, text, -1, transient)
                case .bytes(let bytes): sqlite3_bind_blob(statement, position, bytes, Int32(bytes.count), transient)
                }
            }
            guard sqlite3_step(statement) == SQLITE_DONE else { throw error("insert into \(table)") }
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error(sql) }
        return statement
    }

    private func error(_ context: String) -> ConvertError {
        ConvertError(description: "\(context): \(String(cString: sqlite3_errmsg(handle)))")
    }
}

func iso(_ date: Date) -> ExportValue {
    .text(date.exportTimestamp)
}

let rideColumns = ["id", "start", "end", "start_odometer_km", "end_odometer_km", "distance_km",
                   "start_battery_pct", "end_battery_pct", "max_speed_kmh", "temperature_c"]
let perRide = ["ride_id", "time"]

/// Column types come from the bound values; SQLite stores each as given.
let schema = """
    CREATE TABLE rides (\(rideColumns.joined(separator: ", ")), PRIMARY KEY (id));
    CREATE TABLE frames (\((perRide + StoredFrame.columns).joined(separator: ", ")));
    CREATE TABLE gps (\((perRide + GPSFix.columns).joined(separator: ", ")));
    CREATE TABLE telemetry (\((perRide + TelemetryRow.columns).joined(separator: ", ")));
    CREATE INDEX frames_ride_time ON frames (ride_id, time);
    CREATE INDEX gps_ride_time ON gps (ride_id, time);
    CREATE INDEX telemetry_ride_time ON telemetry (ride_id, time);
    """

func convert(rideFolder: String, output: String) throws -> [String: Int] {
    let folder = URL(filePath: rideFolder)
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
    let uploads = try files.map { file in
        do {
            return try RideUpload.decoded(from: Data(contentsOf: file))
        } catch {
            throw ConvertError(description: "\(file.lastPathComponent): \(error)")
        }
    }.sorted { $0.summary.start < $1.summary.start }

    let rides: [[ExportValue?]] = uploads.map { upload in
        let ride = upload.summary
        return [
            .text(ride.id.uuidString), iso(ride.start), iso(ride.end),
            .double(ride.startOdometerKm), .double(ride.endOdometerKm), .double(ride.endOdometerKm - ride.startOdometerKm),
            .int(ride.startBattery), .int(ride.endBattery), .double(ride.maxSpeedKmh),
            ride.temperatureC.map(ExportValue.double),
        ]
    }

    let partial = output + ".partial"
    try? FileManager.default.removeItem(atPath: partial)
    let target = try Database(creating: partial)
    try target.execute(schema)
    try target.execute("BEGIN")
    try target.insert(into: "rides", columns: rideColumns, rows: rides)
    var counts = ["rides": rides.count, "frames": 0, "gps": 0, "telemetry": 0]
    for upload in uploads {
        let ride = ExportValue.text(upload.summary.id.uuidString)
        let telemetry = TelemetryRow.rows(frames: upload.frames, fixes: upload.fixes)
        try target.insert(into: "gps", columns: perRide + GPSFix.columns,
                          rows: upload.fixes.map { [ride, iso($0.time)] + $0.values })
        try target.insert(into: "frames", columns: perRide + StoredFrame.columns,
                          rows: upload.frames.map { [ride, iso($0.time)] + $0.values })
        try target.insert(into: "telemetry", columns: perRide + TelemetryRow.columns,
                          rows: telemetry.map { [ride, iso($0.time)] + $0.values })
        counts["gps", default: 0] += upload.fixes.count
        counts["frames", default: 0] += upload.frames.count
        counts["telemetry", default: 0] += telemetry.count
    }
    try target.execute("COMMIT")

    if FileManager.default.fileExists(atPath: output) { try FileManager.default.removeItem(atPath: output) }
    try FileManager.default.moveItem(atPath: partial, toPath: output)
    return counts
}

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    FileHandle.standardError.write(Data("usage: fiido-convert <ride folder> <fiido.sqlite>\n".utf8))
    exit(2)
}
do {
    let counts = try convert(rideFolder: arguments[1], output: arguments[2])
    let json = try JSONSerialization.data(withJSONObject: counts, options: .sortedKeys)
    print(String(decoding: json, as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("fiido-convert: \(error)\n".utf8))
    exit(1)
}
