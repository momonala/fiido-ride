import Foundation
import Testing
@testable import FiidoKit

@Test func standingStillAndLongGapsDoNotCountInFull() {
    let start = Date(timeIntervalSince1970: 0)
    let samples: [(time: Date, speedKmh: Double, level: AssistLevel?)] = [
        (start, 20, .eco),
        (start + 2, 0, .eco),
        (start + 5, 25, .normal),
        (start + 65, 25, nil),
        (start + 66, 10, .eco),
    ]

    let seconds = MovingStretch.secondsByLevel(MovingStretch.stretches(samples))

    #expect(seconds == [.eco: 2, .normal: 10])
}
