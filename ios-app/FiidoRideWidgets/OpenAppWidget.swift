import SwiftUI
import WidgetKit

@main
struct OpenAppWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "OpenApp", provider: StaticProvider()) { _ in
            BikeBadge()
        }
        .configurationDisplayName("Open Fiido Ride")
        .description("Tap the bike to open the app.")
        .supportedFamilies([.accessoryCircular])
    }
}

private struct BikeBadge: View {
    var body: some View {
        Image("Bike")
            .resizable()
            .scaledToFit()
            .padding(7)
            .widgetAccentable()
            .containerBackground(.clear, for: .widget)
            .accessibilityLabel("Open Fiido Ride")
    }
}

private struct StaticEntry: TimelineEntry {
    let date = Date.now
}

private struct StaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> StaticEntry { StaticEntry() }

    func getSnapshot(in context: Context, completion: @escaping (StaticEntry) -> Void) {
        completion(StaticEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StaticEntry>) -> Void) {
        completion(Timeline(entries: [StaticEntry()], policy: .never))
    }
}

#Preview(as: .accessoryCircular) {
    OpenAppWidget()
} timeline: {
    StaticEntry()
}
