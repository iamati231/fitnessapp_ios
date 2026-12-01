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

    // Hang-Fix: two earlier attempts (axis-tick fix, then snapshotting
    // weeklyPoints to 1x per body call - see `axisTickDates` below) both
    // only reduced the per-evaluation cost of this Calendar-heavy
    // calculation; neither stopped it from running synchronously on the
    // main thread every time this view's body (or its parent's
    // navigationDestination(item:) closure) re-evaluates while pushed, and
    // the watchdog crash (0x8BADF00D, scene-update - user report "klicke
    // ich auf Brust, die App stuerzt ab") still reproduced on-device after
    // both. Computing off the main thread means a re-evaluation can never
    // again trip that watchdog, regardless of how often or how expensive
    // it turns out to be. Guard compares against the live `period` (not a
    // captured copy) so a result for an already-abandoned period selection
    // can't overwrite a newer one that finished first.
    private func recompute() async {
        let muscle = self.muscle
        let sets = self.allSets
        let requestedPeriod = period
        // axisTickDates stays on this (possibly MainActor-inferred, since
        // it's a member of a View type) side of the hop - it's cheap
        // stride-over-an-already-small-array work, not the Calendar-heavy
        // part, so there's nothing to gain from also detaching it, and
        // detaching it would risk calling a MainActor-isolated static func
        // from a nonisolated context.
        let pts = await Task.detached(priority: .userInitiated) {
            MuscleGroupProgressCalculator.weeklyPointsForMuscle(muscle, sets: sets, period: requestedPeriod)
        }.value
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
