#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// Entry form for a new (or existing) body measurement.
///
/// **Sektion-Struktur** — geschlechtsabhaengig:
///
///   1. **Pflichtwerte**: Gewicht + die zwingenden Umfaenge fuer die Navy-KFA-
///      Formel.
///        - Mann: Gewicht, Hals, Taille (Schulter direkt darunter als
///          optionales Ratio-Feld).
///        - Frau: Gewicht, Hals, Taille, Hüfte.
///   2. **Auswertung**: Live-Vorschau aller Derived-Metrics + geschlechts-
///      spezifische Ratio-Kachel (SWR fuer Maenner, WHR fuer Frauen).
///   3. **Weitere Umfaenge**: Optionale Felder, die NICHT in die Formeln
///      fliessen — fuer Progress-Tracking. Geschlechtsspezifische Reihen-
///      folge.
///
/// **Two modes**:
///   - `init()`            → New-Mode (Insert)
///   - `init(editing:)`    → Edit-Mode (Update existing record)
///
/// **Apple Health integration**: in New-Mode auto-fill Gewicht aus dem
/// neuesten HK-Sample. Beim Speichern werden Gewicht + KFA + FFM zurueck
/// nach Apple Health geschrieben.
/// Felder fuer den `@FocusState` in MeasurementView. Hashable
/// damit `.focused($state, equals: .field)` und `.id(field)` zusammen
/// fuer den ScrollViewReader funktionieren.
@available(iOS 17.0, macOS 14.0, *)
public enum MeasurementField: Hashable {
    case weight, neck, waist, hip, shoulder
    case chest, biceps, thigh, calf
}

/// Convenience-Wrapper auf `String(localized:bundle:)` mit
/// hartem `Bundle.module`-Lookup. Spart Tipparbeit und macht Call-Sites
/// gegen versehentliches `Bundle.main`-Drift robust.
@available(iOS 17.0, macOS 14.0, *)
fileprivate func loc(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}

@available(iOS 17.0, macOS 14.0, *)
public struct MeasurementView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(HealthKitController.self) private var healthKit
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @Query private var profiles: [UserBodyProfile]

    private let editingMeasurement: BodyMeasurement?
    private let isTabRoot: Bool

    @State private var weightKg: Double?
    @State private var neckCm:   Double?
    @State private var waistCm:  Double?
    @State private var hipCm:    Double?
    @State private var shoulderCm: Double?

    @State private var chestCm:     Double?
    @State private var bicepsCm:    Double?  // = upperArmCm im Model
    @State private var thighCm:     Double?
    @State private var calfCm:      Double?

    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @FocusState private var focusedField: MeasurementField?

    @Query(sort: \BodyMeasurement.date, order: .reverse)
    private var historicalMeasurements: [BodyMeasurement]

    @State private var lastSavedAt: Date?
    @State private var didAttemptHealthKitAutofill = false
    @State private var weightCameFromHealth = false
    @State private var lastHealthFilledWeight: Double?
    @State private var didPrefillFromExisting = false

    /// Snapshot der beim Edit-Prefill eingesetzten Arm-/Bein-Werte.
    /// Dieses Formular kennt nur EIN Feld pro Koerperteil, waehrend das Model
    /// zusaetzlich Links/Rechts fuehren kann. Beim Prefill werden
    /// L/R zu einem Mittelwert zusammengefasst; beim Speichern muss deshalb
    /// unterschieden werden, ob der User den Wert tatsaechlich angefasst hat:
    ///   * unveraendert → L/R bleiben erhalten (der Mittelwert war nur Anzeige)
    ///   * veraendert   → L/R sind ueberholt und werden verworfen
    @State private var prefilledBicepsCm: Double?
    @State private var prefilledThighCm: Double?

    /// Settings-Epic Phase 3 (docs/SETTINGS_UX_AUDIT.md, Befund "editierbar
    /// ohne Umfangspflicht"): gesetzt einmalig beim Edit-Prefill, wenn die zu
    /// bearbeitenden Zeile Pflicht-Umfaenge fehlen (etwa aus `makeWeightOnly`)
    /// — kein vollstaendiger Eintrag kann das
    /// je haben, `canSave` verlangt sie. Lockert `canSave` fuer GENAU diese
    /// Zeile, erzwingt aber nichts — fuellt der User beim Bearbeiten
    /// nachtraeglich alle Pflicht-Umfaenge aus, speichert `save()` trotzdem
    /// als vollen Eintrag (siehe `BodyMeasurement.applyEdit`).
    @State private var isEditingWeightOnlyEntry: Bool = false

    @State private var showingDiscardConfirm = false

    @State private var fieldsAtOpen = MeasurementFieldSnapshot()

    /// Doppeltap-
    /// Schutz — im New-Mode legt `save(profile:)` per `insert()` einen
    /// neuen `BodyMeasurement` an und bleibt danach (bewusst) offen fuer den
    /// naechsten Eintrag; ohne Guard koennte ein schneller Doppeltap zwei
    /// Messungen fuer denselben Moment anlegen.
    @State private var isSaving = false
    @State private var saveErrorMessage: String?
    @State private var undoToast: String?
    @State private var undoAction: (() -> Void)?
    @State private var deleteTask: Task<Void, Never>?
    /// Beim Verlassen geloescht: kommt der Bildschirm doch wieder (Tabwechsel), schliesst er sich.
    @State private var deletedWhileAway = false
    @State private var showsAllHistory = false

    public init(isTabRoot: Bool = false) {
        self.editingMeasurement = nil
        self.isTabRoot = isTabRoot
    }

    public init(editing measurement: BodyMeasurement) {
        self.editingMeasurement = measurement
        self.isTabRoot = false
    }

    private var isEditMode: Bool { editingMeasurement != nil }

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: loc("measurement.header.eyebrow"),
                title: navTitle,
                // Verwerfen-Schutz im Edit-Mode —
                // ohne Aenderungen sofort schliessen, sonst erst nach
                // Bestaetigung. New-Mode hat keine eigene Dirty-Verfolgung
                // (war nie noetig, solange es Tab-Root war) — schliesst
                // direkt, unabhaengig von bereits eingegebenen Werten.
                onBack: isTabRoot ? nil : { (isEditMode && isDirty) ? (showingDiscardConfirm = true) : dismiss() },
                actions: headerActions
            )

            // ScrollViewReader hostet die Auto-Scroll-Choreografie,
            // wenn der fokussierte Field-State wechselt. ScrollView ersetzt
            // das Apple-Form — Side-Effect: wir verlieren das auto-Scroll-
            // auf-Tastatur-Behavior, und holen es hier explizit zurueck.
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 18) {
                        if let profile = profiles.first {
                            measurementContextRow(profile: profile)
                            profileSection(profile)
                            requiredFieldsSection(forProfile: profile)
                            derivedSection(forProfile: profile)
                            ratiosSection(forProfile: profile)
                            additionalMeasurementsSection(forProfile: profile)
                            if !isEditMode {
                                healthKitSection
                            }
                            actionsSection
                            if !isEditMode {
                                historySection
                            }
                        } else {
                            ContentUnavailableView(
                                loc("measurement.empty.title"),
                                systemImage: "person.crop.circle.badge.exclamationmark",
                                description: Text("measurement.empty.description", bundle: .module)
                            )
                            .padding(.top, 60)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    // Bottom-Padding fuer die Tastatur — verhindert,
                    // dass die letzten Felder unter der Tastatur "stecken" bleiben.
                    .padding(.bottom, focusedField == nil ? 100 : 140)
                }
                .scrollContentBackground(.hidden)
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                // Auto-Scroll auf das aktive Feld. .center sorgt fuer
                // sichtbaren Bereich oberhalb der Tastatur.
                .onChange(of: focusedField) { _, newValue in
                    guard let field = newValue else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        scrollProxy.scrollTo(field, anchor: .center)
                    }
                }
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let msg = undoToast {
                HStack(spacing: 8) {
                    Text(msg)
                    if let undo = undoAction {
                        Button(String(localized: "common.undo", bundle: .module)) { undo() }
                            .bold()
                            .foregroundStyle(Color.deltiqOrange)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: undoToast)
        .onDisappear {
            if commitPendingDelete() { deletedWhileAway = true }
        }
        .onAppear {
            if deletedWhileAway { dismiss() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background, commitPendingDelete() else { return }
            dismiss()
        }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift. Am
        // Tab-Root (New-Mode) ein No-Op, weil dort nichts zum Zurueck-
        // wischen existiert.
        // Im Edit-Mode bei Aenderungen bewusst
        // AUS — sonst waere die Wisch-Geste ein ungesicherter Verlassen-Weg
        // am Discard-Dialog vorbei.
        .deltiqSwipeBackEnabled(isEditMode ? !isDirty : true)
        .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
            dismiss()
        }
        .toolbar {
            // Keyboard-Accessory mit Previous/Next/Done. Da der
            // .decimalPad keinen Return-Key hat, brauchen wir das hier
            // zwingend — ohne kann der User die Tastatur nur per Swipe-
            // down zumachen, und das ist auf grossen iPhones umstaendlich.
            #if os(iOS)
            ToolbarItemGroup(placement: .keyboard) {
                Button {
                    moveFocus(by: -1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .disabled(!canMoveFocus(by: -1))

                Button {
                    moveFocus(by: 1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .disabled(!canMoveFocus(by: 1))

                Spacer()

                Button {
                    focusedField = nil
                } label: {
                    Text("measurement.action.done", bundle: .module)
                }
                .fontWeight(.semibold)
                .tint(Color.deltiqOrange)
            }
            #endif
        }
        .task {
            if isEditMode, !didPrefillFromExisting, let m = editingMeasurement {
                applyExistingMeasurement(m)
                didPrefillFromExisting = true
                // Baseline fuer `isDirty` ERST
                // jetzt erfassen, nachdem der Prefill die Felder gefuellt
                // hat — sonst waere jede bestehende Messung beim Oeffnen
                // sofort faelschlich "dirty".
                fieldsAtOpen = currentFieldSnapshot
            }
            if !isEditMode {
                await healthKit.refreshAuthorizationStatus()
                await tryAutoFillFromHealthKit()
            }
        }
    }

    /// "LETZTE: 29. JULI" (neutral) + Pflichtfeld-Marke,
    /// verschwindet wenn ausgefuellt. Nur im New-Mode sinnvoll - im
    /// Edit-Mode ist "letzte" der gerade angezeigte Eintrag selbst.
    @ViewBuilder
    private func measurementContextRow(profile: UserBodyProfile) -> some View {
        if !isEditMode {
            let missingNames = missingRequiredFieldNames(profile: profile)
            // @ViewBuilder transformiert JEDE Nicht-Deklarations-Anweisung im
            // Funktionskoerper - das vorherige `items.append(...)` (Void-
            // Aufruf) scheiterte an buildExpression ("type '()' cannot
            // conform to 'View'"). compactMap-Array-Literal (wie
            // DashboardView.dashboardContextRow) nutzt nur `let`-Bindings,
            // die vom Builder-Transform ausgenommen sind.
            //
            // `lastDate` zuerst als eigenes Optional materialisieren, dann
            // separat `.map` aufrufen - `historicalMeasurements.first?.date
            // .map { }` in EINER Kette waere `?.` ueber die GESAMTE Kette
            // inkl. `.map` gewesen, wodurch `.map` auf dem entpackten `Date`
            // (kein `.map`-Member) statt auf `Date?` aufgerufen wird.
            let lastDate = historicalMeasurements.first?.date
            let lastItem = lastDate.map { last in
                DeltiqContextItem(
                    String(format: loc("measurement.context.last"), last.formatted(date: .abbreviated, time: .omitted)).uppercased(with: .current),
                    style: .neutral
                )
            }
            let missingItem: DeltiqContextItem? = missingNames.isEmpty
                ? nil
                : DeltiqContextItem(missingNames.joined(separator: ", ").uppercased(with: .current), style: .accent)
            let items = [lastItem, missingItem].compactMap { $0 }
            if !items.isEmpty {
                DeltiqContextRow(items)
            }
        }
    }

    private var weightDisplayBinding: Binding<Double?> {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        return Binding(
            get: { weightKg.map(unit.fromKgForInput) },
            // kg wie getippt auf zwei Stellen. Ein lbs-Wert bleibt exakt umgerechnet, sonst stuende nach dem Speichern
            // 155,01 statt 155 da (Review UI1-10).
            set: { newValue in
                weightKg = newValue.map {
                    unit == .kg ? $0.rounded(toDecimals: 2) : unit.toKgFromInput($0, keeping: weightKg)
                }
            }
        )
    }

    // shortcut: depends on xcstrings values containing literal "(cm)"; update if key values change
    private func cmBinding(_ b: Binding<Double?>) -> Binding<Double?> {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        return Binding(
            get: { b.wrappedValue.map(unit.fromCm) },
            set: { b.wrappedValue = $0.map { unit.toCm($0).rounded(toDecimals: 2) } }
        )
    }

    private func circumferenceLabel(_ key: String.LocalizationValue) -> String {
        weightUnitRaw == "lbs"
            ? loc(key).replacingOccurrences(of: "(cm)", with: "(in)")
            : loc(key)
    }

    /// Lokalisierte Namen der noch fehlenden Pflichtfelder, in Formular-
    /// Reihenfolge. Treibt die Kontextzeilen-Marke (New-Mode) sowie die
    /// per-Feld "erforderlich"-Markierungen (`requirementHint`).
    private func missingRequiredFieldNames(profile: UserBodyProfile) -> [String] {
        var missing: [String] = []
        if (weightKg ?? 0) <= 0 { missing.append(loc("measurement.validation.field.weight")) }
        guard !isEditingWeightOnlyEntry else { return missing }
        if (neckCm ?? 0)   <= 0 { missing.append(loc("measurement.validation.field.neck")) }
        if (waistCm ?? 0)  <= 0 { missing.append(loc("measurement.validation.field.waist")) }
        if profile.profile == .female, (hipCm ?? 0) <= 0 {
            missing.append(loc("measurement.validation.field.hip"))
        }
        return missing
    }

    private var navTitle: String {
        isEditMode ? loc("measurement.title.edit") : loc("measurement.title.new")
    }

    /// Die Loeschfrist laeuft, solange "Rueckgaengig" angeboten wird.
    private var isDeletePending: Bool { undoAction != nil }

    private var headerActions: [DeltiqHeaderAction] {
        guard let profile = profiles.first else { return [] }
        return [
            DeltiqHeaderAction(
                systemImage: "checkmark",
                isDisabled: !canSave(profile: profile) || isSaving || isDeletePending,
                accessibilityLabel: String(localized: "common.save", bundle: .module)
            ) {
                save(profile: profile)
            }
        ]
    }

    private var isDirty: Bool {
        isEditMode && currentFieldSnapshot != fieldsAtOpen
    }

    private var currentFieldSnapshot: MeasurementFieldSnapshot {
        MeasurementFieldSnapshot(
            weightKg: weightKg, neckCm: neckCm, waistCm: waistCm, hipCm: hipCm,
            shoulderCm: shoulderCm, chestCm: chestCm, bicepsCm: bicepsCm,
            thighCm: thighCm, calfCm: calfCm
        )
    }

    // MARK: - Profile-Section (Single-Source-of-Truth)

    @ViewBuilder
    private func profileSection(_ profile: UserBodyProfile) -> some View {
        // Einheiten "kg" / "cm" / "%" bleiben unlokalisiert —
        // identisch in DE/EN/TR. Nur "Jahre"/"Years"/"Yıl" wandert in den
        // Catalog. String-Interpolation klebt Wert + Unit zusammen.
        DeltiqSection(loc("measurement.section.profile").uppercased(with: .current)) {
            DeltiqControlRow(label: loc("measurement.profile.height")) {
                valueText(WeightUnit(rawSetting: weightUnitRaw).fromCm(profile.heightCm).formattedTwoDecimals + " \(WeightUnit(rawSetting: weightUnitRaw).heightLabel)")
            }
            DeltiqControlRow(label: loc("measurement.profile.age.label")) {
                valueText("\(profile.ageYears) \(loc("measurement.profile.age.unit"))")
            }
            DeltiqControlRow(
                label: loc("measurement.profile.sex.label"),
                showsDivider: profile.goalWeightKg != nil
            ) {
                valueText(profile.profile == .male
                     ? loc("measurement.profile.sex.male")
                     : loc("measurement.profile.sex.female"))
            }
            if let goal = profile.goalWeightKg {
                DeltiqControlRow(label: loc("measurement.profile.goalWeight"), showsDivider: false) {
                    valueText(WeightUnit(rawSetting: weightUnitRaw).fromKg(goal).formattedWeightInput() + " \(WeightUnit(rawSetting: weightUnitRaw).weightLabel)")
                }
            }
        }
    }

    private func valueText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15))
            .foregroundStyle(Color.Deltiq.textSecondary)
            .fitnessNumberStyle()
    }

    // MARK: - Sektion 1: Pflichtwerte (geschlechtsspezifisch)

    /// **Pflichtfelder fuer KFA-Berechnung**:
    ///   - Mann: Gewicht, Hals, Taille. Schulter darunter als optional fuer
    ///     SWR-Ratio.
    ///   - Frau: Gewicht, Hals, Taille, Hüfte.
    ///
    /// Apple-Health-Badge wird unter dem Gewichtsfeld eingeblendet, wenn der
    /// Wert per Auto-Fill aus dem HK-Profil kam.
    @ViewBuilder
    private func requiredFieldsSection(forProfile profile: UserBodyProfile) -> some View {
        // Signature-Geruest 1.4: die Pflichtwerte-Karte traegt die
        // Hauptaussage des Screens - die eine erlaubte Orange-Kante.
        DeltiqSection(loc("measurement.section.core.title").uppercased(with: .current), accentEdge: true) {
            measurementRow(label: loc(weightUnitRaw == "lbs" ? "measurement.field.weight.lbs" : "measurement.field.weight"), value: weightDisplayBinding, field: .weight, roundsToWeightPrecision: true)
                .onChange(of: weightKg) { _, newValue in
                    if weightCameFromHealth, newValue != lastHealthFilledWeight {
                        weightCameFromHealth = false
                        lastHealthFilledWeight = nil
                    }
                }
            requirementHint(isRequired: true, isMissing: (weightKg ?? 0) <= 0)
            if let weightKg, weightKg > 0, !BodyCalculations.plausibleWeightKg.contains(weightKg) {
                Text(weightRangeHint)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.Deltiq.error)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }
            if weightCameFromHealth, weightKg != nil {
                HStack {
                    Label {
                        Text("measurement.healthkit.fromHealth", bundle: .module)
                    } icon: {
                        Image(systemName: "heart.fill")
                    }
                    .font(.system(size: 12))
                    // Apple-Health-Hinweis bleibt in Health-Rot -
                    // Fremdmarke, keine Deltiq-Farbe, darf abweichen.
                    .foregroundStyle(Color.Deltiq.health)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }

            if isEditingWeightOnlyEntry {
                hintRow(loc("measurement.weightOnly.editHint"))
            }

            // Hals (Pflicht ausser bei einer urspruenglich umfangslosen Zeile)
            measurementRow(label: circumferenceLabel("measurement.field.neck"), value: cmBinding($neckCm), field: .neck)
            requirementHint(isRequired: !isEditingWeightOnlyEntry, isMissing: !isEditingWeightOnlyEntry && (neckCm ?? 0) <= 0)
            fieldHint(loc("measurement.hint.neck"))

            // Taille (Pflicht ausser bei einer urspruenglich umfangslosen Zeile, sex-spezifischer Hint)
            measurementRow(label: circumferenceLabel("measurement.field.waist"), value: cmBinding($waistCm), field: .waist)
            requirementHint(isRequired: !isEditingWeightOnlyEntry, isMissing: !isEditingWeightOnlyEntry && (waistCm ?? 0) <= 0)
            fieldHint(profile.profile == .male
                      ? loc("measurement.hint.waist.male")
                      : loc("measurement.hint.waist.female"))

            // Hüfte: Pflicht bei Frauen (ausser bei umfangsloser Zeile), optional/anders gruppiert bei Maennern
            if profile.profile == .female {
                measurementRow(label: circumferenceLabel("measurement.field.hip"), value: cmBinding($hipCm), field: .hip, showsDivider: false)
                requirementHint(isRequired: !isEditingWeightOnlyEntry, isMissing: !isEditingWeightOnlyEntry && (hipCm ?? 0) <= 0)
                fieldHint(loc("measurement.hint.broadest"))
            } else {
                // Männer: Schulter direkt in Pflicht-Section (optional fuer SWR-Ratio).
                measurementRow(label: circumferenceLabel("measurement.field.shoulder.full"), value: cmBinding($shoulderCm), field: .shoulder, showsDivider: false)
                requirementHint(isRequired: false, isMissing: false)
                fieldHint(loc("measurement.hint.broadest"))
            }
            hintRow(profile.profile == .female
                 ? loc("measurement.section.core.footer.female")
                 : loc("measurement.section.core.footer.male"))
        }
    }

    private var weightRangeHint: String {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        let range = BodyCalculations.plausibleWeightKg
        return String(format: loc("measurement.validation.weightRange"),
                      Int(unit.fromKg(range.lowerBound).rounded(.up)),
                      Int(unit.fromKg(range.upperBound).rounded(.down)),
                      unit.weightLabel)
    }

    @ViewBuilder
    private func requirementHint(isRequired: Bool, isMissing: Bool) -> some View {
        if isRequired {
            if isMissing {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color.deltiqOrange)
                        .frame(width: 5, height: 5)
                    Text("measurement.field.required", bundle: .module)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.deltiqOrange)
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
            }
        } else {
            Text("measurement.field.optional", bundle: .module)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.Deltiq.textTertiary)
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
        }
    }

    // MARK: - Sektion 3: Weitere Umfaenge (geschlechtsspezifische Reihenfolge)

    @ViewBuilder
    private func additionalMeasurementsSection(forProfile profile: UserBodyProfile) -> some View {
        DeltiqSection(loc("measurement.section.additional.title").uppercased(with: .current)) {
            if profile.profile == .male {
                // (Schulter ist schon oben als Pflicht-optional)
                measurementRow(label: circumferenceLabel("measurement.field.chest"),  value: cmBinding($chestCm),  field: .chest)
                measurementRow(label: circumferenceLabel("measurement.field.biceps"), value: cmBinding($bicepsCm), field: .biceps)
                measurementRow(label: circumferenceLabel("measurement.field.hip"),    value: cmBinding($hipCm),    field: .hip)
                measurementRow(label: circumferenceLabel("measurement.field.thigh"),  value: cmBinding($thighCm),  field: .thigh)
                measurementRow(label: circumferenceLabel("measurement.field.calf"),   value: cmBinding($calfCm),   field: .calf, showsDivider: false)
            } else {
                // (Hüfte ist schon oben als Pflicht)
                measurementRow(label: circumferenceLabel("measurement.field.shoulder.label"), value: cmBinding($shoulderCm), field: .shoulder)
                if shoulderCm != nil {
                    fieldHint(loc("measurement.hint.broadest"))
                }
                measurementRow(label: circumferenceLabel("measurement.field.chest"),  value: cmBinding($chestCm),  field: .chest)
                measurementRow(label: circumferenceLabel("measurement.field.biceps"), value: cmBinding($bicepsCm), field: .biceps)
                measurementRow(label: circumferenceLabel("measurement.field.thigh"),  value: cmBinding($thighCm),  field: .thigh)
                measurementRow(label: circumferenceLabel("measurement.field.calf"),   value: cmBinding($calfCm),   field: .calf, showsDivider: false)
            }
            hintRow(loc("measurement.section.additional.footer"))
        }
    }

    // MARK: - Sektion 2: Auswertung

    @ViewBuilder
    private func derivedSection(forProfile profile: UserBodyProfile) -> some View {
        DeltiqSection(loc("measurement.section.derived").uppercased(with: .current)) {
            if let derived = derivedMetrics(for: profile) {
                metricRow(loc("measurement.derived.bmi"),         value: derived.bmi)
                navyRow(derived.navyBodyFatPct, profileSex: profile.profile)
                metricRow(loc("measurement.derived.deurenberg"),  value: derived.deurenbergBodyFatPct, suffix: " %")
                metricRow(loc("measurement.derived.fatfree"),
                          value: WeightUnit(rawSetting: weightUnitRaw).fromKgForDisplay(derived.fatFreeMassKg),
                          suffix: " \(WeightUnit(rawSetting: weightUnitRaw).weightLabel)")
                metricRow(loc("measurement.derived.ffmi"),        value: derived.ffmi)
                metricRow(loc("measurement.derived.ffmiNorm"),    value: derived.normalizedFfmi)
                metricRow(loc("measurement.derived.bmr"),         value: derived.bmr, suffix: " kcal")
            } else {
                DeltiqRow(
                    label: String(localized: "measurement.derived.empty", bundle: .module),
                    showsDivider: false
                )
            }
        }
    }

    @ViewBuilder
    private func ratiosSection(forProfile profile: UserBodyProfile) -> some View {
        switch profile.profile {
        case .female:
            if let waist = waistCm, let hip = hipCm, waist > 0, hip > 0 {
                DeltiqSection(loc("measurement.section.ratios").uppercased(with: .current)) {
                    ratioTile(
                        title: loc("measurement.ratio.whr.title"),
                        value: waist / hip,
                        label: whrLabel(waist / hip),
                        icon: "figure.dress.line.vertical.figure"
                    )
                    hintRow(loc("measurement.ratio.whr.footer"))
                }
            }
        case .male:
            if let shoulder = shoulderCm, let waist = waistCm, shoulder > 0, waist > 0 {
                DeltiqSection(loc("measurement.section.ratios").uppercased(with: .current)) {
                    ratioTile(
                        title: loc("measurement.ratio.swr.title"),
                        value: shoulder / waist,
                        label: swrLabel(shoulder / waist),
                        icon: "figure.arms.open"
                    )
                    hintRow(loc("measurement.ratio.swr.footer"))
                }
            }
        }
    }

    private func ratioTile(title: String, value: Double, label: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .deltiqAccentIcon()
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                Text(value.truncated(to: 2).formattedTwoDecimals)
                    .font(.system(size: 22, weight: .heavy))
                    .fitnessNumberStyle()
            }
            Spacer()
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.Deltiq.textSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
    }

    private func whrLabel(_ ratio: Double) -> String {
        switch ratio {
        case ..<0.80: return loc("measurement.ratio.whr.healthy")
        case ..<0.85: return loc("measurement.ratio.whr.borderline")
        default:      return loc("measurement.ratio.whr.elevated")
        }
    }

    private func swrLabel(_ ratio: Double) -> String {
        switch ratio {
        case ..<1.30: return loc("measurement.ratio.swr.narrow")
        case ..<1.50: return loc("measurement.ratio.swr.medium")
        case ..<1.62: return loc("measurement.ratio.swr.pronounced")
        default:      return loc("measurement.ratio.swr.vshape")
        }
    }

    // MARK: - HealthKit + Actions + History sections (unveraendert vs. DEL-025)

    @ViewBuilder
    private var healthKitSection: some View {
        DeltiqSection(loc("measurement.section.healthkit").uppercased(with: .current)) {
            if !healthKit.isAvailable {
                DeltiqRow(icon: "heart.slash", label: loc("measurement.healthkit.unavailable"), showsDivider: false)
            } else {
                switch healthKit.authorizationStatus {
                case .notDetermined:
                    DeltiqRow(
                        icon: "heart.fill",
                        label: loc("measurement.healthkit.connect"),
                        showsDivider: false,
                        action: { Task { await healthKit.requestAuthorization() } }
                    )
                case .sharingAuthorized:
                    DeltiqControlRow(icon: "heart.fill", label: loc("measurement.healthkit.connected")) {
                        if let lastSync = healthKit.lastSyncDate {
                            Text(String(
                                format: String(localized: "measurement.healthkit.lastSync", bundle: .module),
                                lastSync.formatted(.relative(presentation: .named))
                            ))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        }
                    }
                    DeltiqRow(
                        icon: "arrow.down.circle",
                        label: loc("measurement.healthkit.pullWeight"),
                        showsDivider: false,
                        action: { Task { await pullLatestWeightFromHealth() } }
                    )
                    hintRow(loc("measurement.healthkit.footer"))
                    if healthKit.measurementWriteFailed {
                        Text(loc("measurement.healthkit.writeFailed"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.Deltiq.error)
                            .padding(.horizontal, 14)
                            .padding(.bottom, 8)
                    }
                case .sharingDenied:
                    DeltiqRow(icon: "heart.slash", label: loc("measurement.healthkit.blocked"), showsDivider: false)
                case .unavailable:
                    DeltiqRow(icon: "heart.slash", label: loc("measurement.healthkit.unavailable"), showsDivider: false)
                }
            }
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        VStack(spacing: 12) {
            if isEditMode {
                Button(role: .destructive) {
                    scheduleMeasurementDelete()
                } label: {
                    Label {
                        Text("measurement.action.delete", bundle: .module)
                    } icon: {
                        Image(systemName: "trash")
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(Color.Deltiq.error)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }

            if let saveErrorMessage {
                Text(saveErrorMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.error)
            } else if let lastSavedAt {
                let stamp = lastSavedAt.formatted(date: .abbreviated, time: .shortened)
                Text(isEditMode
                     ? String(localized: "measurement.lastSaved.edit", bundle: .module).replacingOccurrences(of: "%@", with: stamp)
                     : String(localized: "measurement.lastSaved.new", bundle: .module).replacingOccurrences(of: "%@", with: stamp))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var historySection: some View {
        DeltiqSection(loc("measurement.section.history").uppercased(with: .current)) {
            if historicalMeasurements.isEmpty {
                DeltiqRow(label: loc("measurement.history.empty"), showsDivider: false)
            } else {
                let recent = showsAllHistory ? historicalMeasurements : Array(historicalMeasurements.prefix(12))
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(recent.enumerated()), id: \.element.persistentModelID) { idx, m in
                        historyRow(m, showsDivider: idx < recent.count - 1)
                    }
                }
                if historicalMeasurements.count > recent.count {
                    hintRow(
                        String.localizedStringWithFormat(
                            NSLocalizedString("measurement.history.older", bundle: .module, comment: ""),
                            historicalMeasurements.count - recent.count)
                    )
                    DeltiqRow(label: loc("measurement.history.showAll"), showsDivider: false,
                              action: { showsAllHistory = true })
                } else {
                    hintRow(loc("measurement.history.hint"))
                }
            }
        }
    }

    /// `HistoryRow`s zweispaltiger Inhalt (Datum+KFA links,
    /// Gewicht+Bizeps rechts) passt in keinen der festen `DeltiqRow`-Slots
    /// (nur ein `value`-Text) - deshalb hier von Hand die gleiche Zeilen-
    /// Chrome (Padding 14/12, Trennlinie, Chevron) nachgebaut statt
    /// `DeltiqRow` zu erzwingen. Vgl. `ratioTile` fuer das gleiche Muster.
    private func historyRow(_ measurement: BodyMeasurement, showsDivider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink {
                MeasurementView(editing: measurement)
            } label: {
                HStack(spacing: 12) {
                    HistoryRow(measurement: measurement)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.Deltiq.textTertiary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }

    // MARK: - Row helpers

    @ViewBuilder
    private func metricRow(_ label: String, value: Double, suffix: String = "") -> some View {
        DeltiqControlRow(label: label) {
            valueText(value.truncated(to: 2).formattedTwoDecimals + suffix)
        }
    }

    @ViewBuilder
    private func navyRow(_ navy: Double?, profileSex: BodyFormulaProfile) -> some View {
        DeltiqControlRow(label: loc("measurement.derived.navy.label")) {
            if let navy {
                Text(navy.truncated(to: 2).formattedTwoDecimals + " %")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fitnessNumberStyle()
            } else if hasNavyInputs(profileSex) {
                // Alle Masse da, aber kein moegliches Ergebnis: sagen, woran es liegt (Review AN2-04).
                Text("measurement.derived.navy.implausible", bundle: .module)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .multilineTextAlignment(.trailing)
            } else {
                // Leere Werte als "—" statt "0,00" - hier gibt
                // es zwar schon einen Fallback-Satz statt einer nackten
                // Zahl, aber auch der wird auf den knappen Gedankenstrich
                // reduziert, damit er sich optisch wie die anderen leeren
                // Pflichtwerte verhaelt statt wie ein ganzer Satz zu wirken.
                Text("—")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.Deltiq.textTertiary)
                    .accessibilityLabel(Text(profileSex == .female
                         ? "measurement.derived.navy.fallback.female"
                         : "measurement.derived.navy.fallback.male",
                         bundle: .module))
            }
        }
    }

    /// TextField mit Decimal-Keyboard, an den FocusState gebunden
    /// und mit einer `.id` versehen, damit der ScrollViewReader die Zeile
    /// beim Fokus-Wechsel zentrieren kann. UI-Refactor (Korrektur V4): immer
    /// editierbar — es gibt keine separate Nur-Lese-Ansicht mehr.
    ///
    /// Fix "70,050003"-Bug: `roundsToWeightPrecision` ist NUR fuer das
    /// Gewichtsfeld `true` — alle anderen Umfang-Felder behalten ihr
    /// bisheriges, unveraendertes Verhalten. Rundet den geschriebenen Wert
    /// sofort auf 2 Nachkommastellen (nicht nur kosmetisch die Anzeige) und
    /// zeigt nie unnoetige Nachkommastellen.
    @ViewBuilder
    private func decimalField(
        _ label: String,
        value: Binding<Double?>,
        field: MeasurementField,
        roundsToWeightPrecision: Bool = false
    ) -> some View {
        let displayValue: Binding<Double?> = roundsToWeightPrecision
            ? Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0?.rounded(toDecimals: 2) })
            : value
        let style: FloatingPointFormatStyle<Double> = roundsToWeightPrecision
            ? .number.precision(.fractionLength(0...2))
            : .number
        TextField(label, value: displayValue, format: style, prompt: Text(label))
            .decimalKeyboard()
            .focused($focusedField, equals: field)
            .multilineTextAlignment(.trailing)
            .font(.system(size: 15))
            .fitnessNumberStyle()
            .frame(maxWidth: 140)
    }

    /// Decimal-Eingabe-Row im Signature-Geruest. Wrapped die
    /// TextField in eine `DeltiqControlRow` mit Label links + Input rechts;
    /// die outer `.id(field)` ist der Anker fuer ScrollViewReader.scrollTo.
    @ViewBuilder
    private func measurementRow(
        label: String,
        value: Binding<Double?>,
        field: MeasurementField,
        showsDivider: Bool = true,
        roundsToWeightPrecision: Bool = false
    ) -> some View {
        DeltiqControlRow(label: label, showsDivider: showsDivider) {
            decimalField(label, value: value, field: field, roundsToWeightPrecision: roundsToWeightPrecision)
        }
        .id(field)
    }

    /// Inline-Caption zwischen Form-Rows. Sitzt direkt im VStack
    /// des DeltiqSection-Containers; kein Divider, weil das Visual als
    /// "Hint zur vorigen Zeile" gelesen werden soll.
    @ViewBuilder
    private func fieldHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Color.Deltiq.textSecondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - DEL-106 Focus-Navigation (Keyboard-Toolbar)

    /// Geschlechtsspezifische Feldreihenfolge fuer Previous/Next-Navigation.
    /// Entspricht der visuellen Render-Reihenfolge im UI, damit der User
    /// den selben Pfad ueber die Toolbar laeuft wie mit dem Finger.
    private func fieldOrder(for profile: UserBodyProfile?) -> [MeasurementField] {
        if profile?.profile == .female {
            return [.weight, .neck, .waist, .hip, .shoulder, .chest, .biceps, .thigh, .calf]
        } else {
            return [.weight, .neck, .waist, .shoulder, .chest, .biceps, .hip, .thigh, .calf]
        }
    }

    /// Bewegt den Fokus um `delta` Schritte (+1 = naechstes Feld, -1 = vorheriges).
    private func moveFocus(by delta: Int) {
        guard let current = focusedField,
              let profile = profiles.first,
              let idx = fieldOrder(for: profile).firstIndex(of: current)
        else { return }
        let order = fieldOrder(for: profile)
        let nextIdx = idx + delta
        guard nextIdx >= 0, nextIdx < order.count else { return }
        focusedField = order[nextIdx]
    }

    /// True, wenn ein `moveFocus(by: delta)`-Aufruf den Fokus tatsaechlich
    /// verschieben wuerde — sonst disablen wir den Toolbar-Button, damit der
    /// User nicht ins Leere tippt.
    private func canMoveFocus(by delta: Int) -> Bool {
        guard let current = focusedField,
              let profile = profiles.first,
              let idx = fieldOrder(for: profile).firstIndex(of: current)
        else { return false }
        let nextIdx = idx + delta
        return nextIdx >= 0 && nextIdx < fieldOrder(for: profile).count
    }

    // MARK: - Edit-Mode pre-fill

    private func applyExistingMeasurement(_ m: BodyMeasurement) {
        // Auch eine Zeile mit nur einem Teil der Pflicht-Umfaenge gilt als umfangslos (Review UI1-01).
        isEditingWeightOnlyEntry = m.neckCm == nil || m.waistCm == nil
            || (profiles.first?.profile == .female && m.hipCm == nil)
        weightKg   = m.weightKg
        neckCm     = m.neckCm
        waistCm    = m.waistCm
        hipCm      = m.hipCm
        shoulderCm = m.shoulderCm
        chestCm    = m.chestCm
        calfCm     = m.calfCm
        bicepsCm   = m.combinedUpperArmCm
        thighCm    = m.combinedThighCm
        prefilledBicepsCm = bicepsCm
        prefilledThighCm  = thighCm
    }

    // MARK: - Domain glue + validation

    /// Die Umfaenge, die die Navy-Formel fuer dieses Profil braucht, sind eingetragen.
    private func hasNavyInputs(_ sex: BodyFormulaProfile) -> Bool {
        (neckCm ?? 0) > 0 && (waistCm ?? 0) > 0 && (sex == .male || (hipCm ?? 0) > 0)
    }

    private func derivedMetrics(for profile: UserBodyProfile) -> DerivedBodyMetrics? {
        guard let weightKg, weightKg > 0, profile.heightCm > 0 else { return nil }
        return BodyCalculations.computeDerivedFields(
            weightKg: weightKg,
            heightCm: profile.heightCm,
            ageYears: profile.ageYears,
            profile: profile.profile,
            neckCm: neckCm,
            waistCm: waistCm,
            hipCm: hipCm
        )
    }

    /// Pflicht-Validation. Save-Button bleibt disabled bis alle
    /// geschlechtsspezifischen Pflichtfelder gefuellt UND > 0 sind.
    ///   Maenner: Gewicht, Hals, Taille
    ///   Frauen:  Gewicht, Hals, Taille, Hüfte
    private func canSave(profile: UserBodyProfile) -> Bool {
        // Dieselben Grenzen wie im Onboarding (Review UI1-19).
        guard let w = weightKg, BodyCalculations.plausibleWeightKg.contains(w) else { return false }
        if isEditingWeightOnlyEntry { return true }
        guard let n = neckCm, n > 0,
              let waist = waistCm, waist > 0
        else { return false }
        if profile.profile == .female {
            guard let h = hipCm, h > 0 else { return false }
        }
        return true
    }

    // MARK: - Save / Delete

    private func save(profile: UserBodyProfile) {
        guard !isSaving, !isDeletePending, let weightKg, canSave(profile: profile) else { return }
        isSaving = true
        saveErrorMessage = nil

        if let existing = editingMeasurement {
            // Rollback-Fix (Audit, gleicher Musterfehler wie `CardioGoalEditorView.save()`,
            // Commit 8bdb416): Schnappschuss ALLER Felder, die dieser Zweig potenziell anfasst,
            // VOR jeder Mutation - ein fehlgeschlagener `context.save()` unten liess bisher jedes
            // bereits geschriebene Feld auf `existing` stehen (bis zu 20 unbestaetigte Werte,
            // teils berechnet wie BMI/Koerperfett/FFMI), obwohl der Nutzer "Speichern
            // fehlgeschlagen" sah. Welche Teilmenge dieser Aufruf tatsaechlich schreibt, haengt
            // von den Prefill-Vergleichen in `BodyMeasurement.applyEdit` ab - der komplette
            // Schnappschuss macht ein Zurueckschreiben auf ein bereits korrektes Feld zu einem
            // harmlosen No-op, statt die Teilmenge nachzuverfolgen.
            let originalWeightKg = existing.weightKg
            let originalNeckCm = existing.neckCm
            let originalWaistCm = existing.waistCm
            let originalHipCm = existing.hipCm
            let originalShoulderCm = existing.shoulderCm
            let originalChestCm = existing.chestCm
            let originalCalfCm = existing.calfCm
            let originalUpperArmCm = existing.upperArmCm
            let originalUpperArmLeftCm = existing.upperArmLeftCm
            let originalUpperArmRightCm = existing.upperArmRightCm
            let originalThighCm = existing.thighCm
            let originalThighLeftCm = existing.thighLeftCm
            let originalThighRightCm = existing.thighRightCm
            let originalBmi = existing.bmi
            let originalNavyBodyFatPct = existing.navyBodyFatPct
            let originalDeurenbergBodyFatPct = existing.deurenbergBodyFatPct
            let originalSelectedBodyFatPct = existing.selectedBodyFatPct
            let originalFatFreeMassKg = existing.fatFreeMassKg
            let originalFfmi = existing.ffmi
            let originalNormalizedFfmi = existing.normalizedFfmi
            let originalBmr = existing.bmr

            existing.applyEdit(
                weightKg: weightKg, heightCm: profile.heightCm, profile: profile.profile,
                neckCm: neckCm, waistCm: waistCm, hipCm: hipCm,
                shoulderCm: shoulderCm, chestCm: chestCm, calfCm: calfCm,
                upperArmCm: bicepsCm, upperArmChanged: bicepsCm != prefilledBicepsCm,
                thighCm: thighCm, thighChanged: thighCm != prefilledThighCm
            )

            // TestingBot-Regressionscheck E01 (Deltiq-Abnahme, derselbe
            // Musterfehler wie `deleteCurrentMeasurement` unten und die
            // zwoelf in `docs/DELTIQ_DEVICE_ACCEPTANCE.md` dokumentierten
            // Faelle): ohne sofortigen `context.save()` haengt die
            // Persistenz dieser Bearbeitung an SwiftDatas implizitem
            // Autosave, der einen App-Kaltstart kurz danach nicht
            // zuverlaessig schon durchlaufen haben muss — die Aenderung
            // waere dann nach Neustart wieder auf dem alten Stand.
            do {
                try modelContext.save()
            } catch {
                // Rollback-Fix: alle 20 oben schnappschussten Felder zurueckschreiben, bevor der
                // Nutzer "Speichern fehlgeschlagen" sieht - sonst bliebe der unbestaetigte Entwurf
                // im Live-Objektgraphen stehen und ein spaeterer, unabhaengiger Save irgendwo
                // sonst in der App wuerde ihn versehentlich mitpersistieren.
                existing.weightKg = originalWeightKg
                existing.neckCm = originalNeckCm
                existing.waistCm = originalWaistCm
                existing.hipCm = originalHipCm
                existing.shoulderCm = originalShoulderCm
                existing.chestCm = originalChestCm
                existing.calfCm = originalCalfCm
                existing.upperArmCm = originalUpperArmCm
                existing.upperArmLeftCm = originalUpperArmLeftCm
                existing.upperArmRightCm = originalUpperArmRightCm
                existing.thighCm = originalThighCm
                existing.thighLeftCm = originalThighLeftCm
                existing.thighRightCm = originalThighRightCm
                existing.bmi = originalBmi
                existing.navyBodyFatPct = originalNavyBodyFatPct
                existing.deurenbergBodyFatPct = originalDeurenbergBodyFatPct
                existing.selectedBodyFatPct = originalSelectedBodyFatPct
                existing.fatFreeMassKg = originalFatFreeMassKg
                existing.ffmi = originalFfmi
                existing.normalizedFfmi = originalNormalizedFfmi
                existing.bmr = originalBmr
                saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
                isSaving = false
                return
            }

            // Was die App fuer diese Messung in Health abgelegt hatte, mitziehen (Review UI1-06).
            if !sharesTimestamp(existing) {
                let date = existing.date
                let weight = existing.weightKg
                let bodyFatPct = existing.bestBodyFatPct
                let fatFreeMassKg = existing.fatFreeMassKg
                Task { @MainActor in
                    await healthKit.replaceMeasurement(
                        weightKg: weight, bodyFatPct: bodyFatPct, fatFreeMassKg: fatFreeMassKg, date: date)
                }
            }

            lastSavedAt = Date()
            dismiss()
        } else {
            let measurement = BodyMeasurement.makeDerived(
                ageYears: profile.ageYears,
                weightKg: weightKg,
                heightCm: profile.heightCm,
                profile: profile.profile,
                neckCm: neckCm,
                waistCm: waistCm,
                hipCm: hipCm,
                shoulderCm: shoulderCm,
                chestCm: chestCm,
                upperArmCm: bicepsCm,
                thighCm: thighCm,
                calfCm: calfCm
            )
            modelContext.insert(measurement)
            do {
                try modelContext.save()
            } catch {
                modelContext.delete(measurement)
                saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
                isSaving = false
                return
            }

            lastSavedAt = measurement.date

            let bodyFatPct = measurement.bestBodyFatPct
            // Ein unveraendert aus Health uebernommenes Gewicht nicht als heutigen Wert zurueckschreiben (Review UI1-20).
            let weightFromHealth = weightCameFromHealth && weightKg == lastHealthFilledWeight
            Task { @MainActor in
                await healthKit.saveMeasurement(
                    weightKg: weightFromHealth ? nil : measurement.weightKg,
                    bodyFatPct: bodyFatPct,
                    fatFreeMassKg: measurement.fatFreeMassKg,
                    date: measurement.date
                )
            }

            resetFields()
            // New-Mode dismisst nicht (bleibt bewusst offen fuer den naechsten
            // Eintrag) -- der eigentliche Doppeltap-Schutz hier ist
            // `resetFields()` oben, das `canSave(profile:)` ueber `weightKg`
            // bereits wieder `false` macht. `isSaving` kann deshalb gefahrlos
            // zurueckgesetzt werden, statt den Haken dauerhaft zu sperren.
            isSaving = false
        }
    }

    /// TestingBot-Regressionscheck (Block A, Deltiq-Abnahme, siehe
    /// `PlansListView.deletePlans`-Doku): ohne sofortigen `context.save()`
    /// verlaesst sich die Loeschung auf SwiftDatas impliziten Autosave und
    /// kann einen kurz danach folgenden Kaltstart nicht ueberstehen — die
    /// geloeschte Messung waere dann wieder da.
    private func deleteCurrentMeasurement() -> Bool {
        guard let existing = editingMeasurement else { return false }
        let date = existing.date
        let sharedTime = sharesTimestamp(existing)
        do {
            // Erst alles Offene sichern: dann nimmt das rollback() unten nur die Loeschung zurueck (Review UI1-27).
            try modelContext.save()
        } catch {
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            return false
        }
        modelContext.delete(existing)
        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            return false
        }
        if !sharedTime {
            Task { @MainActor in await healthKit.deleteMeasurement(date: date) }
        }
        return true
    }

    /// Health findet die Eintraege der App nur ueber die Uhrzeit. Gibt es eine zweite Messung zur selben Zeit, bleiben
    /// sie unberuehrt, damit Bearbeiten oder Loeschen der einen nicht die Werte der anderen nimmt.
    private func sharesTimestamp(_ measurement: BodyMeasurement) -> Bool {
        let from = measurement.date.addingTimeInterval(-0.5)
        let to = measurement.date.addingTimeInterval(0.5)
        let sameTime = FetchDescriptor<BodyMeasurement>(predicate: #Predicate { $0.date >= from && $0.date <= to })
        return ((try? modelContext.fetchCount(sameTime)) ?? 2) > 1
    }

    private func scheduleMeasurementDelete() {
        guard editingMeasurement != nil else { return }
        deleteTask?.cancel()
        undoAction = { [self] in
            deleteTask?.cancel()
            withAnimation(.easeInOut(duration: 0.3)) { undoToast = nil }
            undoAction = nil
        }
        withAnimation(.easeInOut(duration: 0.3)) {
            undoToast = String(localized: "measurement.deleted.toast", bundle: .module)
        }
        deleteTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if commitPendingDelete() { dismiss() }
        }
    }

    /// Fuehrt die angebotene Loeschung aus. Auch beim Verlassen und beim Wechsel in den Hintergrund: sonst liefe sie
    /// spaeter gegen einen anderen Bildschirm oder gar nicht mehr (Review UI1-04).
    private func commitPendingDelete() -> Bool {
        guard isDeletePending else { return false }
        deleteTask?.cancel()
        undoAction = nil
        withAnimation(.easeInOut(duration: 0.3)) { undoToast = nil }
        return deleteCurrentMeasurement()
    }

    private func resetFields() {
        weightKg = nil
        neckCm   = nil
        waistCm  = nil
        hipCm    = nil
        shoulderCm = nil
        chestCm = nil
        bicepsCm = nil
        thighCm = nil
        calfCm = nil
    }

    // MARK: - HealthKit auto-fill (only in New-Mode)

    private func tryAutoFillFromHealthKit() async {
        guard !didAttemptHealthKitAutofill else { return }
        didAttemptHealthKitAutofill = true

        // Auf zwei Stellen, wie das Feld sie zeigt (Review UI1-24).
        guard healthKit.authorizationStatus == .sharingAuthorized,
              weightKg == nil,
              let kg = await healthKit.latestWeightKg()?.rounded(toDecimals: 2)
        else { return }

        if weightKg == nil {
            lastHealthFilledWeight = kg
            weightCameFromHealth = true
            weightKg = kg
        }
    }

    private func pullLatestWeightFromHealth() async {
        guard let kg = await healthKit.latestWeightKg()?.rounded(toDecimals: 2) else { return }
        lastHealthFilledWeight = kg
        weightCameFromHealth = true
        weightKg = kg
    }
}

// MARK: - History Row

/// `internal` statt `private` (UI-Ticket "Tab-Leiste vereinfachen",
/// 2026-11-06): `ProgressOverviewView`s Messungshistorie zeigt dieselbe
/// Zeile — kein zweiter, fast identischer Row-Typ fuer denselben Inhalt.
@available(iOS 17.0, macOS 14.0, *)
struct HistoryRow: View {
    let measurement: BodyMeasurement

    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    var body: some View {
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(measurement.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                if let kfa = measurement.bestBodyFatPct {
                    Text(String(
                        format: String(localized: "measurement.history.bodyFatAbbrev", bundle: .module),
                        kfa.truncated(to: 1).formattedTwoDecimals
                    ))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(unit.fromKgForDisplay(measurement.weightKg).truncated(to: 2).formattedTwoDecimals) \(unit.weightLabel)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .fitnessNumberStyle()
                if let biceps = measurement.combinedUpperArmCm {
                    Text(String(
                        format: String(localized: "measurement.history.biceps", bundle: .module),
                        unit.fromCm(biceps).truncated(to: 1).formattedTwoDecimals,
                        unit.heightLabel
                    ))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .fitnessNumberStyle()
                }
            }
        }
    }
}

/// Vergleichsbasis fuer `MeasurementView.isDirty`
/// — die neun Formularfelder, direkt nach dem Edit-Mode-Prefill erfasst
/// (siehe `fieldsAtOpen`). Kein `apply(to:)`: anders als die autosave-
/// Editoren dieser Epic schreibt `MeasurementView` Feldaenderungen NIE
/// direkt ins SwiftData-Model, sondern haelt sie als reinen Draft in
/// `@State` (wie `BodyDataEditorView`) — "Verwerfen" ist deshalb ein
/// einfaches `dismiss()`, das Model wurde nie angefasst. `internal` statt
/// `private`, damit gezielte Tests (siehe `Tests/DeltiqUITests`) die
/// Equatable-Semantik direkt pruefen koennen.
@available(iOS 17.0, macOS 14.0, *)
struct MeasurementFieldSnapshot: Equatable {
    // Explizite `= nil`-Defaults (statt nur `Double?`): macht den
    // synthetisierten memberwise `init()` garantiert parameterlos aufrufbar
    // (`fieldsAtOpen`s Default-Init oben) statt von einer impliziten
    // Optional-Default-Regel abzuhaengen.
    var weightKg: Double? = nil
    var neckCm: Double? = nil
    var waistCm: Double? = nil
    var hipCm: Double? = nil
    var shoulderCm: Double? = nil
    var chestCm: Double? = nil
    var bicepsCm: Double? = nil
    var thighCm: Double? = nil
    var calfCm: Double? = nil
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Männliches Profil") {
    NavigationStack {
        MeasurementView()
    }
    .modelContainer(PreviewSeed.maleProfileContainer)
    .environment(HealthKitController())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Weibliches Profil") {
    NavigationStack {
        MeasurementView()
    }
    .modelContainer(PreviewSeed.femaleProfileContainer)
    .environment(HealthKitController())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Kein Profil (Empty State)") {
    NavigationStack {
        MeasurementView()
    }
    .modelContainer(PreviewSeed.emptyContainer)
    .environment(HealthKitController())
}
#endif
#endif
