import Charts
import FiidoKit
import SwiftData
import SwiftUI

/// Totals for a month, a year or all time, stepping back through past periods.
struct StatsView: View {
    @Query(sort: \Ride.start) private var rides: [Ride]
    @SceneStorage("statsSpan") private var span = Period.Span.month
    @State private var anchor = Date.now

    var body: some View {
        let period = Period(span: span, containing: anchor)
        let current = rides.filter { period.contains($0.start) }
        List {
            if current.isEmpty {
                ContentUnavailableView("No rides", systemImage: "bicycle", description: Text(period.title))
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    PeriodSummary(period: period, rides: current, previousKm: previousKm(before: period),
                                  charges: charges(in: period))
                }
                Section {
                    DistanceChart(period: period, rides: current)
                        .frame(height: 160)
                        .padding(.top, 8)
                } header: {
                    Label("Distance", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                let range = charges(in: period).compactMap(ChargeRange.init).sorted { $0.time < $1.time }
                if range.count > 1 {
                    Section {
                        RangeChart(points: range)
                            .frame(height: 160)
                            .padding(.top, 8)
                    } header: {
                        Label("Km per charge", systemImage: "fuelpump.fill")
                    }
                }
                CycleSection(rides: rides, period: period)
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
    }

    /// Left for the next period, right for the one before, between the first ride and now.
    private func swipe(through period: Period) -> some Gesture {
        DragGesture(minimumDistance: Self.swipeMinimumPoints).onEnded { drag in
            let width = drag.translation.width
            guard abs(width) > abs(drag.translation.height) else { return }
            let step = width < 0 ? 1 : -1
            let canStep = step < 0
                ? (period.interval?.start ?? .distantPast) > (rides.first?.start ?? .now)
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
        let km = rides.filter { $0.start >= earlier.start && $0.start < end }.map(\.distanceKm).reduce(0, +)
        guard km > 0 else { return nil }
        return (km, toDate ? "\(previous.shortTitle) to date" : previous.shortTitle)
    }

    /// Charges that started in the period, grouped over all rides so a charge isn't cut at the period's edge.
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

/// Distance up top against the previous period, then a labelled row each for riding, speed, battery and assist.
private struct PeriodSummary: View {
    let period: Period
    let rides: [Ride]
    let previousKm: (km: Double, title: String)?
    let charges: [RideGroup]

    var body: some View {
        let distanceKm = rides.map(\.distanceKm).reduce(0, +)
        let duration = rides.map(\.duration).reduce(0, +)
        let batteryUsed = rides.map(\.batteryUsed).reduce(0, +)
        let perKm = Ride.batteryPerKm(used: batteryUsed, distanceKm: distanceKm)
        let climbs = rides.compactMap(\.climbMeters)
        let levels = [AssistLevel.eco, .normal].compactMap { level -> (level: AssistLevel, seconds: Double)? in
            let seconds = rides.compactMap { $0.secondsInLevel[level] }.reduce(0, +)
            return seconds > 0 ? (level, seconds) : nil
        }

        VStack(alignment: .leading, spacing: 14) {
            if period.span != .all {
                Text(period.title)
                    .font(.headline)
                    .contentTransition(.numericText())
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(number(distanceKm))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText(value: distanceKm))
                Text("km")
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
                        Stat("Rides", "\(rides.count)")
                        Stat("Days", "\(Set(rides.map { Calendar.current.startOfDay(for: $0.start) }).count)")
                        Stat("Time", Duration.seconds(duration).formatted(.units(allowed: [.days, .hours], width: .narrow).locale(.posix)))
                        if !climbs.isEmpty {
                            Stat("Climb", formatted(climbs.reduce(0, +), "m", digits: 0))
                        }
                    }
                    .gridCellColumns(3)
                }
                GridRow {
                    SectionLabel("Speed", icon: "speedometer")
                    Stat("Average", formatted(duration > 0 ? distanceKm / (duration / 3600) : nil, "km/h"))
                    Stat("Top", formatted(rides.map(\.maxSpeedKmh).max(), "km/h"))
                    Stat("Per ride", formatted(distanceKm / Double(rides.count), "km"))
                }
                GridRow {
                    SectionLabel("Battery", icon: "battery.75percent")
                    Stat("Charges", "\(charges.count { $0.startsAfterCharge })")
                    Stat("Full charge", formatted(perKm.map { 100 / $0 }, "km", digits: 0))
                    Stat("Cycles", number(Double(batteryUsed) / 100))
                }
                if !levels.isEmpty {
                    GridRow {
                        SectionLabel("Assist", icon: "bolt.fill")
                        LevelSplit(timeInLevel: levels)
                            .gridCellColumns(3)
                    }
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
        } else if period.span == .all, let first = rides.first {
            Text("since \(first.start.formatted(.dateTime.day().month().year()))")
        }
    }
}

/// Distance per day in a month, per month otherwise.
private struct DistanceChart: View {
    let period: Period
    let rides: [Ride]

    var body: some View {
        let unit: Calendar.Component = period.span == .month ? .day : .month
        Chart(rides) {
            BarMark(x: .value("Date", $0.start, unit: unit), y: .value("km", $0.distanceKm))
                .foregroundStyle(Color.accentColor)
        }
        .chartXScale(domain: period.interval.map { $0.start...$0.end } ?? chartDomain)
        .chartYAxisLabel("km", position: .trailing, alignment: .center)
    }

    private var chartDomain: ClosedRange<Date> {
        let calendar = Calendar.current
        let start = rides.first.flatMap { calendar.dateInterval(of: .month, for: $0.start)?.start } ?? .now
        let end = rides.last.flatMap { calendar.dateInterval(of: .month, for: $0.start)?.end } ?? .now
        return start...end
    }
}

/// What a charge would give from full, at the rate it was used. Only charges that used enough battery to say.
private struct ChargeRange: Identifiable {
    let time: Date
    let km: Double
    var id: Date { time }

    init?(_ charge: RideGroup) {
        guard charge.batteryUsed >= Self.minimumUsedPercent, let perKm = charge.batteryPerKm else { return nil }
        time = charge.start
        km = 100 / perKm
    }

    private static let minimumUsedPercent = 20
}

/// Each charge as a dot, with a straight trend line through them.
private struct RangeChart: View {
    /// Oldest first.
    let points: [ChargeRange]

    var body: some View {
        Chart {
            ForEach(points) {
                PointMark(x: .value("Date", $0.time), y: .value("km", $0.km))
                    .foregroundStyle(.green)
            }
            if let trend {
                ForEach(trend, id: \.time) {
                    LineMark(x: .value("Date", $0.time), y: .value("Trend", $0.km))
                        .foregroundStyle(.green.opacity(0.5))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 4]))
                }
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxisLabel("km", position: .trailing, alignment: .center)
    }

    /// Least squares line from the first charge to the last.
    private var trend: [(time: Date, km: Double)]? {
        guard let first = points.first?.time, let last = points.last?.time, last > first else { return nil }
        let xs = points.map { $0.time.timeIntervalSince(first) }
        let ys = points.map(\.km)
        let count = Double(points.count)
        let meanX = xs.reduce(0, +) / count
        let meanY = ys.reduce(0, +) / count
        let spread = xs.map { ($0 - meanX) * ($0 - meanX) }.reduce(0, +)
        let slope = zip(xs, ys).map { ($0 - meanX) * ($1 - meanY) }.reduce(0, +) / spread
        let at = { (x: Double) in meanY + slope * (x - meanX) }
        return [(first, at(0)), (last, at(last.timeIntervalSince(first)))]
    }
}

/// The running total through the period, from where it stood when the period began. Its own view so the live
/// odometer redraws only this.
private struct CycleSection: View {
    let rides: [Ride]
    let period: Period
    @Environment(BikeConnection.self) private var bike

    var body: some View {
        if let points, points.count > 1 {
            Section {
                CycleChart(points: points)
                    .frame(height: 160)
                    .padding(.top, 8)
            } header: {
                Label("Battery cycles", systemImage: "arrow.triangle.2.circlepath")
            }
        }
    }

    private var points: [CycleEstimate.Point]? {
        let current = bike.stats.map { (odometerKm: $0.totalKm, time: Date.now) }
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
