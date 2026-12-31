#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Settings-Epic Phase 2 (docs/SETTINGS_UX_AUDIT.md, Befund PE-FFM): deckt
/// den neuen `makeWeightOnly`-Service und den `BodyMeasurementMigrator`-
/// Backfill ab, der bereits gespeicherte, aus dem BMI-Naeherungsfallback
/// erfundene KFA/FFM/FFMI-Werte bereinigt.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class BodyMeasurementTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    // MARK: - makeWeightOnly

    func testMakeWeightOnlyComputesBmiAndBmrButNoBodyComposition() {
        let measurement = BodyMeasurement.makeWeightOnly(
            ageYears: 30, weightKg: 80, heightCm: 180, profile: .male
        )
        XCTAssertEqual(measurement.weightKg, 80)
        XCTAssertNotNil(measurement.bmi, "BMI braucht nur Gewicht+Groesse, keine Umfaenge — keine Fabrikation")
        XCTAssertNotNil(measurement.bmr, "BMR braucht nur Gewicht+Groesse+Alter, keine Umfaenge — keine Fabrikation")

        XCTAssertNil(measurement.navyBodyFatPct)
        XCTAssertNil(measurement.deurenbergBodyFatPct,
                     "Der BMI-Naeherungsfallback darf bei makeWeightOnly nie laufen — genau das war der PE-FFM-Bug")
        XCTAssertNil(measurement.selectedBodyFatPct)
        XCTAssertNil(measurement.fatFreeMassKg)
        XCTAssertNil(measurement.ffmi)
        XCTAssertNil(measurement.normalizedFfmi)

        XCTAssertNil(measurement.neckCm)
        XCTAssertNil(measurement.waistCm)
        XCTAssertNil(measurement.hipCm)
    }

    func testMakeWeightOnlyHandlesMissingHeightGracefully() {
        let measurement = BodyMeasurement.makeWeightOnly(
            ageYears: 30, weightKg: 80, heightCm: 0, profile: .female
        )
        XCTAssertNil(measurement.bmi)
        XCTAssertNil(measurement.bmr)
    }

    // MARK: - BodyMeasurementMigrator

    /// Reproduziert exakt den Alt-Bug: `makeDerived` ganz ohne Umfaenge
    /// (wie es `OnboardingView` vor der Umstellung auf `makeWeightOnly` tat)
    /// erfindet KFA/FFM/FFMI ueber den Deurenberg-BMI-Fallback.
    private func legacyFabricatedRow() -> BodyMeasurement {
        BodyMeasurement.makeDerived(ageYears: 30, weightKg: 80, heightCm: 180, profile: .male)
    }

    func testBackfillNullsOnlyRowsWhereDeurenbergFallbackWasUsed() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let fabricated = legacyFabricatedRow()
        XCTAssertNotNil(fabricated.deurenbergBodyFatPct, "Testvoraussetzung: der Alt-Bug reproduziert sich wie erwartet")
        XCTAssertNotNil(fabricated.ffmi, "Testvoraussetzung: FFMI wurde aus dem Fallback abgeleitet")
        context.insert(fabricated)

        let realMeasurement = BodyMeasurement.makeDerived(
            ageYears: 30, weightKg: 80, heightCm: 180, profile: .male,
            neckCm: 38, waistCm: 85
        )
        XCTAssertNotNil(realMeasurement.navyBodyFatPct, "Testvoraussetzung: echte Umfaenge ergeben einen Navy-Wert")
        context.insert(realMeasurement)

        let alreadyWeightOnly = BodyMeasurement.makeWeightOnly(
            ageYears: 30, weightKg: 80, heightCm: 180, profile: .male
        )
        context.insert(alreadyWeightOnly)

        try context.save()

        let updated = BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context)
        XCTAssertEqual(updated, 1, "Nur die eine Alt-Zeile ohne Umfaenge braucht Bereinigung")

        XCTAssertNil(fabricated.deurenbergBodyFatPct)
        XCTAssertNil(fabricated.fatFreeMassKg)
        XCTAssertNil(fabricated.ffmi)
        XCTAssertNil(fabricated.normalizedFfmi)
        XCTAssertNotNil(fabricated.bmi, "BMI ist keine Fabrikation und bleibt stehen")
        XCTAssertNotNil(fabricated.bmr, "BMR ist keine Fabrikation und bleibt stehen")
        XCTAssertEqual(fabricated.weightKg, 80, "Das Gewicht selbst wird nie angefasst")

        XCTAssertNotNil(realMeasurement.navyBodyFatPct, "Echte Navy-Messung bleibt unberuehrt")
        XCTAssertNotNil(realMeasurement.deurenbergBodyFatPct, "Der (ungenutzte) Deurenberg-Nebenwert bei echten Umfaengen wird nicht angefasst")
        XCTAssertNotNil(realMeasurement.ffmi)

        XCTAssertNil(alreadyWeightOnly.deurenbergBodyFatPct, "War schon korrekt nil, bleibt unveraendert")
    }

    /// Audit-Fix: eine explizite Nutzerwahl (`selectedBodyFatPct`) gewinnt in
    /// `makeDerived` laut Praezedenz (`selectedBodyFatPct ?? navyBf ?? deurenBf`)
    /// VOR dem Deurenberg-Fallback — `deurenbergBodyFatPct` wird aber trotzdem
    /// als Nebenwert gespeichert. Ohne den zusaetzlichen Guard nullte der
    /// Backfill faelschlich FFM/FFMI, die legitim aus der Nutzerwahl stammten.
    func testBackfillDoesNotNullRowsWithExplicitlySelectedBodyFatPct() throws {
        let container = try makeContainer()
        let context = ModelContext(container)

        let userSelected = BodyMeasurement.makeDerived(
            ageYears: 30, weightKg: 80, heightCm: 180, profile: .male,
            selectedBodyFatPct: 15
        )
        XCTAssertNotNil(userSelected.deurenbergBodyFatPct, "Testvoraussetzung: Deurenberg-Nebenwert wird trotzdem berechnet")
        XCTAssertNil(userSelected.navyBodyFatPct, "Testvoraussetzung: keine Umfaenge, also kein Navy-Wert")
        XCTAssertEqual(userSelected.fatFreeMassKg, BodyCalculations.fatFreeMass(weightKg: 80, bodyFatPercentage: 15),
                       "Testvoraussetzung: FFM stammt aus der Nutzerwahl, nicht aus Deurenberg")
        context.insert(userSelected)
        try context.save()

        let updated = BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context)
        XCTAssertEqual(updated, 0, "Eine Zeile mit expliziter Nutzerwahl darf nicht als fabriziert gelten")

        XCTAssertNotNil(userSelected.fatFreeMassKg, "FFM aus Nutzerwahl darf nicht genullt werden")
        XCTAssertNotNil(userSelected.ffmi)
        XCTAssertNotNil(userSelected.normalizedFfmi)
        XCTAssertNotNil(userSelected.deurenbergBodyFatPct, "Der ungenutzte Nebenwert bleibt unangetastet")
    }

    func testBackfillIsIdempotent() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(legacyFabricatedRow())
        try context.save()

        let firstPass = BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context)
        XCTAssertEqual(firstPass, 1)

        let secondPass = BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context)
        XCTAssertEqual(secondPass, 0, "Nach dem Nullen matcht die Zeile das Predicate nicht mehr erneut")
    }

    func testBackfillIsANoOpWhenNoMeasurementsExist() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        XCTAssertEqual(BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context), 0)
    }

    override func tearDown() {
        BodyMeasurementMigrator.fetchOverrideForTesting = nil
        super.tearDown()
    }

    /// Audit-Fund: ein echter Fetch-Fehlschlag war von "keine Kandidaten" nicht
    /// zu unterscheiden. Beweist, dass der Fetch jetzt ueber eine testbare Naht
    /// laeuft (wie `PlanGeneratorInstantiator.saveOverrideForTesting`) statt
    /// hartcodiert `context.fetch` aufzurufen — das eigentliche Fehlschlag/
    /// `assertionFailure`-Verhalten selbst ist bewusst nicht ueber einen
    /// crashenden XCTest abgedeckt (siehe docs/TESTFLIGHT_CRASH_164.md:
    /// `_assertionFailure` ist kein abfangbarer Swift-Error).
    func testBackfillFetchGoesThroughOverridableSeam() throws {
        let container = try makeContainer()
        let context = ModelContext(container)
        context.insert(legacyFabricatedRow())
        try context.save()

        var sawOverrideCall = false
        BodyMeasurementMigrator.fetchOverrideForTesting = { ctx, descriptor in
            sawOverrideCall = true
            return try ctx.fetch(descriptor)
        }
        let updated = BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: context)

        XCTAssertTrue(sawOverrideCall, "Produktionscode muss den Fetch ueber die testbare Naht leiten")
        XCTAssertEqual(updated, 1, "Override delegiert an den echten Fetch, Verhalten bleibt unveraendert")
    }

    // MARK: - Age plausibility (Audit-Fix)

    func testInitClampsNegativeAndAbsurdAge() {
        XCTAssertEqual(BodyMeasurement(ageYearsAtMeasurement: -5, weightKg: 80).ageYearsAtMeasurement, 0)
        XCTAssertEqual(BodyMeasurement(ageYearsAtMeasurement: 300, weightKg: 80).ageYearsAtMeasurement, 125)
        XCTAssertEqual(BodyMeasurement(ageYearsAtMeasurement: 30, weightKg: 80).ageYearsAtMeasurement, 30,
                       "Ein plausibles Alter bleibt unveraendert")
    }

    func testMakeDerivedClampsAgeBeforeFeedingBmrAndBodyFatFormulas() {
        let negative = BodyMeasurement.makeDerived(ageYears: -5, weightKg: 80, heightCm: 180, profile: .male)
        let plausible = BodyMeasurement.makeDerived(ageYears: 0, weightKg: 80, heightCm: 180, profile: .male)
        XCTAssertEqual(negative.ageYearsAtMeasurement, 0)
        XCTAssertEqual(negative.bmr, plausible.bmr, "Ein negatives Alter darf nicht zu einem anderen (unsinnigen) BMR fuehren als Alter 0")

        let absurd = BodyMeasurement.makeDerived(ageYears: 300, weightKg: 80, heightCm: 180, profile: .male)
        let capped = BodyMeasurement.makeDerived(ageYears: 125, weightKg: 80, heightCm: 180, profile: .male)
        XCTAssertEqual(absurd.ageYearsAtMeasurement, 125)
        XCTAssertEqual(absurd.bmr, capped.bmr)
    }

    func testMakeWeightOnlyClampsAgeBeforeFeedingBmr() {
        let negative = BodyMeasurement.makeWeightOnly(ageYears: -5, weightKg: 80, heightCm: 180, profile: .male)
        let plausible = BodyMeasurement.makeWeightOnly(ageYears: 0, weightKg: 80, heightCm: 180, profile: .male)
        XCTAssertEqual(negative.ageYearsAtMeasurement, 0)
        XCTAssertEqual(negative.bmr, plausible.bmr)
    }

    // MARK: - applyEdit (Review UI1-01)

    func testEditingAWeightOnlyRowKeepsEnteredCircumferences() throws {
        let container = try makeContainer()
        let row = BodyMeasurement.makeWeightOnly(ageYears: 30, weightKg: 80, heightCm: 180, profile: .male)
        container.mainContext.insert(row)

        row.applyEdit(
            weightKg: 79, heightCm: 180, profile: .male,
            neckCm: nil, waistCm: nil, hipCm: nil, shoulderCm: nil, chestCm: 101, calfCm: nil,
            upperArmCm: 36, upperArmChanged: true, thighCm: nil, thighChanged: false
        )

        XCTAssertEqual(row.weightKg, 79)
        XCTAssertEqual(row.chestCm, 101)
        XCTAssertEqual(row.upperArmCm, 36)
        XCTAssertNil(row.fatFreeMassKg, "Ohne Hals und Taille bleibt die Koerperzusammensetzung leer")
        XCTAssertNotNil(row.bmi)
    }

    func testEditingKeepsSideValuesUntilTheCombinedValueChanges() throws {
        let container = try makeContainer()
        let row = BodyMeasurement.makeWeightOnly(ageYears: 30, weightKg: 80, heightCm: 180, profile: .male)
        row.upperArmLeftCm = 35
        row.upperArmRightCm = 37
        container.mainContext.insert(row)

        row.applyEdit(
            weightKg: 80, heightCm: 180, profile: .male,
            neckCm: 38, waistCm: 84, hipCm: nil, shoulderCm: nil, chestCm: nil, calfCm: nil,
            upperArmCm: 36, upperArmChanged: false, thighCm: nil, thighChanged: false
        )

        XCTAssertEqual(row.upperArmLeftCm, 35)
        XCTAssertEqual(row.upperArmRightCm, 37)
        XCTAssertNil(row.upperArmCm, "Der Mittelwert darf die Seiten-Werte nicht maskieren")
        XCTAssertNotNil(row.navyBodyFatPct)
        XCTAssertEqual(row.combinedUpperArmCm, 36)
    }

    /// Review UI1-23: nur das Gewicht korrigieren loeschte einen importierten Koerperfett-Wert.
    func testEditingKeepsAnImportedBodyFatValue() throws {
        let container = try makeContainer()
        let circumferences: [(Double?, Double?)] = [(nil, nil), (38, 84)]
        for (neck, waist) in circumferences {
            let row = BodyMeasurement(ageYearsAtMeasurement: 30, weightKg: 80, selectedBodyFatPct: 15)
            container.mainContext.insert(row)

            row.applyEdit(
                weightKg: 100, heightCm: 180, profile: .male,
                neckCm: neck, waistCm: waist, hipCm: nil, shoulderCm: nil, chestCm: nil, calfCm: nil,
                upperArmCm: nil, upperArmChanged: false, thighCm: nil, thighChanged: false
            )

            XCTAssertEqual(row.selectedBodyFatPct, 15)
            XCTAssertEqual(try XCTUnwrap(row.fatFreeMassKg), 85, accuracy: 0.001)
        }
    }
}
#endif
