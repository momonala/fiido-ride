import FiidoKit
import Foundation
import os
import SwiftData
import UIKit

/// Incognita's Overland endpoint, from the `TRACE_HOST` and `TRACE_API_TOKEN` the build got from `.env`.
struct UploadEndpoint: Sendable {
    let url: URL
    let token: String

    /// Nil unless `.env` gave the build a host and token.
    static let configured: UploadEndpoint? = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let host = info["FiidoTraceHost"] as? String, !host.isEmpty,
              let token = info["FiidoTraceToken"] as? String, !token.isEmpty,
              let url = URL(string: "https://\(host)/dump") else { return nil }
        return UploadEndpoint(url: url, token: token)
    }()
}

enum UploadError: LocalizedError {
    case rejected(status: Int)

    var errorDescription: String? {
        switch self {
        case .rejected(let status): "Incognita answered \(status)"
        }
    }
}

/// Sends closed rides that haven't been uploaded, oldest first, until none are left, so a ride that
/// closes mid-run goes too. Stops at the first failure; the next call retries from there.
@ModelActor
actor RideUploader {
    private static let log = Logger(subsystem: "org.mnalavadi.FiidoRideMo", category: "RideUploader")
    private static let timeout: TimeInterval = 60
    private static let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"

    func uploadPending(to endpoint: UploadEndpoint) async {
        var oldestPending = FetchDescriptor<Ride>(
            predicate: #Predicate { !$0.isOpen && $0.uploadedAt == nil && !$0.uploadSkipped },
            sortBy: [SortDescriptor(\.start)])
        oldestPending.fetchLimit = 1
        do {
            while let ride = try modelContext.fetch(oldestPending).first {
                try await upload(ride, to: endpoint)
            }
        } catch {
            Self.log.error("Upload stopped: \(error.localizedDescription)")
        }
    }

    private func upload(_ ride: Ride, to endpoint: UploadEndpoint) async throws {
        let id = ride.id
        let points = try modelContext.fetch(FetchDescriptor<LocationPoint>(
            predicate: #Predicate { $0.rideID == id }, sortBy: [SortDescriptor(\.time)]))
        guard !points.isEmpty else {
            ride.uploadSkipped = true
            try modelContext.save()
            return
        }
        let frames = try modelContext.fetch(FetchDescriptor<RawFrame>(
            predicate: #Predicate { $0.rideID == id }, sortBy: [SortDescriptor(\.time)]))
        let body = try RideUpload(
            summary: .init(id: id, start: ride.start, end: ride.end,
                           startOdometerKm: ride.startOdometerKm, endOdometerKm: ride.endOdometerKm,
                           startBattery: ride.startBattery, endBattery: ride.endBattery, maxSpeedKmh: ride.maxSpeedKmh,
                           temperatureC: ride.temperatureC),
            frames: frames.map { StoredFrame(time: $0.time, register: UInt8($0.register), payload: [UInt8]($0.payload)) },
            fixes: points.map {
                GPSFix(time: $0.time, latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude,
                       speedKmh: $0.speedKmh, course: $0.course, horizontalAccuracy: $0.horizontalAccuracy,
                       verticalAccuracy: $0.verticalAccuracy)
            }
        ).encoded(appVersion: Self.appVersion)

        var request = URLRequest(url: endpoint.url, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        request.setValue("Bearer \(endpoint.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let (_, response) = try await URLSession.shared.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw UploadError.rejected(status: status) }
        Self.log.info("Uploaded ride \(id) (\(body.count) bytes)")
        ride.uploadedAt = .now
        try modelContext.save()
    }
}

/// Starts upload runs and keeps the app awake for them in the background, for as long as iOS allows.
@MainActor
final class RideUploads {
    private let uploader: RideUploader
    private let endpoint: UploadEndpoint
    private var running = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    init?(container: ModelContainer) {
        guard let endpoint = UploadEndpoint.configured else { return nil }
        self.endpoint = endpoint
        uploader = RideUploader(modelContainer: container)
    }

    func start() {
        guard !running else { return }
        running = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Upload rides") { [weak self] in
            self?.endBackgroundTask()
        }
        Task {
            await uploader.uploadPending(to: endpoint)
            running = false
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}
