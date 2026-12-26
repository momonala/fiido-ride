import Foundation

/// The assist mode the app sets each time the bike switches on.
public enum StartupMode: Hashable, Sendable {
    case auto
    case lastUsed
    case level(AssistLevel)

    public static let choices: [StartupMode] = [.auto, .lastUsed] + AssistLevel.allCases.map(StartupMode.level)

    public var name: String {
        switch self {
        case .auto: "Auto-Eco"
        case .lastUsed: "Last used"
        case .level(let level): level.name
        }
    }

    public init?(name: String) {
        guard let mode = Self.choices.first(where: { $0.name == name }) else { return nil }
        self = mode
    }
}

/// Sets one level and repeats the write until the bike reports it, which it may not on the first try right after
/// switch-on. Stops if the rider picks another level on the bike.
public struct LevelWrite: Sendable {
    public enum Step: Equatable, Sendable { case write, wait, finished }

    public let target: AssistLevel
    private var from: AssistLevel?
    private var sentAt: Date?
    private var attempts = 0
    private static let confirmTimeout: TimeInterval = 3
    private static let maxAttempts = 3

    public init(target: AssistLevel) {
        self.target = target
    }

    /// Feed every STATS sample until it returns `finished`.
    public mutating func update(_ stats: Stats, at now: Date) -> Step {
        guard stats.controllerOn, let level = stats.level, level != target else { return .finished }
        if let from, level != from { return .finished }
        from = level
        if let sentAt, now.timeIntervalSince(sentAt) < Self.confirmTimeout { return .wait }
        guard attempts < Self.maxAttempts else { return .finished }
        attempts += 1
        sentAt = now
        return .write
    }
}
