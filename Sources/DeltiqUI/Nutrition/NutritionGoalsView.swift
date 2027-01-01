#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Deltiq-Nutrition v1 (Task 5): Settings-Screen für die vier flachen,
/// optionalen Tagesziel-Felder auf `UserBodyProfile`. Jedes Feld ist direkt
/// an das (bereits `@Query`-geladene) Singleton-Profil gebunden — SwiftData
/// persistiert Aenderungen wie ueberall sonst im Repo automatisch, kein
/// eigenes ViewModel/Draft-Objekt noetig (Projekt-Konvention bei einfachen
/// Settings-Formularen ohne mehrstufige Validierung).
///
/// "Aus TDEE übernehmen" repliziert TDEEViews BMR/TDEE-Formel 1:1
/// (`BodyCalculations.bmrMifflinStJeor` → `BodyCalculations.tdee`) mit den
/// eigenen, kleinen Gewicht-/Aktivitätslevel-Eingaben dieses Screens und
/// schreibt das Ergebnis als EINMALIGEN Snapshot in `dailyCalorieGoalKcal` —
/// bewusst kein Live-Binding an eine reaktive TDEE-Berechnung, sonst würde
/// jede spätere Gewichts-/Aktivitätsänderung anderswo das bereits gesetzte
/// Kalorienziel unbemerkt verschieben.
@available(iOS 17.0, macOS 14.0, *)
public struct NutritionGoalsView: View {

    @Environment(\.dismiss) private var dismiss
    /// Review-Fix 4: `MacroProgressWidget` liest `UserBodyProfile` ueber eine
    /// EIGENE `ModelContainer`-Instanz in einem ANDEREN Prozess (siehe
    /// `SharedStore`/`MacroProgressWidget.loadProfile`) vom selben App-Group-
    /// Store auf der Platte - der explizite Save vor jedem Reload stellt
    /// sicher, dass das Widget nicht die alten Werte liest, bevor SwiftDatas
    /// eigenes Autosave dazu kommt.
    @Environment(\.modelContext) private var modelContext

    @Query private var profiles: [UserBodyProfile]

    @Query(sort: \BodyMeasurement.date, order: .reverse)
    private var measurements: [BodyMeasurement]

    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @State private var tdeeWeightKg: Double?
    /// Eigene Wahl; leer, solange nie gewählt wurde.
    @AppStorage("activity_level") private var activityRaw: String = ""
    @State private var activitySuggestion: ActivitySuggestion?

    private var tdeeActivity: ActivityLevel {
        ActivityLevel.effective(saved: activityRaw, suggestion: activitySuggestion)
    }

    private var weightUnit: WeightUnit { WeightUnit(rawSetting: weightUnitRaw) }

    /// Das Feld zeigt die eingestellte Einheit, gerechnet wird in kg (Review AN2-03).
    private var tdeeWeightBinding: Binding<Double?> {
        let unit = weightUnit
        return Binding(
            get: { tdeeWeightKg.map(unit.fromKgForInput) },
            set: { newValue in tdeeWeightKg = newValue.map { unit.toKgFromInput($0, keeping: tdeeWeightKg) } }
        )
    }

    @State private var tdeeGoalType: CalorieGoalType = .maintenance
    @State private var didPreselectGoalType = false
    /// Sehr niedriges Ziel, das noch auf die Rueckfrage wartet; das Profil ist bis dahin unveraendert.
    @State private var pendingLowGoal: AdoptedGoals?

    private struct AdoptedGoals {
        let kcal: Int
        let proteinG: Double
        let fatG: Double
        let carbG: Double
        let minimumKcal: Int
    }

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "calc.index.title", bundle: .module).uppercased(with: .current),
                title: String(localized: "nutrition.goals.title", bundle: .module),
                onBack: { dismiss() }
            )

            VStack(alignment: .leading, spacing: 18) {
                if let profile = profiles.first {
                    goalsCard(profile)
                    tdeeAdoptionCard(profile)
                } else {
                    DashboardEmptyState(
                        icon: "person.crop.circle.badge.exclamationmark",
                        title: "calc.tdee.noProfile.title",
                        description: "calc.tdee.noProfile.message"
                    )
                    .deltiqCardStyle()
                }
            }
            .deltiqScreen()
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        .background(ActivitySuggestionLoader(suggestion: $activitySuggestion))
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled()
        .keyboardDismissToolbar()
        .onAppear {
            // Nur eine Messung zaehlt als aktuelles Gewicht, nie das Zielgewicht (Review AN2-08).
            if tdeeWeightKg == nil {
                tdeeWeightKg = measurements.first?.weightKg
            }
            // Einmal je Oeffnen: eine eigene Wahl bleibt stehen, solange der Screen offen ist.
            if !didPreselectGoalType {
                didPreselectGoalType = true
                if let suggested = suggestedGoalType { tdeeGoalType = suggested }
            }
        }
        // Review-Fix 4 (Nachbesserung): ein `onDisappear`-only Reload wuerde
        // den Fall verpassen, dass die App per Home-Button in den Hintergrund
        // geht, waehrend der Screen noch sichtbar ist - SwiftUI feuert
        // `onDisappear` dabei NICHT (reine View-Hierarchie-Lebenszeit, keine
        // Scene-Phase). Jeder der vier `set:`-Closures in `goalsCard` ruft
        // `saveAndReloadMacroWidget()` deshalb direkt bei JEDEM Edit auf -
        // das ist der tatsaechliche Hauptpfad. `onDisappear` bleibt zusaetzlich
        // als Netz fuer jeden sonstigen Verlassens-Pfad (Zurueck-Chevron,
        // Swipe-Back).
        .onDisappear {
            saveAndReloadMacroWidget()
        }
        .alert(
            Text("nutrition.goals.lowCalorie.title", bundle: .module),
            isPresented: Binding(
                get: { pendingLowGoal != nil },
                set: { if !$0 { pendingLowGoal = nil } }
            ),
            presenting: pendingLowGoal
        ) { goals in
            Button {
                if let profile = profiles.first { apply(goals, to: profile) }
                pendingLowGoal = nil
            } label: {
                Text("nutrition.goals.lowCalorie.confirm", bundle: .module)
            }
            Button(role: .cancel) {
                pendingLowGoal = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { goals in
            Text(String(
                format: String(localized: "nutrition.goals.lowCalorie.message", bundle: .module),
                goals.kcal,
                goals.minimumKcal
            ))
        }
    }

    // MARK: Sections

    /// 0 oder weniger heisst „kein Ziel“, wie ein leeres Feld (Review AN1-07).
    private func positive<Value: Comparable & AdditiveArithmetic>(_ value: Value?) -> Value? {
        value.flatMap { $0 > .zero ? $0 : nil }
    }

    private func goalsCard(_ profile: UserBodyProfile) -> some View {
        let calorieLabel = String(localized: "nutrition.goals.calorie.label", bundle: .module)
        let proteinLabel = String(localized: "nutrition.goals.protein.label", bundle: .module)
        let carbsLabel = String(localized: "nutrition.goals.carbs.label", bundle: .module)
        let fatLabel = String(localized: "nutrition.goals.fat.label", bundle: .module)
        return DeltiqSection(String(localized: "nutrition.goals.title", bundle: .module).uppercased(with: .current)) {
            DeltiqControlRow(label: calorieLabel) {
                intField(calorieLabel, value: Binding(
                    get: { profile.dailyCalorieGoalKcal },
                    set: { profile.dailyCalorieGoalKcal = positive($0); saveAndReloadMacroWidget() }
                ))
            }
            DeltiqControlRow(label: proteinLabel) {
                decimalField(proteinLabel, value: Binding(
                    get: { profile.dailyProteinGoalG },
                    set: { profile.dailyProteinGoalG = positive($0); saveAndReloadMacroWidget() }
                ))
            }
            DeltiqControlRow(label: carbsLabel) {
                decimalField(carbsLabel, value: Binding(
                    get: { profile.dailyCarbGoalG },
                    set: { profile.dailyCarbGoalG = positive($0); saveAndReloadMacroWidget() }
                ))
            }
            DeltiqControlRow(label: fatLabel, showsDivider: false) {
                decimalField(fatLabel, value: Binding(
                    get: { profile.dailyFatGoalG },
                    set: { profile.dailyFatGoalG = positive($0); saveAndReloadMacroWidget() }
                ))
            }
        }
    }

    private func tdeeAdoptionCard(_ profile: UserBodyProfile) -> some View {
        // Nur ein moegliches Gewicht darf zum Ziel werden (Review AN2-05).
        let canAdopt = tdeeWeightKg.map { BodyCalculations.plausibleWeightKg.contains($0) } ?? false
        return DeltiqSection(String(localized: "calc.tdee.section.input", bundle: .module).uppercased(with: .current)) {
            let weightLabel = String(format: String(localized: "calc.tdee.weightLabel", bundle: .module),
                                     weightUnit.weightLabel)
            DeltiqControlRow(label: weightLabel) {
                decimalField(
                    weightLabel,
                    value: tdeeWeightBinding,
                    placeholder: weightUnit.weightPlaceholder(goalWeightKg: profile.goalWeightKg)
                )
            }
            if (tdeeWeightKg ?? 0) > 0, !canAdopt {
                hintRow(weightUnit.weightRangeHint)
            }
            DeltiqControlRow(
                label: String(localized: "calc.tdee.activity", bundle: .module),
                showsDivider: activitySuggestion == nil
            ) {
                Picker(selection: Binding(get: { tdeeActivity }, set: { activityRaw = $0.rawValue })) {
                    ForEach(ActivityLevel.allCases, id: \.self) { level in
                        Text(level.localizedName).tag(level)
                    }
                } label: { EmptyView() }
                .pickerStyle(.menu)
            }
            if let activitySuggestion {
                hintRow(activitySuggestion.localizedHint)
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "calc.tdee.goalType", bundle: .module))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                DeltiqSegmentedPicker(
                    options: CalorieGoalType.allCases.map {
                        DeltiqSegmentedOption($0, label: String(localized: $0.localizedName))
                    },
                    selection: $tdeeGoalType
                )
                if tdeeGoalType == suggestedGoalType, let hint = goalWeightHint(profile) {
                    Text(hint)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, canAdopt ? 10 : 4)
            .padding(.bottom, canAdopt ? 6 : 10)
            if canAdopt, let tdeeWeightKg {
                Button {
                    adoptFromTDEE(profile: profile, weightKg: tdeeWeightKg)
                } label: {
                    HStack {
                        Text("nutrition.goals.adoptFromTDEE.button", bundle: .module)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.deltiqOrangeText)
            }
        }
    }

    // MARK: Zielgewicht

    /// Cut oder Bulk, aus Zielgewicht und letzter Messung.
    private var suggestedGoalType: CalorieGoalType? {
        guard let profile = profiles.first else { return nil }
        let direction = GoalWeightDirection.towards(
            goalKg: profile.goalWeightKg,
            currentKg: measurements.first?.weightKg,
            heightCm: profile.heightCm
        )
        return direction.map { $0 == .lose ? CalorieGoalType.cut : .bulk }
    }

    /// Weg, Tempo und ungefaehre Dauer bis zum Zielgewicht.
    private func goalWeightHint(_ profile: UserBodyProfile) -> String? {
        let adjustment = tdeeGoalType.adjustmentKcal
        guard let goalKg = profile.goalWeightKg,
              let currentKg = measurements.first?.weightKg,
              let weeks = GoalWeightPace.weeks(fromKg: currentKg, toKg: goalKg, dailyKcalAdjustment: adjustment)
        else { return nil }
        let unit = WeightUnit(rawSetting: weightUnitRaw)
        // Wie im Profil, nicht abgeschnitten: gespeichert wird in kg auf 2 Stellen,
        // abgeschnitten stuenden getippte 176 lbs als 175,99 da.
        func text(_ kg: Double) -> String { "\(unit.fromKg(kg).formattedWeightInput()) \(unit.weightLabel)" }
        let pace = unit.fromKg(GoalWeightPace.kgPerWeek(dailyKcalAdjustment: adjustment)).truncated(to: 2)
        return String(
            format: String(localized: "nutrition.goals.goalWeight.hint", bundle: .module),
            text(currentKg),
            text(goalKg),
            "\(pace.formattedTwoDecimals) \(unit.weightLabel)",
            weeks
        )
    }

    // MARK: Actions

    /// Repliziert exakt TDEEViews Berechnung (BMR Mifflin-St Jeor → TDEE mit
    /// Aktivitätsfaktor) mit den eigenen Eingaben dieses Screens und schreibt
    /// das Ergebnis als EINMALIGEN Snapshot — kein Live-Binding, siehe
    /// Typ-Dokumentation oben.
    private func adoptFromTDEE(profile: UserBodyProfile, weightKg: Double) {
        let bmr = BodyCalculations.bmrMifflinStJeor(
            weightKg: weightKg,
            heightCm: profile.heightCm,
            ageYears: profile.ageYears,
            profile: profile.profile
        )
        let tdee = BodyCalculations.tdee(bmr: bmr, activityFactor: tdeeActivity.factor)
        let kcal = tdeeGoalType.dailyGoalKcal(tdee: tdee)

        // Makros: Protein pro kg Körpergewicht, Fett 25% der Kalorien, Carbs = Rest.
        let proteinG = (tdeeGoalType.proteinGPerKg * weightKg).truncated(to: 0)
        let fatG = (Double(kcal) * tdeeGoalType.fatKcalFraction / 9).truncated(to: 0)
        let carbG = max(0, (Double(kcal) - proteinG * 4 - fatG * 9) / 4).truncated(to: 0)
        let goals = AdoptedGoals(
            kcal: kcal, proteinG: proteinG, fatG: fatG, carbG: carbG,
            minimumKcal: BodyCalculations.minimumCalorieGoalKcal(for: profile.profile)
        )

        if BodyCalculations.isVeryLowCalorieGoal(goalKcal: kcal, tdee: tdee, profile: profile.profile) {
            pendingLowGoal = goals
        } else {
            apply(goals, to: profile)
        }
    }

    private func apply(_ goals: AdoptedGoals, to profile: UserBodyProfile) {
        profile.dailyCalorieGoalKcal = goals.kcal
        profile.dailyProteinGoalG = goals.proteinG
        profile.dailyFatGoalG = goals.fatG
        profile.dailyCarbGoalG = goals.carbG
        saveAndReloadMacroWidget()
    }

    /// Review-Fix 4: siehe `modelContext`-Kommentar oben - erst speichern,
    /// dann reloaden, gleiches Muster wie `AddMealView.reloadMacroWidget()`.
    private func saveAndReloadMacroWidget() {
        try? modelContext.save()
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: SharedStore.macroWidgetKind)
        #endif
    }

    // MARK: Field helpers (DEL-106-Muster, identisch zu TDEEView/CardioGoalEditorView)

    @ViewBuilder
    private func decimalField(_ label: String, value: Binding<Double?>, placeholder: String = "") -> some View {
        TextField(label, value: value, format: .number, prompt: placeholder.isEmpty ? nil : Text(placeholder))
            .decimalKeyboard()
            .multilineTextAlignment(.trailing)
            .font(.system(size: 15))
            .fitnessNumberStyle()
            .frame(maxWidth: 140)
    }

    @ViewBuilder
    private func intField(_ label: String, value: Binding<Int?>) -> some View {
        TextField(label, value: value, format: .number)
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .multilineTextAlignment(.trailing)
            .font(.system(size: 15))
            .fitnessNumberStyle()
            .frame(maxWidth: 140)
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit Profil") {
    NavigationStack {
        NutritionGoalsView()
    }
    .modelContainer(PreviewSeed.maleProfileContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Ohne Profil") {
    NavigationStack {
        NutritionGoalsView()
    }
    .modelContainer(PreviewSeed.emptyContainer)
}
#endif
#endif
