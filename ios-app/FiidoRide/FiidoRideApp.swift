import SwiftData
import SwiftUI

@main
struct FiidoRideApp: App {
    private let container: ModelContainer
    private let uploads: RideUploads?
    private let summaries: RideSummaries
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
        let summaries = RideSummaries(container: container)
        let recorder = RideRecorder(context: container.mainContext, location: location, uploads: uploads, summaries: summaries)
        self.container = container
        self.uploads = uploads
        self.summaries = summaries
        _settings = State(initialValue: settings)
        _location = State(initialValue: location)
        _recorder = State(initialValue: recorder)
        _bike = State(initialValue: BikeConnection(settings: settings, recorder: recorder, location: location))
    }

    var body: some Scene {
        WindowGroup {
            RootView(uploads: uploads, summaries: summaries)
                .environment(settings)
                .environment(location)
                .environment(recorder)
                .environment(bike)
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    let uploads: RideUploads?
    let summaries: RideSummaries
    @Environment(LocationTracker.self) private var location
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Live", systemImage: "gauge.with.dots.needle.67percent") { RideView() }
            Tab("Rides", systemImage: "list.bullet.rectangle.portrait") { RidesView() }
            Tab("Settings", systemImage: "gearshape") { SettingsView() }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .task { location.requestAuthorization() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                uploads?.start()
                summaries.start()
            }
        }
    }
}
