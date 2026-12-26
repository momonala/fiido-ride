import SwiftUI
import UserNotifications

enum SettingsTopic: CaseIterable {
    case autoEco, autoPower, startupMode

    var title: String {
        switch self {
        case .autoEco: "Auto-Eco"
        case .autoPower: "Auto power"
        case .startupMode: "Default startup mode"
        }
    }
}

struct SettingsInfo: Identifiable {
    let topics: [SettingsTopic]
    var id: [SettingsTopic] { topics }
}

/// Explains settings one page at a time: all of them on the first visit, one from its info icon.
struct SettingsInfoView: View {
    let topics: [SettingsTopic]
    @State private var page = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isLast = page == topics.count - 1
        NavigationStack {
            Form {
                switch topics[page] {
                case .autoEco: AutoEcoInfo()
                case .autoPower: AutoPowerInfo()
                case .startupMode: StartupModeInfo()
                }
            }
            .navigationTitle(topics[page].title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(isLast ? "Done" : "Next") {
                        if isLast { dismiss() } else { page += 1 }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct AutoEcoInfo: View {
    @Environment(BikeConnection.self) private var bike

    var body: some View {
        InfoRow(symbol: "arrow.left.arrow.right", title: "Auto-Eco changes the level for you",
                text: "Normal mode from a start and when slow. Eco when riding faster.")
        InfoRow(symbol: "bolt.fill", title: "Need more power?",
                text: "Tap the Live screen twice. Get a Normal acceleration boost for \(Int(bike.boostDuration)) seconds.")
        InfoRow(symbol: "hand.raised", title: "Choose the level yourself",
                text: "Pick a level in the app or on the bike. Auto-Eco turns off, until you switch it on again.")
    }
}

private struct AutoPowerInfo: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Auto power by proximity", isOn: $settings.autoPower)
        } footer: {
            Text("The bike turns off when you walk away, and on when you come back.")
        }
        Section {
            AutoPowerNotificationsToggle()
        } footer: {
            Text("Get a message when the bike turns on or off by itself, or if it does not turn off.")
        }
        Section {
            HomeRow()
        } footer: {
            Text("Near home, the bike turns on only when you are very close. Set this when you are at home.")
        }
    }
}

private struct StartupModeInfo: View {
    var body: some View {
        Section {
            InfoRow(symbol: "arrow.left.arrow.right", title: "Auto-Eco", text: "Normal when slow. Eco when riding faster.")
            InfoRow(symbol: "clock.arrow.circlepath", title: "Last used", text: "The same mode as last time.")
            InfoRow(symbol: "pin", title: "A fixed level", text: "Always the level you pick. Auto-Eco is off.")
        } header: {
            Text("What mode the bike boots into")
        }
    }
}

struct AutoPowerNotificationsToggle: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Toggle("Notifications", isOn: Binding {
            settings.autoPowerNotifications
        } set: { on in
            settings.autoPowerNotifications = on
            if on { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        })
    }
}
