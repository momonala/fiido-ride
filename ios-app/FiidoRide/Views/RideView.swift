import Combine
import CoreLocation
import Charts
import FiidoKit
import SwiftData
import SwiftUI
import UIKit

struct RideView: View {
    @Environment(BikeConnection.self) private var bike
    @Environment(AppSettings.self) private var settings

    var body: some View {
        HUDView()
            .statusBarHidden()
            .task(id: keepAwake) { UIApplication.shared.isIdleTimerDisabled = keepAwake }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var keepAwake: Bool {
        settings.keepScreenOn && bike.stats?.controllerOn == true
    }
}

private struct HUDView: View {
    @Environment(\.units) private var units
    @Environment(BikeConnection.self) private var bike
    @State private var topSafeArea: CGFloat = 0
    @State private var boosts = 0
    @State private var poweredUntil: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let columnNudge: CGFloat = 3
    private static let unitGap: CGFloat = 6
    private static let controlRowHeight: CGFloat = 90
    /// The status column rises above the clock; taps have to reach it there.
    private static let statusOverhang: CGFloat = 40
    private static let boostPulseScale = 1.08
    private static let notchClearance: CGFloat = 20

    var body: some View {
        let stats = bike.stats
        let tint = bike.displayedLevel?.color ?? .gray
        let liveBattery = bike.motor?.batteryPercent
        let battery = liveBattery ?? bike.lastBatteryPercent

        VStack(spacing: 12) {
            VStack(spacing: 12) {
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                        .font(.system(size: 58, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
                    StatusColumn(battery: battery)
                        .offset(x: Self.columnNudge)
                }
                .padding(.top, Self.notchClearance)
                .zIndex(1)

                Spacer()
                VStack(spacing: 0) {
                    Text(stats.map { String(Int(units.speed(kmh: $0.speedKmh).rounded())) } ?? "–")
                        .font(.system(size: 150, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: stats?.speedKmh ?? 0))
                        .animation(.smooth(duration: 0.2), value: stats?.speedKmh)
                        .shadow(color: .paleGold.opacity(poweredUntil == nil ? 0 : 0.9), radius: 6)
                        .shadow(color: .gold.opacity(poweredUntil == nil ? 0 : 0.6), radius: 26)
                        .shadow(color: .neonViolet.opacity(poweredUntil == nil ? 0 : 0.5), radius: 44)
                        .animation(.easeInOut(duration: 0.4), value: poweredUntil == nil)
                        .overlay { Supernova(trigger: boosts).frame(width: 900, height: 1500) }
                        .keyframeAnimator(initialValue: 1.0, trigger: boosts) { view, scale in
                            view.scaleEffect(reduceMotion ? 1 : scale)
                        } keyframes: { _ in
                            CubicKeyframe(Self.boostPulseScale, duration: 0.1)
                            SpringKeyframe(1, duration: 0.3)
                        }
                        .overlay(alignment: Alignment(horizontal: .trailing, vertical: .lastTextBaseline)) {
                            Text(units.speedUnit)
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .alignmentGuide(.trailing) { $0[.leading] - Self.unitGap }
                        }
                }
                .padding(.top, 24)
                Spacer()

                SpeedTrace(points: bike.trace.points, window: bike.trace.window, color: bike.displayedLevel?.traceColor ?? .blue,
                           scrolling: stats?.controllerOn == true && !reduceMotion)
                    .frame(height: 144)
            }
            .padding(.top, Self.statusOverhang)
            .contentShape(.rect)
            .padding(.top, -Self.statusOverhang)
            .onTapGesture(count: 2) {
                guard bike.boost() else { return }
                poweredUntil = bike.boostEnd
                boosts += 1
            }
            .sensoryFeedback(.impact(weight: .heavy), trigger: boosts)
            .task(id: poweredUntil) {
                guard let until = poweredUntil else { return }
                try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
                if poweredUntil == until { poweredUntil = nil }
            }
            .onChange(of: bike.boostEnd == nil) { _, ended in
                if ended { poweredUntil = nil }
            }

            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    AssistSegments()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    BikeBattery(percent: battery, live: liveBattery != nil)
                        .frame(width: Self.controlRowHeight)
                }
                .frame(height: Self.controlRowHeight)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.safeAreaInsets.top) { topSafeArea = $0 }
        .overlay(alignment: .top) { CornerControls(screenCornerRadius: topSafeArea).ignoresSafeArea() }
        .background {
            ZStack {
                LinearGradient(colors: [tint.opacity(0.75), tint.opacity(0.2)], startPoint: .top, endPoint: .bottom)
                PowerUpGlow(until: poweredUntil, duration: bike.boostDuration)
            }
            .ignoresSafeArea()
        }
        .animation(.smooth, value: bike.displayedLevel)
    }
}

/// iOS doesn't publish the corner radius; the top safe-area inset tracks it closely (47 pt against 47.33 pt on an iPhone 13).
private struct CornerControls: View {
    let screenCornerRadius: CGFloat
    private static let anchorSize: CGFloat = 41
    private static let controlSize: CGFloat = 49
    private static let nudge: CGFloat = 8
    private static let powerNudge: CGFloat = 6

    private var inset: CGFloat {
        let radius = Self.anchorSize / 2
        return max(0, screenCornerRadius - (screenCornerRadius - radius) / 2.squareRoot() - radius) + Self.nudge
    }

    var body: some View {
        PowerButton()
            .frame(width: Self.controlSize, height: Self.controlSize)
            .padding([.leading, .top], Self.powerNudge)
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Its last row sits on the clock's baseline. The rows are too small to tap one by one, so a tap anywhere expands them all.
private struct StatusColumn: View {
    let battery: Int?
    @Environment(AppSettings.self) private var settings
    @Environment(LocationTracker.self) private var location
    @State private var weather: Weather?
    @State private var showingDetails = false
    private static let width: CGFloat = 77
    private static let hintGap: CGFloat = 6
    private static let rowGap: CGFloat = 4

    var body: some View {
        Button(action: open) { badges }
            .buttonStyle(.plain)
            .infoPopover(isPresented: $showingDetails, arrowEdge: .top) {
                Text("Ride info at a glance").font(.headline)
                items.environment(\.statusExpanded, true)
            }
            .task { await keepWeatherFresh() }
            .overlay(alignment: .bottomTrailing) {
                Color.clear.frame(height: 0).overlay(alignment: .topTrailing) {
                    if !settings.statusOpened { StatusHint(action: open).padding(.top, Self.hintGap) }
                }
            }
    }

    private func open() {
        settings.statusOpened = true
        showingDetails = true
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: Self.rowGap) { items }
            .dynamicTypeSize(.large)
            .frame(width: Self.width, alignment: .leading)
            .contentShape(.rect)
    }

    @ViewBuilder private var items: some View {
        BluetoothBadge()
        PhoneBatteryBadge()
        WeatherBadge(weather: weather)
        TimelineView(.everyMinute) { context in
            DistanceBadge(startOfToday: Calendar.current.startOfDay(for: context.date), battery: battery)
        }
        RangeBadge(battery: battery)
    }
}

/// Points at the status column until it's first opened. Drawn in the screen, so a sheet or alert at launch can't block it.
private struct StatusHint: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .trailing, spacing: -4) {
                Image(systemName: "arrowtriangle.up.fill")
                    .font(.system(size: 16))
                    .padding(.trailing, 30)
                Label("Tap for ride info at a glance", systemImage: "hand.tap.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.white, in: .capsule)
            }
            .foregroundStyle(.white)
            .fixedSize()
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
    }
}

/// While scrolling, the right edge trails real time, so each new point slides in instead of popping in at the edge.
private struct SpeedTrace: View {
    let points: [TracePoint]
    let window: TimeInterval
    let color: Color
    let scrolling: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: Self.frameInterval, paused: !scrolling)) { context in
            let newest = points.last?.time ?? context.date
            let lag = BikeConnection.ridingPollInterval * Self.lagInPolls
            let end = scrolling ? min(context.date.addingTimeInterval(-lag), newest) : newest
            let start = end.addingTimeInterval(lag - window)
            Chart(points) { point in
                LineMark(x: .value("Time", point.time), y: .value("Speed", point.speedKmh))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                    .foregroundStyle(color)
            }
            .chartXScale(domain: start...end)
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .clipped()
        }
    }

    private static let frameInterval = 1.0 / 30
    private static let lagInPolls = 1.5
}

private struct BikeBattery: View {
    let percent: Int?
    let live: Bool

    var body: some View {
        Text(percent.map(String.init) ?? "–")
            .monospacedDigit()
            .contentTransition(.numericText(value: Double(percent ?? 0)))
            .font(.system(size: (percent ?? 0) >= 100 ? 32 : 44, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .overlay(alignment: .topTrailing) {
                if percent != nil {
                    Text("%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .fixedSize()
                        .offset(x: 8, y: 8)
                }
            }
        .foregroundStyle(live ? percent.map { Color.battery($0) } ?? .secondary : .secondary)
        .animation(.smooth, value: percent)
        .animation(.smooth, value: live)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: tileCornerRadius))
    }
}

private extension EnvironmentValues {
    @Entry var statusExpanded = false
}

private struct StatusLine: Identifiable {
    let title: String
    let value: String
    var id: String { title }
}

/// One item of the status column: a terse badge there, titled values in its popout.
private struct StatusItem<Icon: View>: View {
    let compact: String
    let lines: [StatusLine]
    var tint: Color?
    @ViewBuilder let icon: Icon
    @Environment(\.statusExpanded) private var expanded

    var body: some View {
        if expanded {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                icon
                    .font(.body)
                    .foregroundStyle(tint ?? .primary)
                    .frame(width: 26)
                VStack(spacing: 4) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline) {
                            Text(line.title).font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Text(line.value).font(.title3.weight(.semibold)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        } else {
            HStack(spacing: hudIconGap) {
                icon.hudIcon()
                Text(compact)
            }
            .foregroundStyle(tint ?? .white)
            .hudBadge()
        }
    }
}

private struct WeatherBadge: View {
    @Environment(\.units) private var units
    @Environment(\.statusExpanded) private var expanded
    let weather: Weather?

    var body: some View {
        let temperature = weather.map { weather in "\(Int(units.temperature(celsius: weather.temperatureC).rounded()))°" } ?? "–"
        let rain = weather?.rainChancePercent.map { "\($0)%" }
        StatusItem(compact: rain.map { "\(temperature) · \($0)" } ?? temperature,
                   lines: [StatusLine(title: "Temperature", value: temperature),
                           StatusLine(title: "Chance of rain", value: rain ?? "–")]) {
            Image(systemName: weather?.symbol ?? "cloud")
                .symbolRenderingMode(expanded ? .monochrome : .multicolor)
        }
    }
}

extension StatusColumn {
    private func keepWeatherFresh() async {
        while !Task.isCancelled {
            var place = location.lastKnown
            if place.map({ -$0.timestamp.timeIntervalSinceNow > Self.refreshSeconds }) ?? true {
                place = await freshLocation() ?? place
            }
            if let place {
                weather = await Self.fetch(place.coordinate) ?? weather
            }
            try? await Task.sleep(for: .seconds(weather == nil ? Self.retrySeconds : Self.refreshSeconds))
        }
    }

    private func freshLocation() async -> CLLocation? {
        await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask { await location.currentLocation() }
            group.addTask {
                try? await Task.sleep(for: .seconds(Self.locationTimeoutSeconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private static func fetch(_ place: CLLocationCoordinate2D) async -> Weather? {
        var request = URLRequest(url: Weather.url(latitude: place.latitude, longitude: place.longitude))
        request.timeoutInterval = requestTimeoutSeconds
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
        return try? Weather(json: data)
    }

    private static let refreshSeconds = 15.0 * 60
    private static let retrySeconds = 60.0
    private static let requestTimeoutSeconds = 10.0
    private static let locationTimeoutSeconds = 10.0
}

private struct DistanceBadge: View {
    @Environment(\.units) private var units
    @Environment(RideRecorder.self) private var recorder
    @Query private var todaysRides: [Ride]
    @Query(Ride.recent) private var newestFirst: [Ride]
    let battery: Int?

    init(startOfToday: Date, battery: Int?) {
        self.battery = battery
        _todaysRides = Query(filter: #Predicate<Ride> { $0.start >= startOfToday })
    }

    var body: some View {
        let current = recorder.currentRide
        let today = todaysRides.filter { $0.id != current?.id }.map(\.distanceKm).reduce(0, +) + (current?.distanceKm ?? 0)
        let charges = RideGroup.grouping(newestFirst.reversed(), by: .charges)
        let charge = RideGroup.currentCharge(charges, battery: battery)?.distanceKm ?? 0
        StatusItem(compact: "\(number(units.distance(km: today), digits: 0)) · \(units.distanceText(km: charge, digits: 0))",
                   lines: [StatusLine(title: "Today", value: units.distanceText(km: today, digits: 1)),
                           StatusLine(title: "This charge", value: units.distanceText(km: charge, digits: 1))]) {
            Image(systemName: "bicycle")
        }
    }
}

/// Km left on the battery, then the total this charge should give.
private struct RangeBadge: View {
    @Environment(\.units) private var units
    let battery: Int?
    @Query(Ride.recent) private var newestFirst: [Ride]

    var body: some View {
        let charges = RideGroup.grouping(newestFirst.reversed(), by: .charges)
        let range = battery.flatMap { RideGroup.chargeRange(charges, battery: $0) }
        StatusItem(compact: range.map { "\(number(units.distance(km: $0.leftKm), digits: 0))/\(units.distanceText(km: $0.chargeKm, digits: 0))" } ?? "–",
                   lines: [StatusLine(title: "Range left", value: units.distanceText(km: range?.leftKm, digits: 0)),
                           StatusLine(title: "This charge in total", value: units.distanceText(km: range?.chargeKm, digits: 0))]) {
            Image(systemName: "fuelpump.fill")
        }
    }
}

private struct BluetoothBadge: View {
    @Environment(BikeConnection.self) private var bike
    @Environment(\.statusExpanded) private var expanded

    var body: some View {
        let signal = formatted(bike.signalDbm, "dBm", digits: 0)
        StatusItem(compact: signal,
                   lines: [StatusLine(title: "Bike", value: bike.link.label),
                           StatusLine(title: "Signal", value: signal)]) {
            ConnectionIndicator(color: expanded ? .primary : .white)
        }
    }
}

private let hudIconGap: CGFloat = 7
private let tileCornerRadius: CGFloat = 28

private extension View {
    func hudIcon() -> some View {
        font(.system(size: 12)).frame(width: 15)
    }

    func hudBadge() -> some View {
        fixedSize()
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.25), radius: 2)
    }
}

private struct PhoneBatteryBadge: View {
    @Environment(\.statusExpanded) private var expanded
    @State private var level = UIDevice.current.batteryLevel
    @State private var state = UIDevice.current.batteryState

    var body: some View {
        let charging = state == .charging || state == .full
        let percent = level >= 0 ? "\(Int((level * 100).rounded()))%" : "–"
        StatusItem(compact: percent,
                   lines: [StatusLine(title: charging ? "Phone charging" : "Phone battery", value: percent)],
                   tint: charging ? (expanded ? .green : .neonGreen) : nil) {
            Image(systemName: charging ? "bolt.fill" : "iphone")
                .contentTransition(.symbolEffect(.replace))
        }
        .animation(.smooth, value: charging)
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in refresh() }
    }

    private func refresh() {
        level = UIDevice.current.batteryLevel
        state = UIDevice.current.batteryState
    }
}

/// While a boost runs: a white-gold aura pulsing behind the speed, energy rings on each beat, and lightning crackling
/// out from the centre. The bolts get fewer, shorter and thinner as the boost runs down, so they show the time left.
/// All of it adds light rather than painting over.
private struct PowerUpGlow: View {
    let until: Date?
    let duration: TimeInterval
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let beatSeconds = 1.2
    private static let beatColors: [Color] = [.gold, .electricBlue, .neonViolet]
    private static let maxBolts = 12
    private static let crackleRate = 14.0

    var body: some View {
        let active = until != nil
        TimelineView(.animation(paused: !active || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let beat = reduceMotion ? 0 : pow(max(0, sin(time * 2 * .pi / Self.beatSeconds)), 2)
            Canvas { canvas, size in
                let center = CGPoint(x: size.width / 2, y: size.height * 0.42)
                let wash = max(size.width, size.height)
                canvas.fill(Path(CGRect(origin: .zero, size: size)),
                            with: .radialGradient(Gradient(colors: [.gold.opacity(0.38), .neonViolet.opacity(0.2), .electricBlue.opacity(0.16), .clear]),
                                                  center: center, startRadius: 0, endRadius: wash * 0.8))
                canvas.drawLayer { aura in
                    aura.addFilter(.blur(radius: 26))
                    let radius = 190 * (1 + 0.14 * beat)
                    aura.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius * 0.8, width: radius * 2, height: radius * 1.6)),
                              with: .radialGradient(Gradient(stops: [
                                  .init(color: .white.opacity(0.6 + 0.3 * beat), location: 0),
                                  .init(color: .gold.opacity(0.55), location: 0.4),
                                  .init(color: .neonViolet.opacity(0.35 + 0.2 * beat), location: 0.75),
                                  .init(color: .clear, location: 1),
                              ]), center: center, startRadius: 0, endRadius: radius))
                }
                guard !reduceMotion, let until else { return }
                let start = until.addingTimeInterval(-duration)
                let elapsed = context.date.timeIntervalSince(start)
                if elapsed > 1 {
                    let pulse = (elapsed - 1).truncatingRemainder(dividingBy: Self.beatSeconds) / Self.beatSeconds
                    let index = Int((elapsed - 1) / Self.beatSeconds) % Self.beatColors.count
                    let radius = 60 + pulse * size.width * 0.7
                    canvas.drawLayer { ring in
                        ring.addFilter(.blur(radius: 6))
                        ring.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                    with: .color(Self.beatColors[index].opacity(0.7 * pow(1 - pulse, 1.5))), lineWidth: 8 * (1 - pulse) + 2)
                    }
                }
                let remaining = max(0, 1 - elapsed / duration)
                let count = Int((Double(Self.maxBolts) * remaining).rounded(.up))
                var random = SeededRandom(seed: UInt64(time * Self.crackleRate) &* 7919)
                let reach = max(size.width, size.height) * 0.55 * (0.35 + 0.65 * remaining)
                var arcs: [(path: Path, color: Color)] = []
                let base = random.next(in: 0...(2 * .pi))
                let spacing = 2 * .pi / Double(max(count, 1))
                for index in 0..<count {
                    let angle = base + Double(index) * spacing + random.next(in: -0.35...0.35) * spacing
                    let length = reach * random.next(in: 0.55...1)
                    guard random.next(in: 0...1) < 0.85 else { continue }
                    let color: Color = index.isMultiple(of: 2) ? .electricBlue : .neonViolet
                    arcs.append((Bolt.path(from: center, angle: angle, start: 80, length: length, random: &random), color))
                    if random.next(in: 0...1) < 0.5 {
                        let fork = angle + random.next(in: 0.35...0.7) * (random.next(in: 0...1) < 0.5 ? -1 : 1)
                        arcs.append((Bolt.path(from: center, angle: fork, start: 80 + length * 0.4, length: length * 0.4, random: &random), color))
                    }
                }
                let width = 0.5 + 1.5 * remaining
                canvas.drawLayer { glow in
                    glow.addFilter(.blur(radius: 7))
                    for arc in arcs {
                        glow.stroke(arc.path, with: .color(arc.color.opacity(0.95)), style: StrokeStyle(lineWidth: 7 * width, lineCap: .round, lineJoin: .round))
                    }
                }
                for arc in arcs {
                    canvas.stroke(arc.path, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 1.8 * width, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .blendMode(.plusLighter)
        .opacity(active ? 1 : 0)
        .animation(.easeInOut(duration: active ? 0.6 : 1.0), value: active)
        .allowsHitTesting(false)
    }
}

/// A jagged arc out from `center`: a random walk either side of a straight line, pulled back towards it at each step.
private enum Bolt {
    static func path(from center: CGPoint, angle: Double, start: Double, length: Double, random: inout SeededRandom) -> Path {
        let direction = CGPoint(x: cos(angle), y: sin(angle))
        let normal = CGPoint(x: -direction.y, y: direction.x)
        let segments = 12
        var offset = 0.0
        var path = Path()
        for step in 0...segments {
            let along = start + length * Double(step) / Double(segments)
            if step > 0 { offset = offset * 0.7 + random.next(in: -1...1) * length * 0.09 }
            let point = CGPoint(x: center.x + direction.x * along + normal.x * offset, y: center.y + direction.y * along + normal.y * offset)
            step == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        return path
    }
}

/// The moment a boost starts: a white-hot core that blooms into gold and fades, and one soft shockwave racing outward.
private struct Supernova: View {
    let trigger: Int
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let seconds = 2.0
    private static let waves: [(delay: Double, color: Color)] = [(0, .paleGold), (0.14, .electricBlue), (0.28, .neonViolet)]

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { context in
            Canvas { canvas, size in
                guard let start else { return }
                let t = context.date.timeIntervalSince(start)
                guard t < Self.seconds else { return }
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let reach = max(size.width, size.height)

                let core = min(1, t / 0.08) * exp(-max(0, t - 0.08) * 2.0)
                let coreRadius = 100 + 560 * (1 - exp(-t * 4))
                canvas.fill(Path(ellipseIn: CGRect(x: center.x - coreRadius, y: center.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2)),
                            with: .radialGradient(Gradient(stops: [
                                .init(color: .white.opacity(core), location: 0),
                                .init(color: .paleGold.opacity(0.9 * core), location: 0.2),
                                .init(color: .gold.opacity(0.55 * core), location: 0.42),
                                .init(color: .neonViolet.opacity(0.45 * core), location: 0.68),
                                .init(color: .electricBlue.opacity(0.25 * core), location: 0.85),
                                .init(color: .clear, location: 1),
                            ]), center: center, startRadius: 0, endRadius: coreRadius))
                canvas.drawLayer { bloom in
                    bloom.addFilter(.blur(radius: 14))
                    let radius = coreRadius * 0.35
                    bloom.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(.white.opacity(core)))
                }

                for wave in Self.waves {
                    let p = min(1, max(0, t - wave.delay) / 1.6)
                    guard p > 0, p < 1 else { continue }
                    let radius = 40 + (1 - pow(1 - p, 3)) * reach * 0.8
                    canvas.drawLayer { ring in
                        ring.addFilter(.blur(radius: 6 + 10 * p))
                        ring.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                                    with: .color(wave.color.opacity(0.9 * pow(1 - p, 1.3))), lineWidth: 12 + 24 * (1 - p))
                    }
                }
            }
        }
        .blendMode(.plusLighter)
        .allowsHitTesting(false)
        .onChange(of: trigger) { if !reduceMotion { start = .now } }
        .task(id: start) {
            guard start != nil else { return }
            try? await Task.sleep(for: .seconds(Self.seconds))
            start = nil
        }
    }
}

/// SplitMix64, so each crackle of lightning is random-looking but the same within its frame.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next(in range: ClosedRange<Double>) -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return range.lowerBound + Double(z >> 11) / Double(1 << 53) * (range.upperBound - range.lowerBound)
    }
}

/// Drains around the assist selector while a boost holds Normal.
private struct BoostRing: View {
    @Environment(BikeConnection.self) private var bike
    private static let lineWidth: CGFloat = 3

    var body: some View {
        let end = bike.boostEnd
        TimelineView(.animation(paused: end == nil)) { context in
            let left = end.map { max(0, $0.timeIntervalSince(context.date)) / bike.boostDuration } ?? 0
            Capsule()
                .inset(by: Self.lineWidth / 2)
                .trim(from: 0, to: min(left, 1))
                .stroke(Color.paleGold, style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round))
                .opacity(end == nil ? 0 : 1)
        }
        .animation(.smooth(duration: 0.25), value: end == nil)
        .allowsHitTesting(false)
    }
}

/// Auto-Eco, Eco and Normal, one tap each. A long press offers the levels ridden rarely.
private struct AssistSegments: View {
    private enum Choice: Hashable {
        case auto
        case level(AssistLevel)
    }

    private static let choices: [Choice] = [.auto, .level(.eco), .level(.normal)]
    private static let rare: [AssistLevel] = [.off, .sport, .turbo, .turboPlus]

    @Environment(BikeConnection.self) private var bike
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Picker("Assist", selection: selection) {
            ForEach(Self.choices, id: \.self) { choice in
                Text(title(choice)).tag(Optional(choice))
            }
        }
        .pickerStyle(.segmented)
        .controlSize(.extraLarge)
        .overlay { BoostRing() }
        .contextMenu {
            ForEach(Self.rare, id: \.self) { level in
                Button(level.name) { bike.select(level) }
            }
        }
        .sensoryFeedback(.selection, trigger: current)
    }

    private var current: Choice? {
        if settings.autoAssist { return .auto }
        return bike.displayedLevel.map { .level($0) }
    }

    private var selection: Binding<Choice?> {
        Binding { current } set: { $0.map(select) }
    }

    private func title(_ choice: Choice) -> String {
        switch choice {
        case .auto: "Auto-Eco"
        case .level(let level): level.name
        }
    }

    private func select(_ choice: Choice) {
        switch choice {
        case .auto: bike.selectAuto()
        case .level(let level): bike.select(level)
        }
    }
}
