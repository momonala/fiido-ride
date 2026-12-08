import Foundation

public struct AutoPowerConfig: Sendable {
    /// Closer than this (stronger signal) is near: switches on and arms. Further is away: switches off.
    public var thresholdRssi: Double = -60
    /// Replaces `thresholdRssi` for switching on near home.
    public var homeOnRssi: Double = -50
    public var awayFor: TimeInterval = 1
    public var absenceForArrival: TimeInterval = 60
    public var retryAfter: TimeInterval = 3
    public var maxAttempts = 2
    /// Readings in a row at or above the switch-on threshold before switching on, so one stray strong reading can't.
    public var nearReadingsToPowerOn = 2
    /// Readings in a row below `thresholdRssi` while off before it counts as Away, so one stray weak reading can't.
    public var farReadingsForAway = 2

    public init() {}
}

/// Turns the bike on when the phone comes close after being away, and off when it walks away from a parked bike.
public struct AutoPower: Sendable {
    public enum Action: Equatable, Sendable { case powerOn, powerOff, gaveUp }

    public enum Status: Equatable, Sendable {
        /// Off but not Away, or on and since switch-on the phone hasn't been near it and it hasn't moved.
        case waiting
        case armed
        case leaving(since: Date)
        case switchingOff(sentAt: Date, attempts: Int)
        /// Off because the phone was away: auto-off, the bike dropped out of range for a while, it read far while off,
        /// or the app has just started.
        case away
    }

    public var config: AutoPowerConfig
    public private(set) var rssi: Double?
    public private(set) var status = Status.away
    private var linkLostAt: Date?
    private var recentReadings: [Double] = []
    private var farReadings = 0

    public init(config: AutoPowerConfig = AutoPowerConfig()) {
        self.config = config
    }

    public mutating func record(rssi value: Double) {
        rssi = value
        recentReadings = (recentReadings + [value]).suffix(config.nearReadingsToPowerOn)
        farReadings = value < config.thresholdRssi ? farReadings + 1 : 0
    }

    /// The bike dropped out of range. Disconnects the app asked for don't count.
    public mutating func linkLost(at time: Date) {
        linkLostAt = time
        rssi = nil
        recentReadings = []
        farReadings = 0
    }

    public mutating func reset() {
        status = .waiting
    }

    /// `atHome` switches on at `homeOnRssi` instead of `thresholdRssi`; switch-off is unaffected.
    public mutating func update(_ stats: Stats, at time: Date, atHome: Bool) -> Action? {
        if let linkLostAt, time.timeIntervalSince(linkLostAt) >= config.absenceForArrival { status = .away }
        linkLostAt = nil
        return stats.controllerOn ? whileOn(stats, at: time) : whileOff(atHome: atHome)
    }

    private mutating func whileOff(atHome: Bool) -> Action? {
        switch status {
        case .switchingOff, .away: status = .away
        case .waiting, .armed, .leaving: status = farReadings >= config.farReadingsForAway ? .away : .waiting
        }
        let onRssi = atHome ? config.homeOnRssi : config.thresholdRssi
        guard status == .away, recentReadings.count == config.nearReadingsToPowerOn,
              recentReadings.allSatisfy({ $0 >= onRssi }) else { return nil }
        status = .waiting
        return .powerOn
    }

    private mutating func whileOn(_ stats: Stats, at time: Date) -> Action? {
        switch status {
        case .switchingOff(let sentAt, let attempts):
            return retryOrGiveUp(stats, sentAt: sentAt, attempts: attempts, at: time)
        case .away:
            status = .waiting
        case .waiting, .armed, .leaving:
            break
        }
        guard let rssi else { return nil }
        if status == .waiting, rssi >= config.thresholdRssi || stats.speedKmh > 0 { status = .armed }
        guard status != .waiting else { return nil }
        guard stats.speedKmh == 0, rssi < config.thresholdRssi else {
            status = .armed
            return nil
        }
        let since = if case .leaving(let since) = status { since } else { time }
        guard time.timeIntervalSince(since) >= config.awayFor else {
            status = .leaving(since: since)
            return nil
        }
        status = .switchingOff(sentAt: time, attempts: 1)
        return .powerOff
    }

    private mutating func retryOrGiveUp(_ stats: Stats, sentAt: Date, attempts: Int, at time: Date) -> Action? {
        guard time.timeIntervalSince(sentAt) >= config.retryAfter else { return nil }
        if (rssi ?? -.infinity) >= config.thresholdRssi || stats.speedKmh > 0 {
            status = .armed
            return nil
        }
        guard attempts < config.maxAttempts else {
            reset()
            return .gaveUp
        }
        status = .switchingOff(sentAt: time, attempts: attempts + 1)
        return .powerOff
    }
}
