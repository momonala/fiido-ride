import FiidoKit
import SwiftData
import SwiftUI

/// This ride on the top row; today, with km per full charge against the usual, below.
struct LiveStats: View {
    @Environment(RideRecorder.self) private var recorder
    @Query(Ride.recent) private var newestFirst: [Ride]

    var body: some View {
        let ride = recorder.currentRide
        TimelineView(.everyMinute) { context in
            let startOfToday = Calendar.current.startOfDay(for: context.date)
            let today = group(newestFirst.filter { $0.start >= startOfToday })
            let earlier = group(newestFirst.filter { $0.start < startOfToday })

            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Stat("Ride", formatted(ride?.distanceKm, "km"), font: Self.font)
                    Stat("Time", ride.map { Duration.seconds($0.duration).formatted(.time(pattern: .hourMinute)) } ?? "–", font: Self.font)
                    Stat("Average", formatted(ride?.averageSpeedKmh, "km/h"), font: Self.font)
                }
                GridRow {
                    Stat("Today", formatted(today?.distanceKm ?? 0, "km"), font: Self.font)
                    Stat("Full charge today", formatted(today?.fullChargeKm, "km", digits: 0), font: Self.font)
                    Stat("Usual full charge", formatted(earlier?.fullChargeKm, "km", digits: 0), font: Self.font)
                }
            }
        }
    }

    private static let font = Font.title2.weight(.semibold)

    private func group(_ newestFirst: [Ride]) -> RideGroup? {
        newestFirst.isEmpty ? nil : RideGroup(kind: .days, rides: newestFirst.reversed())
    }
}
