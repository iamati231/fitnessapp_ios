// ─────────────────────────────────────────────────────────────────────────────
// Task E / I2 (see task-D-review.md): typed structured output, built on top of
// NutritionAIService.swift's research comment (same APIs, same min OS). New
// piece here: `@Generable`/`@Guide` typed extraction instead of free text.
//   `session.respond(to:generating:)` -> `Response<T>` for a `@Generable` T;
//   arrays of `@Generable` element types are themselves `@Generable` as a
//   property of a container struct (there is no bare `[Foo].self` form).
//   `@Generable` properties are declared `var` (the macro also synthesizes a
//   PartiallyGenerated variant with optional members during streaming; we only
//   use the final, fully-populated `.content`, never partial generation).
// As with NutritionAIAvailability/NutritionAIError, nothing FoundationModels-typed
// crosses out of this file: `MealTextCandidate` and friends are plain Sendable
// value types with String/Double/Bool fields.
// ─────────────────────────────────────────────────────────────────────────────

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Privacy: the input text and every candidate derived from it may contain
// nutrition data — never print/debugPrint/log them anywhere in this module.

/// Unit guessed by the model for one extracted food mention. Deliberately a
/// small, closed, FM-free enum — never `DeltiqCore.FoodUnit` directly, so
/// this module keeps its "no dependencies" property (Task D review).
public enum MealTextCandidateUnit: String, Sendable, Equatable {
    case gram
    case piece
    case milliliter
}

/// Meal-type guessed from context (e.g. "zum Mittagessen"). `nil` on the
/// candidate means no guess could be made — the UI keeps whatever meal type
/// is already selected in the draft, it never silently picks one.
public enum MealTextCandidateMealType: String, Sendable, Equatable {
    case breakfast
    case lunch
    case dinner
    case snack
}

/// One food mention as extracted by the model, BEFORE catalog matching.
/// `quantity`/`unit`/`mealType` are `nil` whenever the model didn't state (or
/// didn't clearly state) a value — never a silently-assumed default.
public struct MealTextCandidate: Sendable, Equatable {
    public let foodText: String
    public let quantity: Double?
    public let unit: MealTextCandidateUnit?
    public let mealType: MealTextCandidateMealType?

    public init(foodText: String, quantity: Double?, unit: MealTextCandidateUnit?, mealType: MealTextCandidateMealType?) {
        self.foodText = foodText
        self.quantity = quantity
        self.unit = unit
        self.mealType = mealType
    }
}

/// One local catalog entry as far as matching needs it — just the already
/// resolved, localized display name (see `AddMealView.resolvedName`). Kept
/// deliberately minimal so this module never needs `DeltiqCore`/`Bundle`.
public struct MealTextCatalogEntry: Sendable, Equatable {
    public let catalogID: String
    public let name: String

    public init(catalogID: String, name: String) {
        self.catalogID = catalogID
        self.name = name
    }
}

/// Final, UI-ready draft candidate: the model's guess plus the catalog
/// entries it could match against. The UI/`MealDraft` NEVER auto-accepts a
/// candidate — it is always either a single confident match, a manual pick
/// from `matches`, or a quantity follow-up question.
public struct MealDraftCandidate: Sendable, Equatable {
    public let foodText: String
    /// `nil` when quantity was missing/invalid — the UI must ask, never default.
    public let quantity: Double?
    public let unit: MealTextCandidateUnit?
    public let mealType: MealTextCandidateMealType?
    /// Catalog entries whose name matches `foodText`. Empty = no catalog hit
    /// (manual search only), one EXACT match = confident, anything else
    /// (more than one match, or a single substring-only match) = ambiguous
    /// (manual pick required).
    public let matches: [MealTextCatalogEntry]
    /// I1 fix: true only when `matches` came from an exact (case-/diacritic-
    /// insensitive) name match. A single substring-only hit (e.g.
    /// "Apfelstrudel" -> "Apfel") is semantically unreliable and must never be
    /// offered as a one-tap confident suggestion — see `isAmbiguous`.
    public let isExactMatch: Bool

    public init(foodText: String, quantity: Double?, unit: MealTextCandidateUnit?, mealType: MealTextCandidateMealType?, matches: [MealTextCatalogEntry], isExactMatch: Bool) {
        self.foodText = foodText
        self.quantity = quantity
        self.unit = unit
        self.mealType = mealType
        self.matches = matches
        self.isExactMatch = isExactMatch
    }

    public var needsQuantity: Bool { quantity == nil }
    public var isAmbiguous: Bool { matches.count > 1 || (matches.count == 1 && !isExactMatch) }
    public var hasNoCatalogMatch: Bool { matches.isEmpty }
}

/// The raw structured-output model call, without availability gating or
/// catalog matching. Mirrors `NutritionAITextGenerating`'s pattern so tests
/// can inject fake/broken responses without touching FoundationModels.
public protocol NutritionAIMealExtracting: Sendable {
    func extractMealCandidates(instructions: String, prompt: String) async throws -> [MealTextCandidate]
}

#if canImport(FoundationModels)
@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable
struct MealExtractionResponse {
    @Guide(description: "One entry per distinct food or drink mentioned in the input text.")
    var items: [MealExtractionItem]
}

// Bugfix (writing-block.md 7.3, "zweite Ausgabe ist in ~90% der Faelle
// unknown"): `unit`/`mealType` were plain `String` fields with a prose
// @Guide description ("One of: gram, piece, ..., unknown") — that is NOT
// constrained generation, just a hint. The model could (and per the ticket,
// apparently did) return any string, and MealTextCandidateUnit(rawValue:)/
// MealTextCandidateMealType(rawValue:) did an exact, case-sensitive match,
// silently collapsing ANY deviation (casing, plural, a word in the input's
// own language, extra punctuation) to `nil` — i.e. "unknown" even for a
// clearly-stated value. Real `@Generable` enums (verified against Apple's
// own FoundationModels docs via context7 — see `improving-the-safety-of-
// generative-model-output`'s `Breakfast` example and `adding-intelligent-
// app-features-with-generative-models`'s `Kind` enum nested inside a
// `Generable` struct) give the framework's constrained sampling an actual
// closed set of valid tokens to pick from, instead of free text the model
// merely has a hint about.
@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable
enum MealExtractionUnit {
    case gram
    case piece
    case milliliter
    case unknown
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable
enum MealExtractionMealType {
    case breakfast
    case lunch
    case dinner
    case snack
    case unknown
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable
struct MealExtractionItem {
    @Guide(description: "The food/drink name exactly as mentioned in the input text, same language as the input.")
    var foodText: String
    @Guide(description: "The numeric amount stated for this food. Omit entirely if no amount was stated.")
    var quantity: Double?
    @Guide(description: "Unit for the stated quantity. Pick unknown only if no unit is stated or implied at all.")
    var unit: MealExtractionUnit
    @Guide(description: "Meal type suggested by context (e.g. time-of-day words). Pick unknown only if nothing in the text implies one.")
    var mealType: MealExtractionMealType
}
#endif

/// Real backend: one fresh `LanguageModelSession` per request, typed output
/// via `@Generable`/`@Guide` — never regex-parsed free text (plan requirement).
public struct FoundationModelsMealExtractor: NutritionAIMealExtracting {
    public init() {}

    public func extractMealCandidates(instructions: String, prompt: String) async throws -> [MealTextCandidate] {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: instructions)
                let response = try await session.respond(to: prompt, generating: MealExtractionResponse.self)
                return response.content.items.map(Self.makeCandidate)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw NutritionAIError.generationFailed
            }
        }
        #endif
        throw NutritionAIError.unavailable(.deviceNotSupported)
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    private static func makeCandidate(from item: MealExtractionItem) -> MealTextCandidate {
        MealTextCandidate(
            foodText: item.foodText,
            quantity: item.quantity,
            unit: Self.candidateUnit(from: item.unit),
            mealType: Self.candidateMealType(from: item.mealType)
        )
    }

    /// Internal (not `private`) so `MealTextExtractorMappingTests` can verify
    /// the mapping directly via `@testable import` — no FoundationModels
    /// session/device needed to prove the switch covers every case and maps
    /// `.unknown` to `nil`.
    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    static func candidateUnit(from unit: MealExtractionUnit) -> MealTextCandidateUnit? {
        switch unit {
        case .gram: return .gram
        case .piece: return .piece
        case .milliliter: return .milliliter
        case .unknown: return nil
        }
    }

    @available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
    static func candidateMealType(from mealType: MealExtractionMealType) -> MealTextCandidateMealType? {
        switch mealType {
        case .breakfast: return .breakfast
        case .lunch: return .lunch
        case .dinner: return .dinner
        case .snack: return .snack
        case .unknown: return nil
        }
    }
    #endif
}

/// Orchestrates structured extraction + local catalog matching for one piece of
/// free text. The AI NEVER produces a nutrient value itself (plan requirement):
/// callers take `matches`/catalog IDs from here and compute nutrients via
/// `NutritionCalculations.nutrients(for:quantity:unit:)` (Core) as usual.
public struct MealTextExtractor: Sendable {
    private let service: NutritionAIService

    public init(service: NutritionAIService = NutritionAIService()) {
        self.service = service
    }

    public func availability() -> NutritionAIAvailability {
        service.availability()
    }

    /// Throws `NutritionAIError` (including `.unavailable(_)`, propagated from
    /// `service`) without ever crashing on a malformed model response — any
    /// candidate missing a usable food name is simply dropped, any invalid
    /// quantity/unit/meal-type is normalized to `nil` rather than defaulted.
    public func extractCandidates(from text: String, catalog: [MealTextCatalogEntry]) async throws -> [MealDraftCandidate] {
        let raw = try await service.extractMealCandidates(from: text)
        return raw.compactMap { candidate -> MealDraftCandidate? in
            let foodText = candidate.foodText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !foodText.isEmpty else { return nil }
            let sanitizedQuantity = (candidate.quantity ?? 0) > 0 ? candidate.quantity : nil
            let (matches, isExact) = Self.matchCatalog(foodText: foodText, catalog: catalog)
            return MealDraftCandidate(
                foodText: foodText,
                quantity: sanitizedQuantity,
                unit: candidate.unit,
                mealType: candidate.mealType,
                matches: matches,
                isExactMatch: isExact
            )
        }
    }

    /// Case-/diacritic-insensitive exact match first (the only kind that counts
    /// as "confident" — I1 fix); otherwise at most eight entries for manual pick,
    /// flagged as NOT exact so the UI never offers a one-tap suggestion: whole
    /// words first, then word starts or ends ("Rührei"), hits in the middle of a
    /// word only when nothing else fits (Review AN1-10: "Ei" offered 37 buttons).
    /// Without a whole-word hit a plural is also tried as singular. Pure string
    /// comparison only — the actual nutrient lookup always goes through Core.
    static func matchCatalog(foodText: String, catalog: [MealTextCatalogEntry]) -> (matches: [MealTextCatalogEntry], isExact: Bool) {
        let exact = catalog.filter { isExactNameMatch($0.name, foodText) }
        if !exact.isEmpty { return (exact, true) }
        var ranks = catalog.map { matchRank(of: foodText, against: $0.name) }
        if !ranks.contains(0) {
            for singular in singularGuesses(foodText) {
                // A short guess ("Ei", "Te") only counts as a whole word.
                let worst = singular.count < 4 ? 0 : 1
                ranks = zip(ranks, catalog).map { current, entry -> Int? in
                    let guess = matchRank(of: singular, against: entry.name).flatMap { $0 <= worst ? $0 : nil }
                    return [current, guess].compactMap { $0 }.min()
                }
            }
        }
        var hits = zip(ranks, catalog).compactMap { rank, entry in rank.map { (rank: $0, entry: entry) } }
        if hits.contains(where: { $0.rank < 2 }) { hits.removeAll { $0.rank == 2 } }
        hits.sort { ($0.rank, $0.entry.name.count, $0.entry.name) < ($1.rank, $1.entry.name.count, $1.entry.name) }
        return (hits.prefix(8).map(\.entry), false)
    }

    private static func isExactNameMatch(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    /// 0: whole words, 1: start or end of a word, 2: in the middle.
    private static func matchRank(of term: String, against name: String) -> Int? {
        // The other direction ("Gebratene Hähnchenbrust" names "Hähnchenbrust")
        // only counts as a good hit when the whole name appears as words.
        let reversed = wordRank(of: name, in: term).map { $0 == 0 ? 0 : 2 }
        return [wordRank(of: term, in: name), reversed].compactMap { $0 }.min()
    }

    // `.diacriticInsensitive`: ein Katalogname mit Umlaut ("Hähnchenbrust") muss
    // auch gegen diakritikfreien Text ("Hahnchenbrust") gefunden werden.
    private static func wordRank(of needle: String, in text: String) -> Int? {
        var best: Int?
        var searchRange = text.startIndex..<text.endIndex
        while let range = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], range: searchRange) {
            let startsWord = range.lowerBound == text.startIndex || !isWordCharacter(text[text.index(before: range.lowerBound)])
            let endsWord = range.upperBound == text.endIndex || !isWordCharacter(text[range.upperBound])
            let rank = startsWord && endsWord ? 0 : (startsWord || endsWord ? 1 : 2)
            best = min(best ?? rank, rank)
            searchRange = text.index(after: range.lowerBound)..<text.endIndex
        }
        return best
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// "Eier" → "Ei", "Tomaten" → "Tomat", "yumurtalar" → "yumurta", "eggs" → "egg".
    private static func singularGuesses(_ term: String) -> [String] {
        ["lar", "ler", "en", "er", "es", "n", "e", "s"].compactMap { suffix in
            term.count > suffix.count + 1 && term.lowercased().hasSuffix(suffix) ? String(term.dropLast(suffix.count)) : nil
        }
    }
}
