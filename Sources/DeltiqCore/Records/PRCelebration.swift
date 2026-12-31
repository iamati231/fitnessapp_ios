import Foundation

/// Builds celebration strings (notification title/body, live-activity headline)
/// from a list of detected PRs. Pure value-type helper — usable from any layer
/// (notifications, widgets, watch) without dragging UI dependencies in.
///
/// **Headline priority** matches `PRDetector.kindOrder`:
/// `estimated1RM > heaviestWeight > bestSet > maxReps > maxHoldSeconds`
/// — the most impressive PR leads, the rest collapse into a "+ N weitere" tail.
public enum PRCelebration {

    /// Returns nil when `records` is empty. Otherwise picks the highest-priority
    /// PR as the headline; remaining PRs are summarized as a count if any.
    ///
    /// README 2.16 Nachtrag (28c): Emoji sind eine Eigenschaft der Tonlage,
    /// nicht der Oberflaeche — die `coaching.*.motivating`-Katalogtexte
    /// tragen sie schon nur in dieser einen Tonlage, hier zieht dieselbe
    /// Regel ein. `tone` hat einen Default, damit bestehende Aufrufer
    /// (Tests) unveraendert bleiben; Produktionsaufrufer geben die
    /// tatsaechliche `UserBodyProfile.coachingTone` mit, dazu Einheit und
    /// Texte in der Sprache der App (Review TR3-09). Core kennt den Katalog
    /// der Oberflaeche nicht.
    public static func make(
        from records: [PersonalRecord],
        tone: CoachingTone = .motivating,
        unit: WeightUnit = .kg,
        texts: Texts = .german
    ) -> Celebration? {
        guard !records.isEmpty else { return nil }

        // Sort by display priority; ties resolved by exerciseName for stability.
        let sorted = records.sorted { lhs, rhs in
            let lp = priority(lhs.kind)
            let rp = priority(rhs.kind)
            if lp != rp { return lp < rp }
            return lhs.exerciseName < rhs.exerciseName
        }

        let headline = sorted[0]
        let remaining = sorted.count - 1

        let title = title(for: headline, tone: tone, texts: texts)
        var body = detail(for: headline, unit: unit, texts: texts)
        if remaining > 0 {
            let more = remaining == 1
                ? texts.oneMore
                : texts.severalMoreFormat.replacingOccurrences(of: "%lld", with: "\(remaining)")
            body += "  •  \(more)"
        }

        // Compact one-liner for the Live Activity (limited horizontal space).
        let trophyPrefix = tone == .motivating ? "🏆 " : ""
        let activityLine: String = {
            let exercise = shortenExercise(headline.exerciseName)
            switch headline.kind {
            case .maxReps:
                return "\(trophyPrefix)\(headline.reps) \(texts.reps) \(exercise)"
            case .maxHoldSeconds:
                return "\(trophyPrefix)\(headline.reps)s \(exercise)"
            case .estimated1RM, .heaviestWeight:
                return "\(trophyPrefix)\(weight(headline.newValue, unit, texts)) \(unit.weightLabel) \(exercise)"
            case .bestSet:
                return "\(trophyPrefix)\(weight(headline.weightKg, unit, texts))×\(headline.reps) \(exercise)"
            case .longestDistance:
                return "\(trophyPrefix)\(formatNumber(headline.newValue, texts.locale)) km \(exercise)"
            case .fastestPace:
                return "\(trophyPrefix)\(PaceCalculator.formatPace(headline.newValue)) \(exercise)"
            case .mostRounds:
                return "\(trophyPrefix)\(safeInt(headline.newValue)) \(texts.rounds) \(exercise)"
            case .fastestTime:
                return "\(trophyPrefix)\(formatDuration(headline.newValue)) \(exercise)"
            }
        }()

        return Celebration(
            title: title,
            body: body,
            activityLine: activityLine,
            recordCount: records.count
        )
    }

    /// Bundle of strings tailored for the three render surfaces — push notification,
    /// Live Activity headline, and (eventually) Apple Watch face.
    public struct Celebration: Equatable, Sendable {
        public let title: String
        public let body: String
        /// Compact one-liner sized for Dynamic-Island / Lock-Screen banner.
        public let activityLine: String
        public let recordCount: Int

        public init(title: String, body: String, activityLine: String, recordCount: Int) {
            self.title = title
            self.body = body
            self.activityLine = activityLine
            self.recordCount = recordCount
        }
    }

    // MARK: - Texts

    /// The words of a celebration in one language. `german` is the default; the app passes its catalog's texts.
    public struct Texts: Sendable {
        public let titles: [PersonalRecord.Kind: String]
        public let previous: String
        public let estimated: String
        public let reps: String
        public let seconds: String
        public let rounds: String
        /// The word behind "kg-" for a set volume.
        public let volume: String
        public let oneMore: String
        /// With `%lld` for the number.
        public let severalMoreFormat: String
        /// Decides the decimal separator.
        public let locale: Locale

        public init(
            titles: [PersonalRecord.Kind: String],
            previous: String,
            estimated: String,
            reps: String,
            seconds: String,
            rounds: String,
            volume: String,
            oneMore: String,
            severalMoreFormat: String,
            locale: Locale
        ) {
            self.titles = titles
            self.previous = previous
            self.estimated = estimated
            self.reps = reps
            self.seconds = seconds
            self.rounds = rounds
            self.volume = volume
            self.oneMore = oneMore
            self.severalMoreFormat = severalMoreFormat
            self.locale = locale
        }

        public static let german = Texts(
            titles: [
                .estimated1RM: "Neuer 1RM-Rekord!",
                .heaviestWeight: "Neues Maximalgewicht!",
                .bestSet: "Neuer Bestsatz!",
                .maxReps: "Neuer Reps-Rekord!",
                .maxHoldSeconds: "Neue Bestzeit!",
                .longestDistance: "Längste Distanz!",
                .fastestPace: "Neue Best-Pace!",
                .mostRounds: "Neue Bestrunde!",
                .fastestTime: "Neue WOD-Bestzeit!",
            ],
            previous: "vorher",
            estimated: "geschätzt",
            reps: "Wdh",
            seconds: "Sek",
            rounds: "Runden",
            volume: "Vol",
            oneMore: "+1 weiterer Rekord",
            severalMoreFormat: "+%lld weitere Rekorde",
            locale: Locale(identifier: "de_DE")
        )
    }

    // MARK: - Title / detail per kind

    private static func title(for record: PersonalRecord, tone: CoachingTone, texts: Texts) -> String {
        let base = texts.titles[record.kind] ?? ""
        let emoji: String
        switch record.kind {
        case .estimated1RM:     emoji = "🏆"
        case .heaviestWeight:   emoji = "💪"
        case .bestSet:          emoji = "📈"
        case .maxReps:          emoji = "🔥"
        case .maxHoldSeconds:   emoji = "⏱️"
        case .longestDistance:  emoji = "🎉"
        case .fastestPace:      emoji = "🔥"
        case .mostRounds:       emoji = "🎉"
        case .fastestTime:      emoji = "⚡"
        }
        guard tone == .motivating else { return base }
        return "\(base) \(emoji)"
    }

    private static func detail(for record: PersonalRecord, unit: WeightUnit, texts: Texts) -> String {
        let name = record.exerciseName
        let label = unit.weightLabel
        let previous = texts.previous
        let now = formatNumber(record.newValue, texts.locale)
        let before = formatNumber(record.previousValue, texts.locale)
        switch record.kind {
        case .estimated1RM:
            return "\(name) — \(weight(record.newValue, unit, texts)) \(label) \(texts.estimated) (\(previous) \(weight(record.previousValue, unit, texts)) \(label))"
        case .heaviestWeight:
            return "\(name) — \(weight(record.newValue, unit, texts)) \(label) (\(previous) \(weight(record.previousValue, unit, texts)) \(label))"
        case .bestSet:
            return "\(name) — \(weight(record.weightKg, unit, texts)) \(label) × \(record.reps) (\(weight(record.newValue, unit, texts)) \(label)-\(texts.volume))"
        case .maxReps:
            return "\(name) — \(record.reps) \(texts.reps) (\(previous) \(safeInt(record.previousValue.rounded())))"
        case .maxHoldSeconds:
            return "\(name) — \(record.reps) \(texts.seconds) (\(previous) \(safeInt(record.previousValue.rounded())) \(texts.seconds))"
        case .longestDistance:
            return "\(name) — \(now) km (\(previous) \(before) km)"
        case .fastestPace:
            return "\(name) — \(PaceCalculator.formatPace(record.newValue)) (\(previous) \(PaceCalculator.formatPace(record.previousValue)))"
        case .mostRounds:
            // Siehe PRHistoryView.swift
            // fuer die Begruendung des reps > 0-Gates.
            let partial = record.reps > 0 ? " + \(record.reps) \(texts.reps)" : ""
            return "\(name) — \(safeInt(record.newValue)) \(texts.rounds)\(partial) (\(previous) \(safeInt(record.previousValue)) \(texts.rounds))"
        case .fastestTime:
            return "\(name) — \(formatDuration(record.newValue)) (\(previous) \(formatDuration(record.previousValue)))"
        }
    }

    // MARK: - Helpers

    /// Same priority as PRDetector.kindOrder. Lower = more impressive.
    /// Cardio-PRs ans Ende — bei Mixed-Sessions sollen Strength-
    /// PRs zuerst gefeiert werden (Brand-Erinnerung: wir sind primaer eine
    /// Strength-App; Cardio ist Add-On fuer Hybrid-Athleten).
    private static func priority(_ kind: PersonalRecord.Kind) -> Int {
        kind.displayPriority
    }

    /// Formatiert Auf-Zeit-Ergebnisse (Sekunden). Wiederverwendet
    /// `PaceCalculator.formatDuration`, statt einen dritten eigenen
    /// mm:ss-Formatter zu schreiben.
    private static func formatDuration(_ totalSeconds: Double) -> String {
        PaceCalculator.formatDuration(safeInt(totalSeconds.rounded()))
    }

    /// Truncate exercise names so the Dynamic Island doesn't overflow. ~14 chars
    /// fits comfortably in the expanded compactTrailing region.
    private static func shortenExercise(_ name: String) -> String {
        if name.count <= 14 { return name }
        return String(name.prefix(13)) + "…"
    }

    /// A stored kg value in the user's unit.
    private static func weight(_ kg: Double, _ unit: WeightUnit, _ texts: Texts) -> String {
        formatNumber(kg.isFinite ? unit.fromKgForDisplay(kg) : kg, texts.locale)
    }

    private static func formatNumber(_ value: Double, _ locale: Locale) -> String {
        if value.isFinite, value == value.rounded() {
            return "\(safeInt(value))"
        }
        // 2 decimal places, with the decimal separator of the texts' language.
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// `Int(Double)` traps on non-finite values (and on a
    /// finite-but-out-of-Int-range magnitude) — this file converts record
    /// values (`PersonalRecord.newValue`/`.previousValue`/`.weightKg`) that
    /// have no upstream finiteness guarantee (`PersonalRecord`/`LiftAttempt`
    /// do plain field assignment). Mirrors the `isFinite` guard in
    /// `Float.formattedRIR` (DoubleFormatting.swift). `0` is a safe,
    /// non-crashing fallback for a count/number display — this path is not
    /// reachable with today's real data, only a defensive guard.
    private static func safeInt(_ value: Double) -> Int {
        guard value.isFinite, abs(value) < Double(Int.max) else { return 0 }
        return Int(value)
    }
}
