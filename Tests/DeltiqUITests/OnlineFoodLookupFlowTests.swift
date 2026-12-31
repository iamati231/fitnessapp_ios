#if canImport(SwiftData) && canImport(UIKit)
import XCTest
import SwiftData
@testable import DeltiqUI
@testable import DeltiqData
import DeltiqCore
import DeltiqFoodLookup

/// Online-Food-Lookup SDD, Task 4: "Online suchen" aus der manuellen Suche
/// (0 Treffer) in `AddMealView`. Task 5 erweitert dieselbe Testdatei um den
/// zweiten Einstiegspunkt: "Online suchen" aus einem KI-Kandidaten ohne
/// Katalogtreffer (`aiCandidateRow`'s `hasNoCatalogMatch`-Zweig), auf
/// demselben geteilten `OnlineFoodSearchController` und denselben
/// `OnlineFoodResultsList`/`OnlineFoodCandidatePreviewSheet`-Komponenten.
///
/// This package has no ViewInspector/XCUITest harness — CI only runs
/// `swift test` (see `apple-ci-comparison.yml`) — so these tests exercise
/// the extracted, testable pieces directly (`OnlineFoodSearchController`,
/// the `FoodCatalogEntry`/`MealDraft` composition `confirmOnlineImport`
/// uses) instead of tapping rendered SwiftUI, same approach as
/// `MealDraftTests` for `MealDraft` and `OnlineFoodLookupSettingPersistenceTests`
/// (Task 3) for the toggle wiring itself.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class OnlineFoodLookupFlowTests: XCTestCase {
    var container: ModelContainer!
    override func setUpWithError() throws {
        container = try ModelContainer(for: Schema(AppSchema.types), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    }
    override func tearDownWithError() throws { container = nil }
    private var context: ModelContext { container.mainContext }

    private var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI")
    }

    private func contents(of relativePath: String) throws -> String {
        try String(contentsOf: sourcesRoot.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Returns the text between `afterOpenBrace` (the position right after
    /// an already-consumed opening `{`) and ITS matching closing `}` —
    /// brace-depth counting, not a fixed-indentation string match, so this
    /// survives incidental reformatting of the surrounding code.
    private static func matchingBraceBlock(in source: String, afterOpenBrace start: String.Index) -> String? {
        var depth = 1
        var index = start
        while index < source.endIndex {
            let char = source[index]
            if char == "{" { depth += 1 } else if char == "}" {
                depth -= 1
                if depth == 0 { return String(source[start..<index]) }
            }
            index = source.index(after: index)
        }
        return nil
    }

    // MARK: - Step 1: onlineFoodLookupEnabled == false -> unverändertes Verhalten

    func testOnlineSearchActionIsGatedByTheSameAppStorageKeyAsSettings() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        XCTAssertTrue(
            source.contains("@AppStorage(\"onlineFoodLookupEnabled\") private var onlineFoodLookupEnabled: Bool = false"),
            "AddMealView muss denselben AppStorage-Key/Default lesen, den Task 3 in SettingsDataConnectionsView deklariert hat."
        )
        // Die "Online suchen"-Aktion UND die Trefferliste muessen innerhalb
        // des `if onlineFoodLookupEnabled { ... }`-Zweigs liegen, nicht
        // unconditional sichtbar sein — sonst waere das heutige (Toggle aus)
        // Verhalten veraendert.
        guard let gateRange = source.range(of: "if onlineFoodLookupEnabled {") else {
            XCTFail("kein `if onlineFoodLookupEnabled` Gate in AddMealView gefunden")
            return
        }
        let gatedBlock = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: gateRange.upperBound))
        // `onlineSearchButton` is an extracted property (not inlined here,
        // same style as `detailsSection`/`aiSection`) — check its own body
        // separately for the visible text-label key the brief requires.
        XCTAssertTrue(gatedBlock.contains("onlineSearchButton"))
        XCTAssertTrue(gatedBlock.contains("OnlineFoodResultsList"))
        XCTAssertTrue(source.contains("\"nutrition.addMeal.onlineSearch.action\""))
    }

    // MARK: - Step 1 (C1 regression): Trefferliste baut Buttons nicht in EINER Row zusammen

    func testResultsListUsesOnePerRowBorderlessButtons() throws {
        // Regressionsschutz gegen genau die in der finalen Review gefundene
        // Mehrfach-Button-Falle (C1): mehrere default-style Buttons in EINER
        // Form/List-Zeile verschmelzen zu einem Tap-Target.
        let source = try contents(of: "Nutrition/OnlineFoodResultsList.swift")
        XCTAssertTrue(source.contains(".buttonStyle(.borderless)"))
        XCTAssertTrue(source.contains("ForEach(candidates)"), "jede Zeile muss eine eigene ForEach-Iteration sein, kein verschachtelter Button-Stack in einer gemeinsamen VStack-Zeile")
    }

    // MARK: - Step 1: kein Netz -> lokalisierter Hinweis, keine Candidates

    func testSearchWithNoNetworkSetsLocalizedErrorAndNoCandidates() async {
        let controller = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .failure(.noNetwork)))

        await controller.search(query: "nutella", locale: Locale(identifier: "de_DE")) { error in
            switch error {
            case .noNetwork: return "Keine Internetverbindung."
            default: XCTFail("falscher Fehlerfall gemappt: \(error)"); return ""
            }
        }

        XCTAssertEqual(controller.errorMessage, "Keine Internetverbindung.")
        XCTAssertTrue(controller.candidates.isEmpty)
        XCTAssertFalse(controller.isSearching)
        // Manuelle Erfassung bleibt bedienbar: der Controller fasst nur sein
        // eigenes State an, nie `searchText`/`filteredEntries` der View.
    }

    // MARK: - Step 1: Netz + mehrere Treffer -> alle sichtbar, Auswahl eindeutig (C1-Regression)

    func testSearchReturnsAllCandidates() async {
        let candidates = Self.makeThreeCandidates()
        let controller = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .success(candidates)))

        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }

        XCTAssertEqual(controller.candidates, candidates)
    }

    func testSelectPicksExactlyTheTappedCandidateRegardlessOfOrder() async {
        let (a, b, c) = (Self.candidateA, Self.candidateB, Self.candidateC)
        let controller = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .success([a, b, c])))
        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }

        // Tippt absichtlich NICHT in Listenreihenfolge — ein indexbasierter
        // Bug (oder die C1-Falle: "letzter Button gewinnt immer") wuerde hier
        // auffallen, weil jeder Tap den genau zuletzt getippten Kandidaten
        // zurueckgeben MUSS, nie den letzten der Liste.
        controller.select(c)
        XCTAssertEqual(controller.selectedCandidate, c)

        controller.select(a)
        XCTAssertEqual(controller.selectedCandidate, a)

        controller.select(b)
        XCTAssertEqual(controller.selectedCandidate, b)
    }

    // MARK: - Step 1: Abbrechen legt nichts an

    func testDismissPreviewCreatesNothing() async throws {
        let controller = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .success([Self.candidateA])))
        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }
        controller.select(Self.candidateA)
        XCTAssertNotNil(controller.selectedCandidate)
        let draft = MealDraft(date: Date(), mealType: .snack)

        controller.dismissPreview()

        XCTAssertNil(controller.selectedCandidate)
        // Weder ein FoodCatalogEntry noch eine Draft-Position entstehen —
        // `dismissPreview()` fasst ausschliesslich `selectedCandidate` an.
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodCatalogEntry>()), 0)
        XCTAssertTrue(draft.items.isEmpty)
    }

    // MARK: - Step 1: Bestaetigen legt FoodCatalogEntry(.onlineImported) an und nutzt den bestehenden addItem-Pfad

    func testConfirmingPreviewCreatesOnlineImportedEntryAndAddsThroughExistingAddItemPath() throws {
        // Reproduziert exakt, was `AddMealView.confirmOnlineImport` +
        // `addSelectedEntry` tun (beide `private`, daher hier dieselbe
        // Komposition aus denselben public APIs, keine neue Persistenz-
        // Logik): FoodCatalogEntry(displayName:source:...) -> insert ->
        // NutritionCalculations.nutrients(for:quantity:unit:) -> draft.addItem.
        let values = try XCTUnwrap(OnlineFoodImportValues(
            name: "Nutella",
            kcalPer100g: 539,
            proteinPer100g: 6.3,
            carbsPer100g: 57.5,
            fatPer100g: 30.9
        ))

        let entry = FoodCatalogEntry(
            displayName: values.name,
            source: .onlineImported,
            category: .other,
            kcalPer100g: values.kcalPer100g,
            proteinPer100g: values.proteinPer100g,
            carbsPer100g: values.carbsPer100g,
            fatPer100g: values.fatPer100g
        )
        context.insert(entry)
        try context.save()

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodCatalogEntry>()), 1)
        let saved = try XCTUnwrap(context.fetch(FetchDescriptor<FoodCatalogEntry>()).first)
        XCTAssertEqual(saved.source, .onlineImported)
        XCTAssertEqual(saved.displayName, "Nutella")

        let draft = MealDraft(date: Date(), mealType: .breakfast)
        let nutrients = try XCTUnwrap(NutritionCalculations.nutrients(for: entry.asCatalogItem, quantity: 50, unit: .gram))
        draft.addItem(catalogID: entry.catalogID, nameSnapshot: "Nutella", quantity: 50, unit: .gram, nutrients: nutrients)

        XCTAssertEqual(draft.items.count, 1)
        XCTAssertEqual(draft.items.first?.catalogID, entry.catalogID)
        XCTAssertEqual(draft.items.first?.nutrients.kcal.value, 539 * 50 / 100)

        let result = draft.save(into: context)
        switch result {
        case .success: break
        case .failure(let error): XCTFail("unerwarteter Fehler: \(error)")
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MealEntry>()), 1)
    }

    // MARK: - Task 5: second entry point from an AI candidate with no catalog match

    /// Writing-block.md 7.2 refactor: the online-search block used to be
    /// inlined directly in `hasNoCatalogMatch`'s branch; it now lives once in
    /// `onlineSearchFallback(for:)`, called from BOTH `hasNoCatalogMatch` and
    /// `isAmbiguous` (see `testAICandidateAmbiguousBranchAlsoOffersTheOnlineSearchFallback`
    /// below) — tests that used to inspect the inline block now locate this
    /// function's own block instead.
    private func onlineSearchFallbackBlock(in source: String) throws -> String {
        let signature = "private func onlineSearchFallback(for candidate: MealDraftCandidate) -> some View {"
        let range = try XCTUnwrap(source.range(of: signature), "onlineSearchFallback(for:) nicht gefunden")
        return try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: range.upperBound))
    }

    /// Step 1 (Task 5 brief): a `hasNoCatalogMatch` AI candidate must show an
    /// "Online suchen" action prefilled with `candidate.foodText`, reusing
    /// Task 4's exact gate/components (no second, divergent implementation).
    func testAICandidateNoMatchShowsOnlineSearchPrefilledWithFoodTextReusingTask4Components() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let noMatchRange = source.range(of: "if candidate.hasNoCatalogMatch {") else {
            XCTFail("kein `if candidate.hasNoCatalogMatch` Zweig in aiCandidateRow gefunden")
            return
        }
        let block = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: noMatchRange.upperBound))
        XCTAssertTrue(block.contains("onlineSearchFallback(for: candidate)"))

        let fallbackBlock = try onlineSearchFallbackBlock(in: source)
        // Gleicher Gate-Key wie Task 4 (kein eigener/divergenter Toggle).
        XCTAssertTrue(fallbackBlock.contains("if onlineFoodLookupEnabled {"))
        // Vorausgefuellt mit `foodText`, ueber dieselbe (nicht duplizierte)
        // `runOnlineSearch`-Funktion wie der manuelle Einstiegspunkt (jetzt
        // mit `origin:`, siehe Final-Review-Fix I1 — trackt, WELCHE Zeile die
        // Suche gestartet hat).
        XCTAssertTrue(fallbackBlock.contains("runOnlineSearch(origin: .aiCandidate(candidate), query: candidate.foodText)"))
        // Wiederverwendet Task 4's Trefferlisten-/Fehler-Komponenten 1:1,
        // keine zweite, abweichende Implementierung. Pagination (Task:
        // Ernaehrungssuche erweitern) reformatierte diesen Aufruf auf
        // mehrere Zeilen, deshalb Teil-Strings statt eines exakten
        // Ein-Zeilen-Treffers.
        XCTAssertTrue(fallbackBlock.contains("OnlineFoodResultsList("))
        XCTAssertTrue(fallbackBlock.contains("candidates: onlineSearch.candidates,"))
        XCTAssertTrue(fallbackBlock.contains("onSelect: onlineSearch.select,"))
        XCTAssertTrue(fallbackBlock.contains("onlineSearch.errorMessage"))
        XCTAssertTrue(source.contains("\"nutrition.addMeal.onlineSearch.action\""))
    }

    /// C1 regression, repeated for this second call site: `aiCandidateRow` is
    /// ONE VStack/Form row, so once a second button (this task's "Online
    /// suchen") joins the pre-existing "manuell suchen" button inside the
    /// SAME `hasNoCatalogMatch` branch, EVERY button in that branch must
    /// carry its own `.buttonStyle(.borderless)` hit target — otherwise taps
    /// collapse onto the last button's action, exactly like the original C1
    /// bug in the `isAmbiguous` branch below it. Writing-block.md 7.2
    /// refactor: the "online suchen" button itself moved into
    /// `onlineSearchFallback(for:)` (checked separately below), so this
    /// branch's own block now directly holds the other two.
    func testAICandidateNoMatchBranchButtonsAreAllBorderless() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let noMatchRange = source.range(of: "if candidate.hasNoCatalogMatch {") else {
            XCTFail("kein `if candidate.hasNoCatalogMatch` Zweig in aiCandidateRow gefunden")
            return
        }
        let block = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: noMatchRange.upperBound))
        let buttonCount = block.components(separatedBy: "Button {").count - 1
        let borderlessCount = block.components(separatedBy: ".buttonStyle(.borderless)").count - 1
        XCTAssertEqual(buttonCount, 2, "erwartet: 'manuell suchen' + 'eigenes Lebensmittel anlegen' Button direkt in diesem Zweig ('online suchen' lebt jetzt in onlineSearchFallback)")
        XCTAssertEqual(borderlessCount, buttonCount, "jeder Button in diesem gemeinsamen Form-Row-VStack braucht .buttonStyle(.borderless), sonst C1-Regression")

        let fallbackBlock = try onlineSearchFallbackBlock(in: source)
        let fallbackButtonCount = fallbackBlock.components(separatedBy: "Button {").count - 1
        let fallbackBorderlessCount = fallbackBlock.components(separatedBy: ".buttonStyle(.borderless)").count - 1
        XCTAssertEqual(fallbackButtonCount, 1, "erwartet genau den 'online suchen'-Button in onlineSearchFallback")
        XCTAssertEqual(fallbackBorderlessCount, fallbackButtonCount, "auch der ausgelagerte Button braucht .buttonStyle(.borderless), sonst C1-Regression")
    }

    /// Writing-block.md 7.2: the escape hatch must ALSO be reachable when
    /// local matches exist but none of them fit (not just when there is no
    /// local match at all) — the ticket's own example (Haehnchenbrust/
    /// -keule exist, Haehnchenfluegel doesn't).
    func testAICandidateAmbiguousBranchAlsoOffersTheOnlineSearchFallback() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let ambiguousRange = source.range(of: "} else if candidate.isAmbiguous {") else {
            XCTFail("kein `isAmbiguous` Zweig in aiCandidateRow gefunden")
            return
        }
        let block = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: ambiguousRange.upperBound))
        XCTAssertTrue(
            block.contains("onlineSearchFallback(for: candidate)"),
            "lokale Treffer vorhanden, aber keiner passt, muss trotzdem die Online-Suche anbieten"
        )
    }

    // MARK: - Task 6: third, network/AI-independent entry point reuses the same AddMealView state

    /// Step 1 (Task 6 brief): the `hasNoCatalogMatch` branch must ALSO offer
    /// "eigenes Lebensmittel anlegen", prefilled with `candidate.foodText`,
    /// via the SAME `showingCustomFoodEntry`/`customFoodPrefillName` state
    /// the always-visible search-section entry point uses (no second,
    /// divergent sheet-presentation wiring).
    func testAICandidateNoMatchOffersCustomFoodEntryPrefilledWithFoodText() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let noMatchRange = source.range(of: "if candidate.hasNoCatalogMatch {") else {
            XCTFail("kein `if candidate.hasNoCatalogMatch` Zweig in aiCandidateRow gefunden")
            return
        }
        let block = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: noMatchRange.upperBound))
        XCTAssertTrue(block.contains("customFoodPrefillName = candidate.foodText"))
        XCTAssertTrue(block.contains("showingCustomFoodEntry = true"))
        XCTAssertTrue(source.contains("\"nutrition.addMeal.customFood.action\""))
    }

    /// `OnlineFoodSearchController.search` ist der einzige Ort, der
    /// `candidates`/`errorMessage` zuruecksetzt — das deckt BEIDE
    /// Einstiegspunkte ab (gemeinsamer Controller), ohne dass `AddMealView`
    /// selbst vor jedem Such-Trigger ein explizites `reset()` braucht.
    /// Siehe Task-5-Brief: Variante (b), hier gegen den echten Code bestaetigt.
    func testSearchClearsStaleCandidatesAndErrorAtStartOfEveryCall() async {
        let controller = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .failure(.noNetwork)))
        await controller.search(query: "erster Suchbegriff", locale: Locale(identifier: "de_DE")) { _ in "Fehler A" }
        XCTAssertEqual(controller.errorMessage, "Fehler A")

        // Zweiter Aufruf (z.B. vom anderen Einstiegspunkt) mit Treffern:
        // weder der alte Fehlertext noch (waeren vorher welche da gewesen)
        // alte Candidates duerfen ueberleben, bevor der neue Request ueberhaupt
        // antwortet.
        let successController = OnlineFoodSearchController(searcher: FakeOnlineFoodSearcher(result: .success(Self.makeThreeCandidates())))
        await successController.search(query: "erster Suchbegriff", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertEqual(successController.candidates.count, 3)

        await successController.search(query: "zweiter Suchbegriff", locale: Locale(identifier: "de_DE")) { _ in "Fehler B" }
        // `FakeOnlineFoodSearcher` liefert hier wieder dieselben 3 Treffer
        // (kein Fehler), aber der Punkt ist: der State wurde beim Start DIESES
        // Aufrufs neu gesetzt (candidates=[]/errorMessage=nil), nie einfach
        // vom vorherigen Aufruf uebernommen.
        XCTAssertNil(successController.errorMessage)
        XCTAssertEqual(successController.candidates.count, 3)
    }

    // MARK: - OFF-01: unbekannte Naehrwerte sind zulaessig, aber nie 0

    /// OFF-01 (docs/AUDIT_2026-10-23_DELTIQ.md): Ein Treffer mit einem
    /// fehlenden Makro ist uebernehmbar — der fehlende Wert bleibt `nil`
    /// (unbekannt), wird NICHT als 0 gespeichert und die Vorschau markiert
    /// ihn als unvollstaendig. Vorher war genau dieser Fall eine Sackgasse.
    func testPartialCandidateIsImportableWithUnknownValuesStoredAsUnknown() throws {
        let values = try XCTUnwrap(OnlineFoodImportValues(
            name: "Teilprodukt",
            kcalPer100g: 100,
            proteinPer100g: nil,
            carbsPer100g: 5,
            fatPer100g: nil
        ))
        XCTAssertTrue(values.hasUnknownValues, "fehlende Makros muessen als unvollstaendig markiert sein")
        XCTAssertFalse(values.isComplete)

        let entry = FoodCatalogEntry(
            displayName: values.name,
            source: .onlineImported,
            category: .other,
            kcalPer100g: values.kcalPer100g,
            proteinPer100g: values.proteinPer100g,
            carbsPer100g: values.carbsPer100g,
            fatPer100g: values.fatPer100g
        )
        context.insert(entry)
        try context.save()

        let stored = try XCTUnwrap(context.fetch(FetchDescriptor<FoodCatalogEntry>()).first)
        let nutrients = stored.nutrientsPer100g
        XCTAssertEqual(nutrients.kcal.value, 100)
        XCTAssertEqual(nutrients.carbsG.value, 5)
        XCTAssertTrue(nutrients.proteinG.isUnknown, "fehlendes Protein bleibt unbekannt, nicht 0")
        XCTAssertTrue(nutrients.fatG.isUnknown, "fehlendes Fett bleibt unbekannt, nicht 0")
        XCTAssertTrue(nutrients.partiallyKnown)

        // Der Snapshot in der Mahlzeit traegt die Unbekannt-Markierung mit.
        let itemNutrients = try XCTUnwrap(NutritionCalculations.nutrients(for: stored.asCatalogItem, quantity: 100, unit: .gram))
        let meal = MealEntry(date: Date(), mealType: .lunch)
        context.insert(meal)
        let item = MealItem(catalogID: stored.catalogID, nameSnapshot: "Teilprodukt", quantity: 100, unit: .gram,
                            nutrients: itemNutrients, meal: meal)
        context.insert(item)
        try context.save()

        XCTAssertTrue(item.nutrientsSnapshot.fatG.isUnknown)
        XCTAssertEqual(item.nutrientsSnapshot.kcal.value, 100)
    }

    /// OFF-01: Ein Eintrag ganz ohne Naehrwerte traegt keine Information und
    /// bleibt nicht bestaetigbar (die Vorschau bietet stattdessen den Weg
    /// zum manuellen Anlegen an).
    func testCandidateWithoutAnyNutrientValueCannotBeConfirmed() throws {
        // Nur der unbekannte Fall: ein Negativwert ist ein Eingabefehler und
        // keine Luecke — in Swift unterscheidet der Compiler die beiden
        // `init?`-Varianten anhand des Parameter-Typs, hier bewusst `nil`.
        let values: OnlineFoodImportValues? = OnlineFoodImportValues(
            name: "Ohne Werte",
            kcalPer100g: nil,
            proteinPer100g: nil,
            carbsPer100g: nil,
            fatPer100g: nil
        )
        XCTAssertNil(values, "ohne jeden Naehrwert gibt es nichts zu uebernehmen")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodCatalogEntry>()), 0)
    }

    func testNegativeMacroCandidateCannotBeConfirmed() {
        // Expliziter `Double?`-Kontext, damit die `Double?`-Variante von
        // `OnlineFoodImportValues.init?` gewaehlt wird (die `Double`-Variante
        // wuerde die Absicht — „negativ = ungueltig" — nur zufaellig treffen).
        let values: OnlineFoodImportValues? = OnlineFoodImportValues(
            name: "Teilprodukt",
            kcalPer100g: 100,
            proteinPer100g: -1,
            carbsPer100g: 5,
            fatPer100g: 2
        )
        XCTAssertNil(values, "ein negativer Makrowert darf nicht bestaetigbar sein")
    }

    func testBlankNameCandidateCannotBeConfirmed() {
        let values: OnlineFoodImportValues? = OnlineFoodImportValues(
            name: "   ",
            kcalPer100g: 100,
            proteinPer100g: 1,
            carbsPer100g: 5,
            fatPer100g: 2
        )
        XCTAssertNil(values, "ein leerer Name darf nicht bestaetigbar sein")
    }

    /// Review AN1-20: Die Werte eines Getraenks gelten je 100 ml, die Menge muss also in ml gehen.
    func testDrinkImportCanBeEnteredInMilliliters() throws {
        let values = try XCTUnwrap(OnlineFoodImportValues(
            name: "Limonade",
            kcalPer100g: 42,
            proteinPer100g: 0,
            carbsPer100g: 10,
            fatPer100g: 0,
            isDrink: true
        ))
        let entry = FoodCatalogEntry(
            displayName: values.name,
            source: .onlineImported,
            category: .other,
            kcalPer100g: values.kcalPer100g,
            proteinPer100g: values.proteinPer100g,
            carbsPer100g: values.carbsPer100g,
            fatPer100g: values.fatPer100g,
            densityGramsPerMl: values.densityGramsPerMl
        )
        let nutrients = try XCTUnwrap(NutritionCalculations.nutrients(for: entry.asCatalogItem, quantity: 250, unit: .milliliter))
        XCTAssertEqual(nutrients.kcal.value, 105)
    }

    // MARK: - Final-review fix (I1): online-search results must be scoped to the entry point that started them

    func testManualSearchResultsAreScopedToManualOrigin() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let gateRange = source.range(of: "if onlineFoodLookupEnabled {") else {
            XCTFail("kein onlineFoodLookupEnabled-Gate in searchSection gefunden")
            return
        }
        let gatedBlock = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: gateRange.upperBound))
        XCTAssertTrue(
            gatedBlock.contains("if onlineSearchOrigin == .manual {"),
            "Ergebnisse/Fehler der manuellen Suche duerfen nicht sichtbar sein, waehrend ein KI-Kandidat die aktive Suche gestartet hat"
        )
    }

    /// Writing-block.md 7.2 refactor: the nested `onlineFoodLookupEnabled`
    /// gate used to live directly inside `hasNoCatalogMatch`'s own block; it
    /// now lives once in `onlineSearchFallback(for:)` (shared by both
    /// branches that call it), so this checks that function's block instead.
    func testAICandidateOnlineSearchResultsAreScopedToThatCandidatesOwnOrigin() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        let fallbackBlock = try onlineSearchFallbackBlock(in: source)
        guard let gateRange = fallbackBlock.range(of: "if onlineFoodLookupEnabled {") else {
            XCTFail("kein onlineFoodLookupEnabled-Gate in onlineSearchFallback gefunden")
            return
        }
        let gatedBlock = try XCTUnwrap(Self.matchingBraceBlock(in: fallbackBlock, afterOpenBrace: gateRange.upperBound))
        XCTAssertTrue(
            gatedBlock.contains("if onlineSearchOrigin == .aiCandidate(candidate) {"),
            "Ergebnisse/Fehler duerfen nur unter GENAU diesem Kandidaten erscheinen, nicht unter jedem unmatched Kandidaten"
        )
        XCTAssertTrue(gatedBlock.contains("runOnlineSearch(origin: .aiCandidate(candidate)"))
    }

    /// Second part of I1: a successful import that originated from an AI
    /// candidate must remove that candidate (like its sibling "manuell
    /// suchen"/"eigenes Lebensmittel anlegen" buttons already do) and carry
    /// over its quantity/unit via the SAME `applyAICandidate` a normal
    /// catalog match uses, instead of leaving them `nil`.
    func testConfirmOnlineImportFromAICandidateReusesApplyAICandidate() throws {
        let source = try contents(of: "Nutrition/AddMealView.swift")
        guard let confirmRange = source.range(of: "private func confirmOnlineImport(_ values: OnlineFoodImportValues) {") else {
            XCTFail("confirmOnlineImport nicht gefunden")
            return
        }
        let block = try XCTUnwrap(Self.matchingBraceBlock(in: source, afterOpenBrace: confirmRange.upperBound))
        XCTAssertTrue(block.contains("case .aiCandidate(let candidate)"), "muss zwischen manuellem und KI-Kandidaten-Ursprung unterscheiden")
        XCTAssertTrue(
            block.contains("applyAICandidate(candidate, entry: entry)"),
            "muss Menge/Einheit ueber denselben Pfad wie ein normaler KI-Treffer uebernehmen, statt sie auf nil zu lassen, und dabei den Kandidaten entfernen"
        )
    }

    // MARK: - Fixtures

    private static let candidateA = OnlineFoodCandidate(
        id: "a", name: "Produkt A", brand: "Marke A",
        kcalPer100g: 100, proteinPer100g: 10, carbsPer100g: 5, fatPer100g: 2
    )
    private static let candidateB = OnlineFoodCandidate(
        id: "b", name: "Produkt B", brand: nil,
        kcalPer100g: nil, proteinPer100g: nil, carbsPer100g: nil, fatPer100g: nil
    )
    private static let candidateC = OnlineFoodCandidate(
        id: "c", name: "Produkt C", brand: "Marke C",
        kcalPer100g: 250, proteinPer100g: 20, carbsPer100g: 30, fatPer100g: 8
    )

    private static func makeThreeCandidates() -> [OnlineFoodCandidate] {
        [candidateA, candidateB, candidateC]
    }
}

/// Deterministic `OnlineFoodSearching` stand-in — no network, no `URLSession`.
/// `.single` keeps every pre-pagination test above unchanged (wraps a plain
/// candidate list into a one-page, `hasMore: false` result); `.byPage`
/// drives the pagination tests below, where different pages need different
/// results/errors.
private struct FakeOnlineFoodSearcher: OnlineFoodSearching {
    enum Behavior {
        case single(Result<[OnlineFoodCandidate], OnlineFoodSearchError>)
        case byPage((Int) -> Result<OnlineFoodSearchPage, OnlineFoodSearchError>)
    }

    private let behavior: Behavior

    init(result: Result<[OnlineFoodCandidate], OnlineFoodSearchError>) {
        behavior = .single(result)
    }

    init(byPage: @escaping (Int) -> Result<OnlineFoodSearchPage, OnlineFoodSearchError>) {
        behavior = .byPage(byPage)
    }

    func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
        switch behavior {
        case .single(let result):
            return OnlineFoodSearchPage(candidates: try result.get(), page: page, hasMore: false)
        case .byPage(let handler):
            return try handler(page).get()
        }
    }
}

/// Counts calls so the "repeated tap -> no concurrent request" pagination
/// test can assert exactly how many actual `search` invocations happened —
/// a plain `struct` fake can't hold mutable state across concurrent async
/// calls, hence a lock-protected class here instead.
private final class SpyOnlineFoodSearcher: OnlineFoodSearching, @unchecked Sendable {
    private let lock = NSLock()
    private var _callCount = 0
    var callCount: Int { lock.lock(); defer { lock.unlock() }; return _callCount }

    private let pageHandler: (Int) -> Result<OnlineFoodSearchPage, OnlineFoodSearchError>

    init(pageHandler: @escaping (Int) -> Result<OnlineFoodSearchPage, OnlineFoodSearchError>) {
        self.pageHandler = pageHandler
    }

    func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
        lock.lock(); _callCount += 1; lock.unlock()
        return try pageHandler(page).get()
    }
}

/// Task: Ernährungssuche erweitern — pagination tests for
/// `OnlineFoodSearchController.loadMore`. Client-level request-shape/
/// metadata tests live in `OnlineFoodSearchClientTests`; these cover the
/// controller's state machine (append, dedupe, error-keeps-results,
/// no-concurrent-requests), which only exists at this layer.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class OnlineFoodSearchControllerPaginationTests: XCTestCase {

    private static let candidateA = OnlineFoodCandidate(
        id: "a", name: "Produkt A", brand: nil, kcalPer100g: 100, proteinPer100g: 10, carbsPer100g: 5, fatPer100g: 2
    )
    private static let candidateB = OnlineFoodCandidate(
        id: "b", name: "Produkt B", brand: nil, kcalPer100g: 200, proteinPer100g: 20, carbsPer100g: 10, fatPer100g: 4
    )
    private static let candidateC = OnlineFoodCandidate(
        id: "c", name: "Produkt C", brand: nil, kcalPer100g: 300, proteinPer100g: 30, carbsPer100g: 15, fatPer100g: 6
    )

    // Pagination test 3 + 4: second page appends, is deduplicated by id, and
    // the last page clears `hasMoreResults`.
    func testLoadMoreAppendsNextPageAndDedupesByIdAndClearsHasMoreOnLastPage() async {
        let page1 = OnlineFoodSearchPage(candidates: [Self.candidateA, Self.candidateB], page: 1, hasMore: true)
        // candidateB re-appears on page 2 (OFF can legitimately resurface a
        // hit across pages) — must not be duplicated in the appended list.
        let page2 = OnlineFoodSearchPage(candidates: [Self.candidateB, Self.candidateC], page: 2, hasMore: false)
        let fake = FakeOnlineFoodSearcher(byPage: { $0 == 1 ? .success(page1) : .success(page2) })
        let controller = OnlineFoodSearchController(searcher: fake)

        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertTrue(controller.hasMoreResults)

        await controller.loadMore { _ in "" }

        XCTAssertEqual(controller.candidates, [Self.candidateA, Self.candidateB, Self.candidateC])
        XCTAssertFalse(controller.hasMoreResults, "letzte Seite muss das Nachladen beenden")
    }

    /// Fails the FIRST call for a given page, then succeeds on every later
    /// call for that same page — models "the next page fails once, then a
    /// retry of the SAME page succeeds".
    private final class FlakyOnceSearcher: OnlineFoodSearching, @unchecked Sendable {
        private let lock = NSLock()
        private var failedPages: Set<Int> = []
        private let pageHandler: (Int) -> OnlineFoodSearchPage

        init(pageHandler: @escaping (Int) -> OnlineFoodSearchPage) {
            self.pageHandler = pageHandler
        }

        func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
            // Page 1 (the initial search) always succeeds immediately — only
            // later pages (`loadMore`) exercise the fail-once behavior.
            guard page > 1 else { return pageHandler(page) }
            lock.lock()
            let alreadyFailedOnce = failedPages.contains(page)
            if !alreadyFailedOnce { failedPages.insert(page) }
            lock.unlock()
            guard alreadyFailedOnce else { throw OnlineFoodSearchError.noNetwork }
            return pageHandler(page)
        }
    }

    // Pagination test 5: a failed next page keeps existing results and stays retryable
    func testFailedLoadMoreKeepsExistingResultsAndStaysRetryable() async {
        let searcher = FlakyOnceSearcher { page in
            page == 1
                ? OnlineFoodSearchPage(candidates: [Self.candidateA], page: 1, hasMore: true)
                : OnlineFoodSearchPage(candidates: [Self.candidateB], page: 2, hasMore: false)
        }
        let controller = OnlineFoodSearchController(searcher: searcher)

        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertEqual(controller.candidates, [Self.candidateA])

        // First load-more attempt (page 2) fails.
        await controller.loadMore { error in error == .noNetwork ? "Keine Internetverbindung." : "" }
        XCTAssertEqual(controller.candidates, [Self.candidateA], "Treffer duerfen bei einem fehlgeschlagenen Nachladen nicht verschwinden")
        XCTAssertEqual(controller.errorMessage, "Keine Internetverbindung.")
        XCTAssertTrue(controller.hasMoreResults, "muss wiederholbar bleiben")

        // Retry of the SAME page (nextPage was never advanced on failure).
        await controller.loadMore { _ in "" }
        XCTAssertEqual(controller.candidates, [Self.candidateA, Self.candidateB])
        XCTAssertNil(controller.errorMessage)
        XCTAssertFalse(controller.hasMoreResults)
    }

    // Pagination test 6: repeated taps never fire a concurrent request or duplicate results
    func testRepeatedLoadMoreTapsDoNotTriggerConcurrentRequestsOrDuplicates() async {
        let page1 = OnlineFoodSearchPage(candidates: [Self.candidateA], page: 1, hasMore: true)
        let page2 = OnlineFoodSearchPage(candidates: [Self.candidateB], page: 2, hasMore: false)
        let spy = SpyOnlineFoodSearcher(pageHandler: { $0 == 1 ? .success(page1) : .success(page2) })
        let controller = OnlineFoodSearchController(searcher: spy)

        await controller.search(query: "milch", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertEqual(spy.callCount, 1)

        // Two "taps" started back-to-back before either has a chance to
        // finish — the guard inside `loadMore` must let only one through.
        async let first: Void = controller.loadMore { _ in "" }
        async let second: Void = controller.loadMore { _ in "" }
        _ = await (first, second)

        XCTAssertEqual(spy.callCount, 2, "genau ein Nachlade-Request darf tatsaechlich rausgehen, der zweite Tap ist ein No-Op")
        XCTAssertEqual(controller.candidates, [Self.candidateA, Self.candidateB])
    }

    /// Returns a `hasMore: true` page on its first call, then a
    /// `hasMore: false` page on every call after — lets ONE controller/
    /// searcher pair drive two successive, differently-shaped searches.
    private final class TwoSearchesSearcher: OnlineFoodSearching, @unchecked Sendable {
        private let lock = NSLock()
        private var callCount = 0

        func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
            lock.lock(); callCount += 1; let isFirstCall = callCount == 1; lock.unlock()
            return isFirstCall
                ? OnlineFoodSearchPage(candidates: [OnlineFoodSearchControllerPaginationTests.candidateA], page: 1, hasMore: true)
                : OnlineFoodSearchPage(candidates: [OnlineFoodSearchControllerPaginationTests.candidateC], page: 1, hasMore: false)
        }
    }

    /// Review AN1-19: the search text changed while the request was still running.
    private final class ResetDuringSearchSearcher: OnlineFoodSearching, @unchecked Sendable {
        var duringSearch: (@MainActor () -> Void)?

        func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
            await duringSearch?()
            return OnlineFoodSearchPage(candidates: [OnlineFoodSearchControllerPaginationTests.candidateA], page: 1, hasMore: true)
        }
    }

    func testResetDuringASearchDiscardsTheLateResult() async {
        let searcher = ResetDuringSearchSearcher()
        let controller = OnlineFoodSearchController(searcher: searcher)
        searcher.duringSearch = { controller.reset() }

        await controller.search(query: "joghurt", locale: Locale(identifier: "de_DE")) { _ in "" }

        XCTAssertTrue(controller.candidates.isEmpty)
        XCTAssertFalse(controller.hasMoreResults)
        XCTAssertFalse(controller.isSearching)
        XCTAssertEqual(controller.lastQuery, "")
    }

    /// Review PR 428: a new search starts while the next page is still loading.
    private final class SearchDuringLoadMoreSearcher: OnlineFoodSearching, @unchecked Sendable {
        var duringLoadMore: (@MainActor () async -> Void)?

        func search(query: String, locale: Locale, page: Int) async throws -> OnlineFoodSearchPage {
            if page > 1 { await duringLoadMore?() }
            return OnlineFoodSearchPage(candidates: [OnlineFoodSearchControllerPaginationTests.candidateA], page: page, hasMore: true)
        }
    }

    func testNewSearchDuringLoadMoreLeavesLoadMoreUsable() async {
        let searcher = SearchDuringLoadMoreSearcher()
        let controller = OnlineFoodSearchController(searcher: searcher)
        searcher.duringLoadMore = {
            await controller.search(query: "zweite", locale: Locale(identifier: "de_DE")) { _ in "" }
        }

        await controller.search(query: "erste", locale: Locale(identifier: "de_DE")) { _ in "" }
        await controller.loadMore { _ in "" }

        XCTAssertEqual(controller.lastQuery, "zweite")
        XCTAssertFalse(controller.isLoadingMore)
    }

    // Pagination test: starting a NEW search on the SAME controller resets
    // its previous page/hasMore state, never carries it into the new search.
    func testNewSearchOnSameControllerResetsPaginationState() async {
        let controller = OnlineFoodSearchController(searcher: TwoSearchesSearcher())

        await controller.search(query: "erste Suche", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertTrue(controller.hasMoreResults)
        XCTAssertEqual(controller.candidates, [Self.candidateA])

        await controller.search(query: "zweite Suche", locale: Locale(identifier: "de_DE")) { _ in "" }
        XCTAssertFalse(controller.hasMoreResults, "eine neue Suche darf das `hasMoreResults` der vorherigen Suche nicht uebernehmen")
        XCTAssertEqual(controller.candidates, [Self.candidateC], "Treffer der vorherigen Suche duerfen nicht mit den neuen vermischt werden")
    }
}
#endif
