#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Combine
import DeltiqCore
import DeltiqData
import DeltiqAI

/// Reine, UI-unabhaengige Gruppierung/Summierung ueber bereits
/// geladene `[MealEntry]`. Synchron, kein `ModelContext`-Zugriff — der
/// Caller (`NutritionDayView`) liefert die Tages-Auswahl per `@Query` +
/// In-Memory-Filter, exakt das gleiche Prinzip wie
/// `WaterTrackerView.todayEntries` (siehe dortiger Kommentar zu
/// `Calendar.startOfDay` + `#Predicate`-Unzuverlaessigkeit).
@available(iOS 17.0, macOS 14.0, *)
public enum NutritionDayAggregator {
    public static func grouped(meals: [MealEntry]) -> [MealType: [MealEntry]] {
        Dictionary(grouping: meals, by: \.mealType)
    }

    /// OFF-01: `true`, sobald an mindestens einer Position mindestens ein
    /// Naehrwert unbekannt ist — dann sind die Tagessummen lueckenhaft und
    /// die UI sagt das (statt eine zu kleine Zahl als Tatsache zu zeigen).
    public static func hasUnknownNutrients(meals: [MealEntry]) -> Bool {
        meals.contains { meal in meal.items.contains { $0.nutrientsSnapshot.partiallyKnown } }
    }

    public static func dailyTotal(meals: [MealEntry]) -> NutrientValues {
        NutrientValues.sum(meals.flatMap { $0.items.map(\.nutrientsSnapshot) })
    }
}

/// Task F: pure gating for the optional AI insight section — visible exactly
/// when the local AI is `.available` AND the selected day has at least one
/// meal (Brief). Pulled out as a free function (no SwiftUI/SwiftData) so the
/// exact condition can be unit-tested without instantiating the view.
@available(iOS 17.0, macOS 14.0, *)
enum NutritionInsightVisibility {
    static func isVisible(availability: NutritionAIAvailability, hasMeals: Bool) -> Bool {
        availability == .available && hasMeals
    }
}

/// Tagesuebersicht ueber alle erfassten Mahlzeiten eines Tages.
/// Datumsnavigation (ein Tag vor/zurueck), Sektionen pro `MealType` (nur
/// gerendert wenn sie Mahlzeiten enthaelt), Tagessumme, Fortschrittsbalken
/// NUR fuer tatsaechlich gesetzte Ziele aus `UserBodyProfile` (Task 5, vier
/// unabhaengige Felder) und ein Empty State fuer Tage ohne Eintraege.
@available(iOS 17.0, macOS 14.0, *)
public struct NutritionDayView: View {

    @Environment(\.dismiss) private var dismiss
    // Task F: explicit UI locale instead of NutritionAIService's `.current`
    // default, same reasoning as AddMealView (Task E review, M2).
    @Environment(\.locale) private var locale
    // Phase 4.1 (2026-10-31): Einstieg in MealPlannerView; nur wenn als Tab-Root
    // eingebettet (dann existiert AppNavigation garantiert im Environment).
    @Environment(AppNavigation.self) private var navigation

    @Query private var profiles: [UserBodyProfile]

    /// Alle Mahlzeiten (chronologisch absteigend) — die View filtert auf den
    /// ausgewaehlten Tag client-seitig herunter. Gleiches Prinzip wie
    /// `WaterTrackerView.allEntries`/`todayEntries`.
    @Query(sort: \MealEntry.date, order: .reverse)
    private var allMeals: [MealEntry]

    /// Fuer `resolvedMealItemName` — ein
    /// katalogbasierter Mahlzeit-Eintrag muss seinen Namen per aktueller
    /// `FoodCatalogEntry` (locale-abhaengig), nicht per eingefrorenem
    /// `nameSnapshot` zeigen.
    @Query(sort: \FoodCatalogEntry.catalogID)
    private var catalogEntries: [FoodCatalogEntry]

    @State private var selectedDate: Date = Date()
    /// Wann die App zuletzt "heute" gesehen hat - steht die Auswahl darauf, geht sie mit dem Tageswechsel mit.
    @State private var lastSeen: Date = Date()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingAddMeal = false
    @State private var showingGoals = false
    @State private var editingMeal: MealEntry?
    @State private var showingDatePicker = false

    // Task F: optional local AI coaching text. `nil` = not (yet) shown, either
    // still generating or the last attempt failed (`insightFailed`) — the rest
    // of the screen (totals, goals, meal list) never depends on any of this.
    @State private var insightText: String?
    @State private var isGeneratingInsight = false
    @State private var insightFailed = false
    /// Zaehlt "Erneut versuchen"; Teil von `InsightContext`, damit `.task(id:)` neu laeuft.
    @State private var insightAttempt = 0

    /// main-navigation Plan, 2026-10-22, Task 1: seit diesem Tab-Root-Einsatz
    /// braucht der Screen zwei Modi, analog zu `MeasurementView.isEditMode`
    /// (Tab-Root -> kein Zurueck-Chevron, der sonst nichts taete). `true`
    /// wird vom Ernaehrungs-Tab-Root in `RootView.MainTabView`
    /// (`NutritionDayView(isTabRoot: true)`) gesetzt — der fruehere
    /// Dashboard-Push wurde in Task 2 durch einen Tab-Wechsel
    /// (`navigation.selectedTab = .nutrition`) ersetzt. `false` bleibt der
    /// Default fuer jedes andere Embedding, aktuell nur die Previews unten.
    private let isTabRoot: Bool

    public init(isTabRoot: Bool = false) {
        self.isTabRoot = isTabRoot
    }

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.nutrition", bundle: .module).uppercased(with: .current),
                title: String(localized: "nutrition.day.title", bundle: .module),
                onBack: isTabRoot ? nil : { dismiss() },
                actions: [
                    DeltiqHeaderAction(
                        systemImage: "plus",
                        accessibilityLabel: String(localized: "nutrition.day.addMeal.button", bundle: .module)
                    ) {
                        if isTabRoot {
                            appendAddMeal()
                        } else {
                            showingAddMeal = true
                        }
                    },
                    DeltiqHeaderAction(
                        systemImage: "gearshape",
                        accessibilityLabel: String(localized: "nutrition.day.goals.button", bundle: .module)
                    ) {
                        if isTabRoot {
                            navigation.nutritionPath.append(MealPlannerRoute.goals)
                        } else {
                            showingGoals = true
                        }
                    }
                ] + (isTabRoot ? [
                    DeltiqHeaderAction(
                        systemImage: "fork.knife.circle",
                        accessibilityLabel: String(localized: "nutrition.day.mealPlanner.button", bundle: .module)
                    ) {
                        navigation.nutritionPath.append(MealPlannerRoute.planner)
                    }
                ] : [])
            )

            VStack(alignment: .leading, spacing: 18) {
                dateNavCard
                dayTotalCard
                if let profile = profiles.first {
                    goalsProgressSection(profile)
                }
                if mealsForSelectedDate.isEmpty {
                    emptyState
                } else {
                    mealSections
                }
                if showsInsightSection {
                    insightSection
                }
            }
            .deltiqScreen(scrollToTopTrigger: navigation.scrollToTopTrigger[.nutrition])
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        .deltiqSwipeBackEnabled()
        // Fix-Runde 1 (Finding 1): als Tab-Root ueberlebt dieser Screen
        // TabView-Selektionswechsel (siehe `isTabRoot`-Doku oben) -
        // `selectedDate` wurde daher nie auf "heute" zurueckgesetzt, wenn
        // der User zu einem frueheren Tag navigiert, den Tab wechselt und
        // zurueckkehrt (Spec: "Standarddatum: heute"). `.onAppear` feuert
        // bei jedem Tab-(Wieder-)Eintritt erneut — anders als bei einem
        // Sheet oder einem gepushten Child —, daher NUR hier gated auf
        // `isTabRoot`, nicht bei jedem Embedding (z.B. nicht beim
        // Dashboard-Push, falls der je zurueckkaeme).
        .onAppear {
            if isTabRoot {
                selectedDate = Date()
                lastSeen = Date()
            }
        }
        // Ueber Nacht offen: ohne das bliebe die Ansicht auf gestern und "+" buchte dorthin (Review AN1-01).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { followToday() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            followToday()
        }
        // Task F: re-generates only when the underlying facts actually
        // change (not on every re-render) — `.task(id:)` also cancels any
        // in-flight generation for the previous id first, so there's never
        // more than one concurrent request from this screen.
        .task(id: insightContext) {
            await loadInsight()
        }
        .sheet(isPresented: $showingAddMeal) {
            AddMealView(date: SelectedDay.moment(on: selectedDate, at: Date()))
        }
        .sheet(isPresented: $showingGoals) {
            NutritionGoalsView()
        }
        .sheet(item: $editingMeal) { meal in
            AddMealView(editing: meal)
        }
        .sheet(isPresented: $showingDatePicker) {
            datePickerSheet
        }
    }

    /// `.graphical` DatePicker, dismissed
    /// explizit ueber "Fertig" statt sofort beim ersten Tag-Tap - gleiches
    /// Bestaetigungs-Prinzip wie jeder andere Editor in diesem Designsystem
    /// (kein stiller Auto-Dismiss). `selectedDate` ist dieselbe Quelle, die
    /// die Pfeile (`changeDay`) schon verwenden - bereits erfasste Mahlzeiten
    /// werden rein ueber dieses eine Binding gefiltert (`filteredMeals`
    /// unten), nie dupliziert oder umgeschrieben.
    private var datePickerSheet: some View {
        NavigationStack {
            DatePicker(
                String(localized: "summary.date", bundle: .module),
                selection: $selectedDate,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            .padding()
            .background(Color.Deltiq.background.ignoresSafeArea())
            .navigationTitle(Text("summary.date", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        showingDatePicker = false
                    } label: {
                        Text("common.done", bundle: .module)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: Sections

    private var dateNavCard: some View {
        DeltiqCard {
            HStack {
                Button {
                    changeDay(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.deltiqOrangeText)
                        .frame(width: 32, height: 32)
                        .background(Color.Deltiq.fill)
                        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("common.previousDay", bundle: .module))

                Spacer()

                Button {
                    showingDatePicker = true
                } label: {
                    Text(selectedDate.formatted(date: .abbreviated, time: .omitted))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.primary)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    changeDay(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.deltiqOrangeText)
                        .frame(width: 32, height: 32)
                        .background(Color.Deltiq.fill)
                        .clipShape(RoundedRectangle(cornerRadius: Deltiq.Radius.input, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("common.nextDay", bundle: .module))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var dayTotalCard: some View {
        let total = dailyTotal
        return DeltiqCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(localized: "nutrition.day.total.label", bundle: .module).uppercased(with: .current))
                    // HIG-Fix (apple-design-Skill-Audit): 10pt lag 1pt unter
                    // Apples iOS-Minimum von 11pt (typography.md).
                    .font(.system(size: 11, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(Color.deltiqOrangeText)
                nutrientRow(String(localized: "nutrition.goals.calorie.label", bundle: .module), value: total.kcal, unit: "kcal")
                nutrientRow(String(localized: "nutrition.goals.protein.label", bundle: .module), value: total.proteinG, unit: "g")
                nutrientRow(String(localized: "nutrition.goals.carbs.label", bundle: .module), value: total.carbsG, unit: "g")
                nutrientRow(String(localized: "nutrition.goals.fat.label", bundle: .module), value: total.fatG, unit: "g")
                // OFF-01: Die Tagessumme ist nur vollstaendig, wenn jeder
                // einzelne Wert bekannt ist. Sonst sagen wir das hier
                // ausdruecklich, statt eine zu kleine Zahl als Tatsache
                // hinzustellen.
                if total.partiallyKnown || NutritionDayAggregator.hasUnknownNutrients(meals: mealsForSelectedDate) {
                    Text("nutrition.day.total.incomplete", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// OFF-01: Unbekannte Werte erscheinen als „-" (ueber
    /// `NutritionDisplay.unknownValue`), nie als 0.
    private func nutrientRow(_ label: String, value: KnownValue, unit: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 15))
                .foregroundStyle(Color.primary)
            Spacer()
            Text(NutritionDisplay.text(value, unit: unit))
                .foregroundStyle(Color.Deltiq.textSecondary)
                .fitnessNumberStyle()
        }
    }

    /// Nur gerenderte Ziele (Spec 7, "Tagesziele"): vier unabhaengige
    /// Conditionals statt eines All-oder-Nichts-Blocks — jedes
    /// `UserBodyProfile`-Zielfeld ist einzeln optional (Task 5).
    @ViewBuilder
    private func goalsProgressSection(_ profile: UserBodyProfile) -> some View {
        let total = dailyTotal
        let rows = goalRows(profile, total: total)
        if !rows.isEmpty {
            DeltiqSection(String(localized: "nutrition.goals.title", bundle: .module).uppercased(with: .current)) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    goalProgressRow(row, showsDivider: index < rows.count - 1)
                }
                // OFF-01: mindestens ein Ziel-Fortschritt ist unbekannt, weil
                // die Tagessumme dieser Dimension unvollstaendig ist.
                if rows.contains(where: { $0.current.isUnknown }) {
                    Text("nutrition.day.total.incomplete", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                }
            }
        }
    }

    private func goalProgressRow(_ row: GoalRow, showsDivider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(row.label)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.primary)
                    Spacer()
                    // OFF-01: unbekannte Tagessumme → "– / 150 g", kein
                    // Fortschrittsbalken (er wuerde 0 % suggerieren).
                    if let current = row.current.value {
                        Text("\(current.truncated(to: 0).formattedTwoDecimals) / \(row.goal.truncated(to: 0).formattedTwoDecimals) \(row.unit)")
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fitnessNumberStyle()
                    } else {
                        Text("\(NutritionDisplay.unknownValue) / \(row.goal.truncated(to: 0).formattedTwoDecimals) \(row.unit)")
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fitnessNumberStyle()
                    }
                }
                if row.current.value != nil {
                    ProgressView(value: row.fraction)
                        .tint(Color.deltiqOrange)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            if showsDivider {
                Rectangle()
                    .fill(Color.Deltiq.divider)
                    .frame(height: 1)
            }
        }
    }

    /// Task F: optional local coaching/analysis text. Never rendered unless
    /// `showsInsightSection` is true (Brief: AI available AND day has >=1
    /// meal) — while generation is pending this shows a spinner, after a failed
    /// attempt one line with retry (Review AN1-12), never an invented number.
    private var insightSection: some View {
        DeltiqSection(String(localized: "nutrition.day.insight.header", bundle: .module).uppercased(with: .current)) {
            VStack(alignment: .leading, spacing: 6) {
                if isGeneratingInsight && insightText == nil {
                    ProgressView()
                } else if let insightText {
                    Text(insightText)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.primary)
                } else if insightFailed {
                    Text("nutrition.day.insight.failed", bundle: .module)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                    Button {
                        insightAttempt += 1
                    } label: {
                        Text("nutrition.day.insight.retry", bundle: .module)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                }
                // Mandatory, visible labeling (Brief): every AI-generated
                // text must carry this — never unlabeled AI text next to the
                // deterministic numbers above.
                Text("nutrition.day.insight.disclaimer", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        DashboardEmptyState(
            icon: "fork.knife",
            title: "nutrition.day.empty.title",
            description: "nutrition.day.empty.message",
            ctaTitle: "nutrition.day.addMeal.button",
            ctaAction: {
                if isTabRoot {
                    appendAddMeal()
                } else {
                    showingAddMeal = true
                }
            }
        )
        .deltiqCardStyle()
    }

    private var mealSections: some View {
        ForEach(MealType.allCases, id: \.self) { type in
            if let meals = grouped[type], !meals.isEmpty {
                mealTypeSection(type, meals: meals)
            }
        }
    }

    private func mealTypeSection(_ type: MealType, meals: [MealEntry]) -> some View {
        DeltiqSection(String(localized: String.LocalizationValue(type.localizationKey), bundle: .module).uppercased(with: .current)) {
            ForEach(Array(meals.enumerated()), id: \.element.persistentModelID) { index, meal in
                mealEntryRow(meal, showsDivider: index < meals.count - 1)
            }
        }
    }

    private func mealEntryRow(_ meal: MealEntry, showsDivider: Bool) -> some View {
        Button {
            if isTabRoot {
                navigation.nutritionPath.append(AddMealRoute.editMeal(meal))
            } else {
                editingMeal = meal
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(meal.items.enumerated()), id: \.element.persistentModelID) { _, item in
                            Text(resolvedMealItemName(nameSnapshot: item.nameSnapshot, catalogID: item.catalogID, catalogEntries: catalogEntries))
                                .font(.system(size: 15))
                                .foregroundStyle(Color.primary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(NutritionDisplay.text(mealTotal(meal).kcal, unit: "kcal"))
                            .font(.system(size: 15))
                            .foregroundStyle(Color.Deltiq.textSecondary)
                            .fitnessNumberStyle()
                        Text(meal.date.formatted(date: .omitted, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textTertiary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                // Ohne contentShape war nur der
                // Icon-/Namens-Bereich links tappbar, nicht der Spacer/
                // kcal-Bereich rechts — derselbe Fund wie beim Dashboard-
                // Nutrition-Tile, siehe dortigen Kommentar.
                .contentShape(Rectangle())
                if showsDivider {
                    Rectangle()
                        .fill(Color.Deltiq.divider)
                        .frame(height: 1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: Derived

    private var mealsForSelectedDate: [MealEntry] {
        let start = Calendar.current.startOfDay(for: selectedDate)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return [] }
        return allMeals.filter { $0.date >= start && $0.date < end }
    }

    private var grouped: [MealType: [MealEntry]] {
        NutritionDayAggregator.grouped(meals: mealsForSelectedDate)
    }

    private var dailyTotal: NutrientValues {
        NutritionDayAggregator.dailyTotal(meals: mealsForSelectedDate)
    }

    private func mealTotal(_ meal: MealEntry) -> NutrientValues {
        NutritionDayAggregator.dailyTotal(meals: [meal])
    }

    // MARK: Task F — optional AI insight

    private var insightGenerator: NutritionInsightGenerator {
        // I2: `locale` passed to both the service (availability check) AND
        // the generator itself (the explicit language directive in its
        // instructions) — see `NutritionInsightGenerator`'s doc comment.
        NutritionInsightGenerator(service: NutritionAIService(locale: locale), locale: locale)
    }

    private var showsInsightSection: Bool {
        NutritionInsightVisibility.isVisible(
            availability: insightGenerator.availability(),
            hasMeals: !mealsForSelectedDate.isEmpty
        )
    }

    /// Identifies "the facts the insight is about" — `.task(id:)` re-runs
    /// `loadInsight()` only when one of these actually changes (new day,
    /// a meal added/edited/removed, a goal changed, or the app's language
    /// changed), never on every unrelated re-render.
    private struct InsightContext: Equatable {
        let day: Date
        let total: NutrientValues
        let calorieGoal: Int?
        let proteinGoal: Double?
        let carbGoal: Double?
        let fatGoal: Double?
        /// Bug-Report ("KI-Analyse bleibt nach Sprachwechsel in der alten
        /// Sprache"): without this, switching the app's language while
        /// already on this screen left `.task(id:)`'s id unchanged (day/
        /// totals/goals didn't change), so `loadInsight()` never re-ran and
        /// the stale, wrong-language `insightText` from before the switch
        /// just stayed on screen.
        let languageCode: String
        /// Review AN1-12: "Erneut versuchen" aendert nur diesen Wert.
        let attempt: Int
    }

    private var insightContext: InsightContext {
        let profile = profiles.first
        return InsightContext(
            day: Calendar.current.startOfDay(for: selectedDate),
            total: dailyTotal,
            calorieGoal: profile?.dailyCalorieGoalKcal,
            proteinGoal: profile?.dailyProteinGoalG,
            carbGoal: profile?.dailyCarbGoalG,
            fatGoal: profile?.dailyFatGoalG,
            languageCode: locale.language.languageCode?.identifier ?? "en",
            attempt: insightAttempt
        )
    }

    /// Alle gemerkten Texte liegen unter diesem einen Schluessel (Review AN1-13).
    /// Bump the version suffix when prompt or model changes to invalidate cached results.
    private static let insightCacheDefaultsKey = "nut_insight_cache_v4"

    /// Fuer welche Werte, Ziele und Sprache ein gemerkter Text gilt. Ohne die Sprache lieferte ein
    /// Sprachwechsel den alten, falschsprachigen Text.
    private func insightSignature(_ ctx: InsightContext) -> String {
        let values: [Double?] = [
            ctx.total.kcal.value, ctx.total.proteinG.value, ctx.total.carbsG.value, ctx.total.fatG.value,
            ctx.calorieGoal.map(Double.init), ctx.proteinGoal, ctx.carbGoal, ctx.fatGoal
        ]
        return ([ctx.languageCode] + values.map { $0.map { String($0.rounded()) } ?? "-" }).joined(separator: "_")
    }

    private var storedInsights: [String: [String]] {
        UserDefaults.standard.dictionary(forKey: Self.insightCacheDefaultsKey) as? [String: [String]] ?? [:]
    }

    private func storeInsight(_ text: String, day: Int, signature: String) {
        let defaults = UserDefaults.standard
        // Bis Version 3 hatte jeder Stand einen eigenen Schluessel; die alten raeumen wir weg.
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix("nut_insight_") && key != Self.insightCacheDefaultsKey {
            defaults.removeObject(forKey: key)
        }
        defaults.set(NutritionInsightCache.storing(text, day: day, signature: signature, in: storedInsights),
                     forKey: Self.insightCacheDefaultsKey)
    }

    /// Computes the deterministic percent-of-goal/remaining fact for one
    /// nutrient via the shared `NutritionCalculations.goalProgress` (same
    /// formula as `GoalRow.fraction` above) and hands it to the AI prompt as
    /// a plain pre-computed number — the model never calculates this itself.
    /// `nil` whenever the goal itself is `nil`/not set.
    private func insightGoalProgress(current currentValue: KnownValue, goal: Double?) -> NutritionInsightInput.GoalProgress? {
        // OFF-01: ohne bekannte Tagessumme keine Prozent-/Restaussage an die KI.
        guard let current = currentValue.value,
              let goal,
              let progress = NutritionCalculations.goalProgress(current: current, goal: goal) else { return nil }
        let overage = max(current - goal, 0)
        return NutritionInsightInput.GoalProgress(percent: progress.percent, remaining: progress.remaining, overage: overage)
    }

    /// Minimal context only (Brief: "nur die fuer DIESE Analyse noetigen
    /// Werte") — the day's total plus whichever goals are actually set, never
    /// the full meal history.
    private func loadInsight() async {
        guard showsInsightSection else { return }
        let context = insightContext
        let day = Int(context.day.timeIntervalSinceReferenceDate)
        let signature = insightSignature(context)

        // Serve from cache when data hasn't changed — avoids redundant API
        // calls on tab switch and app restart. Invalidated automatically when
        // a total, a goal or the language changes.
        if let cached = NutritionInsightCache.text(in: storedInsights, day: day, signature: signature) {
            insightText = cached
            insightFailed = false
            return
        }

        insightText = nil
        insightFailed = false
        let isToday = Calendar.current.isDateInToday(context.day)
        let hourOfDay = isToday ? Calendar.current.component(.hour, from: Date()) : nil
        let input = NutritionInsightInput(
            totalKcal: context.total.kcal.value,
            totalProteinG: context.total.proteinG.value,
            totalCarbsG: context.total.carbsG.value,
            totalFatG: context.total.fatG.value,
            calorieGoalKcal: context.calorieGoal,
            proteinGoalG: context.proteinGoal,
            carbGoalG: context.carbGoal,
            fatGoalG: context.fatGoal,
            calorieGoalProgress: insightGoalProgress(current: context.total.kcal, goal: context.calorieGoal.map(Double.init)),
            proteinGoalProgress: insightGoalProgress(current: context.total.proteinG, goal: context.proteinGoal),
            carbGoalProgress: insightGoalProgress(current: context.total.carbsG, goal: context.carbGoal),
            fatGoalProgress: insightGoalProgress(current: context.total.fatG, goal: context.fatGoal),
            timeOfDayHour: hourOfDay
        )
        isGeneratingInsight = true
        // `.unavailable` can't happen here (just checked by `showsInsightSection`
        // above), and any other failure (e.g. guardrail refusal) leaves
        // `insightText` nil — the rest of the screen is unaffected either way.
        let result = try? await insightGenerator.generateInsight(for: input)
        // M2 fix: `.task(id:)` cancels this task when the user navigates to a
        // different day while generation is still in flight, but a cancelled
        // task's own code keeps running unless it checks for that itself — a
        // stale completion must never clear the spinner or write text for
        // what is by then the wrong day.
        guard !Task.isCancelled else { return }
        isGeneratingInsight = false
        if let result { storeInsight(result, day: day, signature: signature) }
        insightText = result
        insightFailed = result == nil
    }

    private struct GoalRow {
        let label: String
        /// OFF-01: `.unknown`, sobald die Tagessumme dieser Dimension nicht
        /// vollstaendig ist.
        let current: KnownValue
        let goal: Double
        let unit: String

        // Shared with the AI insight prompt's percent/remaining facts — see
        // `NutritionCalculations.GoalProgress`'s doc comment.
        var fraction: Double {
            guard let current = current.value else { return 0 }
            return NutritionCalculations.goalProgress(current: current, goal: goal)?.fraction ?? 0
        }
    }

    private func goalRows(_ profile: UserBodyProfile, total: NutrientValues) -> [GoalRow] {
        var rows: [GoalRow] = []
        if let goal = profile.dailyCalorieGoalKcal {
            rows.append(GoalRow(label: String(localized: "nutrition.goals.calorie.label", bundle: .module), current: total.kcal, goal: Double(goal), unit: "kcal"))
        }
        if let goal = profile.dailyProteinGoalG {
            rows.append(GoalRow(label: String(localized: "nutrition.goals.protein.label", bundle: .module), current: total.proteinG, goal: goal, unit: "g"))
        }
        if let goal = profile.dailyCarbGoalG {
            rows.append(GoalRow(label: String(localized: "nutrition.goals.carbs.label", bundle: .module), current: total.carbsG, goal: goal, unit: "g"))
        }
        if let goal = profile.dailyFatGoalG {
            rows.append(GoalRow(label: String(localized: "nutrition.goals.fat.label", bundle: .module), current: total.fatG, goal: goal, unit: "g"))
        }
        return rows
    }

    // MARK: Actions

    /// "+" auf dem Tab: der gewaehlte Tag mit der Uhrzeit von jetzt, nicht der von frueher.
    private func appendAddMeal() {
        let date = SelectedDay.moment(on: selectedDate, at: Date())
        navigation.nutritionPath.append(AddMealRoute.addMeal(date: date, mealType: .suggested(for: date)))
    }

    private func followToday() {
        let now = Date()
        selectedDate = SelectedDay.followingToday(selectedDate, lastSeen: lastSeen, now: now)
        lastSeen = now
    }

    private func changeDay(by offset: Int) {
        guard let newDate = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { return }
        selectedDate = newDate
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit Mahlzeiten") {
    let container = try! ModelContainer(
        for: Schema(AppSchema.types),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let ctx = container.mainContext
    ctx.insert(UserBodyProfile(
        birthDate: Calendar.current.date(byAdding: .year, value: -32, to: Date()) ?? Date(),
        heightCm: 180,
        profile: .male,
        goalWeightKg: 78,
        environment: .gym
    ))
    let breakfast = MealEntry(date: Date(), mealType: .breakfast)
    ctx.insert(breakfast)
    ctx.insert(MealItem(catalogID: nil, nameSnapshot: "Haferflocken", quantity: 80, unit: .gram,
                         nutrients: NutrientValues(kcal: 300, proteinG: 10, carbsG: 50, fatG: 6), meal: breakfast))
    let lunch = MealEntry(date: Date(), mealType: .lunch)
    ctx.insert(lunch)
    ctx.insert(MealItem(catalogID: nil, nameSnapshot: "Haehnchenbrust", quantity: 150, unit: .gram,
                         nutrients: NutrientValues(kcal: 250, proteinG: 45, carbsG: 0, fatG: 5), meal: lunch))
    return NavigationStack {
        NutritionDayView()
    }
    .modelContainer(container)
    .environment(AppNavigation())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Leerer Tag") {
    let container = try! ModelContainer(
        for: Schema(AppSchema.types),
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    return NavigationStack {
        NutritionDayView()
    }
    .modelContainer(container)
    .environment(AppNavigation())
}
#endif
#endif
