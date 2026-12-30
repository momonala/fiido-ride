import CoreLocation
import FiidoKit
import MapKit
import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BikeConnection.self) private var bike
    @Environment(LocationTracker.self) private var location
    @State private var pairing = false
    @State private var info: SettingsInfo?

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section("Connection") {
                    Menu {
                        if bike.savedBike == nil {
                            EmptyView()
                        } else if bike.link == .released {
                            Button("Connect", systemImage: "link") { bike.connect() }
                        } else {
                            Button("Disconnect", systemImage: "link.badge.minus", role: .destructive) { bike.release() }
                        }
                        Button(bike.savedBike == nil ? "Choose bike" : "Change bike", systemImage: "bicycle") { pairing = true }
                            .disabled(bike.isRecording)
                    } label: {
                        MenuRow(title: "Bike", value: bike.link.label)
                    }
                }

                Section("Power") {
                    HStack {
                        Text("Auto power by proximity")
                            .accessibilityHidden(true)
                        InfoButton(title: "About auto power") { info = SettingsInfo(topics: [.autoPower]) }
                        Spacer()
                        Toggle("Auto power by proximity", isOn: $settings.autoPower)
                            .labelsHidden()
                    }
                    if settings.autoPower {
                        LabeledContent("State", value: bike.autoPowerStatus?.label ?? "–")
                        AutoPowerNotificationsToggle()
                        WheelRow(title: "On/off at", selection: $settings.autoPowerDbm,
                                 values: stride(from: -40.0, through: -100, by: -1).map { $0 }, unit: "dBm")
                        if settings.home != nil {
                            WheelRow(title: "On at home at", selection: $settings.homeAutoPowerOnDbm,
                                     values: stride(from: -30.0, through: settings.autoPowerDbm, by: -1).map { $0 }, unit: "dBm")
                        }
                        HomeRow()
                    }
                }

                Section {
                    WheelRow(title: "Eco above", selection: ecoAbove,
                             values: Array(stride(from: units.speed(kmh: 10).rounded(), through: units.speed(kmh: 30).rounded(), by: 1)),
                             unit: units.speedUnit)
                    WheelRow(title: "Normal below", selection: normalBelow,
                             values: Array(stride(from: units.speed(kmh: 5).rounded(), through: ecoAbove.wrappedValue, by: 0.5)),
                             unit: units.speedUnit, digits: 1)
                } header: {
                    HStack {
                        Text("Auto-Eco")
                        InfoButton(title: "About Auto-Eco") { info = SettingsInfo(topics: [.autoEco]) }
                    }
                }

                Section("Bike") {
                    HStack {
                        Text("Default startup mode")
                            .accessibilityHidden(true)
                        InfoButton(title: "About default startup mode") { info = SettingsInfo(topics: [.startupMode]) }
                        Spacer()
                        Picker("Default startup mode", selection: $settings.startupMode) {
                            ForEach(StartupMode.choices, id: \.self) { Text($0.name).tag($0) }
                        }
                        .labelsHidden()
                    }
                    Toggle("Speed Unlock", isOn: speedUnlock)
                        .disabled(bike.stats == nil)
                    Toggle("Light on after dark", isOn: $settings.lightsAfterDark)
                }

                Section("Display") {
                    Picker("Units", selection: $settings.units) {
                        ForEach(Units.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    Toggle("Keep screen on while riding", isOn: $settings.keepScreenOn)
                }

                if location.authorization != .authorizedAlways {
                    Section("Recording") {
                        Button("Allow location “Always”") {
                            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                        }
                    }
                }

                Section("Data") {
                    ExportButton()
                        .labelStyle(.titleOnly)
                }

                Section("Odometer") {
                    OdometerCard(liveKm: bike.myOdometerKm)
                }

                Section("Hardware") {
                    LabeledContent("Serial") {
                        TextField("–", text: $settings.serial)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                    }
                    LabeledContent("Display", value: version(.meter))
                    LabeledContent("Controller", value: version(.controller))
                    LabeledContent("Battery", value: version(.battery))
                }

                Section("About") {
                    LabeledContent("Version", value: info("CFBundleShortVersionString") ?? "–")
                    LabeledContent("Commit", value: info("FiidoGitCommit") ?? "–")
                    LabeledContent("Deployed", value: buildDate ?? "–")
                    LabeledContent("Weather") {
                        Link("Open-Meteo", destination: URL(string: "https://open-meteo.com")!)
                    }
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $info) {
                settings.settingsIntroShown = true
            } content: {
                SettingsInfoView(topics: $0.topics)
            }
            .onAppear {
                if !settings.settingsIntroShown { info = SettingsInfo(topics: SettingsTopic.allCases) }
            }
            .scrollDismissesKeyboard(.interactively)
            .sheet(isPresented: $pairing) { PairingView() }
        }
    }

    private var units: Units { settings.units }

    /// Rounded to the wheel's steps, so a speed saved in the other units still lands on a row.
    private var ecoAbove: Binding<Double> {
        Binding {
            units.speed(kmh: settings.thresholdKmh).rounded()
        } set: {
            settings.thresholdKmh = units.kmh(speed: $0)
        }
    }

    private var normalBelow: Binding<Double> {
        Binding {
            (units.speed(kmh: settings.thresholdKmh - settings.hysteresisKmh) * 2).rounded() / 2
        } set: {
            settings.hysteresisKmh = max(0, settings.thresholdKmh - units.kmh(speed: $0))
        }
    }

    private var speedUnlock: Binding<Bool> {
        Binding { bike.speedLimit == SpeedLimit.none } set: { bike.setSpeedLimit($0 ? .none : .legal) }
    }

    private func version(_ poll: Poll) -> String {
        bike.firmware[poll].map { "HW \($0.hardware) · SW \($0.software)" } ?? "–"
    }

    private func info(_ key: String) -> String? {
        Bundle.main.infoDictionary?[key] as? String
    }

    private var buildDate: String? {
        info("FiidoBuildDate")
            .flatMap { try? Date($0, strategy: .iso8601) }
            .map { "\($0.formatted(.dateTime.day().month(.abbreviated))) \($0.formatted(date: .omitted, time: .shortened))" }
    }
}

/// Bike total split two ways: previous owner vs mine, and old display vs the current one. Then battery cycles.
private struct OdometerCard: View {
    @Environment(\.units) private var units
    @Environment(AppSettings.self) private var settings
    @Query(filter: #Predicate<Ride> { !$0.isOpen }, sort: \Ride.start) private var closedRides: [Ride]
    @Query(Self.newestRide) private var latestRide: [Ride]
    let liveKm: Double?

    var body: some View {
        let displayKm = reading?.odometerKm
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Mine").font(.caption).foregroundStyle(.secondary)
                    Text(units.distanceText(km: displayKm.map { settings.myKm(displayKm: $0) }))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Bike total").font(.caption).foregroundStyle(.secondary)
                    Text(units.distanceText(km: displayKm.map { settings.bikeTotalKm(displayKm: $0) }))
                        .font(.title3.weight(.semibold))
                }
            }
            .monospacedDigit()

            if let displayKm {
                SplitBar(title: "Owner", text: { units.distanceText(km: $0) },
                         first: ("Before me", AppSettings.purchaseOdometerKm, Color.secondary.opacity(0.4)),
                         second: ("Mine", settings.myKm(displayKm: displayKm), Color.accentColor))
                SplitBar(title: "Display", text: { units.distanceText(km: $0) },
                         first: ("Old", AppSettings.oldDisplayAtSwapKm, Color.secondary.opacity(0.4)),
                         second: ("Current", displayKm, Color.neonGreen))
            }

            CycleCount(estimate: estimate, note: note)
        }
        .padding(.vertical, 6)
    }

    /// Live while connected, else where the latest ride left the display.
    private var reading: (odometerKm: Double, time: Date)? {
        if let liveKm { return (liveKm, .now) }
        return latestRide.first.map { ($0.endOdometerKm, $0.end) }
    }

    private static var newestRide: FetchDescriptor<Ride> {
        var descriptor = FetchDescriptor<Ride>(sortBy: [SortDescriptor(\.start, order: .reverse)])
        descriptor.fetchLimit = 1
        return descriptor
    }

    private var estimate: CycleEstimate? {
        closedRides.cycleEstimate(current: reading)
    }

    private var note: String {
        "Needs \(units.distanceText(km: CycleEstimate.minimumKm, digits: 0)) of assisted riding to estimate."
    }
}

/// Equivalent full cycles: what recorded rides used, plus every other km on the bike as if ridden in Normal.
private struct CycleCount: View {
    @Environment(\.units) private var units
    let estimate: CycleEstimate?
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Battery cycles").font(.caption).foregroundStyle(.secondary)
                    Text(estimate.map { "≈ \(number($0.cycles, digits: 0))" } ?? "–")
                        .font(.title3.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Full charge").font(.caption).foregroundStyle(.secondary)
                    Text(estimate.map { "≈ \(units.distanceText(km: 100 / $0.percentPerKm, digits: 0))" } ?? "–")
                        .font(.title3.weight(.semibold))
                }
            }
            .monospacedDigit()

            if let estimate {
                SplitBar(title: "Cycles", text: { number($0) },
                         first: ("Estimated", estimate.estimatedCycles, Color.secondary.opacity(0.4)),
                         second: ("Measured", estimate.measuredCycles, Color.accentColor))
            } else {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SplitBar: View {
    let title: String
    let text: (Double) -> String
    let first: (name: String, value: Double, color: Color)
    let second: (name: String, value: Double, color: Color)

    var body: some View {
        let total = first.value + second.value
        let share = total > 0 ? first.value / total : 0
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    Rectangle().fill(first.color).frame(width: (geometry.size.width - 2) * share)
                    Rectangle().fill(second.color)
                }
                .clipShape(.capsule)
            }
            .frame(height: 10)
            HStack {
                legend(first)
                Spacer()
                legend(second)
            }
            .font(.caption)
            .monospacedDigit()
        }
    }

    private func legend(_ part: (name: String, value: Double, color: Color)) -> some View {
        HStack(spacing: 4) {
            Text(part.name).foregroundStyle(.secondary)
            Text(text(part.value)).fontWeight(.semibold)
        }
    }
}

/// Where auto power never switches the bike on.
/// A settings row that opens a menu: the title, its current value and the menu chevron.
private struct MenuRow: View {
    let title: String
    let value: String
    var busy = false

    var body: some View {
        LabeledContent {
            if busy {
                ProgressView()
            } else {
                HStack(spacing: 4) {
                    Text(value)
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
                .foregroundStyle(.secondary)
            }
        } label: {
            Text(title).foregroundStyle(.primary)
        }
    }
}

struct HomeRow: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LocationTracker.self) private var location
    @State private var locating = false
    @State private var failure: String?

    var body: some View {
        if let home = settings.home {
            Map(initialPosition: .camera(MapCamera(centerCoordinate: home, distance: AppSettings.homeRadiusMeters * 8)),
                interactionModes: []) {
                MapCircle(center: home, radius: AppSettings.homeRadiusMeters)
                    .foregroundStyle(.purple.opacity(0.25))
                    .stroke(.purple, lineWidth: 2)
                Marker("Home", systemImage: "house.fill", coordinate: home)
                    .tint(.purple)
            }
            .id("\(home.latitude),\(home.longitude)")
            .frame(height: 140)
            .listRowInsets(EdgeInsets())
        }
        Group {
            if settings.home == nil {
                Button {
                    Task { await setHome() }
                } label: {
                    LabeledContent("Set home here") {
                        if locating { ProgressView() }
                    }
                }
            } else {
                Menu {
                    Button("Move home here", systemImage: "location") { Task { await setHome() } }
                    Button("Clear home", systemImage: "trash", role: .destructive) { settings.home = nil }
                } label: {
                    MenuRow(title: "Home", value: "Set", busy: locating)
                }
            }
        }
        .disabled(locating)
        .failureAlert("Location unavailable", message: $failure)
    }

    private func setHome() async {
        locating = true
        defer { locating = false }
        if let fix = await location.currentLocation() {
            settings.home = fix.coordinate
        } else {
            failure = "No GPS fix."
        }
    }
}
