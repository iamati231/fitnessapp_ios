import Foundation

/// Pure body-composition formulas (BMI, Navy KFA, Deurenberg, FFMI, BMR, WHR, weight-trend).
///
/// All inputs are metric (kg, cm). Results are raw, unrounded `Double` values — the UI is
/// responsible for `truncated(to:)` + `formattedTwoDecimals` (see `DoubleFormatting.swift`).
///
/// 1:1 port of `BodyCalculations.kt` from the Android codebase. Formula constants and
/// algorithm semantics are byte-identical so parity tests against Android values pass.
public enum BodyCalculations {

    /// Body weights the forms accept (onboarding and measurement form).
    public static let plausibleWeightKg: ClosedRange<Double> = 20...400

    // MARK: Age

    /// Youngest age onboarding and the profile editor accept (review OB-11).
    public static let minimumAgeYears = 13

    /// The latest birthday that reaches `minimumAgeYears` at `now`.
    public static func latestBirthDate(now: Date = .init(), calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .year, value: -minimumAgeYears, to: now) ?? now
    }

    /// Whole birthdays count: the time of day of either date does not.
    public static func meetsMinimumAge(birthDate: Date, now: Date = .init(), calendar: Calendar = .current) -> Bool {
        calendar.startOfDay(for: birthDate) <= calendar.startOfDay(for: latestBirthDate(now: now, calendar: calendar))
    }

    // MARK: BMI

    public static func bmi(weightKg: Double, heightCm: Double) -> Double {
        let heightM = heightCm / 100.0
        return weightKg / (heightM * heightM)
    }

    // MARK: Navy body-fat % (Hodgdon & Beckett — measurements in inches)

    /// Body fat outside this range is not a body composition but a wrong measurement.
    public static let plausibleBodyFatPct: ClosedRange<Double> = 2...70

    /// US Navy direct-regression formula. Returns `nil` if inputs are out of valid
    /// domain (non-positive measurements, missing hip for female, log10 of <=0) or the
    /// result is outside `plausibleBodyFatPct`, e.g. after a typo in neck or waist (Review AN2-04).
    ///
    /// Male:   %BF = 86.010 * log10(waist - neck) - 70.041 * log10(height) + 36.76
    /// Female: %BF = 163.205 * log10(waist + hip - neck) - 97.684 * log10(height) - 78.387
    public static func navyBodyFat(
        profile: BodyFormulaProfile,
        heightCm: Double,
        neckCm: Double,
        waistCm: Double,
        hipCm: Double? = nil
    ) -> Double? {
        guard heightCm > 0, neckCm > 0, waistCm > 0 else { return nil }
        let height = cmToInches(heightCm)
        let neck = cmToInches(neckCm)
        let waist = cmToInches(waistCm)
        let percentage: Double

        switch profile {
        case .male:
            let waistMinusNeck = waist - neck
            guard waistMinusNeck > 0 else { return nil }
            percentage = 86.010 * log10(waistMinusNeck) - 70.041 * log10(height) + 36.76
        case .female:
            guard let hipCm, hipCm > 0 else { return nil }
            let hip = cmToInches(hipCm)
            let denom = waist + hip - neck
            guard denom > 0 else { return nil }
            percentage = 163.205 * log10(denom) - 97.684 * log10(height) - 78.387
        }
        return plausibleBodyFatPct.contains(percentage) ? percentage : nil
    }

    // MARK: Deurenberg body-fat % (BMI-based)

    public static func deurenbergBodyFat(
        bmi: Double,
        ageYears: Int,
        profile: BodyFormulaProfile
    ) -> Double {
        let sexValue = (profile == .male) ? 1.0 : 0.0
        return 1.20 * bmi + 0.23 * Double(ageYears) - 10.8 * sexValue - 5.4
    }

    // MARK: Fat-free mass / fat mass

    public static func fatFreeMass(weightKg: Double, bodyFatPercentage: Double) -> Double {
        weightKg * (1.0 - bodyFatPercentage / 100.0)
    }

    // MARK: FFMI / normalized FFMI

    public static func ffmi(fatFreeMassKg: Double, heightCm: Double) -> Double {
        let heightM = heightCm / 100.0
        return fatFreeMassKg / (heightM * heightM)
    }

    public static func normalizedFfmi(ffmi: Double, heightCm: Double) -> Double {
        let heightM = heightCm / 100.0
        return ffmi + 6.1 * (1.8 - heightM)
    }

    // MARK: WHR (Waist-to-Hip Ratio)

    /// WHO reference: women >= 0.85 / men >= 0.90 indicates elevated abdominal-obesity risk.
    public static func whr(waistCm: Double, hipCm: Double) -> Double {
        guard hipCm > 0 else { return 0.0 }
        return waistCm / hipCm
    }

    // MARK: BMR

    public static func bmrMifflinStJeor(
        weightKg: Double,
        heightCm: Double,
        ageYears: Int,
        profile: BodyFormulaProfile
    ) -> Double {
        let base = 10.0 * weightKg + 6.25 * heightCm - 5.0 * Double(ageYears)
        return profile == .male ? base + 5.0 : base - 161.0
    }

    /// Katch-McArdle BMR — uses lean body mass. More accurate for athletes because
    /// it accounts for body composition rather than just weight, height, and age.
    public static func bmrKatchMcArdle(fatFreeMassKg: Double) -> Double {
        370.0 + 21.6 * fatFreeMassKg
    }

    /// TDEE = BMR * Physical Activity Level. Default PAL = 1.55 (moderately active).
    public static func tdee(bmr: Double, activityFactor: Double = 1.55) -> Double {
        bmr * activityFactor
    }

    /// Untergrenze, unter der ein errechnetes Kalorienziel nur nach Rückfrage übernommen wird
    /// (gängige Richtwerte ohne ärztliche Begleitung). Kein Deckel: der Nutzer kann bestätigen.
    public static func minimumCalorieGoalKcal(for profile: BodyFormulaProfile) -> Int {
        profile == .male ? 1500 : 1200
    }

    /// `true`, wenn `goalKcal` unter dem geschätzten Verbrauch UND unter der Untergrenze liegt. Ein
    /// Ziel in Höhe des Verbrauchs ist kein Defizit und wird nicht beanstandet.
    public static func isVeryLowCalorieGoal(goalKcal: Int, tdee: Double, profile: BodyFormulaProfile) -> Bool {
        goalKcal < min(minimumCalorieGoalKcal(for: profile), Int(tdee.truncated(to: 0)))
    }

    // MARK: Weight-trend projection (linear regression)

    /// Maximale plausible Gewichtsaenderung (kg/Woche) fuer die Regressions-
    /// Steigung, BEVOR projiziert wird. Selbst aggressive, nicht nachhaltige
    /// Cuts/Bulks bleiben unter 1-1.5 kg/Woche realer Koerpermasse - 5 kg/Woche
    /// faengt nur numerische Ausreisser (ein kurzer, steiler Sprung ueber wenige
    /// Messpunkte) ab, analog zu `OneRMForecaster.slopeClampKgPerWeek`.
    private static let weightTrendSlopeClampKgPerWeek: Double = 5.0

    /// Linear-regression projection on the last up-to-6 measurements (shared
    /// math — see `LinearTrendProjector`, also used by
    /// `OneRMForecaster.projectOneRM`). Returns `nil` when:
    ///  - fewer than 3 measurements,
    ///  - measurements span less than 3 weeks (Audit-Fund Modul 18: dieser
    ///    Kommentar nannte faelschlich "less than 1 day" - der Code verlangt
    ///    seit jeher 3 Wochen Spread),
    ///  - x-variance is degenerate (all measurements within microseconds),
    ///  - projected weight falls outside the plausible range 20-400 kg.
    public static func projectWeightTrend(
        measurements: [some WeightSample],
        weeksAhead: Int
    ) -> Double? {
        let sorted = measurements.sorted { $0.date < $1.date }
        let points = Array(sorted.suffix(6))
        return LinearTrendProjector.project(
            points: points.map { (date: $0.date, value: $0.weightKg) },
            weeksAhead: weeksAhead,
            minSpanWeeks: 3.0,
            slopeClampPerWeek: weightTrendSlopeClampKgPerWeek,
            sanityRange: 20.0...400.0
        )
    }

    /// Weight delta vs. the most recent measurement 6 to 10 days older than
    /// the latest one. Returns nil when no such reference exists (only one
    /// measurement, all within a few days of the latest, or the previous one
    /// much older: the badge says "per week", so a gap of months would lie).
    ///
    /// The window (rather than a strict 7 days) is intentional — users don't
    /// measure on the dot. Used by `DashboardView`'s "+0.40 kg / Wo." badge.
    ///
    /// Das Ergebnis wird auf sechs Nachkommastellen gerundet. Die
    /// Subtraktion zweier Dezimalgewichte hinterlaesst Rauschen von mehreren
    /// hundert ULP des (kleinen) Ergebnisses - 70.3 - 70.2 ist in Gleitkomma
    /// 0.09999999999999432 -, und die Anzeige (`truncated(to: 1)`) schnitt das
    /// zu "0,0" statt "0,1" ab (rund 26 % aller Wochen-Deltas bei 100-g-
    /// Aufloesung). Sechs Stellen liegen weit ueber dem Rauschen (~1e-14) und
    /// weit unter jeder echten Waagen-Aufloesung.
    public static func weeklyWeightDelta(measurements: [some WeightSample]) -> Double? {
        let sorted = measurements.sorted { $0.date > $1.date }
        guard let latest = sorted.first else { return nil }
        let cutoff = latest.date.addingTimeInterval(-6 * 24 * 3600)
        let oldest = latest.date.addingTimeInterval(-10 * 24 * 3600)
        guard let weekAgo = sorted.first(where: { $0.date <= cutoff }), weekAgo.date >= oldest else { return nil }
        return ((latest.weightKg - weekAgo.weightKg) * 1_000_000).rounded() / 1_000_000
    }

    /// True when recent measurements scatter more than 2 kg (standard deviation) around
    /// the trend LINE (not around their flat mean — see `LinearTrendProjector.
    /// residualStandardDeviation`'s doc comment: a clean but steep trend has a large
    /// raw-value spread purely from its own slope, which used to be flagged here as
    /// "unreliable" even with zero actual scatter) — signals the projection is
    /// unreliable and the UI should hide it (or warn the user).
    public static func isTrendUnreliable(measurements: [some WeightSample]) -> Bool {
        let points = Array(measurements.sorted { $0.date < $1.date }.suffix(6))
        guard points.count >= 3 else { return false }
        guard let sd = LinearTrendProjector.residualStandardDeviation(
            points: points.map { (date: $0.date, value: $0.weightKg) }
        ) else { return false }
        return sd > 2.0
    }

    // MARK: Compose all derived fields

    /// Compute every derived metric for a single measurement. Mirrors
    /// `BodyCalculations.computeDerivedFields` in Kotlin — Navy KFA is preferred when
    /// available; BMR uses Katch-McArdle when Navy is available, otherwise Mifflin-St Jeor.
    public static func computeDerivedFields(
        weightKg: Double,
        heightCm: Double,
        ageYears: Int,
        profile: BodyFormulaProfile,
        neckCm: Double?,
        waistCm: Double?,
        hipCm: Double?
    ) -> DerivedBodyMetrics {
        let bmiValue = bmi(weightKg: weightKg, heightCm: heightCm)

        let canCalcNavy = neckCm != nil && waistCm != nil &&
            (profile == .male || hipCm != nil)
        let navyKfa: Double? = canCalcNavy
            ? navyBodyFat(profile: profile, heightCm: heightCm,
                          neckCm: neckCm!, waistCm: waistCm!, hipCm: hipCm)
            : nil

        let deurenbergKfa = deurenbergBodyFat(bmi: bmiValue, ageYears: ageYears, profile: profile)
        let selectedKfa = navyKfa ?? deurenbergKfa
        let ffm = fatFreeMass(weightKg: weightKg, bodyFatPercentage: selectedKfa)
        let ffmiValue = ffmi(fatFreeMassKg: ffm, heightCm: heightCm)
        let normFfmi = normalizedFfmi(ffmi: ffmiValue, heightCm: heightCm)

        let bmr = navyKfa != nil
            ? bmrKatchMcArdle(fatFreeMassKg: ffm)
            : bmrMifflinStJeor(weightKg: weightKg, heightCm: heightCm,
                               ageYears: ageYears, profile: profile)

        return DerivedBodyMetrics(
            bmi: bmiValue,
            navyBodyFatPct: navyKfa,
            deurenbergBodyFatPct: deurenbergKfa,
            selectedBodyFatPct: selectedKfa,
            fatFreeMassKg: ffm,
            ffmi: ffmiValue,
            normalizedFfmi: normFfmi,
            bmr: bmr
        )
    }

    // MARK: Current body fat

    /// Der Koerperfett-Wert fuer den "aktuellen Messstand" (Review UI1-09), aus den gespeicherten Feldern, juengste
    /// Messung zuerst. Gemessen (gewaehlt, sonst Navy) geht vor geschaetzt, auch wenn es aelter ist - wie der
    /// Rueckfall der Dashboard-Kachel. Eine Schaetzung gilt nur, wenn sie von der neuesten Messung stammt.
    public static func currentBodyFat(
        newestFirst: [(date: Date, selected: Double?, navy: Double?, deurenberg: Double?)]
    ) -> BodyFatReading? {
        for measurement in newestFirst {
            if let value = measurement.selected {
                return BodyFatReading(percent: value, source: .selected, date: measurement.date)
            }
            if let value = measurement.navy {
                return BodyFatReading(percent: value, source: .navy, date: measurement.date)
            }
        }
        guard let latest = newestFirst.first, let value = latest.deurenberg else { return nil }
        return BodyFatReading(percent: value, source: .deurenberg, date: latest.date)
    }

    // MARK: Internals

    private static func cmToInches(_ cm: Double) -> Double { cm / 2.54 }
}

/// Where a body-fat value comes from: chosen/imported, Navy circumferences or the BMI estimate.
public enum BodyFatSource: Equatable, Sendable { case selected, navy, deurenberg }

public struct BodyFatReading: Equatable, Sendable {
    public let percent: Double
    public let source: BodyFatSource
    public let date: Date

    public init(percent: Double, source: BodyFatSource, date: Date) {
        self.percent = percent
        self.source = source
        self.date = date
    }
}
