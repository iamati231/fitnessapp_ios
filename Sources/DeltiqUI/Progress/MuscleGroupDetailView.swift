#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import Charts
import DeltiqCore

@available(iOS 17.0, macOS 14.0, *)
private func loc(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// DEL-Progress-02C: Wochenverlauf einer einzelnen Muskelgruppe.
///
/// Zeigt einen Balken-Chart mit wöchentlichen Arbeitssätzen + den Volume-Bucket-
/// Hinweis. Navigation via `MuscleVolumeProgressView.selectedMuscle`.
@available(iOS 17.0, macOS 14.0, *)
public struct MuscleGroupDetailView: View {

    @Environment(\.dismiss) private var dismiss

    public let muscle: MuscleGroup
    public let allSets: [MuscleGroupProgressCalculator.MuscleLoggedSet]

    @State private var period: MuscleGroupProgressCalculator.Period
    @State private var points: [(weekStart: Date, sets: Int)] = []
    @State private var tickDates: [Date] = []

    public init(
        muscle: MuscleGroup,
        allSets: [MuscleGroupProgressCalculator.MuscleLoggedSet],
        initialPeriod: MuscleGroupProgressCalculator.Period = .twelveWeeks
    ) {
        self.muscle = muscle
        self.allSets = allSets
        _period = State(initialValue: initialPeriod)
    }

    // MARK: - Projections

    private var total: Int { points.reduce(0) { $0 + $1.sets } }
    private var bucket: MuscleVolumeBucket { MuscleVolumeBucket(setsThisWeek: points.last?.sets ?? 0) }

    // MARK: - Body

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("strength.progress.eyebrow"),
                title: String(localized: muscle.localizedName),
                onBack: { dismiss() }
            )

            VStack(alignment: .leading, spacing: 20) {
                periodPicker
                statsRow(total: total, bucket: bucket)
                chartSection(points, tickDates: tickDates)
                bucketHint
            }
            .padding(.bottom, 32)
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .deltiqSwipeBackEnabled()
        .task(id: period) {
            await recompute()
        }
    }

    // Hang-Fix attempt 11 (2026-12-03): the `Task.detached` this used to hop
    // onto here was itself a 3rd attempt at this exact screen's "it still
    // hangs" saga (see progress_tab_watchdog_crash_saga memory) - and a
    // fresh user report confirmed, live, that tapping into this screen still
    // freezes: not a crash, the app hangs PERMANENTLY, on an account with a
    // single logged session. That rules out "too much computation":
    // `weeklyPointsForMuscle` is a plain bucket-by-week walk over a small
    // `[MuscleLoggedSet]` value array - nowhere near watchdog territory for
    // realistic data, so there was never anything here worth detaching off
    // the main actor. Detaching unrelated-to-SwiftData, pure value-type work
    // onto the global concurrent executor adds a second, unstructured task
    // hop for zero benefit - and is the most likely candidate for the
    // actual hang (cooperative-thread-pool contention with this app's other
    // `Task.detached` work, e.g. the parent view's chunked SwiftData walk,
    // both live at once since every tab stays mounted). Running the math
    // inline keeps this off the thread pool entirely. Guard still compares
    // against the live `period` (not the captured copy) so a result for an
    // already-abandoned period selection can't overwrite a newer one.
    private func recompute() async {
        let requestedPeriod = period
        let pts = MuscleGroupProgressCalculator.weeklyPointsForMuscle(muscle, sets: allSets, period: requestedPeriod)
        guard requestedPeriod == period else { return }
        points = pts
        tickDates = Self.axisTickDates(from: pts.map(\.weekStart))
    }

    // MARK: - Period picker

    private var periodPicker: some View {
        DeltiqPeriodPicker(
            items: MuscleGroupProgressCalculator.Period.allCases,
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

    // MARK: - Stats row

    private func statsRow(total: Int, bucket: MuscleVolumeBucket) -> some View {
        DeltiqSection {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(total)")
                        .font(.title2.weight(.bold))
                    Text(loc("muscle.progress.overview.totalSets"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.systemGray6))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text(bucket.localizedLabel)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(bucketColor(for: bucket))
                    Text(loc("muscle.progress.detail.currentWeek"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color(.systemGray6))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding(16)
        }
    }

    private func bucketColor(for bucket: MuscleVolumeBucket) -> Color {
        switch bucket {
        case .untrained:    return .secondary
        case .maintenance:  return Color.orange.opacity(0.8)
        case .optimal:      return Color.deltiqOrange
        case .overreaching: return .red
        }
    }

    // MARK: - Chart

    /// Label-Fix: `.automatic(desiredCount:)` liess auf einer kurzen Domain
    /// (z.B. .fourWeeks) mehrere identische Monat/Jahr-Labels rendern. Feste,
    /// aus den bereits berechneten `points` abgeleitete Tick-Daten statt
    /// dynamischer `.automatic()`-Berechnung beheben das. War urspruenglich
    /// auch als Fix-Versuch fuer den Watchdog-Crash gedacht (siehe
    /// `recompute()` oben fuer dessen tatsaechliche Ursache und Behebung).
    static func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
        guard allDates.count > desiredCount else { return allDates }
        let stride = max(1, allDates.count / desiredCount)
        return Swift.stride(from: 0, to: allDates.count, by: stride).map { allDates[$0] }
    }

    private func chartSection(_ points: [(weekStart: Date, sets: Int)], tickDates: [Date]) -> some View {
        DeltiqSection(loc("muscle.progress.detail.chart.title").uppercased()) {
            Chart {
                ForEach(points, id: \.weekStart) { point in
                    BarMark(
                        x: .value("Week", point.weekStart, unit: .weekOfYear),
                        y: .value("Sets", point.sets)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.8))
                }
            }
            .chartXAxis {
                AxisMarks(values: tickDates) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
                }
            }
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    if let n = v.as(Int.self) {
                        AxisValueLabel("\(n)")
                    }
                }
            }
            .frame(height: 200)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityLabel("\(String(localized: muscle.localizedName)) \(loc("muscle.progress.detail.chart.title"))")
        }
    }

    // MARK: - Bucket hint

    private var bucketHint: some View {
        Text(loc("muscle.progress.bucket.hint"))
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.top, 4)
    }
}

#endif
