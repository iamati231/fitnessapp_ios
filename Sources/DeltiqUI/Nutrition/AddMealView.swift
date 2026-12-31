#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqAI
import DeltiqFoodLookup
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Feldwerte einer
/// `MealDraft.Item`-Position fuer `AddMealView.isDirty` -- `MealDraft.Item`
/// selbst ist nicht `Equatable` (siehe dortige Doku), und Edit-Mode startet
/// mit vorbefuellten Items aus der bestehenden Mahlzeit, die fuer sich allein
/// NICHT dirty machen duerfen (Vergleich gegen `itemsAtOpen`). `internal`
/// statt `private`, damit ein Test (siehe `Tests/DeltiqUITests`) die
/// Capture-Logik per `@testable import` direkt pruefen kann -- gleiches
/// Prinzip wie `ExerciseSnapshot`/`MeasurementFieldSnapshot`.
@available(iOS 17.0, macOS 14.0, *)
struct MealDraftItemFieldsSnapshot: Equatable {
    let catalogID: String?
    let nameSnapshot: String
    let quantity: Double
    let unit: FoodUnit

    static func capture(from items: [MealDraft.Item]) -> [MealDraftItemFieldsSnapshot] {
        items.map {
            MealDraftItemFieldsSnapshot(catalogID: $0.catalogID, nameSnapshot: $0.nameSnapshot, quantity: $0.quantity, unit: $0.unit)
        }
    }
}

/// Erfassungs-Sheet fuer eine neue Mahlzeit. Sammelt Positionen in
/// einem `MealDraft` (reine Vorschau, siehe dortige Doku) und persistiert
/// erst beim expliziten "Speichern"-Tap ueber `MealDraft.save(into:)`.
/// "Abbrechen" verwirft den Draft kommentarlos — kein `save()`-Aufruf, also
/// keine Spur im Context.
@available(iOS 17.0, macOS 14.0, *)
public struct AddMealView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    // Task E (M2 in task-D-review.md): explicit UI locale instead of
    // NutritionAIService's `.current` default, so the availability/language
    // check always follows the language the user actually sees.
    @Environment(\.locale) private var locale

    @StateObject private var draft: MealDraft

    /// Non-nil im Edit-Modus (Task 7) — bestimmt Titel/Button-Labels und
    /// schaltet den Loeschen-Button frei. Das Loeschen der ganzen Mahlzeit
    /// laeuft bewusst NICHT ueber `MealDraft` (das kennt nur den Positions-
    /// Entwurf), sondern direkt via `context.delete(meal)`.
    private let editingMeal: MealEntry?

    @Query(sort: \FoodCatalogEntry.catalogID)
    private var catalogEntries: [FoodCatalogEntry]

    @State private var searchText: String = ""
    @State private var selectedEntry: FoodCatalogEntry?
    @State private var quantity: Double?
    @State private var selectedUnit: FoodUnit = .gram
    @State private var saveErrorMessage: String?
    @State private var showingDeleteConfirm: Bool = false
    @State private var showingDiscardConfirm: Bool = false

    /// Positionen beim Oeffnen -- Vergleichsbasis fuer `isDirty` im
    /// Edit-Mode (Task 7), wo `draft.items` von Anfang an vorbefuellt ist und
    /// deshalb allein NICHT als "etwas zu verlieren" zaehlen darf. New-Mode
    /// startet immer leer. Gleiches Prinzip wie `MeasurementView.fieldsAtOpen`.
    private let itemsAtOpen: [MealDraftItemFieldsSnapshot]

    private let dateAtOpen: Date
    private let mealTypeAtOpen: MealType

    @State private var showingCustomFoodEntry: Bool = false
    @State private var customFoodPrefillName: String = ""
    /// Review AN1-08: eigene und importierte Lebensmittel bearbeiten oder loeschen.
    @State private var editingEntry: FoodCatalogEntry?
    @State private var entryPendingDeletion: FoodCatalogEntry?

    @State private var aiInputText: String = ""
    @State private var isExtracting: Bool = false
    @State private var aiCandidates: [MealDraftCandidate] = []
    @State private var aiErrorMessage: String?

    /// Same
    /// AppStorage key/default Task 3 already declared in
    /// `SettingsDataConnectionsView` — today's behavior (no toggle = no
    /// online action at all) stays exactly as-is when this is `false`.
    @AppStorage("onlineFoodLookupEnabled") private var onlineFoodLookupEnabled: Bool = false
    /// Shared User-Agent for both OpenFoodFacts clients below (search + barcode).
    private static let openFoodFactsUserAgent = "Deltiq/1.0 (support@deltiq.app)"
    @StateObject private var onlineSearch = OnlineFoodSearchController(
        searcher: OpenFoodFactsSearchClient(userAgent: Self.openFoodFactsUserAgent)
    )
    /// Final-review fix (important): `onlineSearch` is ONE shared controller
    /// for both entry points (manual search + any unmatched AI candidate),
    /// so its `candidates`/`errorMessage`/`isSearching` alone can't say WHICH
    /// row started the running/last search. This tracks that, so the
    /// results list/error/spinner render under exactly one row instead of
    /// every unmatched candidate (and the manual section) at once.
    private enum OnlineSearchOrigin: Equatable {
        case manual
        case aiCandidate(MealDraftCandidate)
        /// Barcode-scan result (Task: Ernährungssuche erweitern + Barcode).
        /// Falls into the SAME `else` branch as `.manual` in
        /// `confirmOnlineImport` (plain `selectEntry`, no AI candidate to
        /// remove) — listed as its own case only so results/errors can be
        /// scoped to it like every other origin.
        case barcode
    }
    @State private var onlineSearchOrigin: OnlineSearchOrigin?

    // Task: Ernährungssuche erweitern + Barcode-Scan ergänzen — Barcode
    // lookup reuses `onlineSearch`'s OWN preview/confirm sheet (via
    // `onlineSearch.select`), it just gets there through the camera instead
    // of a text query. Only the network call + scanner state are separate.
    @State private var barcodeLookup = BarcodeLookupController(
        lookup: OpenFoodFactsBarcodeLookupClient(userAgent: Self.openFoodFactsUserAgent)
    )
    @State private var showingBarcodeScanner: Bool = false
    /// UX-Katalog-Erweiterung (Scanner-Einstieg bei deaktiviertem Opt-in,
    /// Spec 2.3): oeffnet die bestehende Einstellungen-Seite statt eines
    /// erfundenen Navigationspfads — gleiche Seite, die auch ueber
    /// Einstellungen > Daten & Verbindungen erreichbar ist.
    @State private var showingDataConnectionsSettings: Bool = false
    @State private var mealItemUndoToast: String?
    @State private var mealItemUndoAction: (() -> Void)?
    @State private var mealItemDeleteTask: Task<Void, Never>?

    /// UX-Katalog-Erweiterung (Spec 2.5): kompakter Kategorie-Filter ueber den
    /// lokalen Katalog, zusaetzlich zum Suchtext — `nil` = kein Filter aktiv.
    @State private var selectedCategory: FoodCategory?
    /// UX-Katalog-Erweiterung (Spec 2.5): begrenzte Anfangsanzeige fuer
    /// Suche/Kategorie-Treffer statt aller Treffer auf einmal — waechst ueber
    /// "Weitere lokale Treffer" statt komplizierter echter Paginierung.
    @State private var localResultsDisplayLimit: Int = AddMealView.localResultsPageSize

    public init(date: Date = Date(), mealType: MealType = MealType.suggested()) {
        _draft = StateObject(wrappedValue: MealDraft(date: date, mealType: mealType))
        self.editingMeal = nil
        self.itemsAtOpen = []
        self.dateAtOpen = date
        self.mealTypeAtOpen = mealType
    }

    public init(editing meal: MealEntry) {
        let newDraft = MealDraft(editing: meal)
        _draft = StateObject(wrappedValue: newDraft)
        self.editingMeal = meal
        self.itemsAtOpen = MealDraftItemFieldsSnapshot.capture(from: newDraft.items)
        self.dateAtOpen = meal.date
        self.mealTypeAtOpen = meal.mealType
    }

    public var body: some View {
        VStack(spacing: 0) {
                DeltiqHeader(
                    eyebrow: String(localized: "tab.nutrition", bundle: .module).uppercased(with: .current),
                    title: String(localized: editingMeal == nil ? "nutrition.addMeal.title" : "nutrition.editMeal.title", bundle: .module),
                    onBack: { isDirty ? (showingDiscardConfirm = true) : dismiss() },
                    actions: [
                        DeltiqHeaderAction(
                            systemImage: "checkmark",
                            isDisabled: (draft.didSaveSuccessfully && !draft.hasPendingCleanup) || draft.items.isEmpty,
                            accessibilityLabel: String(localized: editingMeal == nil ? "nutrition.addMeal.save" : "nutrition.editMeal.save", bundle: .module)
                        ) {
                            saveMeal()
                        }
                    ],
                    isModal: true
                )
                Form {
                    detailsSection
                    aiSection
                    searchSection
                    if !draft.items.isEmpty {
                        itemsSection
                        previewSection
                    }
                    if editingMeal != nil {
                        deleteSection
                    }
                    if let saveErrorMessage {
                        Section {
                            Text(saveErrorMessage)
                                .font(.caption)
                                .foregroundStyle(Color.Deltiq.textSecondary)
                                .listRowBackground(Color.Deltiq.surface)
                        }
                        .listRowSeparatorTint(Color.Deltiq.divider)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let selectedEntry {
                        quantityBottomBar(for: selectedEntry)
                    }
                }
                .scrollContentBackground(.hidden)
                .keyboardDismissToolbar()
                .confirmationDialog(
                    Text("nutrition.addMeal.deleteFood.title", bundle: .module),
                    isPresented: Binding(get: { entryPendingDeletion != nil }, set: { if !$0 { entryPendingDeletion = nil } }),
                    titleVisibility: .visible,
                    presenting: entryPendingDeletion
                ) { entry in
                    Button(role: .destructive) {
                        deleteCatalogEntry(entry)
                    } label: {
                        Text("common.delete", bundle: .module)
                    }
                    Button(role: .cancel) {
                    } label: {
                        Text("common.cancel", bundle: .module)
                    }
                } message: { _ in
                    Text("nutrition.addMeal.deleteFood.message", bundle: .module)
                }
                .sheet(item: $editingEntry) { entry in
                    CustomFoodEntrySheet(
                        editing: entry,
                        onSave: { saved in
                            editingEntry = nil
                            // Einheit und Menge passen vielleicht nicht mehr zu den neuen Werten.
                            if selectedEntry?.catalogID == saved.catalogID {
                                selectEntry(saved)
                            }
                        },
                        onCancel: { editingEntry = nil }
                    )
                }
            }
            .overlay(alignment: .bottom) {
                if let msg = mealItemUndoToast {
                    HStack(spacing: 8) {
                        Text(msg)
                        if let undo = mealItemUndoAction {
                            Button(String(localized: "common.undo", bundle: .module)) { undo() }
                                .bold()
                                .foregroundStyle(Color.deltiqOrangeText)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.3), value: mealItemUndoToast)
            .background(Color.Deltiq.background.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationBarBackButtonHidden(true)
            // Swipe-back in push context — blocked when dirty, enabled when clean.
            // No-op in sheet context (no UINavigationController to attach to).
            .deltiqSwipeBackEnabled(!isDirty)
            .confirmationDialog(
                Text("nutrition.editMeal.deleteConfirm", bundle: .module),
                isPresented: $showingDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button(role: .destructive) {
                    deleteMeal()
                } label: {
                    Text("nutrition.editMeal.delete", bundle: .module)
                }
                Button(role: .cancel) {
                } label: {
                    Text("common.cancel", bundle: .module)
                }
            }
            .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
                dismiss()
            }
            // Interaktives Wegziehen des Sheets ist sonst ein
            // ungesicherter Verlassen-Weg am Discard-Dialog vorbei (gleiches
            // Prinzip wie ExerciseLibraryEditorSheet/NewCustomExerciseSheet).
            // Ohne Entwurfsdaten (`!isDirty`) bleibt es normal moeglich.
            .interactiveDismissDisabled(isDirty)
            // Preview/confirm for a tapped online-search result.
            // `OnlineFoodCandidate` is `Identifiable`, so `.sheet(item:)`
            // both presents it and clears `selectedCandidate` on swipe-to-
            // dismiss — same effect as `onlineSearch.dismissPreview()`.
            .sheet(item: $onlineSearch.selectedCandidate) { candidate in
                OnlineFoodCandidatePreviewSheet(
                    candidate: previewCandidate(candidate),
                    isDrink: knownImport(candidate.id)?.densityGramsPerMl != nil,
                    onConfirm: { confirmOnlineImport($0) },
                    onCancel: { onlineSearch.dismissPreview() },
                    // OFF-01: manueller Weg aus der Vorschau heraus, wenn
                    // die Datenlage fuer einen Import nicht reicht.
                    onCreateManually: { prefill in
                        let origin = onlineSearchOrigin
                        onlineSearch.dismissPreview()
                        onlineSearch.reset()
                        barcodeLookup.reset()
                        onlineSearchOrigin = nil
                        if case .aiCandidate(let pending) = origin {
                            removeAICandidate(pending)
                        }
                        customFoodPrefillName = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
                        showingCustomFoodEntry = true
                    }
                )
            }
            // Manuelles Anlegen — `CustomFoodEntrySheet` persistiert
            // den `FoodCatalogEntry(source: .userCreated)` bereits selbst
            // (siehe `CustomFoodDraft.save`); `onSave` routet ihn nur noch
            // durch denselben `selectEntry` -> `quantityBottomBar`-Pfad.
            .sheet(isPresented: $showingCustomFoodEntry) {
                CustomFoodEntrySheet(
                    prefillName: customFoodPrefillName,
                    onSave: { entry in
                        showingCustomFoodEntry = false
                        selectEntry(entry)
                    },
                    onCancel: {
                        showingCustomFoodEntry = false
                    }
                )
            }
            // Task: Barcode-Scan — `BarcodeScannerSheet` closes itself (via
            // `onCancel`/`onDetect`) before the preview sheet above ever
            // opens, so the two sheets never fight for presentation.
            .sheet(isPresented: $showingBarcodeScanner) {
                BarcodeScannerSheet(
                    onDetect: handleBarcodeDetected,
                    onCancel: { showingBarcodeScanner = false }
                )
            }
            .sheet(isPresented: $showingDataConnectionsSettings) {
                SettingsDataConnectionsView()
            }
            .onChange(of: searchText) { _, text in
                localResultsDisplayLimit = Self.localResultsPageSize
                // Review AN1-19: die Online-Treffer gehoeren zum gesuchten Begriff, nicht zum neuen Text.
                if onlineSearchOrigin == .manual,
                   text.trimmingCharacters(in: .whitespacesAndNewlines) != onlineSearch.lastQuery {
                    onlineSearch.reset()
                    onlineSearchOrigin = nil
                }
            }
            .onChange(of: selectedCategory) { _, _ in
                localResultsDisplayLimit = Self.localResultsPageSize
            }
    }

    // MARK: Sections

    private var detailsSection: some View {
        Section {
            DatePicker(
                String(localized: "summary.date", bundle: .module),
                selection: $draft.date,
                displayedComponents: .date
            )
            .listRowBackground(Color.Deltiq.surface)

            DeltiqSegmentedPicker(
                options: MealType.allCases.map { DeltiqSegmentedOption($0, label: mealTypeLabel($0)) },
                selection: $draft.mealType
            )
            // I4 fix: Task B replaced the labelled Picker with this segmented
            // control, which has no visible label of its own — leaving
            // "nutrition.addMeal.mealTypeLabel" both orphaned (dead_catalog_v3
            // UNUSED) and, for VoiceOver users, this picker's purpose
            // unannounced. Reusing the key as the accessibility label fixes
            // both without changing the visual design Task B intended.
            .accessibilityLabel(String(localized: "nutrition.addMeal.mealTypeLabel", bundle: .module))
            .listRowBackground(Color.Deltiq.surface)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    /// Wichtig fuer die Bestandstests (`OnlineFoodLookupFlowTests`): die hier
    /// INLINE stehende `onlineFoodLookupEnabled`-Pruefung (manuelle
    /// Suchergebnisse) muss im Datei-Text weiterhin VOR jeder anderen
    /// gleichlautenden Pruefung stehen — `barcodeEntryRow`s eigene Pruefung
    /// ist deshalb absichtlich eine SEPARATE, WEITER UNTEN in dieser Datei
    /// definierte Property, obwohl sie visuell weiter oben erscheint.
    private var searchSection: some View {
        Section {
            searchField
                .listRowBackground(Color.Deltiq.surface)

            barcodeEntryRow

            categoryChipsRow
                .listRowBackground(Color.Deltiq.surface)

            if isBrowsingWithoutQuery {
                Text("nutrition.addMeal.popularSection", bundle: .module)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
                ForEach(popularEntries) { entry in
                    catalogRow(entry)
                }
            } else if filteredEntries.isEmpty {
                Text("nutrition.addMeal.noResults", bundle: .module)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)

                // Opt-in-only (Settings > Daten & Verbindungen),
                // default off — with the toggle off this whole branch is
                // gone, today's behavior unchanged. Deliberately its OWN
                // Section row (not nested inside the Text above's row) so
                // `OnlineFoodResultsList` below gets one real Form row per
                // candidate instead of sharing this row's tap target.
                if onlineFoodLookupEnabled {
                    onlineSearchButton
                        .listRowBackground(Color.Deltiq.surface)

                    // I1 fix: only render this search's own results/error
                    // here when THIS (manual) entry point actually started
                    // it — otherwise an AI candidate's active search would
                    // also show up here.
                    if onlineSearchOrigin == .manual {
                        if let message = onlineSearch.errorMessage {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(Color.Deltiq.textSecondary)
                                .listRowBackground(Color.Deltiq.surface)
                        }

                        OnlineFoodResultsList(
                            candidates: onlineSearch.candidates,
                            onSelect: onlineSearch.select,
                            hasMore: onlineSearch.hasMoreResults,
                            isLoadingMore: onlineSearch.isLoadingMore,
                            onLoadMore: { runLoadMore(origin: .manual) }
                        )
                    }
                }
            } else {
                ForEach(filteredEntries.prefix(localResultsDisplayLimit)) { entry in
                    catalogRow(entry)
                }
                if filteredEntries.count > localResultsDisplayLimit {
                    Button {
                        localResultsDisplayLimit += Self.localResultsPageSize
                    } label: {
                        Text("nutrition.addMeal.loadMoreLocal", bundle: .module)
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
            }

            customFoodButton
                .listRowBackground(Color.Deltiq.surface)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    /// Eine Trefferzeile (Beliebt-Liste UND gefilterte lokale Treffer teilen
    /// sich dieselbe Zeilen-Darstellung).
    private func catalogRow(_ entry: FoodCatalogEntry) -> some View {
        Button {
            if selectedEntry?.catalogID == entry.catalogID {
                selectedEntry = nil
                quantity = nil
            } else {
                selectEntry(entry)
            }
        } label: {
            HStack {
                Text(resolvedName(for: entry))
                    .foregroundStyle(Color.primary)
                Spacer()
                if selectedEntry?.catalogID == entry.catalogID {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.deltiqOrangeText)
                }
            }
        }
        .listRowBackground(Color.Deltiq.surface)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if entry.source != .seeded {
                Button(role: .destructive) {
                    entryPendingDeletion = entry
                } label: {
                    Label {
                        Text("common.delete", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                }
                Button {
                    editingEntry = entry
                } label: {
                    Label {
                        Text("common.edit", bundle: .module)
                    } icon: {
                        Image(systemName: "pencil")
                    }
                }
                .tint(Color.deltiqOrangeSwipe)
            }
        }
    }

    /// Same
    /// icon+clear-button+`Color.Deltiq.fill` chrome as
    /// `ExerciseLibraryView.searchField` — duplicated rather than extracted
    /// into a shared component, since that view renders its search field
    /// standalone (outside any List/Form row), while this one lives inside
    /// a `Form` `Section` row; a shared component would need to paper over
    /// that difference for one call site each, more risk than value given
    /// how many other interdependent UI states this file already has.
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.Deltiq.textSecondary)
            TextField(
                String(localized: "nutrition.addMeal.searchPlaceholder", bundle: .module),
                text: $searchText
            )
            .font(.system(size: 15))
            .foregroundStyle(Color.primary)
            .autocorrectionDisabled()
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.Deltiq.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.Deltiq.fill)
        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
    }

    private var onlineSearchButton: some View {
        Button {
            runOnlineSearch(origin: .manual)
        } label: {
            HStack {
                if onlineSearch.isSearching && onlineSearchOrigin == .manual {
                    ProgressView()
                        .controlSize(.small)
                }
                Text("nutrition.addMeal.onlineSearch.action", bundle: .module)
            }
        }
        .disabled(onlineSearch.isSearching)
    }

    /// UX-Katalog-Erweiterung (Spec 2.1/2.2): prominente Aktionskarte direkt
    /// unter dem Suchfeld — vorher ein einfacher Text-Button ganz unten
    /// hinter der lokalen Trefferliste (`barcodeScanButton`, siehe Git-
    /// History). Oeffnet weiterhin denselben `BarcodeScannerSheet`; `reset()`
    /// vorher stellt sicher, dass ein erneuter Scan nach einem Fehler/Erfolg
    /// wieder genau einen Barcode verarbeitet (`BarcodeLookupController
    /// .hasStartedLookup`). Jederzeit sichtbar, auch bei lokalen Treffern
    /// (Spec 2.2 letzter Punkt) — liegt deshalb AUSSERHALB von
    /// `filteredEntries.isEmpty` in `searchSection`.
    ///
    /// Spec 2.3: bei deaktiviertem Online-Opt-in weder Kamera noch
    /// Netzwerkzugriff — stattdessen ein Hinweis mit Link auf die
    /// bestehende Einstellungen-Seite, an DERSELBEN Stelle (nicht
    /// unsichtbar).
    @ViewBuilder
    private var barcodeEntryRow: some View {
        if onlineFoodLookupEnabled {
            Button {
                barcodeLookup.reset()
                onlineSearchOrigin = .barcode
                showingBarcodeScanner = true
            } label: {
                barcodeCardLabel(subtitle: String(localized: "nutrition.barcode.scanSubtitle", bundle: .module), isLookingUp: barcodeLookup.isLookingUp)
            }
            .buttonStyle(.plain)
            .disabled(barcodeLookup.isLookingUp)
            .accessibilityLabel(Text("nutrition.barcode.scanAction", bundle: .module))
            .accessibilityHint(Text("nutrition.barcode.scanSubtitle", bundle: .module))
            .listRowBackground(Color.deltiqOrange.opacity(0.10))

            if onlineSearchOrigin == .barcode, let message = barcodeLookup.errorMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                barcodeCardLabel(subtitle: String(localized: "nutrition.barcode.requiresOptIn", bundle: .module), isLookingUp: false)
                    .opacity(0.6)
                Button {
                    showingDataConnectionsSettings = true
                } label: {
                    Text("nutrition.barcode.openSettings", bundle: .module)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.deltiqOrangeText)
                }
                .buttonStyle(.plain)
            }
            .listRowBackground(Color.Deltiq.fill)
        }
    }

    /// Gemeinsames Label fuer beide `barcodeEntryRow`-Zustaende — grosse
    /// Touch-Flaeche, Icon+Titel+Untertitel (Spec 2.2: "keine winzige
    /// Icon-only-Flaeche"), Dynamic-Type-faehig ueber Standard-`Text`-Fonts.
    private func barcodeCardLabel(subtitle: String, isLookingUp: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "barcode.viewfinder")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(Color.deltiqOnOrange)
                .frame(width: 44, height: 44)
                .background(Color.Deltiq.primaryGradient)
                .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("nutrition.barcode.scanAction", bundle: .module)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Color.primary)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }

            Spacer(minLength: 8)

            if isLookingUp {
                ProgressView()
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.Deltiq.textTertiary)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    /// UX-Katalog-Erweiterung (Spec 2.5): kompakte, horizontal scrollbare
    /// Kategorie-Chips — nutzt `FoodCategory`/dessen vorhandene
    /// Localization-Keys, keine zweite Kategorie-Definition. Ein "Alle"-Chip
    /// macht das Zuruecksetzen eines aktiven Filters eindeutig erkennbar,
    /// statt sich auf verstecktes erneutes Antippen zu verlassen.
    private var categoryChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(nil, label: String(localized: "nutrition.addMeal.category.all", bundle: .module))
                ForEach(FoodCategory.allCases, id: \.self) { category in
                    categoryChip(category, label: categoryLabel(category))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func categoryChip(_ category: FoodCategory?, label: String) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(label)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.deltiqOnOrange : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSelected ? Color.deltiqOrange : Color.Deltiq.fill)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func categoryLabel(_ category: FoodCategory) -> String {
        String(localized: String.LocalizationValue(category.localizationKey), bundle: .module)
    }

    /// Oeffnet `CustomFoodEntrySheet`, vorausgefuellt mit dem
    /// aktuellen Suchtext (leer, falls noch nichts getippt wurde) — kein
    /// Netz, keine KI, kein Opt-in noetig (anders als `onlineSearchButton`
    /// oben, daher auch ausserhalb von dessen `onlineFoodLookupEnabled`-Gate).
    private var customFoodButton: some View {
        Button {
            customFoodPrefillName = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            showingCustomFoodEntry = true
        } label: {
            Text("nutrition.addMeal.customFood.action", bundle: .module)
        }
    }

    /// Task E: lokale KI-gestuetzte Freitext-Erfassung. Bei `.unavailable`
    /// (jede Auspraegung) zeigt die Section NUR einen lokalisierten
    /// Hinweistext mit Verweis auf die Suche darunter — kein Ausblenden,
    /// kein leerer Zustand (Brief-Vorgabe). Die eigentliche Extraktion
    /// liefert NIE einen Naehrwert selbst: jeder Kandidat laeuft ueber
    /// `applyAICandidate` in genau denselben `quantityBottomBar`/`addSelectedEntry`-
    /// Pfad wie eine manuelle Suchauswahl.
    @ViewBuilder
    private var aiSection: some View {
        switch mealTextExtractor.availability() {
        case .available:
            Section {
                ForEach(Array(aiCandidates.enumerated()), id: \.offset) { _, candidate in
                    aiCandidateRow(candidate)
                }

                TextField(
                    String(localized: "nutrition.addMeal.aiDraft.placeholder", bundle: .module),
                    text: $aiInputText,
                    axis: .vertical
                )
                .lineLimit(1...3)
                .listRowBackground(Color.Deltiq.surface)

                Button {
                    runAIExtraction()
                } label: {
                    HStack {
                        if isExtracting {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text("nutrition.addMeal.aiDraft.action", bundle: .module)
                    }
                }
                .disabled(isExtracting || aiInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .listRowBackground(Color.Deltiq.surface)

                if let aiErrorMessage {
                    Text(aiErrorMessage)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .listRowBackground(Color.Deltiq.surface)
                }
            } header: {
                Text("nutrition.addMeal.aiDraft.header", bundle: .module)
            }
            .listRowSeparatorTint(Color.Deltiq.divider)
        default:
            Section {
                Text("nutrition.addMeal.aiDraft.unavailable", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
            }
            .listRowSeparatorTint(Color.Deltiq.divider)
        }
    }

    /// Eine extrahierte Position: eindeutiger Treffer -> ein Button, der sie
    /// wie eine manuelle Suchauswahl in den `quantityBottomBar` uebernimmt;
    /// mehrdeutiger Treffer -> Auswahl-Buttons pro Katalogtreffer (NIE
    /// automatisch der erste); kein Treffer -> Hinweistext + Uebernahme des
    /// Suchtexts in die normale Suche darunter.
    @ViewBuilder
    private func aiCandidateRow(_ candidate: MealDraftCandidate) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(candidate.foodText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)

            if candidate.needsQuantity {
                Text("nutrition.addMeal.aiDraft.needsQuantity", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }

            if candidate.hasNoCatalogMatch {
                Text("nutrition.addMeal.aiDraft.noMatch", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                Button {
                    searchText = candidate.foodText
                    removeAICandidate(candidate)
                } label: {
                    Text("nutrition.addMeal.aiDraft.searchManually", bundle: .module)
                }
                // C1 fix (see the `isAmbiguous` branch below for the full
                // explanation): this button now shares `aiCandidateRow`'s one
                // VStack/Form-row with the Task 5 "Online suchen" button
                // added right below, so each needs its own borderless button
                // style as an independently tappable hit target.
                .buttonStyle(.borderless)

                onlineSearchFallback(for: candidate)

                Button {
                    customFoodPrefillName = candidate.foodText
                    showingCustomFoodEntry = true
                    removeAICandidate(candidate)
                } label: {
                    Text("nutrition.addMeal.customFood.action", bundle: .module)
                }
                .buttonStyle(.borderless)
            } else if candidate.isAmbiguous {
                Text("nutrition.addMeal.aiDraft.ambiguous", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                ForEach(candidate.matches, id: \.catalogID) { match in
                    if let entry = catalogEntries.first(where: { $0.catalogID == match.catalogID }) {
                        Button {
                            applyAICandidate(candidate, entry: entry)
                        } label: {
                            Text(resolvedName(for: entry))
                        }
                        // C1 fix: several default-style Buttons sharing one
                        // VStack inside a single Form row become ONE tap
                        // target in SwiftUI — tapping anywhere in the row runs
                        // every button's action, so only the LAST one's action
                        // actually won regardless of which label was tapped.
                        // `.borderless` (same reasoning as DeltiqSegmentedPicker's
                        // `.plain` in Theme.swift) gives each button its own
                        // real, independently tappable hit target instead of
                        // merging them into the row's single default tap area.
                        .buttonStyle(.borderless)
                    }
                }
                // Bugfix (writing-block.md 7.2, "Online-Suche muss immer als
                // Alternative verfuegbar sein"): previously this entry point
                // only existed in the `hasNoCatalogMatch` branch above — a
                // candidate with SEVERAL local matches (e.g. "Haehnchenbrust"/
                // "Haehnchenkeule" for "Haehnchen") had no way out if NONE of
                // them was the right variant (the ticket's own example:
                // "Haehnchenfluegel" missing from the local catalog). Local
                // search stays tried first (the matches above are still
                // shown); online search only ADDS an escape hatch at the
                // bottom, it never replaces the local list.
                onlineSearchFallback(for: candidate)
            } else if let match = candidate.matches.first,
                      let entry = catalogEntries.first(where: { $0.catalogID == match.catalogID }) {
                Button {
                    applyAICandidate(candidate, entry: entry)
                } label: {
                    Text(String(format: String(localized: "nutrition.addMeal.aiDraft.useSuggestion", bundle: .module), resolvedName(for: entry)))
                }
            }
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    @ViewBuilder
    private func onlineSearchFallback(for candidate: MealDraftCandidate) -> some View {
        if onlineFoodLookupEnabled {
            Button {
                runOnlineSearch(origin: .aiCandidate(candidate), query: candidate.foodText)
            } label: {
                HStack {
                    if onlineSearch.isSearching && onlineSearchOrigin == .aiCandidate(candidate) {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("nutrition.addMeal.onlineSearch.action", bundle: .module)
                }
            }
            .buttonStyle(.borderless)
            .disabled(onlineSearch.isSearching)

            // I1 fix: mit mehreren Kandidaten, die sich diesen EINEN
            // Controller teilen, werden Ergebnisse/Fehler nur unter GENAU
            // diesem Kandidaten gerendert — nie unter jedem Kandidaten, und
            // nie hier, waehrend der manuelle Such-Einstieg der aktive ist.
            if onlineSearchOrigin == .aiCandidate(candidate) {
                if let message = onlineSearch.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }

                OnlineFoodResultsList(
                    candidates: onlineSearch.candidates,
                    onSelect: onlineSearch.select,
                    hasMore: onlineSearch.hasMoreResults,
                    isLoadingMore: onlineSearch.isLoadingMore,
                    onLoadMore: { runLoadMore(origin: .aiCandidate(candidate)) }
                )
            }
        }
    }

    /// "320 kcal · Protein 12 g · KH 40 g · Fett 10 g" mit uebersetzten Kurznamen (Review AN1-22).
    private func macroSummary(_ values: NutrientValues) -> String {
        let protein = String(localized: "nutrition.macro.protein.short", bundle: .module)
        let carbs = String(localized: "nutrition.macro.carbs.short", bundle: .module)
        let fat = String(localized: "nutrition.macro.fat.short", bundle: .module)
        let parts = [
            NutritionDisplay.text(values.kcal, unit: "kcal", decimals: 0),
            "\(protein) \(NutritionDisplay.text(values.proteinG, unit: "g", decimals: 1))",
            "\(carbs) \(NutritionDisplay.text(values.carbsG, unit: "g", decimals: 1))",
            "\(fat) \(NutritionDisplay.text(values.fatG, unit: "g", decimals: 1))"
        ]
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func quantityBottomBar(for entry: FoodCatalogEntry) -> some View {
        let allowedUnits = FoodUnit.allCases.filter { entry.asCatalogItem.supports($0) }
        VStack(alignment: .leading, spacing: 12) {
            // Name des gewaehlten Lebensmittels zur Orientierung — ohne die
            // Trefferliste zu scrollen, sieht man sonst nicht mehr, wofuer
            // man gerade die Menge eintraegt.
            Text(resolvedName(for: entry))
                .font(.headline)
                .foregroundStyle(Color.primary)
                .lineLimit(1)

            HStack {
                Text("nutrition.addMeal.quantityLabel", bundle: .module)
                Spacer()
                TextField(
                    String(localized: "nutrition.addMeal.quantityPlaceholder", bundle: .module),
                    value: $quantity,
                    format: .number
                )
                .decimalKeyboard()
                .multilineTextAlignment(.trailing)
                .fitnessNumberStyle()
                .frame(maxWidth: 100)
            }

            if let q = quantity, q > 0,
               let n = NutritionCalculations.nutrients(for: entry.asCatalogItem, quantity: q, unit: selectedUnit) {
                Text(macroSummary(n))
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .fitnessNumberStyle()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if (quantity ?? 0) > Self.maximumQuantity {
                Text(String(format: String(localized: "nutrition.addMeal.quantityTooLarge", bundle: .module),
                            Self.maximumQuantity.formattedNoDecimals))
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }

            DeltiqSegmentedPicker(
                options: allowedUnits.map { DeltiqSegmentedOption($0, label: unitLabel($0)) },
                selection: $selectedUnit
            )

            Button {
                addSelectedEntry()
            } label: {
                HStack {
                    Spacer()
                    Text("common.add", bundle: .module)
                    Spacer()
                }
                // Audit-Fund (siehe NutritionDayView.mealEntryRow /
                // DashboardView-Nutrition-Tile): ein Spacer()-aufgespanntes
                // HStack ist ausserhalb eines Form/List nicht automatisch
                // hit-testable — ohne explizites .contentShape(Rectangle())
                // reagiert nur die Text-Glyphe selbst auf Taps, nicht die
                // ganze Button-Breite.
                .contentShape(Rectangle())
            }
            // Task B (Deltiq-Designsystem): bewusst BEI .buttonStyle(.borderedProminent)
            // geblieben statt auf .deltiqButtonStyle() zu wechseln. Zwei Anläufe im
            // Geraetetest (TestingBot, iPhone 15/iOS 18) zeigten, dass
            // .buttonStyle(.plain) + .deltiqButtonStyle() die Zeile nur VISUELL
            // vollbreit macht: weder ein nachtraeglich angehaengtes
            // .contentShape(Rectangle()) noch ein frame(maxWidth: .infinity) direkt
            // im Label stellten einen wirklich kantenbeidseitig tappbaren Bereich
            // her — raw-coordinate-Taps links/rechts neben "Add" blieben wirkungslos,
            // nur die Mitte (Text-Glyphe) reagierte. Die hier bereits vorhandene
            // Spacer()+.contentShape(Rectangle())-Loesung ist nachweislich
            // vollbreit tappbar (siehe vorheriger Commit a90939c) — kein Fine-Tuning
            // um des Fine-Tunings willen.
            .buttonStyle(.deltiqProminent)
            .disabled((quantity ?? 0) <= 0 || (quantity ?? 0) > Self.maximumQuantity)
        }
        .deltiqCardStyle()
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(Color.Deltiq.background)
    }

    private var itemsSection: some View {
        Section {
            // NUT-01: Ist der Edit committet, aber der Cleanup offen, zeigt
            // die Positionen-Liste den GESPEICHERTEN Stand (alte + neue) —
            // nicht den Entwurf, der nach einem Retry schon anders aussieht.
            if showsStoredStateInsteadOfDraft {
                // Alte (noch nicht entfernte) Positionen — nur per
                // mitgesicherten Werten, keine Objekt-Referenz.
                ForEach(draft.pendingCleanupSummaries) { stale in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stale.name)
                                .foregroundStyle(Color.primary)
                            Text("\(stale.quantity.truncated(to: 2).formattedTwoDecimals) \(unitLabel(stale.unit))")
                                .font(.caption)
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        }
                        Spacer()
                        Text(NutritionDisplay.text(stale.kcal, unit: "kcal", decimals: 0))
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fitnessNumberStyle()
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
                ForEach(draft.items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // writing-block.md Punkt 6: katalogbasierte Namen
                            // folgen der aktuellen App-Sprache, nicht dem bei
                            // `addItem` eingefrorenen Snapshot.
                            Text(resolvedMealItemName(nameSnapshot: item.nameSnapshot, catalogID: item.catalogID, catalogEntries: catalogEntries))
                                .foregroundStyle(Color.primary)
                            Text("\(item.quantity.truncated(to: 2).formattedTwoDecimals) \(unitLabel(item.unit))")
                                .font(.caption)
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        }
                        Spacer()
                        Text(NutritionDisplay.text(item.nutrients.kcal, unit: "kcal", decimals: 0))
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fitnessNumberStyle()
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
                Text("nutrition.addMeal.saveFailed.cleanupMessage", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
            } else {
            ForEach(draft.items) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(resolvedMealItemName(nameSnapshot: item.nameSnapshot, catalogID: item.catalogID, catalogEntries: catalogEntries))
                            .foregroundStyle(Color.primary)
                        Text("\(item.quantity.truncated(to: 2).formattedTwoDecimals) \(unitLabel(item.unit))")
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                    Spacer()
                    // OFF-01: ein unbekannter Naehrwert darf nicht als 0 in
                    // der Positionszeile erscheinen.
                    Text(NutritionDisplay.text(item.nutrients.kcal, unit: "kcal", decimals: 0))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .fitnessNumberStyle()
                }
                .listRowBackground(Color.Deltiq.surface)
            }
            .onDelete { offsets in
                let removed = offsets.map { draft.items[$0] }
                for item in removed { draft.removeItem(id: item.id) }

                mealItemDeleteTask?.cancel()
                mealItemUndoAction = {
                    mealItemDeleteTask?.cancel()
                    mealItemDeleteTask = nil
                    for item in removed {
                        draft.addItem(catalogID: item.catalogID, nameSnapshot: item.nameSnapshot,
                                      quantity: item.quantity, unit: item.unit, nutrients: item.nutrients)
                    }
                    mealItemUndoAction = nil
                    mealItemUndoToast = nil
                }
                withAnimation(.easeInOut(duration: 0.3)) {
                    mealItemUndoToast = String(localized: "nutrition.addMeal.item.deleted", bundle: .module)
                }
                mealItemDeleteTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: 0.3)) { mealItemUndoToast = nil }
                    mealItemUndoAction = nil
                    mealItemDeleteTask = nil
                }
            }
            }
        } header: {
            Text("nutrition.addMeal.positionsSection", bundle: .module)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    private var previewSection: some View {
        // Rein lesend ueber draft.totalPreview — siehe MealDraft-Doku: es
        // gibt keinen Code-Pfad von hier zu SwiftData.
        let total = draft.totalPreview
        return Section {
            previewRow(String(localized: "nutrition.goals.calorie.label", bundle: .module), value: total.kcal)
            previewRow(String(localized: "nutrition.goals.protein.label", bundle: .module), value: total.proteinG)
            previewRow(String(localized: "nutrition.goals.carbs.label", bundle: .module), value: total.carbsG)
            previewRow(String(localized: "nutrition.goals.fat.label", bundle: .module), value: total.fatG)
            // OFF-01: sagt an der Vorschau, dass mindestens eine Position
            // einen unbekannten Wert enthaelt (die Summe ist dann „-").
            if total.partiallyKnown {
                Text("nutrition.day.total.incomplete", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
            }
        } header: {
            Text("nutrition.addMeal.previewSection", bundle: .module)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    private func previewRow(_ label: String, value: KnownValue) -> some View {
        HStack {
            Text(label).foregroundStyle(Color.primary)
            Spacer()
            Text(NutritionDisplay.text(value))
                .foregroundStyle(Color.Deltiq.textSecondary)
                .fitnessNumberStyle()
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    /// Als Toolbar-Icon+Text-`Label` kollabierte
    /// dieser Button auf echten Geraeten still auf reines Icon (iOS
    /// komprimiert ein `.destructiveAction`-Toolbar-Item neben
    /// `.confirmationAction`, wenn der Platz knapp wird) — die Global-
    /// Constraint-Vorgabe "sichtbar textbeschriftete Controls" war dadurch
    /// faktisch nicht erfuellt. Als eigene Formular-Zeile (gleiches Muster
    /// wie `SettingsView.dangerZoneSection`) kann iOS den Text nicht mehr
    /// wegkuerzen.
    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                HStack {
                    Spacer()
                    Label {
                        Text("nutrition.editMeal.delete", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                    Spacer()
                }
            }
            .listRowBackground(Color.Deltiq.surface)
        }
    }

    // MARK: Derived

    /// Muss ALLE
    /// Entwurfs-Quellen erfassen, nicht nur eine -- geprueft gegen den
    /// aktuellen Stand der Datei (Task 6/7/Online-Food-Lookup haben seitdem
    /// mehrere unabhaengige Entwurfs-Pfade hinzugefuegt):
    ///   * `draft.items` -- bereits per "Add" uebernommene Positionen,
    ///     verglichen gegen `itemsAtOpen` (Edit-Mode startet vorbefuellt).
    ///   * `selectedEntry`/`quantity` -- ein in der `quantityBottomBar`
    ///     angewaehlter Katalog-Eintrag mit (optional) eingetippter Menge,
    ///     der noch NICHT per "Add" in `draft.items` uebernommen wurde. Jeder
    ///     Eintrittspunkt (manuelle Suche, KI-Kandidat, Online-Import) landet
    ///     ueber `selectEntry`/`applyAICandidate` hier, ein einziger Check
    ///     deckt also alle drei ab.
    ///   * `aiInputText` -- getippter, noch nicht extrahierter KI-Freitext.
    ///   * `aiCandidates` -- bereits extrahierte, aber noch nicht uebernommene
    ///     KI-Kandidaten (Mehrdeutigkeits-Auswahl/Mengen-Rueckfrage offen).
    ///   * `draft.date`/`draft.mealType` -- Fix-Runde 1 (Befund 2): beide
    ///     werden von `MealDraft.save()` im Edit-Mode tatsaechlich
    ///     mitpersistiert (siehe dortige Doku), fehlten hier aber bisher --
    ///     ein Verschieben auf einen anderen Tag/Mahlzeittyp zaehlte dadurch
    ///     nicht als Aenderung und ging beim Abbrechen kommentarlos verloren.
    /// `searchText` (reiner Filter, kein Eingabe-Risiko), die aktiven
    /// Online-Suchergebnisse selbst sowie `showingCustomFoodEntry`/
    /// `onlineSearch.selectedCandidate` zaehlen bewusst NICHT: Letztere sind
    /// je ihr eigenes modales Sheet mit eigenem Save/Cancel -- waehrend eines
    /// davon offen ist, ist dieser Screen's eigener Cancel-Button ohnehin
    /// nicht erreichbar, und ein erfolgreicher Import/Uebernahme landet
    /// bereits ueber `selectEntry`/`applyAICandidate` in `selectedEntry`.
    private var isDirty: Bool {
        MealDraftItemFieldsSnapshot.capture(from: draft.items) != itemsAtOpen
            || selectedEntry != nil
            || quantity != nil
            || !aiInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !aiCandidates.isEmpty
            || draft.date != dateAtOpen
            || draft.mealType != mealTypeAtOpen
    }

    /// NUT-01: `true`, solange der Edit committet ist, aber die alten
    /// Positionen noch im Store stehen — die Ansicht zeigt den gespeicherten
    /// Stand (alte + neue) und erklaert das.
    private var showsStoredStateInsteadOfDraft: Bool {
        editingMeal != nil && draft.hasPendingCleanup
    }

    /// Spec 2.4: stabile, bereits vorhandene Katalog-IDs fuer die
    /// "Beliebt"-Schnellauswahl — keine erfundene Nutzungs-Historie/
    /// Persistenzschicht, eine feste, deterministische Auswahl stattdessen.
    private static let popularCatalogIDs: [String] = [
        "chicken_breast_cooked", "egg_whole_cooked", "banana", "oats",
        "rice_white_cooked", "yogurt_greek", "apple", "bread_wheat"
    ]

    private static let localResultsPageSize = 30
    /// Gramm, Milliliter oder Stueck je Eintrag; schuetzt vor Tippfehlern und Riesensummen (Review AN1-24).
    private static let maximumQuantity = 10_000.0

    private var popularEntries: [FoodCatalogEntry] {
        Self.popularCatalogIDs.compactMap { id in catalogEntries.first { $0.catalogID == id } }
    }

    private var isBrowsingWithoutQuery: Bool {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedCategory == nil
    }

    private var filteredEntries: [FoodCatalogEntry] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        var items = catalogEntries
        if let selectedCategory {
            items = items.filter { $0.category == selectedCategory }
        }
        guard !trimmed.isEmpty else { return items }
        // Findet auch ohne Umlaute und Sonderzeichen: „hahnchen“ → „Hähnchen“, „sut“ → „Süt“ (Review AN1-18).
        return items.filter { resolvedName(for: $0).localizedStandardContains(trimmed) }
    }

    private var mealTextExtractor: MealTextExtractor {
        MealTextExtractor(service: NutritionAIService(locale: locale))
    }

    // MARK: Actions

    private func selectEntry(_ entry: FoodCatalogEntry) {
        selectedEntry = entry
        quantity = nil
        // Gramm ist laut FoodCatalogItem.supports(_:) IMMER erlaubt — ein
        // sicherer Default, egal welche Einheiten das Item sonst unterstuetzt.
        selectedUnit = .gram
    }

    private func addSelectedEntry() {
        guard let entry = selectedEntry,
              let quantity, quantity > 0, quantity <= Self.maximumQuantity,
              let nutrients = NutritionCalculations.nutrients(for: entry.asCatalogItem, quantity: quantity, unit: selectedUnit)
        else { return }

        // Resolution lebt bewusst HIER in der UI: nur DeltiqUI hat
        // Zugriff auf Bundle.module/die xcstrings (siehe Task-6-Brief) — der
        // aufgeloeste String wird als Snapshot eingefroren, nicht der Key.
        let name = resolvedName(for: entry)
        draft.addItem(catalogID: entry.catalogID, nameSnapshot: name, quantity: quantity, unit: selectedUnit, nutrients: nutrients)

        selectedEntry = nil
        self.quantity = nil
        selectedUnit = .gram
        searchText = ""
    }

    /// Startet die Freitext-Extraktion. Die KI erzeugt NIE einen Naehrwert
    /// selbst und schreibt NIE direkt in `draft` — das Ergebnis landet nur in
    /// `aiCandidates`, von dort ausschliesslich ueber `applyAICandidate` (also
    /// denselben `quantityBottomBar`/`addSelectedEntry`-Pfad wie eine manuelle
    /// Auswahl) in den Entwurf.
    private func runAIExtraction() {
        guard !isExtracting else { return }
        let text = aiInputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        isExtracting = true
        aiErrorMessage = nil
        let extractor = mealTextExtractor
        let catalog = catalogEntries.map { MealTextCatalogEntry(catalogID: $0.catalogID, name: resolvedName(for: $0)) }

        Task { @MainActor in
            defer { isExtracting = false }
            do {
                aiCandidates = try await extractor.extractCandidates(from: text, catalog: catalog)
                aiInputText = ""
            } catch {
                // Privacy: never log `text`/the model response anywhere here.
                aiErrorMessage = String(localized: "nutrition.addMeal.aiDraft.error", bundle: .module)
            }
        }
    }

    /// Uebernimmt einen KI-Kandidaten in exakt denselben Zustand, den eine
    /// manuelle Suchauswahl (`selectEntry`) erzeugt — der Nutzer sieht/bestaetigt
    /// Menge und Einheit im bestehenden `quantityBottomBar`, bevor "Add"
    /// tatsaechlich in `draft` schreibt. Fehlt die Menge, bleibt `quantity`
    /// bewusst `nil` (Rueckfrage via `quantityBottomBar`s leeres Feld +
    /// deaktiviertem Add-Button), statt still einen Default zu setzen.
    private func applyAICandidate(_ candidate: MealDraftCandidate, entry: FoodCatalogEntry) {
        selectedEntry = entry
        let allowedUnits = FoodUnit.allCases.filter { entry.asCatalogItem.supports($0) }
        let mappedUnit = candidate.unit.flatMap { FoodUnit(rawValue: $0.rawValue) }
        let validUnit = mappedUnit.flatMap { allowedUnits.contains($0) ? $0 : nil }
        selectedUnit = validUnit ?? .gram
        // I3 fix: an unknown/invalid unit means the extracted quantity can't be
        // trusted for THIS food (e.g. "2 Eier" with unit "piece" invalid for a
        // gram-only entry would otherwise silently become "2 g"). Drop the
        // quantity too so the existing "needs quantity" follow-up (empty field,
        // disabled Add button) kicks in instead of a silently wrong number.
        quantity = validUnit != nil ? candidate.quantity : nil
        removeAICandidate(candidate)
    }

    private func removeAICandidate(_ candidate: MealDraftCandidate) {
        guard let index = aiCandidates.firstIndex(of: candidate) else { return }
        aiCandidates.remove(at: index)
    }

    /// Task 4/5: searches Open Food Facts for `rawQuery`, or (Task 4's
    /// original call site, `onlineSearchButton`) the CURRENT manual search
    /// text when `rawQuery` is omitted. Task 5's AI-candidate entry point
    /// passes the candidate's `foodText` instead — same function, no
    /// duplicated flow logic. `OnlineFoodSearchController.search` already
    /// no-ops on a double tap while one request is in flight, and clears its
    /// own `candidates`/`errorMessage` at the start of every call, so a new
    /// search from either entry point can never show the OTHER entry
    /// point's stale results.
    ///
    /// Final-review fix (important): `origin` records WHICH row started this
    /// search, so the shared `onlineSearch` state only ever renders under
    /// that one row (see `searchSection`/`aiCandidateRow`).
    private func runOnlineSearch(origin: OnlineSearchOrigin, query rawQuery: String? = nil) {
        let query = (rawQuery ?? searchText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        onlineSearchOrigin = origin
        Task { @MainActor in
            await onlineSearch.search(query: query, locale: locale, errorText: onlineSearchErrorText)
        }
    }

    private func onlineSearchErrorText(_ error: OnlineFoodSearchError) -> String {
        switch error {
        case .noNetwork:
            return String(localized: "nutrition.addMeal.onlineSearch.noNetwork", bundle: .module)
        case .noResults:
            return String(localized: "nutrition.addMeal.onlineSearch.noResults", bundle: .module)
        case .rateLimited, .invalidResponse:
            return String(localized: "nutrition.addMeal.onlineSearch.error", bundle: .module)
        }
    }

    /// Pagination: "load more" for whichever row (`origin`) currently owns
    /// `onlineSearch`'s shared state — same reuse principle as
    /// `runOnlineSearch`, no duplicated flow logic per entry point.
    private func runLoadMore(origin: OnlineSearchOrigin) {
        guard onlineSearchOrigin == origin else { return }
        Task { @MainActor in
            await onlineSearch.loadMore(errorText: onlineSearchErrorText)
        }
    }

    /// Barcode-scan result handler: closes the scanner, then runs the SAME
    /// Open-Food-Facts product lookup `barcodeEntryRow` started, routed
    /// through `BarcodeLookupController`'s own double-processing guard.
    private func handleBarcodeDetected(_ barcode: String) {
        showingBarcodeScanner = false
        // Review AN1-08: schon importiert, dann den gespeicherten Eintrag nehmen statt neu online zu suchen.
        if let known = knownImport(barcode) {
            onlineSearchOrigin = nil
            selectEntry(known)
            return
        }
        Task { @MainActor in
            await barcodeLookup.process(barcode: barcode, errorText: barcodeErrorText)
            // Final-review-fix I1's principle applied here too: `select`
            // routes into the SAME preview/confirm sheet as a text-search
            // tap, so a barcode hit never bypasses the explicit confirm step.
            if let candidate = barcodeLookup.foundCandidate {
                onlineSearch.select(candidate)
            }
        }
    }

    private func barcodeErrorText(_ error: OnlineFoodSearchError) -> String {
        switch error {
        case .noNetwork:
            return String(localized: "nutrition.addMeal.onlineSearch.noNetwork", bundle: .module)
        case .noResults:
            return String(localized: "nutrition.barcode.notFound", bundle: .module)
        case .rateLimited, .invalidResponse:
            return String(localized: "nutrition.addMeal.onlineSearch.error", bundle: .module)
        }
    }

    /// Confirm in `OnlineFoodCandidatePreviewSheet`: creates exactly ONE
    /// `FoodCatalogEntry` (`source == .onlineImported`) and routes it into
    /// the SAME `selectEntry`/`applyAICandidate` -> `quantityBottomBar` ->
    /// `addSelectedEntry` -> `draft.addItem` path a manual/AI catalog pick
    /// already uses — no new persistence logic.
    ///
    /// Final-review fix (important): when this import originated from an
    /// unmatched AI candidate (`onlineSearchOrigin == .aiCandidate`), it must
    /// be removed from `aiCandidates` on success — same as its sibling
    /// "manuell suchen"/"eigenes Lebensmittel anlegen" buttons already do —
    /// and its extracted quantity/unit must carry over instead of being
    /// dropped to `nil`, exactly like `applyAICandidate` already does for a
    /// normal catalog match. Reusing `applyAICandidate` itself (instead of
    /// duplicating that carry-over logic here) guarantees both.
    /// OFF-01: Fehlende Naehrwerte werden als `nil` (unbekannt) gespeichert —
    /// `FoodCatalogEntry`/`MealItem` unterscheiden das ueber eine additive
    /// Bitzmaske. Es gibt hier bewusst KEIN `?? 0`.
    private func confirmOnlineImport(_ values: OnlineFoodImportValues) {
        let productCode = onlineSearch.selectedCandidate.flatMap { ProductCode.normalized($0.id) }
        let entry = importedEntry(for: values, productCode: productCode)
        let origin = onlineSearchOrigin
        onlineSearch.dismissPreview()
        onlineSearch.reset()
        barcodeLookup.reset()
        onlineSearchOrigin = nil

        if case .aiCandidate(let candidate) = origin {
            applyAICandidate(candidate, entry: entry)
        } else {
            selectEntry(entry)
        }
    }

    /// Review AN1-08: der schon importierte Eintrag mit demselben Strichcode.
    private func knownImport(_ rawCode: String) -> FoodCatalogEntry? {
        guard let code = ProductCode.normalized(rawCode) else { return nil }
        return catalogEntries.first { $0.productCode == code }
    }

    /// Ist der Artikel schon gespeichert, zeigt die Vorschau die gespeicherten (vielleicht korrigierten)
    /// Werte, damit ein erneuter Import sie nicht unbemerkt ueberschreibt (Review AN1-08).
    private func previewCandidate(_ candidate: OnlineFoodCandidate) -> OnlineFoodCandidate {
        guard let known = knownImport(candidate.id) else { return candidate }
        let nutrients = known.nutrientsPer100g
        return OnlineFoodCandidate(
            id: candidate.id, name: known.displayName ?? candidate.name, brand: candidate.brand,
            kcalPer100g: nutrients.kcal.value, proteinPer100g: nutrients.proteinG.value,
            carbsPer100g: nutrients.carbsG.value, fatPer100g: nutrients.fatG.value,
            sugarPer100g: candidate.sugarPer100g
        )
    }

    /// Review AN1-08: derselbe Artikel (Strichcode) wird nicht noch einmal angelegt, sondern mit
    /// den gerade bestaetigten Werten aktualisiert.
    private func importedEntry(for values: OnlineFoodImportValues, productCode: String?) -> FoodCatalogEntry {
        if let productCode, let known = knownImport(productCode) {
            known.update(
                displayName: values.name,
                nutrients: NutrientValues(kcal: values.kcalPer100g, proteinG: values.proteinPer100g,
                                          carbsG: values.carbsPer100g, fatG: values.fatPer100g),
                pieceWeightGrams: known.pieceWeightGrams,
                // Der Schalter der Vorschau zeigt den gespeicherten Stand und entscheidet; eine selbst
                // eingetragene Dichte bleibt erhalten.
                densityGramsPerMl: values.isDrink ? (known.densityGramsPerMl ?? values.densityGramsPerMl) : nil
            )
            return known
        }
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
        entry.productCode = productCode
        modelContext.insert(entry)
        return entry
    }

    private func saveMeal() {
        let result = draft.save(into: modelContext)
        // Unconditional, not just on `.success`: the edit path's
        // `MealDraftItemCleanupError` failure (see `MealDraft.save` doc)
        // already committed the date/type change + new positions BEFORE the
        // old-items cleanup itself failed — today's macro totals changed
        // either way. An extra reload on the few truly no-op failures
        // (`.noItems`/`.originalMealMissing`, nothing was ever saved) just
        // re-asks the widget to recompute the same numbers — harmless.
        reloadMacroWidget()
        switch result {
        case .success:
            dismiss()
        case .failure(let error):
            // NUT-01: Der Edit selbst (Datum/Typ + Positionen) IST gespeichert,
            // nur das Entfernen der alten Positionen ist gescheitert — dann
            // nicht „nichts geändert" behaupten, sondern den gespeicherten
            // Stand benennen (eigener Hinweis-Key). Das Sheet bleibt offen,
            // weil `draft.save()` beim nächsten Tap erneut aufräumt
            // (`finishPendingCleanup`), statt Positionen zu duplizieren.
            saveErrorMessage = error is MealDraftItemCleanupError
                ? String(localized: "nutrition.addMeal.saveFailed.cleanupMessage", bundle: .module)
                : String(localized: "nutrition.addMeal.saveFailed.message", bundle: .module)
            // Ein erneuter Tap ist nach dem Fehler wieder möglich: der Button
            // war per `didSaveSuccessfully` deaktiviert, das ist für den
            // Cleanup-Retry nicht sinnvoll.
            draft.enableRetryAfterFailedCleanup()
        }
    }

    /// Review AN1-08: schon eingetragene Mahlzeiten behalten ihre Werte (eigener Snapshot).
    private func deleteCatalogEntry(_ entry: FoodCatalogEntry) {
        if selectedEntry?.catalogID == entry.catalogID {
            selectedEntry = nil
            quantity = nil
        }
        modelContext.delete(entry)
        do {
            try modelContext.save()
        } catch {
            saveErrorMessage = String(localized: "nutrition.addMeal.saveFailed.message", bundle: .module)
        }
    }

    /// Loescht die GESAMTE Mahlzeit (Task 7) — bewusst NICHT ueber
    /// `MealDraft`, das kennt nur den Positions-Entwurf. `MealEntry.items`
    /// hat die Cascade-Delete-Rule (siehe dortige Doku), `context.delete`
    /// reisst alle `MealItem`s also automatisch mit.
    private func deleteMeal() {
        guard let editingMeal else { return }
        // NUT-01: Offener Cleanup haette nach dem Loeschen nichts mehr zu
        // adressieren — die Positionen gehen per Cascade mit.
        draft.clearPendingCleanupAfterDelete()
        modelContext.delete(editingMeal)
        do {
            try modelContext.save()
            // Geloeschte Mahlzeit kann zu den heutigen Makro-Summen gehoert
            // haben — gleiche "nur bei bestaetigtem Save"-Disziplin wie
            // `WaterTrackerView.addEntry`/`.delete`.
            reloadMacroWidget()
            dismiss()
        } catch {
            saveErrorMessage = String(localized: "nutrition.addMeal.saveFailed.message", bundle: .module)
        }
    }

    /// Stoesst den Timeline-Refresh des Home-Screen-Makro-Widgets an, damit
    /// Ring/Balken sofort den neuen Stand zeigen — gleiches Prinzip wie
    /// `WaterTrackerView.reloadWaterWidget`. Umgekehrt (kein Intent auf
    /// diesem Widget, siehe `MacroProgressWidget`s Typ-Doku) gibt es keinen
    /// Rueckweg zu beachten.
    private func reloadMacroWidget() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.macroWidgetKind)
        #endif
    }

    // MARK: Localization helpers

    private func mealTypeLabel(_ type: MealType) -> String {
        String(localized: String.LocalizationValue(type.localizationKey), bundle: .module)
    }

    private func unitLocalizationKey(_ unit: FoodUnit) -> String {
        switch unit {
        case .gram: return "nutrition.unit.gram.label"
        case .piece: return "nutrition.unit.piece.label"
        case .milliliter: return "nutrition.unit.milliliter.label"
        }
    }

    private func unitLabel(_ unit: FoodUnit) -> String {
        String(localized: String.LocalizationValue(unitLocalizationKey(unit)), bundle: .module)
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview {
    let container = try! ModelContainer(
        for: Schema(AppSchema.types),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    FoodCatalogSeeder.seedIfNeeded(in: container.mainContext)
    return AddMealView()
        .modelContainer(container)
}
#endif
#endif
