import SwiftData
import SwiftUI

@main
struct FiidoRideApp: App {
    private let container: ModelContainer
    private let pipeline: ClosedRidePipeline
    @State private var settings: AppSettings
    @State private var location: LocationTracker
    @State private var recorder: RideRecorder
    @State private var bike: BikeConnection

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(for: Ride.self, RawFrame.self, LocationPoint.self)
        } catch {
            fatalError("Could not open the ride database: \(error)")
        }
        let settings = AppSettings()
        let location = LocationTracker()
        let uploads = RideUploads(container: container)
        let pipeline = ClosedRidePipeline(container: container, uploads: uploads)
        let recorder = RideRecorder(context: container.mainContext, location: location, pipeline: pipeline)
        self.container = container
        self.pipeline = pipeline
        _settings = State(initialValue: settings)
        _location = State(initialValue: location)
        _recorder = State(initialValue: recorder)
        _bike = State(initialValue: BikeConnection(settings: settings, recorder: recorder, location: location))
    }

    var body: some Scene {
        WindowGroup {
            RootView(pipeline: pipeline)
                .environment(settings)
                .environment(location)
                .environment(recorder)
                .environment(bike)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    let pipeline: ClosedRidePipeline
    @Environment(LocationTracker.self) private var location
    @Environment(BikeConnection.self) private var bike
    @Environment(AppSettings.self) private var settings
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingAutoEcoInfo = false

    var body: some View {
        TabView {
            Tab("Live", systemImage: "gauge.with.dots.needle.67percent") { RideView() }
            Tab("Rides", systemImage: "list.bullet.rectangle.portrait") { RidesView() }
            Tab("Settings", systemImage: "gearshape") { SettingsView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .listSectionSpacing(4)
        .environment(\.defaultMinListRowHeight, 0)
        .alert("Not your bike", isPresented: .constant(bike.guest == .asking)) {
            Button("Ride without recording") { bike.rideAsGuest() }
            Button("This is my bike") { bike.makeMine() }
        } message: {
            Text("\(bike.bikeName ?? "This bike") isn't the bike saved as yours. Rides on it aren't recorded or uploaded.")
        }
        .sheet(isPresented: $showingAutoEcoInfo) {
            settings.autoEcoInfoShown = true
        } content: {
            AutoEcoInfoView()
        }
        .task {
            location.requestAuthorization()
            showingAutoEcoInfo = !settings.autoEcoInfoShown
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { pipeline.start() }
        }
    }
}
