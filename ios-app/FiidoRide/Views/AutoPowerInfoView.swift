import SwiftUI
import UserNotifications

/// What auto power's optional extras are for, with the controls to set them.
struct AutoPowerInfoView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    AutoPowerNotificationsToggle()
                } footer: {
                    Text("Tells you when the bike switches on or off by itself, and warns you if it didn't switch off after you walked away.")
                }
                Section {
                    HomeRow()
                } footer: {
                    Text("Near home, the bike waits until you're closer before switching on, so passing by where it's parked doesn't wake it. Set this while you're at home.")
                }
            }
            .navigationTitle("Auto power")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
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
