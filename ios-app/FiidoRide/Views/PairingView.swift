import SwiftUI

/// The bikes in range, to pick the one to connect to.
struct PairingView: View {
    @Environment(BikeConnection.self) private var bike
    @Environment(\.dismiss) private var dismiss
    @State private var unsaved: BikeConnection.NearbyBike?

    var body: some View {
        NavigationStack {
            List(bike.nearby) { found in
                Button {
                    if bike.savedBike == nil || bike.savedBike == found.id {
                        bike.pair(found.id)
                        dismiss()
                    } else {
                        unsaved = found
                    }
                } label: {
                    LabeledContent {
                        Text(formatted(found.signalDbm, "dBm", digits: 0)).monospacedDigit()
                    } label: {
                        Label(found.name, systemImage: "bicycle").foregroundStyle(.primary)
                    }
                }
            }
            .overlay {
                if bike.nearby.isEmpty {
                    if bike.link == .bluetoothOff {
                        ContentUnavailableView("Bluetooth off", systemImage: "antenna.radiowaves.left.and.right.slash")
                    } else {
                        ProgressView()
                    }
                }
            }
            .alert(unsaved?.name ?? "", isPresented: Binding { unsaved != nil } set: { if !$0 { unsaved = nil } },
                   presenting: unsaved) { found in
                Button("Ride without recording") {
                    bike.connect(to: found.id)
                    dismiss()
                }
                Button("This is my bike") {
                    bike.pair(found.id)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .navigationTitle("Choose bike")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .onAppear { bike.startPairing() }
        .onDisappear { bike.stopPairing() }
    }
}
