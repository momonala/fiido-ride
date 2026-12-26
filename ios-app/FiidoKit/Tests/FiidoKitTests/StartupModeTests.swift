import Foundation
import Testing
@testable import FiidoKit

private let start = Date(timeIntervalSince1970: 0)

@Test func everyStartupModeSurvivesSaving() {
    for mode in StartupMode.choices { #expect(StartupMode(name: mode.name) == mode) }
}

@Test func levelIsWrittenOnceAndFinishesWhenTheBikeConfirms() {
    var write = LevelWrite(target: .eco)

    #expect(write.update(c21Stats(speedKmh: 0, level: .normal), at: start) == .write)
    #expect(write.update(c21Stats(speedKmh: 0, level: .normal), at: start + 1) == .wait)
    #expect(write.update(c21Stats(speedKmh: 0, level: .eco), at: start + 2) == .finished)
}

@Test func ignoredLevelIsRetriedThenDropped() {
    var write = LevelWrite(target: .eco)
    let steps = [0.0, 3, 6, 9].map { write.update(c21Stats(speedKmh: 0, level: .normal), at: start + $0) }

    #expect(steps == [.write, .write, .write, .finished])
}

@Test func riderPickingAnotherLevelWins() {
    var write = LevelWrite(target: .eco)
    _ = write.update(c21Stats(speedKmh: 0, level: .normal), at: start)

    #expect(write.update(c21Stats(speedKmh: 0, level: .sport), at: start + 4) == .finished)
}

@Test func nothingIsWrittenWhenAlreadyAtTheLevelOrOff() {
    var same = LevelWrite(target: .normal)
    var off = LevelWrite(target: .eco)

    #expect(same.update(c21Stats(speedKmh: 0, level: .normal), at: start) == .finished)
    #expect(off.update(c21Stats(speedKmh: 0, level: .normal, controllerOn: false), at: start) == .finished)
}
