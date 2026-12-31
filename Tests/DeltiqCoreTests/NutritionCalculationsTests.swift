import XCTest
@testable import DeltiqCore

final class NutritionCalculationsTests: XCTestCase {

    let chicken = FoodCatalogItem(
        id: "test_chicken", nameKey: "x", category: .meat,
        kcalPer100g: 165, proteinPer100g: 31, carbsPer100g: 0, fatPer100g: 3.6,
        defaultServingGrams: nil, servingNameKey: nil,
        pieceWeightGrams: nil, densityGramsPerMl: nil
    )
    let milk = FoodCatalogItem(
        id: "test_milk", nameKey: "x", category: .dairy,
        kcalPer100g: 64, proteinPer100g: 3.3, carbsPer100g: 4.8, fatPer100g: 3.6,
        defaultServingGrams: nil, servingNameKey: nil,
        pieceWeightGrams: nil, densityGramsPerMl: 1.03
    )
    let egg = FoodCatalogItem(
        id: "test_egg", nameKey: "x", category: .egg,
        kcalPer100g: 155, proteinPer100g: 13, carbsPer100g: 1.1, fatPer100g: 11,
        defaultServingGrams: nil, servingNameKey: nil,
        pieceWeightGrams: 60, densityGramsPerMl: nil
    )

    func testGramScalesLinearly() {
        let result = NutritionCalculations.nutrients(for: chicken, quantity: 200, unit: .gram)
        XCTAssertEqual(result?.kcal.value ?? -1, 330, accuracy: 0.0001)
        XCTAssertEqual(result?.proteinG.value ?? -1, 62, accuracy: 0.0001)
    }

    func testMillilitersUsesExplicitDensityNotOneToOne() throws {
        // 100 ml Milch wiegt 103 g, nicht 100 g — Spec 4.2
        let result = NutritionCalculations.nutrients(for: milk, quantity: 100, unit: .milliliter)
        XCTAssertEqual(try XCTUnwrap(try XCTUnwrap(result).kcal.value), 64 * 1.03, accuracy: 0.0001)
    }

    func testMillilitersWithoutDensityReturnsNil() {
        XCTAssertNil(NutritionCalculations.nutrients(for: chicken, quantity: 100, unit: .milliliter))
    }

    func testPieceWithoutPieceWeightReturnsNil() {
        XCTAssertNil(NutritionCalculations.nutrients(for: chicken, quantity: 1, unit: .piece))
    }

    func testPieceUsesPieceWeight() throws {
        let result = NutritionCalculations.nutrients(for: egg, quantity: 2, unit: .piece)
        XCTAssertEqual(try XCTUnwrap(try XCTUnwrap(result).kcal.value), 155 * 1.2, accuracy: 0.0001) // 2 × 60g = 120g
    }

    /// Review AN1-21: Stueckgewicht oder Dichte 0 machte aus „1 Stueck“ 0 kcal.
    func testZeroPieceWeightOrDensityCountsAsNotGiven() {
        let item = FoodCatalogItem(id: "eigen", nameKey: "eigen", category: .other, kcalPer100g: 100,
                                   proteinPer100g: 1, carbsPer100g: 1, fatPer100g: 1,
                                   pieceWeightGrams: 0, densityGramsPerMl: -1)
        XCTAssertFalse(item.supports(.piece))
        XCTAssertFalse(item.supports(.milliliter))
        XCTAssertNil(NutritionCalculations.nutrients(for: item, quantity: 1, unit: .piece))
        XCTAssertTrue(item.supports(.gram))
    }

    func testNonPositiveQuantityReturnsNil() {
        XCTAssertNil(NutritionCalculations.nutrients(for: chicken, quantity: 0, unit: .gram))
        XCTAssertNil(NutritionCalculations.nutrients(for: chicken, quantity: -5, unit: .gram))
    }

    func testSumAddsAllFields() {
        let a = NutrientValues(kcal: 100, proteinG: 10, carbsG: 5, fatG: 2)
        let b = NutrientValues(kcal: 50, proteinG: 2, carbsG: 8, fatG: 1)
        let total = NutrientValues.sum([a, b])
        XCTAssertEqual(total.kcal.value, 150)
        XCTAssertEqual(total.carbsG.value, 13)
    }

    func testSupportsReflectsAvailableUnitsOnly() {
        XCTAssertTrue(chicken.supports(.gram))
        XCTAssertFalse(chicken.supports(.piece))
        XCTAssertFalse(chicken.supports(.milliliter))
        XCTAssertTrue(milk.supports(.milliliter))
        XCTAssertTrue(egg.supports(.piece))
    }

    func testWaterTarget80kgDefaultMultiplier() {
        // 80 kg × 35 ml = 2800 ml
        XCTAssertEqual(
            NutritionCalculations.dailyWaterTargetMl(weightKg: 80),
            2800
        )
    }

    func testWaterTarget72_5kgRoundsCorrectly() {
        // 72.5 × 35 = 2537.5 → rounded to 2538
        XCTAssertEqual(
            NutritionCalculations.dailyWaterTargetMl(weightKg: 72.5),
            2538
        )
    }

    func testWaterTargetCustomAthleteMultiplier() {
        // 80 kg × 45 ml (athlete) = 3600 ml
        XCTAssertEqual(
            NutritionCalculations.dailyWaterTargetMl(weightKg: 80, multiplier: 45),
            3600
        )
    }

    func testWaterTargetZeroWeightReturnsZero() {
        XCTAssertEqual(NutritionCalculations.dailyWaterTargetMl(weightKg: 0), 0)
    }

    func testWaterTargetNegativeWeightReturnsZero() {
        // Defensive — uninitialized profile or division-by-something edge case
        XCTAssertEqual(NutritionCalculations.dailyWaterTargetMl(weightKg: -5), 0)
    }

    // MARK: GoalProgress — shared by the progress-bar UI and the AI insight prompt

    /// The reported bug's exact numbers: 40g of a 150g protein goal is
    /// 26.7% / 110g remaining, not the "super"/near-complete progress the AI
    /// insight previously implied by never being told the percentage at all.
    func testGoalProgress_40Of150_isRoughly27PercentWith110Remaining() throws {
        let progress = try XCTUnwrap(NutritionCalculations.goalProgress(current: 40, goal: 150))
        XCTAssertEqual(progress.percent, 27) // 26.666...% rounded
        XCTAssertEqual(progress.remaining, 110, accuracy: 0.0001)
        XCTAssertEqual(progress.fraction, 40.0 / 150.0, accuracy: 0.0001)
    }

    /// Review AN1-24: Riesensummen liessen die Umrechnung in `Int` und damit die Tagesansicht abstuerzen.
    func testGoalProgress_hugeTotalsDoNotTrap() {
        XCTAssertEqual(NutritionCalculations.goalProgress(current: 1e30, goal: 2000)?.percent, 1_000_000)
        XCTAssertEqual(NutritionCalculations.goalProgress(current: .infinity, goal: 2000)?.percent, 1_000_000)
        XCTAssertEqual(NutritionCalculations.goalProgress(current: .nan, goal: 2000)?.percent, 0)
    }

    func testGoalProgress_goalExceeded_remainingFlooredAtZero_percentNotCappedAt100() throws {
        let progress = try XCTUnwrap(NutritionCalculations.goalProgress(current: 160, goal: 150))
        XCTAssertEqual(progress.percent, 107) // 106.66...% rounded, stated plainly past 100
        // Review AN1-11: darunter nie 100 %, sonst gilt ein knapp verfehltes Ziel als erreicht.
        XCTAssertEqual(NutritionCalculations.goalProgress(current: 1992, goal: 2000)?.percent, 99)
        XCTAssertEqual(NutritionCalculations.goalProgress(current: 2000, goal: 2000)?.percent, 100)
        XCTAssertEqual(progress.remaining, 0)
        XCTAssertEqual(progress.fraction, 1.0) // capped, for the progress bar
    }

    func testGoalProgress_zeroOrNegativeGoal_returnsNil() {
        XCTAssertNil(NutritionCalculations.goalProgress(current: 40, goal: 0))
        XCTAssertNil(NutritionCalculations.goalProgress(current: 40, goal: -10))
    }

    // MARK: OFF-01 — unknown ist nicht 0 (docs/AUDIT_2026-10-23_DELTIQ.md)

    func testKnownValue_distinguishesZeroFromUnknown() {
        XCTAssertEqual(KnownValue(0).value, 0)
        XCTAssertFalse(KnownValue(0).isUnknown)
        XCTAssertNil(KnownValue(nil).value)
        XCTAssertTrue(KnownValue(nil).isUnknown)
    }

    func testSumWithUnknownValue_isUnknownInThatDimensionOnly() {
        let a = NutrientValues(kcal: 100, proteinG: 10, carbsG: 5, fatG: 2)
        let b = NutrientValues(kcal: 50, proteinG: nil, carbsG: 8, fatG: 1)

        let total = NutrientValues.sum([a, b])

        XCTAssertEqual(total.kcal.value, 150)
        XCTAssertEqual(total.carbsG.value, 13)
        XCTAssertNil(total.proteinG.value, "unbekannt + bekannt bleibt unbekannt — nie eine zu kleine Summe")
        XCTAssertTrue(total.partiallyKnown)
        XCTAssertFalse(NutrientValues.sum([a]).partiallyKnown)
    }

    func testSumOfEmptyList_isFullyKnownZero() {
        let total = NutrientValues.sum([])
        XCTAssertEqual(total, .zero)
        XCTAssertFalse(total.partiallyKnown)
    }

    /// Ein unbekannter Wert im Katalog-Eintrag (nur bei Online-Importen
    /// moeglich) bleibt beim Skalieren auf die Menge unbekannt — ausser bei
    /// Menge 0, denn 0 g eines Lebensmittels enthalten 0 g Fett, auch wenn
    /// der Gehalt pro 100 g unbekannt ist.
    func testScalingUnknownCatalogValue_keepsUnknownUnlessQuantityIsZero() throws {
        let partial = FoodCatalogItem(
            id: "partial", nameKey: "x", category: .other,
            nutrientsPer100g: NutrientValues(kcal: 100, proteinG: nil, carbsG: 5, fatG: nil)
        )
        let scaled = try XCTUnwrap(NutritionCalculations.nutrients(for: partial, quantity: 200, unit: .gram))
        XCTAssertEqual(scaled.kcal.value, 200)
        XCTAssertEqual(scaled.carbsG.value, 10)
        XCTAssertTrue(scaled.proteinG.isUnknown)
        XCTAssertTrue(scaled.fatG.isUnknown)

        XCTAssertEqual(NutrientValues.scaled(.unknown, by: 0), .known(0))
    }

    /// Der Vollstaendig-Konstruktor (alle statischen Katalogeintraege) bleibt
    /// vollstaendig bekannt — die OFF-01-Aenderung darf den Normalfall nicht
    /// veraendern.
    func testCompleteCatalogItem_hasNoUnknownValues() throws {
        let result = try XCTUnwrap(NutritionCalculations.nutrients(for: chicken, quantity: 150, unit: .gram))
        XCTAssertFalse(result.partiallyKnown)
    }

    // MARK: MacroProgressWidget (P1) — daily target fallback
    //
    // `MacroWidgetProvider` (App/DeltiqWidgets/MacroProgressWidget.swift)
    // can't be unit-tested directly — it lives in an XcodeGen-only
    // app-extension target with no SPM/Xcode test target reaching it. The
    // fallback RULE it relies on lives here instead, where it's reachable
    // and actually runs in CI (`swift test`).

    func testMacroTarget_nilGoal_fallsBackToDefault() {
        XCTAssertEqual(NutritionCalculations.macroTarget(nil, default: NutritionCalculations.defaultDailyKcalGoal), 2000)
    }

    func testMacroTarget_nonPositiveGoal_fallsBackToDefault() {
        // A profile field sitting at 0 or negative is never a deliberately
        // chosen goal — same "<= 0 means unset" convention as `goalProgress`.
        XCTAssertEqual(NutritionCalculations.macroTarget(0, default: NutritionCalculations.defaultDailyProteinGoalG), 150)
        XCTAssertEqual(NutritionCalculations.macroTarget(-10, default: NutritionCalculations.defaultDailyCarbsGoalG), 250)
    }

    func testMacroTarget_positiveGoal_isUsedAsIs() {
        XCTAssertEqual(NutritionCalculations.macroTarget(1800, default: NutritionCalculations.defaultDailyKcalGoal), 1800)
        XCTAssertEqual(NutritionCalculations.macroTarget(65.5, default: NutritionCalculations.defaultDailyFatGoalG), 65.5, accuracy: 0.0001)
    }

    func testMacroDefaultTargets_matchWidgetFallbackConstants() {
        // Guards the exact numbers MacroProgressWidget's empty/no-goal state
        // shows — an accidental change here silently changes what the
        // widget displays for every user without a saved nutrition goal.
        XCTAssertEqual(NutritionCalculations.defaultDailyKcalGoal, 2000)
        XCTAssertEqual(NutritionCalculations.defaultDailyProteinGoalG, 150)
        XCTAssertEqual(NutritionCalculations.defaultDailyCarbsGoalG, 250)
        XCTAssertEqual(NutritionCalculations.defaultDailyFatGoalG, 65)
    }
}
