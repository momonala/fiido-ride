import FiidoKit
import Foundation
import os

/// Rides from before the app, bundled as `RebuiltRides.json` when that file is present at build time. It stays out of
/// git, so a build without it has none.
enum RebuiltRides {
    static let all: [RebuiltRide] = {
        guard let url = Bundle.main.url(forResource: "RebuiltRides", withExtension: "json") else { return [] }
        do {
            return try RebuiltRide.decoded(from: Data(contentsOf: url))
        } catch {
            Logger(subsystem: "org.mnalavadi.FiidoRideMo", category: "RebuiltRides")
                .error("Reading rebuilt rides failed: \(error.localizedDescription)")
            return []
        }
    }()
}
