#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Observation
import DeltiqCore
import DeltiqData

public enum CustomFoodDraftError: Error, Equatable {
    /// `isValid` war `false` (Name leer oder ein Pflicht-Makro fehlt/negativ)
    /// — Save-Button-seitig durch `.disabled(!draft.isValid)` abgefangen,
    /// dieser Fall ist nur die Code-seitige Absicherung desselben Gates.
    case invalidInput
}

/// Manuelles
/// Anlegen eines eigenen Lebensmittels, UNABHAENGIG von Netz/KI (keine
/// `OnlineFoodSearchController`-Abhaengigkeit). Gleiches Doppeltap-Schutz-
/// und Rueckbau-Muster wie `MealDraft.save()`: `didSaveSuccessfully` macht
/// jeden weiteren `save()`-Aufruf zu einem Context-freien No-Op (liefert den
/// bereits gespeicherten Eintrag erneut), ein fehlgeschlagener erster
/// Versuch raeumt den frisch eingefuegten, nie persistierten Eintrag wieder
/// auf und laesst Name/Makros fuer einen erneuten Versuch unveraendert
/// stehen (kein Datenverlust, kein falsches Erfolgs-Feedback).
@available(iOS 17.0, macOS 14.0, *)
@Observable
@MainActor
public final class CustomFoodDraft {
    public var name: String
    public var kcalPer100g: Double?
    public var proteinPer100g: Double?
    public var carbsPer100g: Double?
    public var fatPer100g: Double?
    /// Optional — bleibt bei `nil` unangetastet. `FoodCatalogItem.supports(_:)`
    /// liest direkt `pieceWeightGrams != nil`/`densityGramsPerMl != nil`, der
    /// spaetere Mengen-Picker (`AddMealView.quantityBottomBar`) bietet ohne
    /// diese Werte also automatisch NUR Gramm an — keine eigene Logik hier
    /// noetig, siehe `NutritionCalculations.supports(_:)`.
    public var pieceWeightGrams: Double?
    public var densityGramsPerMl: Double?
    public private(set) var didSaveSuccessfully: Bool = false
    private var savedEntry: FoodCatalogEntry?
    /// Review AN1-08: gesetzt, wenn ein vorhandener Eintrag bearbeitet wird.
    private var editedEntry: FoodCatalogEntry?

    public init(name: String = "") {
        self.name = name
    }

    public init(editing entry: FoodCatalogEntry) {
        let nutrients = entry.nutrientsPer100g
        self.name = entry.displayName ?? ""
        self.kcalPer100g = nutrients.kcal.value
        self.proteinPer100g = nutrients.proteinG.value
        self.carbsPer100g = nutrients.carbsG.value
        self.fatPer100g = nutrients.fatG.value
        self.pieceWeightGrams = entry.pieceWeightGrams
        self.densityGramsPerMl = entry.densityGramsPerMl
        self.editedEntry = entry
    }

    /// Alle 4 Pflicht-Makros muessen gesetzt UND `>= 0` sein (kein negativer
    /// Wert), der Name darf nicht leer/nur-Whitespace sein. Spiegelt sich
    /// 1:1 im Save-Button-`.disabled` von `CustomFoodEntrySheet`.
    public var isValid: Bool {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let macros = [kcalPer100g, proteinPer100g, carbsPer100g, fatPer100g]
        // OFF-01: ein importierter Eintrag darf unbekannte Werte behalten, einer muss bekannt sein.
        if editedEntry?.source == .onlineImported {
            return macros.allSatisfy { ($0 ?? 0) >= 0 } && macros.contains { $0 != nil }
        }
        return macros.allSatisfy { ($0 ?? -1) >= 0 }
    }

    @discardableResult
    public func save(
        into context: ModelContext,
        persist: (ModelContext) throws -> Void = { try $0.save() }
    ) -> Result<FoodCatalogEntry, Error> {
        if didSaveSuccessfully, let savedEntry {
            return .success(savedEntry)
        }
        if let editedEntry {
            return saveChanges(to: editedEntry, in: context, persist: persist)
        }
        guard isValid,
              let kcal = kcalPer100g, let protein = proteinPer100g,
              let carbs = carbsPer100g, let fat = fatPer100g
        else {
            return .failure(CustomFoodDraftError.invalidInput)
        }

        let entry = FoodCatalogEntry(
            displayName: name.trimmingCharacters(in: .whitespacesAndNewlines),
            source: .userCreated,
            category: .other,
            kcalPer100g: kcal,
            proteinPer100g: protein,
            carbsPer100g: carbs,
            fatPer100g: fat,
            pieceWeightGrams: pieceWeightGrams,
            densityGramsPerMl: densityGramsPerMl
        )
        context.insert(entry)
        do {
            try persist(context)
            didSaveSuccessfully = true
            savedEntry = entry
            return .success(entry)
        } catch {
            // Rueckbau: der frisch eingefuegte, nie persistierte Eintrag darf
            // nicht im Context haengen bleiben (gleiche Begruendung wie
            // MealDraft.save()'s Neuanlage-Fehlerpfad).
            context.delete(entry)
            return .failure(error)
        }
    }

    private func saveChanges(
        to entry: FoodCatalogEntry,
        in context: ModelContext,
        persist: (ModelContext) throws -> Void
    ) -> Result<FoodCatalogEntry, Error> {
        guard isValid else { return .failure(CustomFoodDraftError.invalidInput) }
        let oldName = entry.displayName ?? ""
        let oldNutrients = entry.nutrientsPer100g
        let oldPieceWeight = entry.pieceWeightGrams
        let oldDensity = entry.densityGramsPerMl
        entry.update(
            displayName: name.trimmingCharacters(in: .whitespacesAndNewlines),
            nutrients: NutrientValues(kcal: kcalPer100g, proteinG: proteinPer100g, carbsG: carbsPer100g, fatG: fatPer100g),
            pieceWeightGrams: pieceWeightGrams,
            densityGramsPerMl: densityGramsPerMl
        )
        do {
            try persist(context)
            didSaveSuccessfully = true
            savedEntry = entry
            return .success(entry)
        } catch {
            entry.update(displayName: oldName, nutrients: oldNutrients, pieceWeightGrams: oldPieceWeight, densityGramsPerMl: oldDensity)
            return .failure(error)
        }
    }
}

/// Eigenstaendiges Sheet (gleiches Form+NavigationStack-Muster wie
/// `OnlineFoodCandidatePreviewSheet`), aber ohne jede Online-/KI-Abhaengigkeit
/// — reine manuelle Erfassung. `onSave` liefert den bereits in den
/// `ModelContext` eingefuegten und gespeicherten `FoodCatalogEntry`; der
/// Aufrufer (`AddMealView`) routet ihn durch denselben `selectEntry` ->
/// `quantityBottomBar` -> `addSelectedEntry`-Pfad wie jede andere Auswahl.
@available(iOS 17.0, macOS 14.0, *)
struct CustomFoodEntrySheet: View {
    @Environment(\.modelContext) private var modelContext
    let onSave: (FoodCatalogEntry) -> Void
    let onCancel: () -> Void

    @State private var draft: CustomFoodDraft
    // Doppeltap-Schutz auf UI-Ebene (zusaetzlich zu `draft.didSaveSuccessfully`
    // selbst): deaktiviert den Save-Button SOFORT beim ersten Tap, noch bevor
    // `draft.save` ueberhaupt zurueckkehrt.
    @State private var isSaving: Bool = false
    @State private var saveErrorMessage: String?
    @State private var showingDiscardConfirm = false

    private let initialName: String
    private let initialValues: [Double?]
    private let titleKey: String.LocalizationValue

    init(prefillName: String, onSave: @escaping (FoodCatalogEntry) -> Void, onCancel: @escaping () -> Void) {
        _draft = State(wrappedValue: CustomFoodDraft(name: prefillName))
        self.initialName = prefillName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialValues = [nil, nil, nil, nil, nil, nil]
        self.titleKey = "nutrition.customFood.title"
        self.onSave = onSave
        self.onCancel = onCancel
    }

    /// Review AN1-08: ein eigenes oder importiertes Lebensmittel bearbeiten.
    init(editing entry: FoodCatalogEntry, onSave: @escaping (FoodCatalogEntry) -> Void, onCancel: @escaping () -> Void) {
        let draft = CustomFoodDraft(editing: entry)
        _draft = State(wrappedValue: draft)
        self.initialName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialValues = Self.values(of: draft)
        self.titleKey = "nutrition.customFood.editTitle"
        self.onSave = onSave
        self.onCancel = onCancel
    }

    @MainActor
    private static func values(of draft: CustomFoodDraft) -> [Double?] {
        [draft.kcalPer100g, draft.proteinPer100g, draft.carbsPer100g, draft.fatPer100g,
         draft.pieceWeightGrams, draft.densityGramsPerMl]
    }

    private var isDirty: Bool {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines) != initialName
            || Self.values(of: draft) != initialValues
    }

    var body: some View {
        NavigationStack {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.nutrition", bundle: .module).uppercased(with: .current),
                title: String(localized: titleKey, bundle: .module),
                onBack: { isDirty ? (showingDiscardConfirm = true) : onCancel() },
                actions: [DeltiqHeaderAction(systemImage: "checkmark", isDisabled: !draft.isValid || isSaving, accessibilityLabel: String(localized: "common.save", bundle: .module)) { save() }],
                isModal: true
            )
            Form {
                Section {
                    TextField(String(localized: "nutrition.customFood.nameLabel", bundle: .module), text: $draft.name)
                        .listRowBackground(Color.Deltiq.surface)
                }
                Section {
                    macroRow("nutrition.customFood.kcalLabel", value: $draft.kcalPer100g)
                    macroRow("nutrition.customFood.proteinLabel", value: $draft.proteinPer100g)
                    macroRow("nutrition.customFood.carbsLabel", value: $draft.carbsPer100g)
                    macroRow("nutrition.customFood.fatLabel", value: $draft.fatPer100g)
                }
                .listRowSeparatorTint(Color.Deltiq.divider)
                Section {
                    macroRow("nutrition.customFood.pieceWeightLabel", value: $draft.pieceWeightGrams)
                    macroRow("nutrition.customFood.densityLabel", value: $draft.densityGramsPerMl)
                } footer: {
                    Text("nutrition.customFood.optionalFooter", bundle: .module)
                }
                .listRowSeparatorTint(Color.Deltiq.divider)
                if let saveErrorMessage {
                    Section {
                        Text(saveErrorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .listRowBackground(Color.Deltiq.surface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.Deltiq.background.ignoresSafeArea())
            .keyboardDismissToolbar()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        .discardChangesConfirmation(isPresented: $showingDiscardConfirm) { onCancel() }
        .interactiveDismissDisabled(isDirty)
        }
    }

    private func macroRow(_ labelKey: String, value: Binding<Double?>) -> some View {
        HStack {
            Text(LocalizedStringKey(labelKey), bundle: .module)
            Spacer()
            TextField("", value: value, format: .number)
                .decimalKeyboard()
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        switch draft.save(into: modelContext) {
        case .success(let entry):
            onSave(entry)
        case .failure:
            // Entwurf bleibt vollstaendig erhalten (kein Feld wird geleert),
            // kein Erfolgs-Feedback — nur der lokalisierte Fehlerhinweis,
            // Button wird wieder aktiv fuer einen erneuten Versuch.
            isSaving = false
            saveErrorMessage = String(localized: "nutrition.customFood.saveFailed", bundle: .module)
        }
    }
}
#endif
