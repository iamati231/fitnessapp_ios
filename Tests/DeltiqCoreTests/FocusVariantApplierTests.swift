import XCTest
@testable import DeltiqCore

final class FocusVariantApplierTests: XCTestCase {

    private let gymProfile = UserEquipmentProfile()
    private let context = SubstitutionContext(goal: .hypertrophy, experienceTrack: nil)

    private func resolve(_ templateID: String, focus: TrainingFocus = .balanced) -> ResolvedPlanSelection {
        let template = ProgramTemplates.all.first(where: { $0.id == templateID })!
        return PlanSelectionResolver.resolve(template: template, profile: gymProfile, context: context, focus: focus)
    }

    // MARK: - Balanced → notRequested

    func testBalancedReturnsNotRequested() {
        let sel = resolve("full_body", focus: .balanced)
        XCTAssertEqual(sel.focusOutcome, .notRequested)
        XCTAssertTrue(sel.focusSwaps.isEmpty)
    }

    // MARK: - Exempt paths

    func testSportSpecificGetsExempt() {
        let template = ProgramTemplates.all.first(where: { $0.isSportSpecific })!
        let sel = PlanSelectionResolver.resolve(template: template, profile: gymProfile, context: context, focus: .lowerBody)
        if case .exempt(let key) = sel.focusOutcome {
            XCTAssertEqual(key, "template.focus.exempt.sportSpecific")
        } else {
            XCTFail("expected .exempt, got \(sel.focusOutcome)")
        }
    }

    func testPowerliftingGetsExempt() {
        let sel = resolve("powerlifting_5x5", focus: .lowerBody)
        XCTAssertEqual(sel.focusOutcome, .exempt(reasonKey: "template.focus.exempt.powerlifting"))
    }

    func testBodyweightGetsExempt() {
        let sel = resolve("bodyweight_mastery", focus: .upperBody)
        XCTAssertEqual(sel.focusOutcome, .exempt(reasonKey: "template.focus.exempt.bodyweightOnly"))
    }

    func testHybridGetsExempt() {
        let sel = resolve("hybrid_beginner", focus: .lowerBody)
        XCTAssertEqual(sel.focusOutcome, .exempt(reasonKey: "template.focus.exempt.hybrid"))
    }

    func testKettlebellGetsExempt() {
        let sel = resolve("kettlebell_beginner", focus: .upperBody)
        XCTAssertEqual(sel.focusOutcome, .exempt(reasonKey: "template.focus.exempt.timeFormat"))
    }

    // MARK: - Empty catalog → nothingCompatible

    func testEmptyCatalogReturnsNothingCompatible() {
        // swapsOverride: [] bypasses the catalog — no swaps available → nothingCompatible.
        let (base, template) = baseSelection("full_body")
        let result = FocusVariantApplier.apply(
            to: base, template: template, focus: .lowerBody, goal: .hypertrophy, swapsOverride: [])
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }

    // MARK: - FocusVariantApplier directly (custom swapsOverride)

    private func baseSelection(_ templateID: String) -> (ResolvedPlanSelection, ProgramTemplate) {
        let template = ProgramTemplates.all.first(where: { $0.id == templateID })!
        let sel = PlanSelectionResolver.resolve(template: template, profile: gymProfile, context: context, focus: .balanced)
        return (sel, template)
    }

    func testCustomSwapApplied() {
        let (sel, template) = baseSelection("full_body")
        // Day 0 of full_body: Leg Press(0), Bench Press(1), Cable Seated Row(2), Dumbbell Shoulder Press(3), Barbell Curl(4)
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"], candidates: ["Leg Extension"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .applied(count: 1))
        XCTAssertEqual(result.focusSwaps.first?.originalName, "Barbell Curl")
        XCTAssertEqual(result.focusSwaps.first?.usedName, "Leg Extension")
        // Days are updated: Barbell Curl replaced
        let day0Names = result.days[0].exercises.map(\.name)
        XCTAssertFalse(day0Names.contains("Barbell Curl"))
        XCTAssertTrue(day0Names.contains("Leg Extension"))
    }

    func testProtectedPositionSkipped() {
        let (sel, template) = baseSelection("full_body")
        // Leg Press is at index 0 — protected, must be skipped
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Leg Press"], candidates: ["Leg Extension"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }

    func testProtectedPositionIndex1Skipped() {
        let (sel, template) = baseSelection("full_body")
        // Bench Press is at index 1 — protected
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Bench Press"], candidates: ["Leg Extension"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }

    func testDuplicateCandidateSkipped() {
        let (sel, template) = baseSelection("full_body")
        // Leg Press is already in day 0 — dedup blocks it as candidate for Barbell Curl
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"], candidates: ["Leg Press"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }

    func testSafetyCheckBlocksSoleMuscleRemoval() {
        // full_body_1x has Dumbbell Shoulder Press as sole shoulder exercise (index 5).
        // Swapping it to Leg Extension would remove direct shoulder coverage → safety blocks it.
        let (sel, template) = baseSelection("full_body_1x")
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Dumbbell Shoulder Press"], candidates: ["Leg Extension"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }

    func testMultipleSwapsApplied() {
        let (sel, template) = baseSelection("full_body")
        let swaps = [
            FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"], candidates: ["Leg Extension"]),
            FocusSwap(dayIndex: 1, replaceAnyOf: ["Cable Triceps Pushdown"], candidates: ["Lying Leg Curl"]),
        ]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .applied(count: 2))
        XCTAssertEqual(result.focusSwaps.count, 2)
    }

    func testUnknownCandidateSkipped() {
        let (sel, template) = baseSelection("full_body")
        // A candidate not in ExerciseLibraryData is silently skipped.
        let swaps = [FocusSwap(dayIndex: 0, replaceAnyOf: ["Barbell Curl"],
                               candidates: ["NonExistentExercise123"])]
        let result = FocusVariantApplier.apply(to: sel, template: template, focus: .lowerBody,
                                               goal: .hypertrophy, swapsOverride: swaps)
        XCTAssertEqual(result.focusOutcome, .nothingCompatible)
    }
}
