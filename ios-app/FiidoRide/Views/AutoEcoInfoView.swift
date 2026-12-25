import SwiftUI

struct AutoEcoInfoView: View {
    @Environment(BikeConnection.self) private var bike
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                InfoRow(symbol: "arrow.left.arrow.right", title: "Auto-Eco changes the level for you",
                        text: "Normal mode from a start and when slow. Eco when riding faster.")
                InfoRow(symbol: "bolt.fill", title: "Need more power?",
                        text: "Tap the Live screen twice. Get a Normal acceleration boost for \(Int(bike.boostDuration)) seconds.")
                InfoRow(symbol: "hand.raised", title: "Choose the level yourself",
                        text: "Pick a level in the app or on the bike. Auto-Eco turns off, until you switch it on again.")
            }
            .navigationTitle("Auto-Eco")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
