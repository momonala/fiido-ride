import Foundation
import Testing
@testable import FiidoKit

@Test func rebuiltRidesDecodeOldestFirstWithOptionalValues() throws {
    let json = """
    [
     {"start": "2025-03-02T09:00:00Z", "end": "2025-03-02T09:30:00Z", "startOdometerKm": 105.5, "endOdometerKm": 113.0,
      "climbMeters": null, "maxSpeedKmh": 26.4, "track": []},
     {"start": "2025-03-01T10:00:00Z", "end": "2025-03-01T10:20:00Z", "startOdometerKm": 100.0, "endOdometerKm": 105.5,
      "climbMeters": 31, "maxSpeedKmh": 24.1, "track": [[52.5, 13.4], [52.51, 13.41]]}
    ]
    """

    let rides = try RebuiltRide.decoded(from: Data(json.utf8))

    #expect(rides.map(\.startOdometerKm) == [100.0, 105.5])
    #expect(rides[0].distanceKm == 5.5)
    #expect(rides[0].duration == 20 * 60)
    #expect(rides[0].climbMeters == 31)
    #expect(rides[1].climbMeters == nil)
    #expect(rides[0].maxSpeedKmh == 24.1)
    #expect(rides[0].track == [[52.5, 13.4], [52.51, 13.41]])
}
