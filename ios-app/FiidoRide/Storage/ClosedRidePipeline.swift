import FiidoKit
import Foundation
import os
import SwiftData
import UIKit

/// Works out each closed ride's assist km, moving time per level and climb from its frames, and looks up the air
/// temperature at its start, once, and stores them.
@ModelActor
actor RideSummarizer {
    func summarizeClosedRides() throws {
        let rides = try modelContext.fetch(FetchDescriptor<Ride>(predicate: #Predicate { !$0.isOpen }))
        for ride in rides where !ride.isSummarized {
            try summarize(ride)
        }
        if modelContext.hasChanges { try modelContext.save() }
    }

    /// Rides from before `verticalAccuracy` was recorded: marks their cold-start altitudes invalid, then has those rides
    /// summarized again so their climb leaves them out.
    func repairUnsettledStartAltitudes() throws {
        for ride in try modelContext.fetch(FetchDescriptor<Ride>(predicate: #Predicate { !$0.isOpen })) {
            let id = ride.id
            let points = try modelContext.fetch(FetchDescriptor<LocationPoint>(
                predicate: #Predicate { $0.rideID == id && $0.verticalAccuracy == nil }, sortBy: [SortDescriptor(\.time)]
            )).accurate
            let unsettled = Elevation.unsettledStartCount(points.map { (time: $0.time, altitude: $0.altitude) })
            guard unsettled > 0 else { continue }
            points.prefix(unsettled).forEach { $0.verticalAccuracy = -1 }
            ride.levelSeconds = nil
        }
        if modelContext.hasChanges { try modelContext.save() }
    }

    /// Each closed ride's temperature at its start, with one request per place the rides started from.
    func fillTemperatures() async throws {
        let rides = try modelContext.fetch(FetchDescriptor<Ride>(
            predicate: #Predicate { !$0.isOpen && $0.temperatureC == nil }, sortBy: [SortDescriptor(\.start)]))
        let byPlace = try Dictionary(grouping: rides) { try startPlace(of: $0) }
        for (place, rides) in byPlace {
            guard let first = rides.first?.start, let last = rides.last?.start else { continue }
            var request = URLRequest(url: TemperatureHistory.url(latitude: place.latitude, longitude: place.longitude,
                                                                 from: first, to: last))
            request.timeoutInterval = Self.requestTimeoutSeconds
            let (data, _) = try await URLSession.shared.data(for: request)
            let history = try TemperatureHistory(json: data)
            rides.forEach { $0.temperatureC = history.celsius(at: $0.start) }
            try modelContext.save()
        }
    }

    private func startPlace(of ride: Ride) throws -> Place {
        let id = ride.id
        var firstFix = FetchDescriptor<LocationPoint>(predicate: #Predicate { $0.rideID == id }, sortBy: [SortDescriptor(\.time)])
        firstFix.fetchLimit = 1
        guard let point = try modelContext.fetch(firstFix).first else { return Self.placeWithoutGPS }
        return Place(latitude: (point.latitude * 10).rounded() / 10, longitude: (point.longitude * 10).rounded() / 10)
    }

    private struct Place: Hashable {
        let latitude: Double
        let longitude: Double
    }

    /// Berlin.
    private static let placeWithoutGPS = Place(latitude: 52.5, longitude: 13.4)
    private static let requestTimeoutSeconds: TimeInterval = 30

    private func summarize(_ ride: Ride) throws {
        let id = ride.id
        let statsRegister = Int(Poll.stats.rawValue)
        let frames = try modelContext.fetch(FetchDescriptor<RawFrame>(
            predicate: #Predicate { $0.rideID == id && $0.register == statsRegister },
            sortBy: [SortDescriptor(\.time)]))
        let samples = frames.compactMap { frame in Stats(payload: [UInt8](frame.payload)).map { (time: frame.time, stats: $0) } }
        let km = CycleEstimate.AssistKm(samples.map { ($0.stats.totalKm, $0.stats.level) })
        let seconds = MovingStretch.secondsByLevel(MovingStretch.stretches(samples.map { ($0.time, $0.stats.speedKmh, $0.stats.level) }))
        let points = try modelContext.fetch(FetchDescriptor<LocationPoint>(
            predicate: #Predicate { $0.rideID == id }, sortBy: [SortDescriptor(\.time)]))
        let accurate = points.accurate

        ride.ecoKm = km.ecoKm
        ride.normalKm = km.normalKm
        ride.levelSeconds = AssistLevel.allCases.map { seconds[$0] ?? 0 }
        ride.climbMeters = accurate.count > 1 ? Elevation(altitudes: accurate.map(\.altitude)).climbMeters : nil
    }
}

/// Everything after a ride closes: summarizes it and looks up its temperature, one run at a time off the main thread and
/// once more if asked again meanwhile, then uploads it. Uploads wait for a run whose temperature lookup succeeded, so a
/// ride never reaches Incognita without the temperature it'll later get on the phone; a failed run is retried on the
/// next start.
@MainActor
final class ClosedRidePipeline {
    private let container: ModelContainer
    private let uploads: RideUploads?
    private var running = false
    private var again = false
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private static let log = Logger(subsystem: "org.mnalavadi.FiidoRide", category: "ClosedRidePipeline")
    private static let startAltitudesRepairedKey = "startAltitudesRepaired"

    init(container: ModelContainer, uploads: RideUploads?) {
        self.container = container
        self.uploads = uploads
    }

    func start() {
        guard !running else {
            again = true
            return
        }
        running = true
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Finish closed rides") { [weak self] in
            self?.endBackgroundTask()
        }
        Task {
            var temperaturesFilled = false
            repeat {
                again = false
                let summarizer = await Task.detached { [container] in RideSummarizer(modelContainer: container) }.value
                if !UserDefaults.standard.bool(forKey: Self.startAltitudesRepairedKey) {
                    do {
                        try await summarizer.repairUnsettledStartAltitudes()
                        UserDefaults.standard.set(true, forKey: Self.startAltitudesRepairedKey)
                    } catch {
                        Self.log.error("Repairing start altitudes failed: \(error.localizedDescription)")
                    }
                }
                do {
                    try await summarizer.summarizeClosedRides()
                } catch {
                    Self.log.error("Summarizing rides failed: \(error.localizedDescription)")
                }
                do {
                    try await summarizer.fillTemperatures()
                    temperaturesFilled = true
                } catch {
                    temperaturesFilled = false
                    Self.log.error("Filling in ride temperatures failed: \(error.localizedDescription)")
                }
            } while again
            running = false
            if temperaturesFilled { uploads?.start() }
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

extension [LocationPoint] {
    /// Fixes good enough for altitude, which jitters badly on a poor fix.
    var accurate: [LocationPoint] {
        filter { $0.horizontalAccuracy <= 20 && $0.verticalAccuracy.map { (0...10).contains($0) } ?? true }
    }
}

@MainActor
extension [Ride] {
    /// Over the closed rides, which must come oldest first. `current` is the display's odometer now, if known.
    func cycleEstimate(current: (odometerKm: Double, time: Date)?) -> CycleEstimate? {
        let closed = filter { !$0.isOpen }
        let inputs = zip(closed, closed.dropFirst().map(Optional.some) + [nil]).map { ride, next in
            CycleEstimate.Ride(end: ride.end, startOdometerKm: ride.startOdometerKm, endOdometerKm: ride.endOdometerKm,
                               batteryUsed: ride.batteryUsed(restedUntil: next),
                               assistKm: CycleEstimate.AssistKm(ecoKm: ride.ecoKm ?? 0, normalKm: ride.normalKm ?? 0))
        }
        return CycleEstimate(rides: inputs, odometerOffsetKm: AppSettings.oldDisplayAtSwapKm, current: current,
                             beforeFirstRidePercentPerKm: 100 / AppSettings.beforeAppKmPerCharge)
    }
}
