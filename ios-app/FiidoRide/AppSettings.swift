import CoreLocation
import FiidoKit
import Foundation
import Observation

@MainActor @Observable
final class AppSettings {
    private enum Key: String {
        case autoAssist, thresholdKmh, hysteresisKmh, keepScreenOn, autoPower, statusOpened, settingsIntroShown, autoPowerNotifications, autoPowerDbm, homeAutoPowerOnDbm, lightsAfterDark, home, serial, units, startupMode, lastLevel
    }

    var autoAssist: Bool { didSet { store(autoAssist, .autoAssist) } }
    var thresholdKmh: Double { didSet { store(thresholdKmh, .thresholdKmh) } }
    var hysteresisKmh: Double { didSet { store(hysteresisKmh, .hysteresisKmh) } }
    var keepScreenOn: Bool { didSet { store(keepScreenOn, .keepScreenOn) } }
    var autoPower: Bool { didSet { store(autoPower, .autoPower) } }
    var statusOpened: Bool { didSet { store(statusOpened, .statusOpened) } }
    var settingsIntroShown: Bool { didSet { store(settingsIntroShown, .settingsIntroShown) } }
    var autoPowerNotifications: Bool { didSet { store(autoPowerNotifications, .autoPowerNotifications) } }
    var autoPowerDbm: Double {
        didSet {
            store(autoPowerDbm, .autoPowerDbm)
            homeAutoPowerOnDbm = max(homeAutoPowerOnDbm, autoPowerDbm)
        }
    }
    var homeAutoPowerOnDbm: Double { didSet { store(homeAutoPowerOnDbm, .homeAutoPowerOnDbm) } }
    var lightsAfterDark: Bool { didSet { store(lightsAfterDark, .lightsAfterDark) } }
    /// Within `homeRadiusMeters` of this, auto power switches the bike on at `homeAutoPowerOnDbm`.
    var home: CLLocationCoordinate2D? {
        didSet {
            if let home { store([home.latitude, home.longitude], .home) } else { defaults.removeObject(forKey: Key.home.rawValue) }
        }
    }
    var serial: String { didSet { store(serial, .serial) } }
    var units: Units { didSet { store(units.rawValue, .units) } }
    var startupMode: StartupMode { didSet { store(startupMode.name, .startupMode) } }
    /// The level last ridden with Auto off, for `StartupMode.lastUsed`.
    var lastLevel: AssistLevel? { didSet { lastLevel.map { store(Int($0.rawValue), .lastLevel) } } }
    static let homeRadiusMeters: CLLocationDistance = 100

    static let purchaseOdometerKm = kilometres(infoKey: "FiidoPurchaseOdometerKm")
    static let oldDisplayAtSwapKm = kilometres(infoKey: "FiidoOldDisplayKm")
    static let beforeAppKmPerCharge = 50.0

    /// Set in Local.xcconfig; 0 when it isn't.
    private static func kilometres(infoKey: String) -> Double {
        (Bundle.main.object(forInfoDictionaryKey: infoKey) as? String).flatMap(Double.init) ?? 0
    }

    func bikeTotalKm(displayKm: Double) -> Double {
        Self.oldDisplayAtSwapKm + displayKm
    }

    func myKm(displayKm: Double) -> Double {
        bikeTotalKm(displayKm: displayKm) - Self.purchaseOdometerKm
    }

    var autoEcoConfig: AutoEcoConfig {
        AutoEcoConfig(thresholdKmh: thresholdKmh, hysteresisKmh: hysteresisKmh)
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let autoEco = AutoEcoConfig()
        autoAssist = defaults.object(forKey: Key.autoAssist.rawValue) as? Bool ?? true
        thresholdKmh = defaults.object(forKey: Key.thresholdKmh.rawValue) as? Double ?? autoEco.thresholdKmh
        hysteresisKmh = defaults.object(forKey: Key.hysteresisKmh.rawValue) as? Double ?? autoEco.hysteresisKmh
        keepScreenOn = defaults.object(forKey: Key.keepScreenOn.rawValue) as? Bool ?? true
        autoPower = defaults.object(forKey: Key.autoPower.rawValue) as? Bool ?? false
        statusOpened = defaults.object(forKey: Key.statusOpened.rawValue) as? Bool ?? false
        settingsIntroShown = defaults.object(forKey: Key.settingsIntroShown.rawValue) as? Bool ?? false
        autoPowerNotifications = defaults.object(forKey: Key.autoPowerNotifications.rawValue) as? Bool ?? false
        let autoPowerConfig = AutoPowerConfig()
        autoPowerDbm = defaults.object(forKey: Key.autoPowerDbm.rawValue) as? Double ?? autoPowerConfig.thresholdRssi
        homeAutoPowerOnDbm = defaults.object(forKey: Key.homeAutoPowerOnDbm.rawValue) as? Double ?? autoPowerConfig.homeOnRssi
        lightsAfterDark = defaults.object(forKey: Key.lightsAfterDark.rawValue) as? Bool ?? true
        serial = defaults.string(forKey: Key.serial.rawValue) ?? Bundle.main.object(forInfoDictionaryKey: "FiidoBikeSerial") as? String ?? ""
        units = defaults.string(forKey: Key.units.rawValue).flatMap(Units.init(rawValue:)) ?? Units(locale: .current)
        startupMode = defaults.string(forKey: Key.startupMode.rawValue).flatMap(StartupMode.init(name:)) ?? .auto
        lastLevel = (defaults.object(forKey: Key.lastLevel.rawValue) as? Int).flatMap { AssistLevel(rawValue: UInt8($0)) }
        home = (defaults.array(forKey: Key.home.rawValue) as? [Double]).flatMap { saved in
            saved.count == 2 ? CLLocationCoordinate2D(latitude: saved[0], longitude: saved[1]) : nil
        }
    }

    private func store(_ value: Any, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }
}
