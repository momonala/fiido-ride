import Charts
import CoreLocation
import FiidoKit
import MapKit
import SwiftData
import SwiftUI

struct RidesView: View {
    @Query(sort: \Ride.start, order: .reverse) private var rides: [Ride]
    @SceneStorage("ridesGrouping") private var mode = Mode.days
    @Environment(\.modelContext) private var context
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let grouping = mode.grouping {
                    list(grouping)
                } else {
                    StatsView()
                }
            }
            .animation(.smooth(duration: 0.25), value: mode)
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Group", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Self.sideMargin)
                .padding(.bottom, 8)
                .background(Color(uiColor: .systemGroupedBackground))
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: RideGroup.self) { RideDetailView(group: $0) }
        }
    }

    enum Mode: String, CaseIterable, Identifiable {
        case rides = "Rides", days = "Days", charges = "Charges", stats = "Stats"
        var id: Self { self }

        var grouping: RideGroup.Kind? {
            switch self {
            case .rides: .rides
            case .days: .days
            case .charges: .charges
            case .stats: nil
            }
        }
    }

    private func list(_ grouping: RideGroup.Kind) -> some View {
        List {
            if grouping == .rides {
                ForEach(rides) { ride in
                    let single = RideGroup(kind: .rides, rides: [ride])
                    NavigationLink(value: single) { GroupRow(group: single) }
                        .listRowInsets(.horizontal, Self.rowInset)
                        .navigationLinkIndicatorVisibility(.hidden)
                        .deleteDisabled(ride.isOpen)
                }
                .onDelete { offsets in
                    do {
                        try offsets.map { rides[$0] }.forEach(context.deleteRide)
                    } catch {
                        failure = error.localizedDescription
                    }
                }
            } else {
                ForEach(RideGroup.grouping(rides.reversed(), by: grouping)) { group in
                    NavigationLink(value: group) { GroupRow(group: group) }
                        .listRowInsets(.horizontal, Self.rowInset)
                        .navigationLinkIndicatorVisibility(.hidden)
                }
            }
        }
        .contentMargins(.horizontal, Self.sideMargin, for: .scrollContent)
        .contentMargins(.top, Self.topMargin, for: .scrollContent)
        .overlay {
            if rides.isEmpty {
                ContentUnavailableView("No rides", systemImage: "bicycle")
            }
        }
        .failureAlert("Delete failed", message: $failure)
    }

    static let sideMargin: CGFloat = 12
    static let topMargin: CGFloat = 4
    private static let rowInset: CGFloat = 16
}

private struct GroupRow: View {
    @Environment(\.units) private var units
    let group: RideGroup
    @ScaledMetric(relativeTo: .subheadline) private var figureSize = 13.5

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(group.title).font(.headline)
                if group.isOpen {
                    Text("Live").font(.caption.bold()).foregroundStyle(.green)
                } else if UploadEndpoint.configured != nil {
                    Spacer()
                    let waiting = group.rides.contains(where: \.awaitsUpload)
                    let uploaded = !waiting && group.rides.allSatisfy { $0.uploadedAt != nil }
                    if waiting || uploaded {
                        Image(systemName: uploaded ? "checkmark.icloud" : "icloud.and.arrow.up")
                            .imageScale(.small)
                            .scaleEffect(0.9)
                            .foregroundStyle(uploaded ? .green : .secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .animation(.smooth, value: uploaded)
                    }
                }
            }
            HStack(spacing: 0) {
                RowFigure(units.distanceText(km: group.distanceKm), icon: "point.topleft.down.to.point.bottomright.curvepath", width: 74)
                Spacer(minLength: 4)
                RowFigure(Duration.seconds(group.duration).formatted(.time(pattern: .hourMinute)), icon: "clock", width: 50)
                Spacer(minLength: 4)
                RowFigure("\(group.batteryUsed)%", icon: "battery.50percent", width: 58)
                Spacer(minLength: 4)
                RowFigure(units.distanceText(km: group.batteryPerKm.map { 100 / $0 }, digits: 0), icon: "fuelpump.fill", width: 60)
                if group.kind != .rides {
                    Spacer(minLength: 4)
                    RowFigure("\(group.rides.count)", icon: "bicycle", width: 34)
                }
            }
            .font(.system(size: figureSize))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

/// An icon hugging its value, in a fixed-width column so figures line up from row to row.
private struct RowFigure: View {
    let value: String
    let icon: String
    @ScaledMetric private var width: CGFloat

    init(_ value: String, icon: String, width: CGFloat) {
        self.value = value
        self.icon = icon
        _width = ScaledMetric(wrappedValue: width, relativeTo: .subheadline)
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .imageScale(.small)
            Text(value)
        }
        .frame(width: width, alignment: .leading)
    }
}

private extension RideGroup {
    var title: String {
        switch kind {
        case .rides: start.formatted(.dateTime.weekday().day().month().hour().minute())
        case .days: start.formatted(.dateTime.weekday().day().month())
        case .charges: "\(startsAfterCharge ? "Charged" : "From") \(start.formatted(.dateTime.day().month()))"
        }
    }
}

/// Distance up top, then a labelled row each for speed, elevation, battery and assist.
private struct RideSummary: View {
    @Environment(\.units) private var units
    let group: RideGroup
    let timeInLevel: [(level: AssistLevel, seconds: Double)]
    let elevations: [Elevation]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(number(units.distance(km: group.distanceKm)))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText(value: group.distanceKm))
                    .animation(.smooth(duration: 0.25), value: group.distanceKm)
                Text(units.distanceUnit)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(group.title)
                    Text(subtitle)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .monospacedDigit()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    SectionLabel("Speed", icon: "speedometer")
                    Stat("Average", units.speedText(kmh: averageSpeed))
                    Stat("Top", units.speedText(kmh: group.maxSpeedKmh))
                }
                if !elevations.isEmpty {
                    GridRow {
                        SectionLabel("Elevation", icon: "mountain.2")
                        Stat("Climb", units.heightText(meters: elevations.map(\.climbMeters).reduce(0, +)))
                        Stat("Descent", units.heightText(meters: elevations.map(\.descentMeters).reduce(0, +)))
                    }
                }
                GridRow {
                    SectionLabel("Battery", icon: "battery.75percent")
                    Stat("Used", "\(group.batteryUsed)%")
                    Stat("Per \(units.distanceUnit)", formatted(group.batteryPerKm.map { units.perUnit(perKm: $0) }, "%"))
                    Stat("Full charge", units.distanceText(km: group.batteryPerKm.map { 100 / $0 }, digits: 0))
                }
                if group.kind == .rides {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        BatteryBar(start: group.startBattery, end: group.endBattery)
                            .gridCellColumns(Self.statColumns)
                    }
                }
                if !timeInLevel.isEmpty {
                    GridRow {
                        SectionLabel("Assist", icon: "bolt.fill")
                        LevelSplit(timeInLevel: timeInLevel)
                            .gridCellColumns(Self.statColumns)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private static let statColumns = 3

    private var subtitle: String {
        let time = Duration.seconds(group.duration).formatted(.time(pattern: .hourMinuteSecond))
        return group.kind == .rides ? time : "\(time) · \(group.rides.count) rides"
    }

    private var averageSpeed: Double? {
        group.duration > 0 ? group.distanceKm / (group.duration / 3600) : nil
    }
}

struct Stat: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.25), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SectionLabel: View {
    let title: String
    let icon: String

    init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Image(systemName: icon)
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(width: 28)
            .accessibilityLabel(title)
    }
}

/// A list section titled inside its card.
struct CardSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        Section {
            Label(title, systemImage: icon)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowInsets(.bottom, 0)
                .listRowSeparator(.hidden)
            content
        }
    }
}

/// Solid up to the battery left at the end, faded over what was used.
private struct BatteryBar: View {
    let start: Int
    let end: Int

    var body: some View {
        let color = Color.battery(end)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.fill.tertiary)
                    Capsule().fill(color.opacity(0.35))
                        .frame(width: width * fraction(max(start, end)))
                    Capsule().fill(color)
                        .frame(width: width * fraction(end))
                }
            }
            .frame(height: 10)
            Text("\(start)% → \(end)%")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func fraction(_ percent: Int) -> CGFloat {
        CGFloat(min(max(percent, 0), 100)) / 100
    }
}

/// Share of time in each assist level as one stacked bar.
struct LevelSplit: View {
    let timeInLevel: [(level: AssistLevel, seconds: Double)]

    var body: some View {
        let total = timeInLevel.map(\.seconds).reduce(0, +)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(timeInLevel, id: \.level) { slice in
                        Rectangle()
                            .fill(slice.level.color)
                            .frame(width: max(0, (geometry.size.width - 2 * CGFloat(timeInLevel.count - 1)) * slice.seconds / total))
                    }
                }
                .clipShape(.capsule)
            }
            .frame(height: 10)
            HStack(spacing: 14) {
                ForEach(timeInLevel, id: \.level) { slice in
                    HStack(spacing: 5) {
                        Circle().fill(slice.level.color).frame(width: 7, height: 7)
                        Text(slice.level.name)
                        Text(Duration.seconds(slice.seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
    }
}

private struct SpeedOverTime: View {
    @Environment(\.units) private var units
    let runs: [(level: AssistLevel?, samples: [RideSample])]
    let thresholdKmh: Double

    var body: some View {
        Chart {
            ForEach(runs.indices, id: \.self) { run in
                ForEach(runs[run].samples) {
                    LineMark(x: .value("Time", $0.time), y: .value("Speed", units.speed(kmh: $0.speedKmh)), series: .value("Run", run))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(runs[run].level?.color ?? .gray)
                }
            }
            RuleMark(y: .value("Eco above", units.speed(kmh: thresholdKmh)))
                .foregroundStyle(.purple)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .chartXAxisLabel("Time", position: .bottom, alignment: .center)
        .chartYAxisLabel(units.speedUnit, position: .trailing, alignment: .center)
        .pinchZoom(xLength: timeSpan(runs.flatMap(\.samples).map(\.time)))
    }
}

private func timeSpan(_ times: [Date]) -> TimeInterval {
    guard let first = times.min(), let last = times.max() else { return 0 }
    return last.timeIntervalSince(first)
}

/// Pinch to zoom the x axis, drag to pan once zoomed, double-tap to reset. Unzoomed, horizontal swipes go to the page view.
private struct PinchZoom: ViewModifier {
    let xLength: Double
    @State private var zoom = 1.0
    @GestureState(resetTransaction: Transaction(animation: Self.settle)) private var pinch = 1.0

    func body(content: Content) -> some View {
        let scale = Self.rubberBanded(zoom * pinch)
        content
            .chartScrollableAxes(scale > 1 ? .horizontal : [])
            .chartXVisibleDomain(length: max(xLength, Self.smallestLength) / scale)
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinch) { value, state, _ in state = value.magnification }
                    .onEnded { value in withAnimation(Self.settle) { zoom = Self.clamped(zoom * value.magnification) } }
            )
            .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = 1 } }
    }

    private static func clamped(_ scale: Double) -> Double { min(max(scale, 1), maxZoom) }

    private static func rubberBanded(_ scale: Double) -> Double {
        let limit = clamped(scale)
        let overshoot = log(scale / limit)
        guard overshoot != 0 else { return scale }
        let reach = log(maxOvershootFactor)
        let resisted = (1 - 1 / (abs(overshoot) * rubberBandStiffness / reach + 1)) * reach
        return limit * exp(overshoot < 0 ? -resisted : resisted)
    }

    private static let settle = Animation.spring(duration: 0.35)
    private static let maxZoom = 20.0
    private static let maxOvershootFactor = 1.5
    private static let rubberBandStiffness = 0.55
    private static let smallestLength = 1.0
}

private extension View {
    func pinchZoom(xLength: Double) -> some View { modifier(PinchZoom(xLength: xLength)) }
}

/// Battery % against distance from the start of the group.
private struct BatteryChart: View {
    @Environment(\.units) private var units
    let samples: [RideSample]

    var body: some View {
        Chart(samples) { sample in
            LineMark(x: .value("Distance", units.distance(km: sample.distanceKm)), y: .value("%", sample.battery),
                     series: .value("Ride", sample.rideID.uuidString))
        }
        .chartYScale(domain: 0...100)
        .chartXAxisLabel(units.distanceUnit, position: .bottom, alignment: .center)
        .chartYAxisLabel("%", position: .trailing, alignment: .center)
        .pinchZoom(xLength: units.distance(km: samples.map(\.distanceKm).max() ?? 0))
    }
}

private struct SpeedDensity: View {
    @Environment(\.units) private var units
    let points: [DensityPoint]
    let thresholdKmh: Double

    var body: some View {
        let levels = AssistLevel.allCases.filter { level in points.contains { $0.level == level } }
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Speed", units.speed(kmh: point.kmh)), y: .value("Time", units.perUnit(perKm: point.minutesPerKmh)), stacking: .unstacked)
                    .foregroundStyle(by: .value("Level", point.level.name))
                    .opacity(0.2)
                LineMark(x: .value("Speed", units.speed(kmh: point.kmh)), y: .value("Time", units.perUnit(perKm: point.minutesPerKmh)))
                    .foregroundStyle(by: .value("Level", point.level.name))
            }
            RuleMark(x: .value("Eco above", units.speed(kmh: thresholdKmh)))
                .foregroundStyle(.purple)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .chartForegroundStyleScale(domain: levels.map(\.name), range: levels.map(\.color))
        .chartLegend(.hidden)
        .chartXAxisLabel(units.speedUnit, position: .bottom, alignment: .center)
        .chartYAxisLabel("min per \(units.speedUnit)", position: .trailing, alignment: .center)
        .pinchZoom(xLength: units.speed(kmh: points.map(\.kmh).max() ?? 0))
    }
}

/// Minutes per km/h moving at one assist level, at one point of a smoothed speed distribution.
private struct DensityPoint: Identifiable {
    let level: AssistLevel
    let kmh: Double
    let minutesPerKmh: Double
    var id: String { "\(level.rawValue)-\(kmh)" }

    static func curves(_ secondsAtSpeed: [AssistLevel: [Double: Double]]) -> [DensityPoint] {
        let top = (secondsAtSpeed.values.flatMap(\.keys).max() ?? 0) + bandwidthKmh * 3
        let grid = stride(from: 0, through: top, by: gridStepKmh).map { $0 }
        return secondsAtSpeed.flatMap { level, seconds in
            zip(grid, Density.curve(weights: seconds, at: grid, bandwidth: bandwidthKmh)).map {
                DensityPoint(level: level, kmh: $0, minutesPerKmh: $1 / 60)
            }
        }
    }

    private static let bandwidthKmh = 1.0
    private static let gridStepKmh = 0.25
}

private struct AltitudeSample: Identifiable {
    let rideID: UUID
    let time: Date
    /// From the start of the first ride in the group.
    let distanceKm: Double
    let meters: Double
    var id: Date { time }
}

private struct RideSample: Identifiable {
    let rideID: UUID
    let time: Date
    let speedKmh: Double
    /// From the start of the first ride in the group.
    let distanceKm: Double
    let battery: Int
    let level: AssistLevel?
    var id: Date { time }
}

struct RideDetailView: View {
    let group: RideGroup
    @Environment(\.modelContext) private var context
    @Environment(AppSettings.self) private var settings
    @Environment(\.units) private var units
    @State private var samples: [RideSample] = []
    @State private var routes: [[CLLocationCoordinate2D]] = []
    @State private var timeInLevel: [(level: AssistLevel, seconds: Double)] = []
    @State private var elevations: [Elevation] = []
    @State private var altitudes: [AltitudeSample] = []
    @State private var speedDensity: [DensityPoint] = []

    var body: some View {
        List {
            Section {
                RideSummary(group: group, timeInLevel: timeInLevel, elevations: elevations)
            }
            if routes.contains(where: { $0.count > 1 }) {
                Section {
                    Map(interactionModes: [.zoom, .pan]) {
                        ForEach(routes.indices, id: \.self) { index in
                            MapPolyline(coordinates: routes[index]).stroke(.purple, lineWidth: 4)
                        }
                    }
                    .frame(height: 240)
                    .listRowInsets(EdgeInsets())
                }
            }
            if !samples.isEmpty {
                CardSection("Speed", icon: "speedometer") {
                    TabView {
                        SpeedDensity(points: speedDensity, thresholdKmh: settings.thresholdKmh)
                            .padding(.top, Self.chartTopRoom)
                            .padding(.bottom, Self.pageDotsHeight)
                        SpeedOverTime(runs: levelRuns, thresholdKmh: settings.thresholdKmh)
                            .padding(.top, Self.chartTopRoom)
                            .padding(.bottom, Self.pageDotsHeight)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                    .indexViewStyle(.page(backgroundDisplayMode: .never))
                    .listRowInsets(Self.pagedChartInsets)
                    .frame(height: 200 + Self.chartTopRoom + Self.pageDotsHeight)
                }
                CardSection("Battery", icon: "battery.100percent") {
                    BatteryChart(samples: samples)
                        .frame(height: 180)
                        .padding(.top, Self.chartTopRoom)
                }
                if !altitudes.isEmpty {
                    CardSection("Altitude", icon: "mountain.2") {
                        Chart(altitudes) {
                            LineMark(x: .value("Distance", units.distance(km: $0.distanceKm)), y: .value("Altitude", units.height(meters: $0.meters)),
                                     series: .value("Ride", $0.rideID.uuidString))
                                .foregroundStyle(.brown)
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .chartXAxisLabel(units.distanceUnit, position: .bottom, alignment: .center)
                        .chartYAxisLabel(units.heightUnit, position: .trailing, alignment: .center)
                        .pinchZoom(xLength: units.distance(km: altitudes.map(\.distanceKm).max() ?? 0))
                        .frame(height: 160)
                        .padding(.top, Self.chartTopRoom)
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .contentMargins(.top, 4, for: .scrollContent)
        .task(id: group.isOpen) {
            load()
            while group.isOpen, (try? await Task.sleep(for: .seconds(Self.openRideReloadSeconds))) != nil { load() }
        }
    }

    private static let openRideReloadSeconds = 10.0
    private static let maxChartPoints = 1500
    private static let maxGroupChartPoints = 300
    private static let pageDotsHeight: CGFloat = 34
    private static let pagedChartInsets = EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16)
    private static let chartTopRoom: CGFloat = 12

    /// Stretches of one ride at one assist level, each sharing its first sample with the previous stretch so the line stays joined.
    private var levelRuns: [(level: AssistLevel?, samples: [RideSample])] {
        var runs: [(level: AssistLevel?, samples: [RideSample])] = []
        var previous: RideSample?
        for sample in samples {
            if let previous, previous.rideID == sample.rideID, previous.level == sample.level {
                runs[runs.count - 1].samples.append(sample)
            } else {
                let joined = previous.flatMap { $0.rideID == sample.rideID ? [$0] : nil } ?? []
                runs.append((sample.level, joined + [sample]))
            }
            previous = sample
        }
        return runs
    }

    private func load() {
        let statsRegister = Int(Poll.stats.rawValue)
        let motorRegister = Int(Poll.motor.rawValue)
        var seconds: [AssistLevel: Double] = [:]
        var secondsAtSpeed: [AssistLevel: [Double: Double]] = [:]
        var all: [RideSample] = []
        var routes: [[CLLocationCoordinate2D]] = []
        var elevations: [Elevation] = []
        var altitudes: [AltitudeSample] = []

        var coveredKm = 0.0
        for ride in group.rides {
            let id = ride.id
            let frames = (try? context.fetch(FetchDescriptor<RawFrame>(
                predicate: #Predicate { $0.rideID == id && ($0.register == statsRegister || $0.register == motorRegister) },
                sortBy: [SortDescriptor(\.time)]
            ))) ?? []
            var battery = ride.startBattery
            let rideSamples = frames.compactMap { frame -> RideSample? in
                let payload = [UInt8](frame.payload)
                if let motor = Motor(payload: payload) {
                    battery = motor.batteryPercent
                    return nil
                }
                return Stats(payload: payload).map {
                    RideSample(rideID: id, time: frame.time, speedKmh: $0.speedKmh,
                               distanceKm: coveredKm + $0.totalKm - ride.startOdometerKm, battery: battery, level: $0.level)
                }
            }
            for stretch in MovingStretch.stretches(rideSamples.map { ($0.time, $0.speedKmh, $0.level) }) {
                seconds[stretch.level, default: 0] += stretch.seconds
                secondsAtSpeed[stretch.level, default: [:]][stretch.speedKmh, default: 0] += stretch.seconds
            }
            all += rideSamples
            let rideStartKm = coveredKm
            coveredKm += ride.distanceKm

            let points = (try? context.fetch(FetchDescriptor<LocationPoint>(
                predicate: #Predicate { $0.rideID == id },
                sortBy: [SortDescriptor(\.time)]
            ))) ?? []
            routes.append(points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) })

            let accurate = points.accurate
            if accurate.count > 1 {
                let elevation = Elevation(altitudes: accurate.map(\.altitude))
                elevations.append(elevation)
                let trackKm = points.trackKm(scaledTo: ride.distanceKm)
                altitudes += zip(accurate, elevation.smoothed).map { point, meters in
                    AltitudeSample(rideID: id, time: point.time, distanceKm: rideStartKm + (trackKm[point.time] ?? 0), meters: meters)
                }
            }
        }

        timeInLevel = AssistLevel.allCases.compactMap { level in seconds[level].map { (level, $0) } }
        speedDensity = DensityPoint.curves(secondsAtSpeed)
        let maxPoints = group.kind == .rides ? Self.maxChartPoints : Self.maxGroupChartPoints
        let step = max(1, all.count / maxPoints)
        samples = stride(from: 0, to: all.count, by: step).map { start in
            let window = all[start..<min(start + step, all.count)].filter { $0.rideID == all[start].rideID }
            let middle = window[window.startIndex + window.count / 2]
            return RideSample(rideID: middle.rideID, time: middle.time,
                              speedKmh: window.map(\.speedKmh).reduce(0, +) / Double(window.count),
                              distanceKm: middle.distanceKm, battery: middle.battery, level: middle.level)
        }
        self.routes = routes
        self.elevations = elevations
        let altitudeStep = max(1, altitudes.count / maxPoints)
        self.altitudes = stride(from: 0, to: altitudes.count, by: altitudeStep).map { altitudes[$0] }
    }
}

private extension [LocationPoint] {
    /// Each fix's distance along the track from the first fix, stretched so the whole track measures `totalKm`.
    func trackKm(scaledTo totalKm: Double) -> [Date: Double] {
        var along = [0.0]
        for (previous, point) in zip(self, dropFirst()) {
            let step = CLLocation(latitude: previous.latitude, longitude: previous.longitude)
                .distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
            along.append(along[along.count - 1] + step / 1000)
        }
        let scale = (along.last ?? 0) > 0 ? totalKm / along[along.count - 1] : 0
        return Dictionary(zip(map(\.time), along.map { $0 * scale }), uniquingKeysWith: { first, _ in first })
    }
}
