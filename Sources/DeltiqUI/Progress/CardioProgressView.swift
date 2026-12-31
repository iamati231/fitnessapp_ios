#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Charts
import DeltiqCore
import DeltiqData

@available(iOS 17.0, macOS 14.0, *)
private func loc(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// Text fuer ein Tempo, das schon in der angezeigten Einheit vorliegt (min/km oder min/mi).
private func paceLabel(_ value: Double, unit: String) -> String {
    "\(PaceCalculator.truncatedClock(value)) /\(unit)"
}

/// Zeigt wöchentliche Laufdistanz, Pace-Trend und Überblickszahlen für
/// Cardio-Einheiten, gefiltert nach Periode (4W/12W/1J/Gesamt).
/// Berechnungslogik in `DeltiqCore.CardioProgressCalculator`.
@available(iOS 17.0, macOS 14.0, *)
public struct CardioProgressView: View {

    @Environment(\.dismiss) private var dismiss
    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false },
           sort: \WorkoutSession.startTime, order: .forward)
    private var sessions: [WorkoutSession]

    @State private var period: CardioProgressCalculator.Period = .twelveWeeks
    @State private var selectedPaceDate: Date?

    public init() {}

    // MARK: - Projections

    private var distanceUnit: String { weightUnitRaw == "lbs" ? "mi" : "km" }
    private var distanceFactor: Double { distanceUnit == "mi" ? 0.621371 : 1.0 }
    // Pace converts inversely: longer/km → shorter/mi for the same speed.
    private var paceFactor: Double { distanceUnit == "mi" ? 1.609344 : 1.0 }

    private var allActivities: [TrainingActivity] {
        TrainingActivityExtractor.extract(from: sessions)
    }

    // MARK: - Body

    public var body: some View {
        // `allActivities`/`overviewStats`/`weeklyPoints` are computed
        // properties that re-walk every WorkoutSession's logs via SwiftData
        // relationships from scratch on every access - Swift never memoizes a
        // computed getter. Snapshotting `allActivities` exactly once here and
        // deriving everything else from that one snapshot collapses what was up
        // to ~8 full re-walks per render (one per stat cell, one per has*-gate
        // check) into exactly 1. Root-caused from two 0x8BADF00D watchdog-timeout
        // crashes (main thread stuck mid-SwiftUI-render during backgrounding)
        // whose stacks matched this screen family.
        let activities = allActivities
        let stats = CardioProgressCalculator.overviewStats(activities: activities, period: period)
        let points = CardioProgressCalculator.weeklyPoints(activities: activities, period: period)
        let hasRunData = stats.sessionCount > 0
        let hasOtherCardioOnly = stats.sessionCount == 0 && stats.otherCardioSessionCount > 0

        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: loc("cardio.progress.title"),
                onBack: { dismiss() }
            )

            if hasRunData {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    overviewSection(stats)
                    distanceChartSection(points)
                    if points.contains(where: { $0.averagePaceMinutesPerKm != nil }) {
                        paceChartSection(points)
                    }
                }
                .padding(.bottom, 32)
                .deltiqScreen()
            } else if hasOtherCardioOnly {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    otherCardioOnlyState(stats)
                }
                .deltiqScreen()
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    periodPicker
                    DashboardEmptyState(
                        icon: "heart.fill",
                        title: "cardio.progress.emptyTitle",
                        description: "cardio.progress.emptyDescription"
                    )
                    .deltiqCardStyle()
                }
                .deltiqScreen()
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        // Tipp ausserhalb des Charts schliesst das Werte-Kaestchen.
        .onTapGesture { selectedPaceDate = nil }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .deltiqSwipeBackEnabled()
    }

    // MARK: - Other-cardio-only state

    private func otherCardioOnlyState(_ stats: CardioProgressCalculator.OverviewStats) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "figure.outdoor.cycle")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
            Text(loc("cardio.progress.noRunsTitle"))
                .font(.headline)
            Text(String(format: loc("cardio.progress.noRunsDescription"),
                        stats.otherCardioSessionCount))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
        .deltiqCardStyle()
    }

    // MARK: - Period picker

    private var periodPicker: some View {
        DeltiqPeriodPicker(
            items: CardioProgressCalculator.Period.allCases,
            label: { p in
                switch p {
                case .fourWeeks:   return loc("strength.progress.period.4w")
                case .twelveWeeks: return loc("strength.progress.period.12w")
                case .oneYear:     return loc("strength.progress.period.1y")
                case .allTime:     return loc("strength.progress.period.all")
                }
            },
            selection: $period
        )
        // Matches ProgressHomeView: cancels the content VStack's own 16pt
        // horizontal padding so the picker renders edge-to-edge like the
        // rest of the app's period pickers, now that it scrolls with the
        // content instead of sitting fixed outside .deltiqScreen().
        .padding(.horizontal, -16)
    }

    // MARK: - Overview section

    private func overviewSection(_ stats: CardioProgressCalculator.OverviewStats) -> some View {
        DeltiqSection(loc("cardio.progress.section.overview").uppercased(with: .current)) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                statCell(value: "\(stats.sessionCount)",
                         label: loc("strength.progress.overview.sessions"))
                statCell(value: formattedDistance(stats.totalDistanceKm),
                         label: loc("cardio.progress.overview.distance"))
                if let longest = stats.longestRunKm {
                    statCell(value: formattedDistance(longest),
                             label: loc("cardio.progress.overview.longestRun"))
                }
                if let pace = stats.bestPaceMinPerKm {
                    statCell(value: formattedPace(pace),
                             label: loc("cardio.progress.overview.bestPace"))
                }
            }
            .padding(16)
        }
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.bold))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.Deltiq.fill)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Distance chart

    private func distanceChartSection(_ points: [CardioVolumeOverTimePoint]) -> some View {
        DeltiqSection(loc("cardio.progress.chart.distance.title").uppercased(with: .current)) {
            Chart {
                ForEach(points) { point in
                    BarMark(
                        x: .value("Week", point.weekStart, unit: .weekOfYear),
                        y: .value(distanceUnit, point.runningDistanceKm * distanceFactor)
                    )
                    .foregroundStyle(Color.deltiqOrange.opacity(0.8))
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    if let d = value.as(Date.self) {
                        AxisValueLabel { monthYearAxisLabel(d) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    if let d = v.as(Double.self) {
                        AxisValueLabel("\(Int(d)) \(distanceUnit)")
                    }
                }
            }
            .frame(height: 180)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Pace chart

    private func paceChartSection(_ points: [CardioVolumeOverTimePoint]) -> some View {
        CardioPaceChart(points: points, distanceUnit: distanceUnit, paceFactor: paceFactor,
                        selectedPaceDate: $selectedPaceDate)
    }

    // MARK: - Helpers

    private func formattedDistance(_ km: Double) -> String {
        // Review UI1-18: abgeschnitten und mit dem Dezimaltrennzeichen der Sprache.
        let v = km * distanceFactor
        let number = v >= 100 ? v.truncated(to: 0).formattedNoDecimals : v.truncated(to: 1).formattedOneDecimal
        return "\(number) \(distanceUnit)"
    }

    /// Format a canonical min/km value, converting to the current unit.
    private func formattedPace(_ minPerKm: Double) -> String {
        paceLabel(minPerKm * paceFactor, unit: distanceUnit)
    }
}

// MARK: - Pace chart

/// Review UI1-14: die Auswahl wird nur hier gelesen. Ein Ziehen baut damit nur das Diagramm neu auf, nicht den
/// ganzen Bildschirm, der alle Trainings auswertet.
@available(iOS 17.0, macOS 14.0, *)
private struct CardioPaceChart: View {
    let points: [CardioVolumeOverTimePoint]
    let distanceUnit: String
    let paceFactor: Double
    @Binding var selectedPaceDate: Date?
    @State private var paceDragIsHorizontal: Bool?

    var body: some View {
        let pacePoints = points.filter { $0.averagePaceMinutesPerKm != nil }
        // Gesucht wird in der Wochenmitte, wo der Punkt steht — sonst waehlt ein
        // Tipp rechts daneben die Folgewoche.
        let selectedPoint: CardioVolumeOverTimePoint? = selectedPaceDate.flatMap { sel in
            pacePoints.min(by: {
                ChartDaySelection.distanceToMidWeek(from: $0.weekStart, to: sel)
                    < ChartDaySelection.distanceToMidWeek(from: $1.weekStart, to: sel)
            })
        }
        return DeltiqSection(loc("cardio.progress.chart.pace.title").uppercased(with: .current)) {
            Chart {
                ForEach(points) { point in
                    if let pace = point.averagePaceMinutesPerKm {
                        LineMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Pace", pace * paceFactor)
                        )
                        // `.monotone` statt `.catmullRom`: keine Schleifen ueber die Werte hinaus.
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.deltiqOrange)

                        PointMark(
                            x: .value("Week", point.weekStart, unit: .weekOfYear),
                            y: .value("Pace", pace * paceFactor)
                        )
                        .foregroundStyle(Color.deltiqOrange)
                        .symbolSize(36)
                    }
                }
                if let p = selectedPoint, let pace = p.averagePaceMinutesPerKm {
                    RuleMark(x: .value("Week", p.weekStart, unit: .weekOfYear))
                        .foregroundStyle(Color.secondary.opacity(0.3))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 4,
                                    overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            VStack(alignment: .leading, spacing: 2) {
                                // Der Punkt fasst eine Woche zusammen — das Datum ist ihr Beginn.
                                Text(String(format: loc("cardio.progress.chart.pace.weekOf"),
                                            p.weekStart.formatted(date: .long, time: .omitted)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(paceLabel(pace * paceFactor, unit: distanceUnit))
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .chartCalloutBackground()
                        }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    if let d = value.as(Date.self) {
                        AxisValueLabel { monthYearAxisLabel(d) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    if let d = v.as(Double.self) {
                        // d is already in the display unit (pace * paceFactor); do NOT convert again.
                        AxisValueLabel(paceLabel(d, unit: distanceUnit))
                    }
                }
            }
            // Lower pace = faster: invert Y so improvement shows as upward trend.
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Color.clear.contentShape(Rectangle())
                        // Tipp: offenes Kaestchen schliessen, sonst den naechsten Punkt zeigen.
                        .gesture(SpatialTapGesture().onEnded { tap in
                            selectedPaceDate = selectedPaceDate == nil
                                ? chartDate(at: tap.location, proxy: proxy, geo: geo) : nil
                        })
                        .simultaneousGesture(chartScrubGesture(
                            proxy: proxy, geo: geo, axisLock: $paceDragIsHorizontal
                        ) { selectedPaceDate = $0 })
                }
            }
            .frame(height: 180)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Text(loc("cardio.progress.chart.pace.disclaimer"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
        }
    }
}

#endif
