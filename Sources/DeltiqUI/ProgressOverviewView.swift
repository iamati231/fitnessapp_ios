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

/// Reiner Lese-/Uebersichts-Einstieg: `MeasurementView` bleibt unveraendert
/// das Eingabe-/Bearbeitungsformular (siehe dortige Doku) — diese View
/// fasst nur den aktuellen Stand, die Entwicklung und die Historie
/// zusammen und verlinkt in dasselbe Formular. KFA und BMI sind die
/// gespeicherten Werte der Messung, die Historie nutzt dieselbe `HistoryRow`
/// wie `MeasurementView`.
@available(iOS 17.0, macOS 14.0, *)
public struct ProgressOverviewView: View {

    @Environment(\.dismiss) private var dismiss

    @Query private var profiles: [UserBodyProfile]
    /// Reverse-chronologisch — `.first` ist die juengste Messung, identisch
    /// zur Query in `DashboardView`/`MeasurementView`.
    @Query(sort: \BodyMeasurement.date, order: .reverse)
    private var measurements: [BodyMeasurement]

    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @State private var showingNewMeasurement = false
    @State private var selectedWeightDate: Date?
    @State private var weightDragIsHorizontal: Bool?
    @State private var showsAllHistory = false

    private let eyebrowLocKey: String

    /// - Parameter eyebrowLocKey: Localization key for the small context label above the title.
    ///   Defaults to "tab.more" (the Mehr tab). Pass "tab.progress" when opening from the Fortschritt tab.
    public init(eyebrowLocKey: String = "tab.more") {
        self.eyebrowLocKey = eyebrowLocKey
    }

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: NSLocalizedString(eyebrowLocKey, bundle: .module, comment: "").uppercased(with: .current),
                title: String(localized: "settings.group.progress", bundle: .module),
                onBack: { dismiss() },
                actions: [
                    DeltiqHeaderAction(
                        systemImage: "plus",
                        accessibilityLabel: loc("progress.action.newMeasurement")
                    ) {
                        showingNewMeasurement = true
                    }
                ]
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if profiles.first != nil {
                        if let latest = measurements.first {
                            currentSection(latest: latest)
                            developmentSection
                        } else {
                            DashboardEmptyState(
                                icon: "chart.line.uptrend.xyaxis",
                                title: "dashboard.trend.emptyTitle",
                                description: "dashboard.trend.emptyDescription"
                            )
                            .deltiqCardStyle()
                        }
                        historySection
                    } else {
                        ContentUnavailableView(
                            loc("measurement.empty.title"),
                            systemImage: "person.crop.circle.badge.exclamationmark",
                            description: Text("measurement.empty.description", bundle: .module)
                        )
                        .padding(.top, 60)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 100)
            }
            .scrollContentBackground(.hidden)
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        // Tipp ausserhalb des Charts schliesst das Werte-Kaestchen.
        .onTapGesture { selectedWeightDate = nil }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled()
        .navigationDestination(isPresented: $showingNewMeasurement) {
            MeasurementView()
        }
    }

    // MARK: - A. Aktueller Messstand

    /// Gespeicherte Werte, nicht neu berechnet (Review UI1-09): Alter und Groesse von heute gehoeren nicht zur
    /// Messung. Beim Koerperfett greift die Zeile wie die Dashboard-Kachel auf die letzte gemessene zurueck.
    @ViewBuilder
    private func currentSection(latest: BodyMeasurement) -> some View {
        let additional = additionalValues(latest)
        let bodyFat = BodyCalculations.currentBodyFat(newestFirst: measurements.map {
            (date: $0.date, selected: $0.selectedBodyFatPct, navy: $0.navyBodyFatPct,
             deurenberg: $0.deurenbergBodyFatPct)
        })
        let hasDerived = latest.bmi != nil || bodyFat != nil
        DeltiqSection(loc("progress.section.current.title").uppercased(with: .current)) {
            DeltiqControlRow(label: loc("progress.current.date.label")) {
                valueText(latest.date.formatted(date: .abbreviated, time: .omitted))
            }
            DeltiqControlRow(
                label: loc("progress.current.weight.label"),
                showsDivider: !additional.isEmpty || hasDerived
            ) {
                valueText(formattedWeight(latest.weightKg))
            }
            ForEach(Array(additional.enumerated()), id: \.offset) { idx, entry in
                DeltiqControlRow(
                    label: circumferenceLabel(entry.key),
                    showsDivider: idx < additional.count - 1 || hasDerived
                ) {
                    valueText(formattedCm(entry.value))
                }
            }
            if let bmi = latest.bmi {
                metricRow(loc("measurement.derived.bmi"), value: bmi, showsDivider: bodyFat != nil)
            }
            if let bodyFat {
                DeltiqControlRow(label: bodyFatLabel(bodyFat.source), showsDivider: false) {
                    VStack(alignment: .trailing, spacing: 2) {
                        valueText(bodyFat.percent.truncated(to: 2).formattedTwoDecimals + " %")
                        if bodyFat.date != latest.date {
                            Text(bodyFat.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        }
                    }
                }
            }
        }
    }

    private func bodyFatLabel(_ source: BodyFatSource) -> String {
        switch source {
        case .selected: return loc("progress.current.bodyFat.label")
        case .navy: return loc("measurement.derived.navy.label")
        case .deurenberg: return loc("measurement.derived.deurenberg")
        }
    }

    /// "Weitere zuletzt erfasste Koerperwerte, sofern vorhanden" (Ticket
    /// Abschnitt A) — nur nicht-nil Umfaenge der juengsten Messung, in
    /// derselben Reihenfolge wie `MeasurementView`s Pflicht-/Zusatzfelder.
    private func additionalValues(_ m: BodyMeasurement) -> [(key: String.LocalizationValue, value: Double)] {
        let rows: [(String.LocalizationValue, Double?)] = [
            ("measurement.field.neck", m.neckCm),
            ("measurement.field.waist", m.waistCm),
            ("measurement.field.hip", m.hipCm),
            ("measurement.field.shoulder.label", m.shoulderCm),
            ("measurement.field.chest", m.chestCm),
            ("measurement.field.biceps", m.combinedUpperArmCm),
            ("measurement.field.thigh", m.combinedThighCm),
            ("measurement.field.calf", m.calfCm)
        ]
        return rows.compactMap { key, value in value.map { (key: key, value: $0) } }
    }

    // shortcut: depends on xcstrings values containing literal "(cm)"; update if key values change.
    // Identisch zu `MeasurementView.circumferenceLabel` — derselbe Grund:
    // nur EIN gemeinsames Label pro Umfang-Feld fuer kg/cm- und lbs/in-Modus,
    // keine zweite xcstrings-Variante pro Einheit.
    private func circumferenceLabel(_ key: String.LocalizationValue) -> String {
        weightUnitRaw == "lbs"
            ? loc(key).replacingOccurrences(of: "(cm)", with: "(in)")
            : loc(key)
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Color.Deltiq.textSecondary)
            .fitnessNumberStyle()
    }

    @ViewBuilder
    private func metricRow(_ label: String, value: Double, suffix: String = "", showsDivider: Bool = true) -> some View {
        DeltiqControlRow(label: label, showsDivider: showsDivider) {
            valueText(value.truncated(to: 2).formattedTwoDecimals + suffix)
        }
    }

    private func formattedWeight(_ kg: Double) -> String {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        return unit.fromKgForDisplay(kg).formattedWeightInput() + " \(unit.weightLabel)"
    }

    private func formattedCm(_ cm: Double) -> String {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        return unit.fromCm(cm).truncated(to: 2).formattedTwoDecimals + " \(unit.heightLabel)"
    }

    // MARK: - B. Entwicklung

    /// Mindestens zwei Messungen, bevor ueberhaupt ein Verlauf gezeigt wird
    /// — ein einzelner Punkt waere ein erfundener "Verlauf" (Ticket: "Keine
    /// kuenstlichen Verlaeufe aus einzelnen Messpunkten").
    @ViewBuilder
    private var developmentSection: some View {
        DeltiqSection(loc("progress.section.development.title").uppercased(with: .current)) {
            if measurements.count < 2 {
                DashboardEmptyState(
                    icon: "chart.xyaxis.line",
                    title: "progress.development.needMore.title",
                    description: "progress.development.needMore.description"
                )
            } else {
                weightChart
                if let delta = BodyCalculations.weeklyWeightDelta(measurements: measurements) {
                    let unit = WeightUnit(rawSetting: weightUnitRaw)
                    let displayDelta = unit.fromKg(abs(delta))
                    DeltiqControlRow(label: loc("progress.development.weightChange.label"), showsDivider: false) {
                        valueText((delta >= 0 ? "+" : "−") + displayDelta.truncated(to: 2).formattedTwoDecimals + " \(unit.weightLabel)")
                    }
                }
            }
        }
    }

    /// Bewusst OHNE Prognose-/Ziel-Linie (anders als `DashboardView.trendChart`,
    /// dessen optionales Dashboard-Widget das bereits abdeckt) — das Ticket
    /// verlangt fuer diese Uebersicht nur den tatsaechlichen Verlauf mit
    /// Datum und Einheit, keine zweite Forecast-Implementierung.
    private var weightChart: some View {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        let points: [(date: Date, weight: Double)] = measurements.reversed().map { ($0.date, unit.fromKg($0.weightKg)) }
        let seriesLabel = String(format: String(localized: "chart.axis.weight", bundle: .module), unit.weightLabel)
        let selected: BodyMeasurement? = selectedWeightDate.flatMap { sel in
            measurements.min(by: { abs($0.date.timeIntervalSince(sel)) < abs($1.date.timeIntervalSince(sel)) })
        }
        return Chart {
            ForEach(points, id: \.date) { p in
                LineMark(
                    x: .value(String(localized: "chart.axis.date", bundle: .module), p.date),
                    y: .value(seriesLabel, p.weight)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(Color.deltiqOrange)

                PointMark(
                    x: .value(String(localized: "chart.axis.date", bundle: .module), p.date),
                    y: .value(seriesLabel, p.weight)
                )
                .foregroundStyle(Color.deltiqOrange)
                .symbolSize(40)
            }
            if let m = selected {
                RuleMark(x: .value(String(localized: "chart.axis.date", bundle: .module), m.date))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.date.formatted(date: .long, time: .omitted))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(formattedWeight(m.weightKg))
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .chartCalloutBackground()
                    }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    // Tipp: offenes Kaestchen schliessen, sonst den naechsten Punkt zeigen.
                    .gesture(SpatialTapGesture().onEnded { tap in
                        selectedWeightDate = selectedWeightDate == nil
                            ? chartDate(at: tap.location, proxy: proxy, geo: geo) : nil
                    })
                    .simultaneousGesture(chartScrubGesture(
                        proxy: proxy, geo: geo, axisLock: $weightDragIsHorizontal
                    ) { selectedWeightDate = $0 })
            }
        }
        .frame(height: 180)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    // MARK: - C. Messungshistorie

    @ViewBuilder
    private var historySection: some View {
        DeltiqSection(loc("measurement.section.history").uppercased(with: .current)) {
            if measurements.isEmpty {
                DeltiqRow(label: loc("measurement.history.empty"), showsDivider: false)
            } else {
                let recent = showsAllHistory ? measurements : Array(measurements.prefix(12))
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.persistentModelID) { idx, m in
                        historyRow(m, showsDivider: idx < recent.count - 1)
                    }
                }
                if measurements.count > recent.count {
                    hintRow(
                        String.localizedStringWithFormat(
                            NSLocalizedString("measurement.history.older", bundle: .module, comment: ""),
                            measurements.count - recent.count)
                    )
                    DeltiqRow(label: loc("measurement.history.showAll"), showsDivider: false,
                              action: { showsAllHistory = true })
                } else {
                    hintRow(loc("measurement.history.hint"))
                }
            }
        }
    }

    /// Identisch zu `MeasurementView.historyRow` — gleiche `HistoryRow`
    /// (dort `internal` statt `private` gemacht), gleiche Bearbeiten-
    /// Navigation, gleicher Loesch-/Validierungsschutz (lebt in
    /// `MeasurementView(editing:)` selbst, hier unveraendert wiederverwendet).
    private func historyRow(_ measurement: BodyMeasurement, showsDivider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                MeasurementView(editing: measurement)
            } label: {
                HStack(spacing: 12) {
                    HistoryRow(measurement: measurement)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.Deltiq.textTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }
}

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit Messungen") {
    NavigationStack {
        ProgressOverviewView()
    }
    .modelContainer(PreviewSeed.dashboardContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Ohne Profil") {
    NavigationStack {
        ProgressOverviewView()
    }
    .modelContainer(PreviewSeed.emptyContainer)
}
#endif
#endif
