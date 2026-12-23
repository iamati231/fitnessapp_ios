#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import Charts
import DeltiqCore

@available(iOS 17.0, macOS 14.0, *)
private func loc(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

/// "Dez. '26" statt "Dez. 26" - ohne Apostroph liest sich die Jahreszahl
/// wie ein Tag (deutsche Konvention ist "26. Dez."), besonders bei den
/// Perioden 1J/Gesamt, die echt mehrjaehrige Daten zeigen koennen.
@available(iOS 17.0, macOS 14.0, *)
private func monthYearAxisLabel(_ date: Date) -> Text {
    Text(date, format: .dateTime.month(.abbreviated)) + Text(" '") + Text(date, format: .dateTime.year(.twoDigits))
}

/// Zeigt einen Balken-Chart mit wöchentlichen Arbeitssätzen + den Volume-Bucket-
/// Hinweis. Navigation via `MuscleVolumeProgressView.selectedMuscle`.
@available(iOS 17.0, macOS 14.0, *)
public struct MuscleGroupDetailView: View {

    @Environment(\.dismiss) private var dismiss

    public let muscle: MuscleGroup
    public let allSets: [MuscleGroupProgressCalculator.MuscleLoggedSet]

    @State private var period: MuscleGroupProgressCalculator.Period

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

    // Root-Cause-Fix (2026-12-03, attempt 15): `points`/`tickDates` used to
    // be `@State`, populated by a one-shot task keyed on the period, awaiting
    // a `recompute()` call. `weeklyPointsForMuscle` is pure, synchronous,
    // SwiftData-free array
    // math with no `await` inside - there was never real async work here,
    // only a dependency on `period` (a `@State` that changes via the picker).
    // Plain computed properties handle that dependency correctly (SwiftUI
    // already re-renders body whenever `period` changes) without any task
    // machinery. Needed because `StrengthExerciseDetailView`'s identical
    // `@State`+`.task` pattern was confirmed live to lose its result to a
    // SwiftUI cold-launch reconstruction race (see
    // progress_tab_watchdog_crash_saga memory) - this view uses the exact
    // same `.navigationDestination(item:)` push pattern and is equally
    // exposed, so it gets the same fix rather than waiting for its own
    // separate live repro.
    private var points: [(weekStart: Date, sets: Int)] {
        MuscleGroupProgressCalculator.weeklyPointsForMuscle(muscle, sets: allSets, period: period)
    }

    // MARK: - Body

    public var body: some View {
        // Review-Fund: snapshot `points` exactly once per render -
        // `total`/`bucket`/`tickDates` used to each be their own computed
        // property independently re-reading `points`, so a single render
        // re-ran `weeklyPointsForMuscle` 4x (once per property, plus once
        // more for the `chartSection(points, ...)` argument). Derive all
        // three from the one local snapshot instead, matching the snapshot-
        // once-per-render convention already used by every other Progress
        // screen.
        let points = self.points
        let tickDates = Self.axisTickDates(from: points.map(\.weekStart))
        let total = points.reduce(0) { $0 + $1.sets }
        let bucket = MuscleVolumeBucket(setsThisWeek: points.last?.sets ?? 0)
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
                .background(Color.Deltiq.fill)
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
                .background(Color.Deltiq.fill)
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
    /// dynamischer `.automatic()`-Berechnung beheben das.
    static func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
        guard allDates.count > desiredCount, let first = allDates.first, let last = allDates.last else { return allDates }
        // Bug-Report (StrengthProgressView, identische Funktion): Sampling
        // nach Array-Index nahm gleichverteilte Zeitabstaende an - bricht bei
        // ungleichmaessig verteilten Daten (Cluster + lange Luecken).
        // Gleichmaessig ueber die tatsaechliche Zeitspanne verteilen.
        let span = last.timeIntervalSince(first)
        return (0..<desiredCount).map { first.addingTimeInterval(span * Double($0) / Double(desiredCount - 1)) }
    }

    private func chartSection(_ points: [(weekStart: Date, sets: Int)], tickDates: [Date]) -> some View {
        DeltiqSection(loc("muscle.progress.detail.chart.title").uppercased()) {
            Chart {
                ForEach(points, id: \.weekStart) { point in
                    BarMark(
                        x: .value("Week", point.weekStart, unit: .weekOfYear),
                        y: .value("Sets", point.sets)
                    )
                    .foregroundStyle(Color.deltiqOrange.opacity(0.8))
                }
            }
            .chartXAxis {
                AxisMarks(values: tickDates) { value in
                    AxisGridLine()
                    if let d = value.as(Date.self) {
                        AxisValueLabel { monthYearAxisLabel(d) }
                    }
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
