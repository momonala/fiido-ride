import FiidoKit
import Foundation
import SwiftData

/// Closed rides as `CycleEstimate` input. Counts each ride's assist km from its frames once and stores it.
@ModelActor
actor CycleRideLoader {
    func load() throws -> [CycleEstimate.Ride] {
        let rides = try modelContext.fetch(FetchDescriptor<Ride>(
            predicate: #Predicate { !$0.isOpen }, sortBy: [SortDescriptor(\.start)]))
        let inputs = try zip(rides, rides.dropFirst().map(Optional.some) + [nil]).map { ride, next in
            CycleEstimate.Ride(startOdometerKm: ride.startOdometerKm, endOdometerKm: ride.endOdometerKm,
                               batteryUsed: ride.batteryUsed(restedUntil: next), assistKm: try assistKm(of: ride))
        }
        if modelContext.hasChanges { try modelContext.save() }
        return inputs
    }

    private func assistKm(of ride: Ride) throws -> CycleEstimate.AssistKm {
        if let ecoKm = ride.ecoKm, let normalKm = ride.normalKm {
            return CycleEstimate.AssistKm(ecoKm: ecoKm, normalKm: normalKm)
        }
        let id = ride.id
        let statsRegister = Int(Poll.stats.rawValue)
        let frames = try modelContext.fetch(FetchDescriptor<RawFrame>(
            predicate: #Predicate { $0.rideID == id && $0.register == statsRegister },
            sortBy: [SortDescriptor(\.time)]))
        let km = CycleEstimate.AssistKm(frames.compactMap { Stats(payload: [UInt8]($0.payload)) }.map { ($0.totalKm, $0.level) })
        ride.ecoKm = km.ecoKm
        ride.normalKm = km.normalKm
        return km
    }
}
