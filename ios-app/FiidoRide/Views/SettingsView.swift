import CoreLocation
import FiidoKit
import MapKit
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(BikeConnection.self) private var bike
    @Environment(LocationTracker.self) private var location
    @Environment(\.modelContext) private var context
    @Query private var rides: [Ride]
    @State private var confirmingDelete = false
    @State private var confirmingForget = false
    @State private var failure: String?

    var body: some View {
        @Bindable var settings = settings

        NavigationStack {
            Form {
                Section("Connection") {
                    LabeledContent("Status", value: bike.link.label)
                    if let name = bike.bikeName { LabeledContent("Bike", value: name) }
                    if bike.link == .released {
                        Button("Connect") { bike.connect() }
                    } else {
                        Button("Disconnect", role: .destructive) { bike.release() }
                    }
                    if let name = bike.bikeName {
                        Button("Forget bike", role: .destructive) { confirmingForget = true }
                            .disabled(bike.isRecording)
                            .confirmationDialog("Forget \(name)?", isPresented: $confirmingForget, titleVisibility: .visible) {
                                Button("Forget bike", role: .destructive) { bike.forget() }
                            }
                    }
                }

                Section("Power") {
                    Toggle("Auto power by proximity", isOn: $settings.autoPower)
                        .onChange(of: settings.autoPower) { _, on in
                            if on, settings.autoPowerNotifications { requestNotificationPermission() }
                        }
                    if settings.autoPower {
                        LabeledContent("State", value: bike.autoPowerStatus?.label ?? "–")
                        Toggle("Notifications", isOn: $settings.autoPowerNotifications)
                            .onChange(of: settings.autoPowerNotifications) { _, on in
                                if on { requestNotificationPermission() }
                            }
                        WheelRow(title: "On/off at", selection: $settings.autoPowerDbm,
                                 values: stride(from: -40.0, through: -100, by: -1).map { $0 }, unit: "dBm")
                        if settings.home != nil {
                            WheelRow(title: "On at home at", selection: $settings.homeAutoPowerOnDbm,
                                     values: stride(from: -30.0, through: settings.autoPowerDbm, by: -1).map { $0 }, unit: "dBm")
                        }
                        HomeRow()
                    }
                }

                Section("Auto-Eco") {
                    WheelRow(title: "Eco above", selection: $settings.thresholdKmh,
                             values: stride(from: 10.0, through: 30, by: 1).map { $0 }, unit: "km/h")
                    WheelRow(title: "Normal below", selection: normalBelow,
                             values: stride(from: 5.0, through: settings.thresholdKmh, by: 0.5).map { $0 }, unit: "km/h", digits: 1)
                }

                Section("Bike") {
                    Picker("Speed limit", selection: speedLimit) {
                        ForEach(SpeedLimit.allCases, id: \.self) { Text($0.name).tag(Optional($0)) }
                    }
                    .disabled(bike.stats == nil)
                    Toggle("Horn", isOn: flag(\.hornOn, bike.setHorn))
                        .disabled(bike.stats == nil)
                    Toggle("Key sound", isOn: flag(\.keySoundOn, bike.setKeySound))
                        .disabled(bike.stats == nil)
                    Toggle("Light on after dark", isOn: $settings.lightsAfterDark)
                }

                Section("Display") {
                    Toggle("Keep screen on while riding", isOn: $settings.keepScreenOn)
                }

                Section("Recording") {
                    Picker("Poll rate while riding", selection: $settings.ridingPollInterval) {
                        Text("4 per second").tag(0.25)
                        Text("2 per second").tag(0.5)
                        Text("1 per second").tag(1.0)
                    }
                    if location.authorization != .authorizedAlways {
                        Button("Allow location “Always”") {
                            UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                        }
                    }
                    Toggle("Discovery mode", isOn: $settings.discoveryMode)
                }

                Section("Data") {
                    ExportButton()
                        .labelStyle(.titleOnly)
                    Button("Delete all rides", role: .destructive) { confirmingDelete = true }
                        .confirmationDialog("Delete all rides?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                            Button("Delete all rides", role: .destructive, action: deleteAll)
                        }
                }

                Section("Odometer") {
                    OdometerCard(displayKm: bike.stats?.totalKm, closedRideCount: rides.count { !$0.isOpen })
                }

                Section("Hardware") {
                    if let serial = Bundle.main.object(forInfoDictionaryKey: "FiidoBikeSerial") as? String, !serial.isEmpty {
                        LabeledContent("Serial", value: serial)
                            .contextMenu {
                                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = serial }
                            }
                    }
                    LabeledContent("Display", value: version(.meter))
                    LabeledContent("Controller", value: version(.controller))
                    LabeledContent("Battery", value: version(.battery))
                }

                Section("About") {
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")
                    Link("Protocol reference", destination: URL(string: "https://github.com/dzikus/esphome-fiido-bms")!)
                }
            }
            .failureAlert("Delete failed", message: $failure)
            .navigationTitle("Settings")
        }
    }

    private var normalBelow: Binding<Double> {
        Binding {
            settings.thresholdKmh - settings.hysteresisKmh
        } set: {
            settings.hysteresisKmh = settings.thresholdKmh - $0
        }
    }

    private var speedLimit: Binding<SpeedLimit?> {
        Binding { bike.speedLimit } set: { $0.map(bike.setSpeedLimit) }
    }

    private func flag(_ key: KeyPath<Stats, Bool>, _ set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding { bike.stats?[keyPath: key] ?? false } set: { set($0) }
    }


    private func version(_ poll: Poll) -> String {
        bike.firmware[poll].map { "HW \($0.hardware) · SW \($0.software)" } ?? "–"
    }

    private func deleteAll() {
        do {
            try rides.filter { !$0.isOpen }.forEach(context.deleteRide)
        } catch {
            failure = error.localizedDescription
        }
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}

/// Bike total split two ways: previous owner vs mine, and old display vs the current one. Then battery cycles.
private struct OdometerCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.modelContext) private var context
    let displayKm: Double?
    let closedRideCount: Int
    @State private var cycleRides: Result<[CycleEstimate.Ride], Error>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Mine").font(.caption).foregroundStyle(.secondary)
                    Text(formatted(displayKm.map { settings.myKm(displayKm: $0) }, "km"))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Bike total").font(.caption).foregroundStyle(.secondary)
                    Text(formatted(displayKm.map { settings.bikeTotalKm(displayKm: $0) }, "km"))
                        .font(.title3.weight(.semibold))
                }
            }
            .monospacedDigit()

            if let displayKm {
                SplitBar(title: "Owner",
                         first: ("Before me", AppSettings.purchaseOdometerKm, Color.secondary.opacity(0.4)),
                         second: ("Mine", settings.myKm(displayKm: displayKm), Color.accentColor))
                SplitBar(title: "Display",
                         first: ("Old", AppSettings.oldDisplayAtSwapKm, Color.secondary.opacity(0.4)),
                         second: ("Current", displayKm, Color.neonGreen))
            }

            CycleCount(rides: cycleRides, displayKm: displayKm)
        }
        .padding(.vertical, 6)
        .task(id: closedRideCount) {
            let container = context.container
            do {
                cycleRides = .success(try await Task.detached { try await CycleRideLoader(modelContainer: container).load() }.value)
            } catch {
                cycleRides = .failure(error)
            }
        }
    }
}

/// Equivalent full cycles: what recorded rides used, plus every other km on the bike as if ridden in Normal.
private struct CycleCount: View {
    let rides: Result<[CycleEstimate.Ride], Error>?
    let displayKm: Double?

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
                    Text(estimate.map { "≈ \(formatted(100 / $0.percentPerKm, "km", digits: 0))" } ?? "–")
                        .font(.title3.weight(.semibold))
                }
            }
            .monospacedDigit()

            if let estimate {
                SplitBar(title: "Cycles",
                         first: ("Estimated", estimate.estimatedCycles, Color.secondary.opacity(0.4)),
                         second: ("Measured", estimate.measuredCycles, Color.accentColor),
                         unit: nil)
            } else if let note {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var estimate: CycleEstimate? {
        guard case .success(let rides) = rides else { return nil }
        return CycleEstimate(rides: rides, odometerOffsetKm: AppSettings.oldDisplayAtSwapKm, odometerKm: displayKm)
    }

    private var note: String? {
        switch rides {
        case nil: nil
        case .failure(let error): error.localizedDescription
        case .success: "Needs \(formatted(CycleEstimate.minimumKm, "km", digits: 0)) of assisted riding to estimate."
        }
    }
}

private struct SplitBar: View {
    let title: String
    let first: (name: String, value: Double, color: Color)
    let second: (name: String, value: Double, color: Color)
    var unit: String? = "km"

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
            Text(unit.map { formatted(part.value, $0) } ?? number(part.value)).fontWeight(.semibold)
        }
    }
}

/// Where auto power never switches the bike on.
private struct HomeRow: View {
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
        Button {
            Task { await setHome() }
        } label: {
            LabeledContent(settings.home == nil ? "Set home here" : "Move home here") {
                if locating { ProgressView() }
            }
        }
        .disabled(locating)
        .failureAlert("Location unavailable", message: $failure)
        if settings.home != nil {
            Button("Clear home", role: .destructive) { settings.home = nil }
        }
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
