#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// One body-measurement row. Raw metric inputs (weight, circumferences in cm) plus
/// derived metrics (BMI, body-fat %, FFMI, BMR) — all stored unrounded so the UI
/// can apply `truncated(to: 2)` when displaying.
///
/// Conforms to `WeightSample` so it plugs straight into `BodyCalculations.projectWeightTrend`.
@Model
public final class BodyMeasurement: WeightSample {
    public var date: Date
    public var ageYearsAtMeasurement: Int

    public var weightKg: Double

    // Raw circumferences (all optional — user fills what they measured).
    public var neckCm: Double?
    public var waistCm: Double?
    public var hipCm: Double?
    public var shoulderCm: Double?
    public var chestCm: Double?
    /// Legacy single-arm-Umfang. Pre-DEL-016 verwendet — UI nutzt jetzt
    /// links/rechts (`upperArmLeftCm`/`upperArmRightCm`). Bleibt im Schema,
    /// damit existing Daten erhalten bleiben.
    public var upperArmCm: Double?
    public var thighCm: Double?  // siehe upperArmCm-Hinweis
    public var calfCm: Double?
    public var upperArmLeftCm: Double?
    public var upperArmRightCm: Double?
    public var thighLeftCm: Double?
    public var thighRightCm: Double?

    // Derived metrics — populated at save time via BodyCalculations.computeDerivedFields.
    public var bmi: Double?
    public var navyBodyFatPct: Double?
    public var deurenbergBodyFatPct: Double?
    public var selectedBodyFatPct: Double?
    public var fatFreeMassKg: Double?
    public var ffmi: Double?
    public var normalizedFfmi: Double?
    public var bmr: Double?

    public init(
        date: Date = Date(),
        ageYearsAtMeasurement: Int,
        weightKg: Double,
        neckCm: Double? = nil,
        waistCm: Double? = nil,
        hipCm: Double? = nil,
        shoulderCm: Double? = nil,
        chestCm: Double? = nil,
        upperArmCm: Double? = nil,
        thighCm: Double? = nil,
        calfCm: Double? = nil,
        upperArmLeftCm: Double? = nil,
        upperArmRightCm: Double? = nil,
        thighLeftCm: Double? = nil,
        thighRightCm: Double? = nil,
        bmi: Double? = nil,
        navyBodyFatPct: Double? = nil,
        deurenbergBodyFatPct: Double? = nil,
        selectedBodyFatPct: Double? = nil,
        fatFreeMassKg: Double? = nil,
        ffmi: Double? = nil,
        normalizedFfmi: Double? = nil,
        bmr: Double? = nil
    ) {
        self.date = date
        self.ageYearsAtMeasurement = Self.plausibleAge(ageYearsAtMeasurement)
        self.weightKg = weightKg
        self.neckCm = neckCm
        self.waistCm = waistCm
        self.hipCm = hipCm
        self.shoulderCm = shoulderCm
        self.chestCm = chestCm
        self.upperArmCm = upperArmCm
        self.thighCm = thighCm
        self.calfCm = calfCm
        self.upperArmLeftCm = upperArmLeftCm
        self.upperArmRightCm = upperArmRightCm
        self.thighLeftCm = thighLeftCm
        self.thighRightCm = thighRightCm
        self.bmi = bmi
        self.navyBodyFatPct = navyBodyFatPct
        self.deurenbergBodyFatPct = deurenbergBodyFatPct
        self.selectedBodyFatPct = selectedBodyFatPct
        self.fatFreeMassKg = fatFreeMassKg
        self.ffmi = ffmi
        self.normalizedFfmi = normalizedFfmi
        self.bmr = bmr
    }

    /// Plausibler Bereich fuer ein Alter in Jahren — analog zu
    /// `UserBodyProfile.isPlausibleBirthDate` (niemand ist aelter als ~125
    /// Jahre, ein negatives Alter ist unmoeglich). Ohne diesen Clamp fliesst
    /// ein implausibler Rohwert (z.B. aus einem Backup-Import) direkt in
    /// `BodyCalculations.bmrMifflinStJeor`/`deurenbergBodyFat` ein.
    fileprivate static func plausibleAge(_ years: Int) -> Int {
        min(max(years, 0), 125)
    }
}

extension BodyMeasurement {
    /// Build a fully-populated row with ALL derived fields filled in. Mirrors
    /// `buildBodyMeasurement` in `BodyCalculations.kt` — used by both onboarding
    /// (so the very first measurement already has KFA/FFMI on Home) and the
    /// regular save path.
    ///
    /// Pass `selectedBodyFatPct = nil` to let the function pick a sensible default:
    /// Navy if waist+neck (+hip for female) are given, otherwise Deurenberg.
    public static func makeDerived(
        date: Date = Date(),
        ageYears: Int,
        weightKg: Double,
        heightCm: Double,
        profile: BodyFormulaProfile,
        neckCm: Double? = nil,
        waistCm: Double? = nil,
        hipCm: Double? = nil,
        shoulderCm: Double? = nil,
        chestCm: Double? = nil,
        upperArmCm: Double? = nil,
        thighCm: Double? = nil,
        calfCm: Double? = nil,
        selectedBodyFatPct: Double? = nil
    ) -> BodyMeasurement {
        let ageYears = plausibleAge(ageYears)
        let bmi = heightCm > 0 ? BodyCalculations.bmi(weightKg: weightKg, heightCm: heightCm) : nil
        let canCalcNavy = heightCm > 0 && neckCm != nil && waistCm != nil &&
            (profile == .male || hipCm != nil)
        let navyBf: Double? = canCalcNavy
            ? BodyCalculations.navyBodyFat(profile: profile, heightCm: heightCm,
                                           neckCm: neckCm!, waistCm: waistCm!, hipCm: hipCm)
            : nil
        let deurenBf: Double? = bmi.map {
            BodyCalculations.deurenbergBodyFat(bmi: $0, ageYears: ageYears, profile: profile)
        }
        let chosenBf = selectedBodyFatPct ?? navyBf ?? deurenBf
        let ffm = chosenBf.map { BodyCalculations.fatFreeMass(weightKg: weightKg, bodyFatPercentage: $0) }
        let ffmi = (ffm != nil && heightCm > 0)
            ? BodyCalculations.ffmi(fatFreeMassKg: ffm!, heightCm: heightCm)
            : nil
        let nFfmi = (ffmi != nil && heightCm > 0)
            ? BodyCalculations.normalizedFfmi(ffmi: ffmi!, heightCm: heightCm)
            : nil
        let bmr = heightCm > 0
            ? BodyCalculations.bmrMifflinStJeor(weightKg: weightKg, heightCm: heightCm,
                                                ageYears: ageYears, profile: profile)
            : nil

        return BodyMeasurement(
            date: date,
            ageYearsAtMeasurement: ageYears,
            weightKg: weightKg,
            neckCm: neckCm, waistCm: waistCm, hipCm: hipCm,
            shoulderCm: shoulderCm, chestCm: chestCm, upperArmCm: upperArmCm,
            thighCm: thighCm, calfCm: calfCm,
            bmi: bmi,
            navyBodyFatPct: navyBf,
            deurenbergBodyFatPct: deurenBf,
            selectedBodyFatPct: selectedBodyFatPct,
            fatFreeMassKg: ffm,
            ffmi: ffmi,
            normalizedFfmi: nFfmi,
            bmr: bmr
        )
    }

    /// Build a row for a weight-only entry — no
    /// circumferences were collected, so there is nothing to derive body
    /// composition from. Deliberately does NOT fall back to
    /// `BodyCalculations.deurenbergBodyFat` (a BMI-only *estimate*) the way
    /// `makeDerived` does — that fallback is exactly the "fabricated FFM/FFMI"
    /// bug this service exists to avoid (see docs/SETTINGS_UX_AUDIT.md,
    /// finding PE-FFM). BMI and BMR stay in, since both are exact formulas
    /// over weight/height/age alone — never an estimate standing in for a
    /// missing measurement — so computing them automatically fabricates
    /// nothing.
    public static func makeWeightOnly(
        date: Date = Date(),
        ageYears: Int,
        weightKg: Double,
        heightCm: Double,
        profile: BodyFormulaProfile
    ) -> BodyMeasurement {
        let ageYears = plausibleAge(ageYears)
        let bmi = heightCm > 0 ? BodyCalculations.bmi(weightKg: weightKg, heightCm: heightCm) : nil
        let bmr = heightCm > 0
            ? BodyCalculations.bmrMifflinStJeor(weightKg: weightKg, heightCm: heightCm,
                                                ageYears: ageYears, profile: profile)
            : nil
        return BodyMeasurement(
            date: date,
            ageYearsAtMeasurement: ageYears,
            weightKg: weightKg,
            bmi: bmi,
            bmr: bmr
        )
    }

    /// Der Koerperfett-Wert, den die App zeigt und an Health gibt: gewaehlt, sonst Navy, sonst geschaetzt.
    public var bestBodyFatPct: Double? { selectedBodyFatPct ?? navyBodyFatPct ?? deurenbergBodyFatPct }

    /// Der eine Armwert, wie Formular und Listen ihn zeigen: der Einzelwert, sonst das Mittel aus links und rechts.
    public var combinedUpperArmCm: Double? { upperArmCm ?? Self.average(upperArmLeftCm, upperArmRightCm) }

    /// Wie `combinedUpperArmCm`, fuer den Oberschenkel.
    public var combinedThighCm: Double? { thighCm ?? Self.average(thighLeftCm, thighRightCm) }

    private static func average(_ a: Double?, _ b: Double?) -> Double? {
        let present = [a, b].compactMap { $0 }
        return present.isEmpty ? nil : present.reduce(0, +) / Double(present.count)
    }

    /// Uebernimmt eine Bearbeitung aus dem Messformular. Umfaenge sind Eingaben und bleiben so, wie sie dastehen, auch
    /// ohne Hals und Taille (Review UI1-01); nur Berechnetes bleibt dann leer. Speichert nicht.
    ///
    /// Arm und Bein: Das Formular zeigt fuer links/rechts einen zusammengefassten Wert. Nur wenn der geaendert wurde,
    /// sind die Seiten-Werte ueberholt. Sonst bleibt die Aufteilung stehen; der Mittelwert wuerde sie in der Anzeige
    /// maskieren (`combinedUpperArmCm` bevorzugt den Einzelwert).
    public func applyEdit(
        weightKg: Double, heightCm: Double, profile: BodyFormulaProfile,
        neckCm: Double?, waistCm: Double?, hipCm: Double?, shoulderCm: Double?, chestCm: Double?, calfCm: Double?,
        upperArmCm: Double?, upperArmChanged: Bool, thighCm: Double?, thighChanged: Bool
    ) {
        // Am tatsaechlichen Feldstand entscheiden: eine umfangslose Zeile wird zur vollen, sobald alle Pflicht-Umfaenge da sind.
        let hasFullCircumferences = (neckCm ?? 0) > 0 && (waistCm ?? 0) > 0 && (profile == .male || (hipCm ?? 0) > 0)
        // Ein gewaehlter bzw. importierter Koerperfett-Wert bleibt, das Formular hat kein Feld dafuer; fettfreie Masse
        // und FFMI kommen dann aus ihm (Review UI1-23).
        let recomputed = hasFullCircumferences || selectedBodyFatPct != nil
            ? BodyMeasurement.makeDerived(
                date: date, ageYears: ageYearsAtMeasurement, weightKg: weightKg, heightCm: heightCm,
                profile: profile, neckCm: neckCm, waistCm: waistCm, hipCm: hipCm,
                selectedBodyFatPct: selectedBodyFatPct)
            : BodyMeasurement.makeWeightOnly(
                date: date, ageYears: ageYearsAtMeasurement, weightKg: weightKg, heightCm: heightCm, profile: profile)

        self.weightKg = weightKg
        self.neckCm = neckCm
        self.waistCm = waistCm
        self.hipCm = hipCm
        self.shoulderCm = shoulderCm
        self.chestCm = chestCm
        self.calfCm = calfCm
        if upperArmChanged {
            self.upperArmCm = upperArmCm
            upperArmLeftCm = nil
            upperArmRightCm = nil
        }
        if thighChanged {
            self.thighCm = thighCm
            thighLeftCm = nil
            thighRightCm = nil
        }
        bmi = recomputed.bmi
        navyBodyFatPct = recomputed.navyBodyFatPct
        deurenbergBodyFatPct = recomputed.deurenbergBodyFatPct
        fatFreeMassKg = recomputed.fatFreeMassKg
        ffmi = recomputed.ffmi
        normalizedFfmi = recomputed.normalizedFfmi
        bmr = recomputed.bmr
    }
}
#endif
