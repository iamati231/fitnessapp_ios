#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// Read-only list of all completed `WorkoutSession`s, grouped by month. Tapping a
/// row pushes `WorkoutSummaryView` in read-only mode, so the user can scroll
/// through past sätze + notes without risking accidental edits.
@available(iOS 17.0, macOS 14.0, *)
public struct WorkoutHistoryView: View {

    @Environment(\.dismiss) private var dismiss

    // Rest-day-marker sessions (skipped rest days from the Dashboard) live
    // in the store with isCompleted=true so the PlanNavigator advances its
    // pointer, but they aren't workouts and don't belong in History.
    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true && $0.isRestDay == false },
           sort: \WorkoutSession.startTime, order: .reverse)
    private var sessions: [WorkoutSession]

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "history.eyebrow", bundle: .module).uppercased(with: .current),
                title: String(localized: "dashboard.history.title", bundle: .module),
                onBack: { dismiss() }
            )

            if sessions.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    DashboardEmptyState(
                        icon: "calendar.badge.exclamationmark",
                        title: "history.empty.title",
                        description: "history.empty.description"
                    )
                    .deltiqCardStyle()
                }
                .deltiqScreen()
            } else {
                // Perf-Fix (Audit): LazyVStack statt VStack - baut bei langer
                // Trainingshistorie (mehrere Jahre) sonst alle Monats-/Session-
                // Zeilen sofort statt nur die sichtbaren (gleiches Muster wie
                // DashboardView's LazyVStack-Perf-Fix #273).
                LazyVStack(alignment: .leading, spacing: 18) {
                    DeltiqContextRow([
                        DeltiqContextItem(historyContextText.uppercased(with: .current), style: .neutral)
                    ])
                    ForEach(monthSections) { section in
                        monthCard(section)
                    }
                }
                .deltiqScreen()
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .deltiqSwipeBackEnabled()
    }

    // MARK: Sections

    private func monthCard(_ section: MonthSection) -> some View {
        DeltiqSection(section.label.uppercased(with: .current)) {
            ForEach(section.sessions) { session in
                NavigationLink {
                    WorkoutSummaryView(session: session, isReadOnly: true)
                } label: {
                    HistorySessionRow(session: session, showsDivider: session.id != section.sessions.last?.id)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Context

    /// Spiegelt `DashboardView.historyTeaserText` — dieselben zwei
    /// xcstrings-Varianten (count+last / count-only), hier als Pill statt
    /// Fliesstext, weil sie in eine `DeltiqContextRow` wandert.
    private var historyContextText: String {
        guard let latest = sessions.first else {
            return String(format: String(localized: sessions.count == 1
                ? "dashboard.history.countOnly.one" : "dashboard.history.countOnly.other", bundle: .module), sessions.count)
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: latest.startTime, relativeTo: Date())
        let template = String(localized: sessions.count == 1
            ? "dashboard.history.countWithLast.one" : "dashboard.history.countWithLast.other", bundle: .module)
        return template
            .replacingOccurrences(of: "%1$lld", with: "\(sessions.count)")
            .replacingOccurrences(of: "%2$@", with: relative)
    }

    // MARK: Grouping

    private struct MonthSection: Identifiable {
        let id: String     // "yyyy-MM" — sortable
        let label: String  // "Mai 2026" — display
        let sessions: [WorkoutSession]
    }

    private var monthSections: [MonthSection] {
        let keyFormatter = DateFormatter()
        keyFormatter.dateFormat = "yyyy-MM"
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")  // stable sort key

        let labelFormatter = DateFormatter()
        labelFormatter.locale = .current
        labelFormatter.setLocalizedDateFormatFromTemplate("LLLL yyyy")

        let grouped = Dictionary(grouping: sessions) { keyFormatter.string(from: $0.startTime) }

        return grouped.compactMap { (key, sessions) -> MonthSection? in
            guard let first = sessions.first else { return nil }
            return MonthSection(
                id: key,
                label: labelFormatter.string(from: first.startTime),
                sessions: sessions.sorted { $0.startTime > $1.startTime }
            )
        }
        .sorted { $0.id > $1.id }
    }
}

@available(iOS 17.0, macOS 14.0, *)
struct HistorySessionRow: View {
    let session: WorkoutSession
    var showsDivider: Bool = true
    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"
    /// Die Datumskachel waechst mit der Schrift, aber nur bis 80 pt; darueber verkleinert sich der Text.
    @ScaledMetric(relativeTo: .caption2) private var scaledBadgeSide: CGFloat = 52
    private var badgeSide: CGFloat { min(scaledBadgeSide, 80) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // Icon + Hintergrundfarbe je nach Session-Typ.
                //   * Cardio  → figure.run + Orange
                //   * Rest    → bed.double.fill + Orange (eigentlich gefiltert,
                //               aber Edge-Case-safe; Icon-Form ist der einzige
                //               Unterschied zu Cardio/Strength, siehe DEL-105)
                //   * Strength → Datums-Block in Orange wie bisher
                iconBadge
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(session.displayDayName)
                            .font(.body.weight(.semibold))
                            .lineLimit(2)
                        // README 2.11: unterscheidet einen vorzeitig gespeicherten
                        // Zeitformat-Lauf von einem vollstaendigen beim Durch-
                        // blaettern - sonst liest sich die Kennzahl in `statsLine`
                        // gegen einen vollen Lauf falsch.
                        if isEarlySaveTimedFormat {
                            DeltiqPill(String(localized: "history.early.badge", bundle: .module), style: .neutral)
                        }
                        // Zeigt, dass diese Session automatisch aus einem
                        // externen HealthKit-Workout importiert wurde (z.B.
                        // Adidas Running) statt nativ in der App erfasst.
                        if let source = session.importSourceName {
                            DeltiqPill(source, style: .neutral)
                        }
                    }
                    statsLine
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.Deltiq.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 44)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }

    /// README 2.11: siehe `WorkoutSummaryView.isEarlySaveTimedFormat` -
    /// dieselbe Bedingung, hier lokal dupliziert statt geteilt, da beide
    /// Views sonst keine gemeinsame Basis haben.
    private var isEarlySaveTimedFormat: Bool {
        session.timeFormatSnapshot != nil && !session.completedTarget
    }

    @ViewBuilder
    private var iconBadge: some View {
        // README 2.9: eigenes Icon fuer AMRAP/EMOM/Auf Zeit, analog zum
        // Cardio-/Rest-Sonderfall darueber - ein gemeinsames "stopwatch"
        // reicht, die Format-Differenzierung passiert schon in statsLine.
        if session.timeFormatSnapshot != nil {
            datedIconBadge("stopwatch")
        } else if isCardioSession {
            datedIconBadge("figure.run")
        } else if session.liveDay?.type == .rest {
            datedIconBadge("bed.double.fill")
        } else {
            VStack {
                Text(dayNumber)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Color.deltiqOnOrange)
                Text(monthShort)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.deltiqOnOrange)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 2)
            .frame(width: badgeSide, height: badgeSide)
            .background(Color.deltiqOrange.gradient)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Symbol mit Datum darunter (Review UI2-01: auch Zeitformat- und Ruhetag-Zeilen nennen den Tag).
    private func datedIconBadge(_ systemName: String) -> some View {
        VStack {
            Image(systemName: systemName)
                .font(.title2)
                .foregroundStyle(Color.deltiqOnOrange)
            Text(dayMonthCompact)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.deltiqOnOrange)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 2)
        .frame(width: badgeSide, height: badgeSide)
        .background(Color.deltiqOrange.gradient)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// Kompakte Datums-Zeile fuer die Badges, die ein Icon zeigen
    /// (Datum als Untertitel statt im Zentrum).
    private var dayMonthCompact: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter.string(from: session.startTime)
    }

    /// "25:56" auf die Sekunde, solange Beginn und Ende zur Dauer passen; sonst
    /// die Minuten ("26 min").
    private var durationText: String {
        session.exactDurationText
            ?? "\(session.durationMinutes) \(String(localized: "unit.minutes.short", bundle: .module))"
    }

    /// Drei-State-Stats-Zeile via `SessionCategory`.
    ///   * pureStrength → Dauer · Saetze · Volumen-kg
    ///   * pureCardio   → Dauer · Distanz · Ø-Pace
    ///   * mixed        → Dauer · Volumen · Distanz (Pace + Saetze entfallen
    ///     aus Platzgruenden; User sieht beide Hauptmetriken sofort)
    ///
    /// README 2.9: vierter State fuer Zeitformate, VOR `sessionCategory`
    /// geprueft - die liest aus `logs` und wuerde Zeitformat-Sessions (nie
    /// ExerciseLogs) faelschlich als "0 Saetze · 0 kg" lesen.
    @ViewBuilder
    private var statsLine: some View {
        if let format = session.timeFormatSnapshot {
            // Einziger der vier statsLine-Zweige ohne
            // .accessibilityHidden(true) auf Icons/Bullet - VoiceOver las
            // bisher "clock", "repeat"/"flag checkered"/..., "bullet" mit vor,
            // waehrend pureCardio/mixed/pureStrength darunter das konsequent
            // ausblenden.
            HStack(spacing: 6) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(durationText)
                Text("•").accessibilityHidden(true)
                Image(systemName: timedFormatIcon(format)).accessibilityHidden(true)
                Text(timedFormatValueText(format))
            }
            .font(.caption)
            .foregroundStyle(Color.Deltiq.textSecondary)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(durationText), \(timedFormatSpokenValue(format))"))
        } else {
            timedFormatAgnosticStatsLine
        }
    }

    @ViewBuilder
    private var timedFormatAgnosticStatsLine: some View {
        switch session.sessionCategory {
        case .pureCardio:
            HStack(spacing: 6) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(durationText)
                Text("•").accessibilityHidden(true)
                Image(systemName: "figure.run").accessibilityHidden(true)
                Text(totalDistanceText)
                Text("•").accessibilityHidden(true)
                Image(systemName: "stopwatch").accessibilityHidden(true)
                Text(averagePaceText)
            }
            .font(.caption)
            .foregroundStyle(Color.Deltiq.textSecondary)
            .monospacedDigit()

        case .mixed:
            HStack(spacing: 6) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(durationText)
                Text("•").accessibilityHidden(true)
                if hasVolume {
                    Image(systemName: "scalemass").accessibilityHidden(true)
                    Text(volumeText)
                    Text("•").accessibilityHidden(true)
                }
                Image(systemName: "figure.run").accessibilityHidden(true)
                Text(totalDistanceText)
            }
            .font(.caption)
            .foregroundStyle(Color.Deltiq.textSecondary)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spokenLine(durationText, hasVolume ? spokenVolume : nil, totalDistanceText)))

        case .pureStrength:
            HStack(spacing: 6) {
                Image(systemName: "clock").accessibilityHidden(true)
                Text(durationText)
                Text("•").accessibilityHidden(true)
                Image(systemName: "list.number").accessibilityHidden(true)
                Text("\(session.totalSets)")
                if hasVolume {
                    Text("•").accessibilityHidden(true)
                    Image(systemName: "scalemass").accessibilityHidden(true)
                    Text(volumeText)
                }
            }
            .font(.caption)
            .foregroundStyle(Color.Deltiq.textSecondary)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: spokenLine(durationText, spokenSets, hasVolume ? spokenVolume : nil)))
        }
    }

    /// Ohne Gewicht (Koerpergewicht, als Kraft erfasster Lauf) steht keine "0 kg" da.
    private var hasVolume: Bool { session.totalVolumeKg > 0 }

    private func spokenLine(_ parts: String?...) -> String {
        parts.compactMap { $0 }.joined(separator: ", ")
    }

    private var volumeText: String {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        let volume = unit.fromKgForDisplay(session.totalVolumeKg).truncated(to: 0).formattedTwoDecimals
        return "\(volume) \(unit.weightLabel)"
    }

    private var spokenVolume: String {
        "\(String(localized: "active.summary.volume", bundle: .module)) \(volumeText)"
    }

    private var spokenSets: String {
        String(format: String(localized: session.totalSets == 1
            ? "dashboard.recent.sets.one" : "dashboard.recent.sets.other", bundle: .module), session.totalSets)
    }

    /// Wie `timedFormatValueText`, aber mit Einheit fuer VoiceOver.
    private func timedFormatSpokenValue(_ format: WorkoutTimeFormat) -> String {
        switch format {
        case .amrap, .circuit, .enduranceIntervals:
            let rounds = Int(timedFormatValueText(format)) ?? 0
            return String(format: String(localized: rounds == 1
                ? "timedWorkout.amrap.rounds.one" : "timedWorkout.amrap.rounds.other", bundle: .module), rounds)
        case .emom:
            return "\(timedFormatValueText(format)) \(String(localized: "unit.minutes.short", bundle: .module))"
        case .forTime:
            return timedFormatValueText(format)
        }
    }

    private func timedFormatIcon(_ format: WorkoutTimeFormat) -> String {
        switch format {
        case .amrap: return "repeat"
        case .emom: return "checkmark.circle"
        case .forTime: return "flag.checkered"
        case .circuit: return "arrow.triangle.2.circlepath"
        case .enduranceIntervals:
            return session.contentSnapshotEnduranceSportKind == .cycling ? "figure.outdoor.cycle" : "figure.run"
        }
    }

    /// Bare Zahl statt Zahl+Einheit — gleiche Konvention wie "list.number"
    /// oben fuer Saetze: das Icon traegt die Bedeutung, der Wert bleibt kurz
    /// genug fuer die einzeilige Kompakt-Zeile.
    private func timedFormatValueText(_ format: WorkoutTimeFormat) -> String {
        switch format {
        case .amrap: return "\(session.roundsCompleted ?? 0)"
        case .emom: return "\(session.completedMinuteCount ?? 0)"
        case .forTime: return PaceCalculator.formatDuration(session.finishTimeSeconds ?? 0)
        case .circuit: return "\(session.circuitRoundsCompleted ?? 0)"
        case .enduranceIntervals: return "\(session.enduranceRoundsCompleted ?? 0)"
        }
    }

    /// True nur fuer reine Cardio-Sessions — Mixed-Sessions bekommen
    /// jetzt das Strength-Style-Icon (Datums-Block) statt des Run-Badge, weil
    /// Strength ueberwiegt visuell wenn beides drin ist.
    private var isCardioSession: Bool {
        session.sessionCategory == .pureCardio
    }

    private var totalDistanceText: String {
        let total = session.workingSetLogs.compactMap(\.distanceKm).reduce(0.0, +)
        guard total > 0 else { return "—" }
        return "\(total.formattedWholeOrTwoDecimals) km"
    }

    private var averagePaceText: String {
        guard let totals = CardioPace.totals(
                  session.workingSetLogs.map(\.paceSample), keepWalkingOnlySessions: true),
              let pace = PaceCalculator.minutesPerKm(
                  distanceKm: totals.distanceKm, durationSeconds: totals.durationSeconds)
        else { return "—:——" }
        let total = Int((pace * 60.0).rounded())
        return String(format: "%d:%02d /km", total / 60, total % 60)
    }

    private var dayNumber: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = "d"
        return formatter.string(from: session.startTime)
    }

    private var monthShort: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = "LLL"
        return formatter.string(from: session.startTime).uppercased(with: .current)
    }
}

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("History mit einer Session") {
    NavigationStack {
        WorkoutHistoryView()
    }
    .modelContainer(PreviewSeed.activeSessionContainer)
    .environment(AppNavigation())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Leere History") {
    NavigationStack {
        WorkoutHistoryView()
    }
    .modelContainer(PreviewSeed.maleProfileContainer)
    .environment(AppNavigation())
}
#endif
#endif
