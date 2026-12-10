import FiidoKit
import Foundation
import os
import SwiftData

/// Works out each closed ride's assist km, moving time per level and climb from its frames, once, and stores them.
@ModelActor
actor RideSummarizer {
    func summarizeClosedRides() throws {
        let rides = try modelContext.fetch(FetchDescriptor<Ride>(predicate: #Predicate { !$0.isOpen }))
        for ride in rides where !ride.isSummarized {
            try summarize(ride)
        }
        if modelContext.hasChanges { try modelContext.save() }
    }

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

/// Runs one summarizer at a time, off the main thread, and once more if asked again meanwhile.
@MainActor
final class RideSummaries {
    private let container: ModelContainer
    private var running = false
    private var again = false
    private static let log = Logger(subsystem: "org.mnalavadi.FiidoRide", category: "RideSummaries")

    init(container: ModelContainer) {
        self.container = container
    }

    func start() {
        guard !running else {
            again = true
            return
        }
        running = true
        Task {
            repeat {
                again = false
                do {
                    try await Task.detached { [container] in
                        try await RideSummarizer(modelContainer: container).summarizeClosedRides()
                    }.value
                } catch {
                    Self.log.error("Summarizing rides failed: \(error.localizedDescription)")
                }
            } while again
            running = false
        }
    }
}

extension [LocationPoint] {
    /// Fixes good enough for altitude, which jitters badly on a poor fix.
    var accurate: [LocationPoint] { filter { $0.horizontalAccuracy <= 20 } }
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
        return CycleEstimate(rides: inputs, odometerOffsetKm: AppSettings.oldDisplayAtSwapKm, current: current)
    }
}
