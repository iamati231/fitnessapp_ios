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

    private var weeklyPoints: [(weekStart: Date, sets: Int)] {
        MuscleGroupProgressCalculator.weeklyPointsForMuscle(
            muscle, sets: allSets, period: period
        )
    }

    // MARK: - Body

    public var body: some View {
        // Perf-Fix: `weeklyPoints` (-> weeklyPointsForMuscle) was read 4
        // separate times per render (totalSets, currentBucket x2 via
        // bucketLabel/bucketColor, chartXAxisTickDates) - same redundant-
        // recompute anti-pattern already fixed in the 3 Progress list
        // screens. This is the navigationDestination pushed when tapping a
        // muscle row, whose closure is re-evaluated repeatedly while pushed
        // (see the Crash-Fix comment at the call site) - multiplying the
        // redundancy further. Suspected real cause behind the long-standing
        // axis-tick Crash-Fix hypothesis below, which fixed the label
        // symptom but not the underlying per-render cost.
        let points = weeklyPoints
        let total = points.reduce(0) { $0 + $1.sets }
        let bucket = MuscleVolumeBucket(setsThisWeek: points.last?.sets ?? 0)
        let tickDates = Self.axisTickDates(from: points.map(\.weekStart))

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

    /// Crash-Fix + Audit-Fund: `.automatic(desiredCount:)` liess auf einer
    /// kurzen Domain (z.B. .fourWeeks) mehrere identische Monat/Jahr-Labels
    /// rendern, UND auf dem Geraet reproduzierte sich ein Watchdog-Timeout-
    /// Crash (0x8BADF00D, SIGKILL — kein Swift-Trap) beim Navigieren auf
    /// diese Detailansicht, mit allen 3 .ips-Crashlogs haengend tief in
    /// SwiftUIs Render-Pipeline (AttributeGraph/KeyPath-Metadata-Aufloesung).
    /// Feste, aus den bereits berechneten `weeklyPoints` abgeleitete Tick-
    /// Daten statt dynamischer `.automatic()`-Berechnung beheben das Label-
    /// Problem. Nachtrag: die Hypothese, dass dies AUCH den Crash behebt, war
    /// unvollstaendig - der Crash trat auf echten Geraeten weiterhin auf
    /// (Nutzer-Report "klicke ich auf einen Datensatz haengt die App"). Die
    /// eigentliche Ursache war der 4-fach redundante `weeklyPoints`-Zugriff
    /// pro Render (siehe Kommentar in `body` oben), behoben durch Snapshot.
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
