import XCTest
@testable import DeltiqAI

/// Task E: typed meal-draft extraction + catalog matching. The fake backend
/// below lets every test (including the "broken model response" ones) run
/// without ever touching FoundationModels.
final class MealTextExtractorTests: XCTestCase {

    private struct FixedAvailability: NutritionAIAvailabilityChecking {
        let status: NutritionAIAvailability
        func availability(for locale: Locale) -> NutritionAIAvailability { status }
    }

    private actor FakeExtractingBackend: NutritionAIMealExtracting {
        private(set) var callCount = 0
        private let result: [MealTextCandidate]
        init(result: [MealTextCandidate]) { self.result = result }
        func extractMealCandidates(instructions: String, prompt: String) async throws -> [MealTextCandidate] {
            callCount += 1
            return result
        }
    }

    private func extractor(available: Bool = true, candidates: [MealTextCandidate]) -> (MealTextExtractor, FakeExtractingBackend) {
        let backend = FakeExtractingBackend(result: candidates)
        let service = NutritionAIService(
            availabilityChecker: FixedAvailability(status: available ? .available : .deviceNotSupported),
            mealExtractor: backend
        )
        return (MealTextExtractor(service: service), backend)
    }

    private let catalog = [
        MealTextCatalogEntry(catalogID: "chicken_breast_raw", name: "Hähnchenbrust"),
        MealTextCatalogEntry(catalogID: "rice_white_cooked", name: "Reis, weiß, gekocht"),
        MealTextCatalogEntry(catalogID: "rice_brown_cooked", name: "Reis, braun, gekocht")
    ]

    // MARK: Valid complete input

    func testValidCompleteInput_returnsOneCandidatePerFood() async throws {
        let (extractor, backend) = extractor(candidates: [
            MealTextCandidate(foodText: "Hähnchenbrust", quantity: 200, unit: .gram, mealType: .lunch),
            MealTextCandidate(foodText: "Reis", quantity: 150, unit: .gram, mealType: .lunch)
        ])
        let candidates = try await extractor.extractCandidates(from: "200g Hähnchenbrust und 150g Reis zum Mittagessen", catalog: catalog)

        XCTAssertEqual(candidates.count, 2)
        XCTAssertEqual(candidates[0].quantity, 200)
        XCTAssertEqual(candidates[0].matches.map(\.catalogID), ["chicken_breast_raw"])
        XCTAssertFalse(candidates[0].needsQuantity)
        XCTAssertFalse(candidates[0].isAmbiguous)
        let calls = await backend.callCount
        XCTAssertEqual(calls, 1)
    }

    // MARK: Missing quantity -> follow-up, no silent default

    func testMissingQuantity_marksNeedsQuantity_noSilentDefault() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Hähnchenbrust", quantity: nil, unit: nil, mealType: .lunch)
        ])
        let candidates = try await extractor.extractCandidates(from: "Hähnchenbrust zum Mittagessen", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertNil(candidates[0].quantity)
        XCTAssertTrue(candidates[0].needsQuantity)
    }

    // MARK: Ambiguous catalog match -> manual pick, no auto-first-hit

    func testAmbiguousCatalogMatch_offersManualPick() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Reis", quantity: 150, unit: .gram, mealType: .lunch)
        ])
        let candidates = try await extractor.extractCandidates(from: "150g Reis", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].isAmbiguous)
        XCTAssertEqual(Set(candidates[0].matches.map(\.catalogID)), ["rice_white_cooked", "rice_brown_cooked"])
    }

    // MARK: Broken / incomplete simulated model response -> handled safely

    func testBrokenResponse_blankFoodText_isDropped() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "   ", quantity: 100, unit: .gram, mealType: nil),
            MealTextCandidate(foodText: "Hähnchenbrust", quantity: 100, unit: .gram, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "irrelevant", catalog: catalog)

        XCTAssertEqual(candidates.count, 1, "the blank-name candidate must be dropped, not crash or appear as an empty row")
        XCTAssertEqual(candidates[0].foodText, "Hähnchenbrust")
    }

    func testBrokenResponse_negativeOrZeroQuantity_normalizedToNeedsQuantity() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Hähnchenbrust", quantity: -5, unit: .gram, mealType: nil),
            MealTextCandidate(foodText: "Reis", quantity: 0, unit: .gram, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "irrelevant", catalog: catalog)

        XCTAssertEqual(candidates.count, 2)
        XCTAssertTrue(candidates.allSatisfy { $0.needsQuantity }, "a negative/zero quantity must never be treated as a valid amount")
    }

    func testBrokenResponse_unrecognizedUnitOrMealTypeString_mapsToNilNotCrash() {
        // Simulates a malformed model answer that didn't match the @Guide'd
        // vocabulary — the `rawValue:` enum init just returns nil, no crash.
        XCTAssertNil(MealTextCandidateUnit(rawValue: "kg"))
        XCTAssertNil(MealTextCandidateMealType(rawValue: "brunch"))
    }

    func testBrokenResponse_emptyItemsList_returnsEmptyCandidates() async throws {
        let (extractor, _) = extractor(candidates: [])
        let candidates = try await extractor.extractCandidates(from: "nothing recognizable", catalog: catalog)
        XCTAssertTrue(candidates.isEmpty)
    }

    // MARK: I1 — a substring-only hit is never "confident", even if it's the only one

    /// "Apfelstrudel" contains "Apfel" as a substring, but is NOT the same food
    /// — this must never be offered as a one-tap confident suggestion.
    func testSubstringOnlyMatch_apfelstrudelVsApfel_isNeverConfident() async throws {
        let catalog = [MealTextCatalogEntry(catalogID: "apple_raw", name: "Apfel")]
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Apfelstrudel", quantity: 1, unit: .piece, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "ein Apfelstrudel", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertFalse(candidates[0].isExactMatch, "a substring hit must never be marked exact")
        XCTAssertTrue(candidates[0].isAmbiguous, "a single substring-only match must be routed through manual pick, never a one-tap suggestion")
    }

    /// "tavuk suyu" (chicken broth) contains "Su" ("water") as a substring —
    /// same requirement as above, from the review's own example.
    func testSubstringOnlyMatch_tavukSuyuVsSu_isNeverConfident() async throws {
        let catalog = [MealTextCatalogEntry(catalogID: "water", name: "Su")]
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "tavuk suyu", quantity: 200, unit: .milliliter, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "200ml tavuk suyu", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertFalse(candidates[0].isExactMatch)
        XCTAssertTrue(candidates[0].isAmbiguous)
    }

    /// An exact (case-/diacritic-insensitive) match is still the only path to
    /// a confident one-tap suggestion.
    func testExactMatch_caseAndDiacriticInsensitive_isConfident() async throws {
        let catalog = [MealTextCatalogEntry(catalogID: "apple_raw", name: "Äpfel")]
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "apfel", quantity: 1, unit: .piece, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "ein apfel", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].isExactMatch, "'apfel' vs 'Äpfel' differs only in case + diacritic, must still count as exact")
        XCTAssertFalse(candidates[0].isAmbiguous)
    }

    /// Substring fallback must be as diacritic-insensitive as the exact-match
    /// path - a catalog entry with an umlaut ("Hähnchenbrust") must still be
    /// found via substring against diacritic-free input ("Hahnchenbrust").
    func testSubstringMatch_diacriticFreeInputVsUmlautCatalogEntry_stillMatches() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Gebratene Hahnchenbrust", quantity: 150, unit: .gram, mealType: .dinner)
        ])
        let candidates = try await extractor.extractCandidates(from: "150g Gebratene Hahnchenbrust", catalog: catalog)

        XCTAssertEqual(candidates.count, 1)
        XCTAssertFalse(candidates[0].hasNoCatalogMatch, "diacritic-free substring input must still find the umlaut catalog entry")
        XCTAssertEqual(candidates[0].matches.map(\.catalogID), ["chicken_breast_raw"])
    }

    // MARK: No catalog hit -> empty matches, not a crash, not an auto-pick

    func testNoCatalogMatch_returnsEmptyMatches() async throws {
        let (extractor, _) = extractor(candidates: [
            MealTextCandidate(foodText: "Kiwi", quantity: 1, unit: .piece, mealType: nil)
        ])
        let candidates = try await extractor.extractCandidates(from: "eine Kiwi", catalog: catalog)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertTrue(candidates[0].hasNoCatalogMatch)
    }

    // MARK: App-Review AN1-10 — short words must not offer dozens of buttons

    private func names(for foodText: String, catalog names: [String]) -> [String] {
        let catalog = names.map { MealTextCatalogEntry(catalogID: $0, name: $0) }
        return MealTextExtractor.matchCatalog(foodText: foodText, catalog: catalog).matches.map(\.name)
    }

    func testShortWord_matchesWordStartsAndEndsOnly() {
        let catalog = ["Weizenbrot", "Weißer Reis (gekocht)", "Heidelbeeren", "Rührei", "Ei (roh)", "Eiweiß (roh)"]
        XCTAssertEqual(names(for: "Ei", catalog: catalog), ["Ei (roh)", "Rührei", "Eiweiß (roh)"])
        XCTAssertEqual(names(for: "Öl", catalog: ["Olivenöl", "Sardinen, in Öl", "Kartoffel"]),
                       ["Sardinen, in Öl", "Olivenöl"])
    }

    func testPlural_findsTheSingular() {
        XCTAssertEqual(names(for: "Eier", catalog: ["Weizenbrot", "Ei (gekocht)"]), ["Ei (gekocht)"])
        XCTAssertEqual(names(for: "Bananen", catalog: ["Banane"]), ["Banane"])
    }

    func testPlural_isTriedEvenWhenOtherWordStartsMatch() {
        XCTAssertEqual(names(for: "Tomaten", catalog: ["Tomatensaft", "Tomate (roh)"]), ["Tomate (roh)", "Tomatensaft"])
    }

    func testShortSingularCountsOnlyAsWholeWord() {
        XCTAssertEqual(names(for: "Tee", catalog: ["Tempeh", "Pute"]), [], "Tee darf nicht als Te alles anbieten")
    }

    func testMidWordHitsOnlyWhenNothingElseFits() {
        XCTAssertEqual(names(for: "izen", catalog: ["Weizenbrot", "Reis"]), ["Weizenbrot"])
    }

    func testLongListsAreCut() {
        let catalog = (1...20).map { "Milch \($0)" }
        XCTAssertEqual(names(for: "Milch", catalog: catalog).count, 8)
    }

    // MARK: Availability gate (mirrors NutritionAIAvailabilityTests)

    func testUnavailable_neverCallsTheBackend() async {
        let (extractor, backend) = extractor(available: false, candidates: [])
        do {
            _ = try await extractor.extractCandidates(from: "irrelevant", catalog: catalog)
            XCTFail("expected unavailable error")
        } catch let error as NutritionAIError {
            XCTAssertEqual(error, .unavailable(.deviceNotSupported))
        } catch {
            XCTFail("unexpected error type: \(error)")
        }
        let calls = await backend.callCount
        XCTAssertEqual(calls, 0)
    }
}
