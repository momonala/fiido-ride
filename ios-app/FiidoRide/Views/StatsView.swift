import Charts
import FiidoKit
import MapKit
import SwiftData
import SwiftUI

/// Totals for a month, a year or all time, stepping back through past periods.
struct StatsView: View {
    @Query(sort: \Ride.start) private var rides: [Ride]
    @SceneStorage("statsSpan") private var span = Period.Span.month
    @State private var anchor = Date.now
    @State private var routes: [[CLLocationCoordinate2D]] = []
    @State private var showsMap = false
    @Environment(\.modelContext) private var context
    private let rebuilt = RebuiltRides.all

    var body: some View {
        let period = Period(span: span, containing: anchor)
        let current = rides.filter { period.contains($0.start) }
        let currentRebuilt = rebuilt.filter { period.contains($0.start) }
        let rebuiltTracks = currentRebuilt.map { $0.track.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
        let currentAll = allRides.filter { period.contains($0.start) }
        List {
            if currentAll.isEmpty {
                ContentUnavailableView("No rides", systemImage: "bicycle", description: Text(period.title))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    PeriodSummary(period: period, all: currentAll, previousKm: previousKm(before: period))
                }
                if !current.isEmpty {
                    Section {
                        BatterySummary(rides: current, charges: charges(in: period))
                    }
                }
                PeriodMap(recorded: routes, rebuilt: rebuiltTracks) { showsMap = true }
                CardSection("Distance", icon: "point.topleft.down.to.point.bottomright.curvepath") {
                    DistanceChart(period: period, rides: current, rebuilt: currentRebuilt)
                        .frame(height: 160)
                        .padding(.top, 8)
                }
                let range = charges(in: period).compactMap(ChargeRange.init).sorted { $0.time < $1.time }
                if range.count > 1 {
                    CardSection("Range per charge", icon: "fuelpump.fill") {
                        RangeChart(points: range)
                            .frame(height: 160)
                            .padding(.top, 8)
                    }
                }
                CycleSection(rides: rides, period: period)
                let byTemperature = range.compactMap { charge in
                    charge.temperatureC.map { (time: charge.time, celsius: $0, km: charge.km) }
                }
                if byTemperature.count > 1 {
                    CardSection("Range per charge by temperature", icon: "thermometer.medium") {
                        TemperatureChart(points: byTemperature)
                            .padding(.top, 8)
                    }
                }
            }
        }
        .contentMargins(.horizontal, RidesView.sideMargin, for: .scrollContent)
        .contentMargins(.top, RidesView.topMargin, for: .scrollContent)
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Period", selection: $span) {
                ForEach(Period.Span.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, RidesView.sideMargin)
            .padding(.bottom, 8)
            .background(Color(uiColor: .systemGroupedBackground))
        }
        .simultaneousGesture(swipe(through: period))
        .onChange(of: span) { anchor = .now }
        .navigationDestination(isPresented: $showsMap) {
            TrackMap(recorded: routes, rebuilt: rebuiltTracks)
                .navigationTitle(period.title)
                .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: current.map(\.id)) { routes = PeriodMap.routes(of: current, in: context) }
    }

    /// Left for the next period, right for the one before, between the first ride and now.
    private func swipe(through period: Period) -> some Gesture {
        DragGesture(minimumDistance: Self.swipeMinimumPoints).onEnded { drag in
            let width = drag.translation.width
            guard abs(width) > abs(drag.translation.height) else { return }
            let step = width < 0 ? 1 : -1
            let canStep = step < 0
                ? (period.interval?.start ?? .distantPast) > (allRides.first?.start ?? .now)
                : !period.contains(.now)
            guard canStep, let date = period.stepped(by: step) else { return }
            withAnimation(.smooth(duration: 0.25)) { anchor = date }
        }
    }

    private static let swipeMinimumPoints: CGFloat = 30

    /// Distance over the same stretch of the previous period: to date when this one is still running.
    private func previousKm(before period: Period) -> (km: Double, title: String)? {
        guard let start = period.interval?.start, let previous = period.previous, let earlier = previous.interval else { return nil }
        let toDate = period.contains(.now)
        let end = toDate ? min(earlier.start.addingTimeInterval(Date.now.timeIntervalSince(start)), earlier.end) : earlier.end
        let km = allRides.filter { $0.start >= earlier.start && $0.start < end }.map(\.distanceKm).reduce(0, +)
        guard km > 0 else { return nil }
        return (km, toDate ? "\(previous.shortTitle) to date" : previous.shortTitle)
    }

    /// Recorded and rebuilt rides, oldest first.
    private var allRides: [any Riding] {
        (rebuilt as [any Riding] + rides as [any Riding]).sorted { $0.start < $1.start }
    }

    /// Charges that started in the period, grouped over all rides so a charge isn't cut at the period's edge.
    /// Recorded rides only: rebuilt ones have no battery readings.
    private func charges(in period: Period) -> [RideGroup] {
        RideGroup.grouping(rides, by: .charges).filter { period.contains($0.start) }
    }
}

struct Period {
    enum Span: String, CaseIterable, Identifiable {
        case month = "Month", year = "Year", all = "All time"
        var id: Self { self }
    }

    let span: Span
    /// Nil for all time.
    let interval: DateInterval?

    init(span: Span, containing date: Date) {
        self.span = span
        interval = switch span {
        case .month: Calendar.current.dateInterval(of: .month, for: date)
        case .year: Calendar.current.dateInterval(of: .year, for: date)
        case .all: nil
        }
    }

    func contains(_ date: Date) -> Bool {
        interval.map { $0.start <= date && date < $0.end } ?? true
    }

    var title: String {
        guard let start = interval?.start else { return "All time" }
        return span == .month ? start.formatted(.dateTime.month(.wide).year()) : start.formatted(.dateTime.year())
    }

    var shortTitle: String {
        guard let start = interval?.start else { return "All time" }
        return span == .month ? start.formatted(.dateTime.month(.abbreviated)) : start.formatted(.dateTime.year())
    }

    /// The period before this one, nil for all time.
    var previous: Period? {
        stepped(by: -1).map { Period(span: span, containing: $0) }
    }

    func stepped(by value: Int) -> Date? {
        guard let start = interval?.start, let step = calendarStep else { return nil }
        return Calendar.current.date(byAdding: step, value: value, to: start)
    }

    private var calendarStep: Calendar.Component? {
        switch span {
        case .month: .month
        case .year: .year
        case .all: nil
        }
    }
}

/// What Stats counts for both recorded rides and rides rebuilt from GPS.
protocol Riding {
    var start: Date { get }
    var distanceKm: Double { get }
    var duration: TimeInterval { get }
    var climbMeters: Double? { get }
    var maxSpeedKmh: Double { get }
}

extension Ride: Riding {}
extension RebuiltRide: Riding {}

/// Distance up top against the previous period, then a labelled row each for riding and speed, over recorded and
/// rebuilt rides.
private struct PeriodSummary: View {
    @Environment(\.units) private var units
    let period: Period
    /// Recorded and rebuilt, oldest first.
    let all: [any Riding]
    let previousKm: (km: Double, title: String)?

    var body: some View {
        let distanceKm = all.map(\.distanceKm).reduce(0, +)
        let duration = all.map(\.duration).reduce(0, +)
        let climbs = all.compactMap(\.climbMeters)

        VStack(alignment: .leading, spacing: 14) {
            if period.span != .all {
                Text(period.title)
                    .font(.headline)
                    .contentTransition(.numericText())
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(number(units.distance(km: distanceKm)))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText(value: distanceKm))
                Text(units.distanceUnit)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                comparison(distanceKm)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .monospacedDigit()

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
                GridRow {
                    SectionLabel("Riding", icon: "bicycle")
                    HStack(spacing: 12) {
                        Stat("Rides", "\(all.count)")
                        Stat("Days", "\(Set(all.map { Calendar.current.startOfDay(for: $0.start) }).count)")
                        Stat("Time", Duration.seconds(duration).formatted(.units(allowed: [.days, .hours], width: .narrow).locale(.posix)))
                        if !climbs.isEmpty {
                            Stat("Climb", units.heightText(meters: climbs.reduce(0, +)))
                        }
                    }
                    .gridCellColumns(3)
                }
                GridRow {
                    SectionLabel("Speed", icon: "speedometer")
                    Stat("Average", units.speedText(kmh: duration > 0 ? distanceKm / (duration / 3600) : nil))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Stat("Top", units.speedText(kmh: all.map(\.maxSpeedKmh).max()))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Stat("Per ride", units.distanceText(km: distanceKm / Double(all.count)))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func comparison(_ distanceKm: Double) -> some View {
        if let previousKm {
            let change = (distanceKm - previousKm.km) / previousKm.km
            HStack(spacing: 3) {
                Image(systemName: change >= 0 ? "arrow.up" : "arrow.down")
                    .imageScale(.small)
                Text("\(abs(change).formatted(.percent.precision(.fractionLength(0)))) vs \(previousKm.title)")
            }
        }
    }
}

/// Battery use and the Eco/Normal split, from recorded rides only: rebuilt rides have neither.
private struct BatterySummary: View {
    @Environment(\.units) private var units
    let rides: [Ride]
    let charges: [RideGroup]

    var body: some View {
        let batteryUsed = RideGroup.grouping(rides, by: .charges).map(\.batteryUsed).reduce(0, +)
        let perKm = Ride.batteryPerKm(used: batteryUsed, distanceKm: rides.map(\.distanceKm).reduce(0, +))
        let levels = [AssistLevel.eco, .normal].compactMap { level -> (level: AssistLevel, seconds: Double)? in
            let seconds = rides.compactMap { $0.secondsInLevel[level] }.reduce(0, +)
            return seconds > 0 ? (level, seconds) : nil
        }

        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 14) {
            GridRow {
                SectionLabel("Battery", icon: "battery.75percent")
                Stat("Charges", "\(charges.count { $0.startsAfterCharge })")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Stat("Full charge", units.distanceText(km: perKm.map { 100 / $0 }, digits: 0))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Stat("Cycles", number(Double(batteryUsed) / 100))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !levels.isEmpty {
                GridRow {
                    SectionLabel("Assist", icon: "bolt.fill")
                    LevelSplit(timeInLevel: levels)
                        .gridCellColumns(3)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// Distance per day in a month, per month otherwise, with rebuilt rides stacked in a lighter shade.
private struct DistanceChart: View {
    @Environment(\.units) private var units
    let period: Period
    let rides: [Ride]
    let rebuilt: [RebuiltRide]

    var body: some View {
        let unit: Calendar.Component = period.span == .month ? .day : .month
        let bars = rides.map { (start: $0.start, km: $0.distanceKm, source: Self.recorded) }
            + rebuilt.map { (start: $0.start, km: $0.distanceKm, source: Self.rebuiltSource) }
        Chart(bars.indices, id: \.self) { index in
            BarMark(x: .value("Date", bars[index].start, unit: unit), y: .value("Distance", units.distance(km: bars[index].km)))
                .foregroundStyle(by: .value("Source", bars[index].source))
        }
        .chartForegroundStyleScale([Self.recorded: Color.accentColor, Self.rebuiltSource: Color.accentColor.opacity(0.4)])
        .chartLegend(rebuilt.isEmpty ? .hidden : .visible)
        .chartXScale(domain: period.interval.map { $0.start...$0.end } ?? chartDomain(bars.map(\.start)))
        .chartYAxisLabel(units.distanceUnit, position: .trailing, alignment: .center)
    }

    private static let recorded = "Recorded"
    private static let rebuiltSource = "Rebuilt from GPS"

    private func chartDomain(_ starts: [Date]) -> ClosedRange<Date> {
        let calendar = Calendar.current
        let start = starts.min().flatMap { calendar.dateInterval(of: .month, for: $0)?.start } ?? .now
        let end = starts.max().flatMap { calendar.dateInterval(of: .month, for: $0)?.end } ?? .now
        return start...end
    }
}

/// What a charge would give from full, at the rate it was used. Only charges that used enough battery to say.
private struct ChargeRange: Identifiable {
    let time: Date
    let km: Double
    let temperatureC: Double?
    var id: Date { time }

    init?(_ charge: RideGroup) {
        guard charge.batteryUsed >= Self.minimumUsedPercent, let perKm = charge.batteryPerKm else { return nil }
        time = charge.start
        km = 100 / perKm
        temperatureC = charge.rides.ridingTemperatureC
    }

    private static let minimumUsedPercent = 20
}

/// Each charge as a dot, with a straight trend line through them.
private struct RangeChart: View {
    @Environment(\.units) private var units
    /// Oldest first.
    let points: [ChargeRange]

    var body: some View {
        Chart {
            ForEach(points) {
                PointMark(x: .value("Date", $0.time), y: .value("Range", units.distance(km: $0.km)))
                    .foregroundStyle(.green)
            }
            if let first = points.first?.time, let last = points.last?.time,
               let line = TrendLine(points.map { ($0.time.timeIntervalSince(first), units.distance(km: $0.km)) }) {
                ForEach([first, last], id: \.self) { time in
                    LineMark(x: .value("Date", time), y: .value("Trend", line.y(at: time.timeIntervalSince(first))))
                        .foregroundStyle(.green.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel(units.distanceUnit, position: .trailing, alignment: .center)
    }
}

private extension [Ride] {
    /// Air temperature over the rides that have one, weighted by distance.
    var ridingTemperatureC: Double? {
        let measured = compactMap { ride in ride.temperatureC.map { (celsius: $0, km: ride.distanceKm) } }
        let measuredKm = measured.map(\.km).reduce(0, +)
        return measuredKm > 0 ? measured.map { $0.celsius * $0.km }.reduce(0, +) / measuredKm : nil
    }
}

/// Each charge as a dot at its temperature, with the trend and what each degree is worth in range.
private struct TemperatureChart: View {
    @Environment(\.units) private var units
    let points: [(time: Date, celsius: Double, km: Double)]

    var body: some View {
        let shown = points.map { (time: $0.time, degrees: units.temperature(celsius: $0.celsius), range: units.distance(km: $0.km)) }
        let degrees = shown.map(\.degrees)
        let line = TrendLine(shown.map { ($0.degrees, $0.range) })
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(shown, id: \.time) {
                    PointMark(x: .value("Temperature", $0.degrees), y: .value("Range", $0.range))
                        .foregroundStyle(.cyan)
                }
                if let line, let coldest = degrees.min(), let warmest = degrees.max() {
                    ForEach([coldest, warmest], id: \.self) { temperature in
                        LineMark(x: .value("Temperature", temperature), y: .value("Trend", line.y(at: temperature)))
                            .foregroundStyle(.cyan.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                    }
                }
            }
            .chartXScale(domain: .automatic(includesZero: false))
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxisLabel(units.temperatureUnit, position: .bottom, alignment: .center)
            .chartYAxisLabel(units.distanceUnit, position: .trailing, alignment: .center)
            .frame(height: 160)
            if let line {
                Text("\(line.slope >= 0 ? "+" : "−")\(number(abs(line.slope))) \(units.distanceUnit) for each \(units.temperatureUnit) warmer")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// Least squares straight line; nil unless the points spread along x.
private struct TrendLine {
    let slope: Double
    private let meanX: Double
    private let meanY: Double

    init?(_ points: [(x: Double, y: Double)]) {
        let count = Double(points.count)
        let meanX = points.map(\.x).reduce(0, +) / count
        let meanY = points.map(\.y).reduce(0, +) / count
        let spread = points.map { ($0.x - meanX) * ($0.x - meanX) }.reduce(0, +)
        guard spread > 0 else { return nil }
        slope = points.map { ($0.x - meanX) * ($0.y - meanY) }.reduce(0, +) / spread
        self.meanX = meanX
        self.meanY = meanY
    }

    func y(at x: Double) -> Double { meanY + slope * (x - meanX) }
}

/// The same tracks on a live map, pushed as its own screen.
private struct TrackMap: View {
    let recorded: [[CLLocationCoordinate2D]]
    let rebuilt: [[CLLocationCoordinate2D]]

    var body: some View {
        Map {
            ForEach(rebuilt.indices, id: \.self) { index in
                MapPolyline(coordinates: rebuilt[index]).stroke(.purple.opacity(0.4), lineWidth: 3)
            }
            ForEach(recorded.indices, id: \.self) { index in
                MapPolyline(coordinates: recorded[index]).stroke(.purple, lineWidth: 3)
            }
        }
    }
}

/// Every ride's GPS track in the period, rebuilt rides in a lighter shade underneath recorded ones.
private struct PeriodMap: View {
    let recorded: [[CLLocationCoordinate2D]]
    let rebuilt: [[CLLocationCoordinate2D]]
    let open: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?
    @State private var width: CGFloat = 0

    var body: some View {
        if (recorded + rebuilt).contains(where: { $0.count > 1 }) {
            Section {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .clipped()
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
                .contentShape(.rect)
                .onTapGesture(perform: open)
                .listRowInsets(EdgeInsets())
            }
            .task(id: [recorded.map(\.count), rebuilt.map(\.count), [colorScheme == .dark ? 1 : 0, Int(width)]]) {
                image = await snapshot()
            }
        }
    }

    /// A still map with the tracks drawn on top: a live `Map` inside this list's nested safe-area insets lays out
    /// in a loop and hangs the app.
    private func snapshot() async -> UIImage? {
        guard width > 0 else { return nil }
        let size = CGSize(width: width, height: Self.height)
        let tracks = (rebuilt + recorded).filter { $0.count > 1 }
        let bounds = tracks.joined().reduce(MKMapRect.null) { rect, coordinate in
            let point = MKMapPoint(coordinate)
            return rect.union(MKMapRect(x: point.x, y: point.y, width: 0, height: 0))
        }
        guard !bounds.isNull else { return nil }
        let options = MKMapSnapshotter.Options()
        let margin = max(bounds.width, bounds.height) * 0.1 + Self.minimumMarginMapPoints
        options.mapRect = bounds.insetBy(dx: -margin, dy: -margin)
        options.size = size
        options.traitCollection = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        return UIGraphicsImageRenderer(size: size).image { _ in
            snapshot.image.draw(at: .zero)
            for (group, alpha) in [(rebuilt, 0.4), (recorded, 1.0)] {
                UIColor.systemPurple.withAlphaComponent(alpha).setStroke()
                for track in group where track.count > 1 {
                    let path = UIBezierPath()
                    path.move(to: snapshot.point(for: track[0]))
                    track.dropFirst().forEach { path.addLine(to: snapshot.point(for: $0)) }
                    path.lineWidth = 3
                    path.lineCapStyle = .round
                    path.lineJoinStyle = .round
                    path.stroke()
                }
            }
        }
    }

    private static let height: CGFloat = 280
    private static let minimumMarginMapPoints = 2000.0

    static func routes(of rides: [Ride], in context: ModelContext) -> [[CLLocationCoordinate2D]] {
        rides.map { ride in
            let id = ride.id
            let points = (try? context.fetch(FetchDescriptor<LocationPoint>(
                predicate: #Predicate { $0.rideID == id }, sortBy: [SortDescriptor(\.time)]))) ?? []
            let step = max(1, points.count / Self.maxPointsPerRide)
            return stride(from: 0, to: points.count, by: step).map {
                CLLocationCoordinate2D(latitude: points[$0].latitude, longitude: points[$0].longitude)
            }
        }
    }

    private static let maxPointsPerRide = 200
}

/// The running total through the period, from where it stood when the period began. Its own view so the live
/// odometer redraws only this.
private struct CycleSection: View {
    let rides: [Ride]
    let period: Period
    @Environment(BikeConnection.self) private var bike

    var body: some View {
        if let points, points.count > 1 {
            CardSection("Battery cycles", icon: "arrow.triangle.2.circlepath") {
                CycleChart(points: points)
                    .frame(height: 160)
                    .padding(.top, 8)
            }
        }
    }

    private var points: [CycleEstimate.Point]? {
        let current = bike.myOdometerKm.map { (odometerKm: $0, time: Date.now) }
        guard let timeline = rides.cycleEstimate(current: current)?.timeline else { return nil }
        let inside = timeline.filter { period.contains($0.time) }
        guard let start = period.interval?.start, let before = timeline.last(where: { $0.time < start }) else { return inside }
        return [CycleEstimate.Point(time: start, cycles: before.cycles)] + inside
    }
}

private struct CycleChart: View {
    let points: [CycleEstimate.Point]

    var body: some View {
        Chart(points, id: \.time) {
            LineMark(x: .value("Date", $0.time), y: .value("Cycles", $0.cycles))
                .interpolationMethod(.stepEnd)
                .foregroundStyle(.orange)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel("cycles", position: .trailing, alignment: .center)
    }
}
