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

    private var totalSets: Int { weeklyPoints.reduce(0) { $0 + $1.sets } }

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
                statsRow
                chartSection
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

    private var statsRow: some View {
        DeltiqSection {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(totalSets)")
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
                    Text(bucketLabel)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(bucketColor)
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

    private var currentBucket: MuscleVolumeBucket {
        let thisWeekSets = weeklyPoints.last?.sets ?? 0
        return MuscleVolumeBucket(setsThisWeek: thisWeekSets)
    }

    private var bucketLabel: String { currentBucket.localizedLabel }

    private var bucketColor: Color {
        switch currentBucket {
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
    /// Daten statt dynamischer `.automatic()`-Berechnung beheben garantiert
    /// das Label-Problem; ob sie auch den Crash beheben ist eine begruendete,
    /// aber nicht auf dem Geraet verifizierte Hypothese (kein macbox-Zugriff).
    static func axisTickDates(from allDates: [Date], desiredCount: Int = 4) -> [Date] {
        guard allDates.count > desiredCount else { return allDates }
        let stride = max(1, allDates.count / desiredCount)
        return Swift.stride(from: 0, to: allDates.count, by: stride).map { allDates[$0] }
    }

    private var chartXAxisTickDates: [Date] {
        Self.axisTickDates(from: weeklyPoints.map(\.weekStart))
    }

    private var chartSection: some View {
        DeltiqSection(loc("muscle.progress.detail.chart.title").uppercased()) {
            Chart {
                ForEach(weeklyPoints, id: \.weekStart) { point in
                    BarMark(
                        x: .value("Week", point.weekStart, unit: .weekOfYear),
                        y: .value("Sets", point.sets)
                    )
                    .foregroundStyle(Color.accentColor.opacity(0.8))
                }
            }
            .chartXAxis {
                AxisMarks(values: chartXAxisTickDates) { _ in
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
