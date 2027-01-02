import WidgetKit
import SwiftUI
import SwiftData
import DeltiqActivities
import DeltiqCore
import DeltiqData

// P1: Makro-Fortschritts-Widget (Home Screen, systemSmall/systemMedium).
//
// Gleiches Daten-/Lese-Prinzip wie WaterTrackerWidget (siehe dortige Doku):
//   * Lesen: TimelineProvider oeffnet den App-Group-Store read-only-artig
//     (SharedStore.widgetContainer()) und summiert die heutigen
//     MealItem-Snapshots (kcal/Protein/Kohlenhydrate/Fett) ueber alle
//     MealEntrys des Tages — gleiche Tagesgrenze [heute 00:00, morgen 00:00)
//     wie `NutritionDayView.mealsForSelectedDate`. Ziele kommen aus
//     `UserBodyProfile`, mit Fallback auf feste Durchschnittswerte, wenn
//     (noch) kein eigenes Ziel gesetzt ist — anders als
//     `NutritionDayView.goalRows` (die eine Zeile ganz ausblendet, wenn kein
//     Ziel gesetzt ist), kann ein Home-Screen-Widget eine Kachel nicht
//     einfach weglassen, es zeigt also IMMER einen Ring/Balken, notfalls
//     gegen einen sinnvollen Default. Die Fallback-REGEL selbst
//     (`NutritionCalculations.macroTarget`) ist dort getestet, nicht hier —
//     dieses Target hat kein SPM-/Xcode-Testziel (siehe `macroTarget`s
//     Doc-Kommentar).
//   * Schreiben: dieses Widget hat (anders als das Wasser-Widget) keinen
//     eigenen Log-Intent — Mahlzeiten werden ausschliesslich in der App
//     erfasst. Die App stoesst nach jedem Speichern per
//     `WidgetCenter.reloadTimelines(ofKind: SharedStore.macroWidgetKind)`
//     einen Refresh an (siehe `AddMealView.reloadMacroWidget`).
//   * Store fehlt: gleiche Disziplin wie WaterTrackerWidget —
//     `storeAvailable = false`, Hinweistext, KEIN eigenes Anlegen eines
//     (leeren) Stores (siehe `SharedStore`-Typ-Doku).

// MARK: - Timeline

struct MacroWidgetEntry: TimelineEntry {
    let date: Date
    let kcal: Double
    let targetKcal: Double
    let protein: Double
    let targetProtein: Double
    let carbs: Double
    let targetCarbs: Double
    let fat: Double
    let targetFat: Double
    let storeAvailable: Bool
    var appearance: AppearancePreference = .fromApp
}

struct MacroWidgetProvider: TimelineProvider {
    // Einzige Wahrheit: `NutritionCalculations` (DeltiqCore) — dort auch
    // getestet (`NutritionCalculationsTests`). Diese Konstanten leiten nur
    // weiter, damit der Provider (wie im Task-Brief vorgesehen) seine
    // eigenen `default*Target`-Properties traegt.
    static let defaultKcalTarget: Double = NutritionCalculations.defaultDailyKcalGoal
    static let defaultProteinTarget: Double = NutritionCalculations.defaultDailyProteinGoalG
    static let defaultCarbsTarget: Double = NutritionCalculations.defaultDailyCarbsGoalG
    static let defaultFatTarget: Double = NutritionCalculations.defaultDailyFatGoalG

    func placeholder(in context: Context) -> MacroWidgetEntry {
        MacroWidgetEntry(
            date: Date(),
            kcal: 1450, targetKcal: Self.defaultKcalTarget,
            protein: 95, targetProtein: Self.defaultProteinTarget,
            carbs: 160, targetCarbs: Self.defaultCarbsTarget,
            fat: 40, targetFat: Self.defaultFatTarget,
            storeAvailable: true
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MacroWidgetEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MacroWidgetEntry>) -> Void) {
        let entry = loadEntry()
        // Naechster geplanter Refresh: Mitternacht, damit die Ringe/Balken den
        // Tag wechseln, auch wenn weder App noch (hier nicht vorhandener)
        // Intent angefasst werden. App-seitige reloadTimelines-Calls kommen
        // on top (siehe Typ-Doku oben).
        let startOfToday = Calendar.current.startOfDay(for: entry.date)
        let midnight = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday) ?? entry.date.addingTimeInterval(86_400)
        completion(Timeline(entries: [entry], policy: .after(midnight)))
    }

    private func loadEntry() -> MacroWidgetEntry {
        guard let container = SharedStore.widgetContainer() else {
            return MacroWidgetEntry(
                date: Date(),
                kcal: 0, targetKcal: Self.defaultKcalTarget,
                protein: 0, targetProtein: Self.defaultProteinTarget,
                carbs: 0, targetCarbs: Self.defaultCarbsTarget,
                fat: 0, targetFat: Self.defaultFatTarget,
                storeAvailable: false
            )
        }
        let context = ModelContext(container)
        let startOfToday = Calendar.current.startOfDay(for: Date())
        // [heute 00:00, morgen 00:00) — dieselbe Tagesgrenze wie
        // `NutritionDayView.mealsForSelectedDate`, NICHT `...Date()`: eine
        // Mahlzeit zaehlt den gesamten Tag, nicht nur bis zum
        // Refresh-Zeitpunkt (ein `...Date()`-Range wuerde z.B. einen frisch
        // geloggten Abend-Snack knapp VOR dem naechsten Timeline-Reload
        // wieder verlieren, sobald der Refresh selbst etwas frueher laeuft).
        guard let startOfTomorrow = Calendar.current.date(byAdding: .day, value: 1, to: startOfToday) else {
            // Praktisch unerreichbar (Calendar-Arithmetik +1 Tag auf einen
            // regulaeren Kalendertag) — defensiver Fallback statt
            // Force-Unwrap, gleiche Vorsicht wie `getTimeline`s eigenes `??`.
            return MacroWidgetEntry(
                date: Date(),
                kcal: 0, targetKcal: Self.defaultKcalTarget,
                protein: 0, targetProtein: Self.defaultProteinTarget,
                carbs: 0, targetCarbs: Self.defaultCarbsTarget,
                fat: 0, targetFat: Self.defaultFatTarget,
                storeAvailable: true
            )
        }

        // Bewusst KEIN zweiseitiger `#Predicate`-Date-Range hier: SwiftData's
        // `#Predicate` ist fuer `Calendar.startOfDay`-Cutoffs nicht
        // zuverlaessig genug (siehe `WaterTrackerView.allEntries`s/
        // `NutritionDayAggregator`s Doc-Kommentare) — `NutritionDayView.
        // mealsForSelectedDate` fetcht deshalb ALLE `MealEntry`s (kein
        // Predicate, gleiches Muster wie `UserBodyProfile` unten) und
        // filtert die Tagesgrenze in-memory. Gleiche, bereits bewaehrte
        // Strategie hier statt eines neuen, ungetesteten Zwei-Variablen-
        // `#Predicate`.
        let todaysItems = ((try? context.fetch(FetchDescriptor<MealEntry>())) ?? [])
            .filter { $0.date >= startOfToday && $0.date < startOfTomorrow }
            .flatMap(\.items)

        let kcal = todaysItems.reduce(0) { $0 + $1.kcalSnapshot }
        let protein = todaysItems.reduce(0) { $0 + $1.proteinGSnapshot }
        let carbs = todaysItems.reduce(0) { $0 + $1.carbsGSnapshot }
        let fat = todaysItems.reduce(0) { $0 + $1.fatGSnapshot }

        // `.first`: Singleton-artiges Profil (siehe `UserBodyProfile`-Typ-Doku)
        // — `nil` vor Onboarding-Abschluss bzw. direkt nach der
        // Store-Migration, bevor die App das Profil je geladen hat.
        let profile = try? context.fetch(FetchDescriptor<UserBodyProfile>()).first

        return MacroWidgetEntry(
            date: Date(),
            kcal: kcal,
            targetKcal: NutritionCalculations.macroTarget(profile?.dailyCalorieGoalKcal.map(Double.init), default: Self.defaultKcalTarget),
            protein: protein,
            targetProtein: NutritionCalculations.macroTarget(profile?.dailyProteinGoalG, default: Self.defaultProteinTarget),
            carbs: carbs,
            targetCarbs: NutritionCalculations.macroTarget(profile?.dailyCarbGoalG, default: Self.defaultCarbsTarget),
            fat: fat,
            targetFat: NutritionCalculations.macroTarget(profile?.dailyFatGoalG, default: Self.defaultFatTarget),
            storeAvailable: true
        )
    }
}

// MARK: - Views

struct MacroWidgetEntryView: View {
    @Environment(\.colorScheme) private var colorScheme
    var entry: MacroWidgetEntry

    @Environment(\.widgetFamily) private var family

    private func fraction(_ value: Double, _ target: Double) -> Double {
        min(value / max(1, target), 1.0)
    }

    /// `Int(Double)` traps on NaN/infinity/out-of-range magnitudes — `kcal`/
    /// `protein`/`carbs`/`fat` are summed from `MealItem` snapshot fields with
    /// no upstream finiteness guarantee. Mirrors the same guard used in
    /// `PRCelebration.swift`/`NutritionInsightGenerator.swift`.
    private func safeInt(_ value: Double) -> Int {
        guard value.isFinite, abs(value) < Double(Int.max) else { return 0 }
        return Int(value)
    }

    var body: some View {
        if !entry.storeAvailable {
            unavailableView
        } else if family == .systemMedium {
            mediumLayout
        } else {
            smallLayout
        }
    }

    /// Group-Store existiert noch nicht — die App muss nach dem Update
    /// einmal gestartet werden, damit die Store-Migration laeuft. Gleicher
    /// Hinweistext (gleicher Catalog-Key) wie `WaterTrackerWidgetView` — die
    /// Ursache ist identisch (Group-Store noch nicht migriert), eine
    /// zweite Uebersetzung desselben Satzes waere nur Wartungsaufwand.
    private var unavailableView: some View {
        VStack(spacing: 6) {
            Image(systemName: "fork.knife")
                .font(.title2)
                .foregroundStyle(deltiqOrangeInk(colorScheme))
                .accessibilityHidden(true)
            Text("App einmal öffnen, um das Widget zu aktivieren.")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private var smallLayout: some View {
        kcalRing(size: 72, lineWidth: 8)
    }

    private var mediumLayout: some View {
        HStack(alignment: .top, spacing: 10) {
            macroColumn(
                value: entry.kcal, target: entry.targetKcal, label: "Kalorien",
                color: deltiqOrangeInk(colorScheme), isEnergy: true)
            macroColumn(value: entry.protein, target: entry.targetProtein, label: "Protein", color: .red)
            macroColumn(value: entry.carbs, target: entry.targetCarbs, label: "Kohlenhydrate", color: .blue)
            macroColumn(value: entry.fat, target: entry.targetFat, label: "Fett", color: WidgetInk.yellow(colorScheme))
        }
        .padding(.vertical, 4)
    }

    /// Gleiche Ring-Konstruktion wie `WaterTrackerWidgetView.progressRing`
    /// (Hintergrund-Kreis + getrimmter Fortschritts-Kreis + zentrierter
    /// Text) — bewusst NICHT `Gauge`/zirkularer `ProgressView`: dieses
    /// handgebaute Muster ist in diesem Widget-Target bereits erprobt,
    /// waehrend `Gauge`s `.accessoryCircular`-Stil primaer fuer
    /// Lock-Screen-Komplikationen gedacht ist.
    private func kcalRing(size: CGFloat, lineWidth: CGFloat) -> some View {
        let progress = fraction(entry.kcal, entry.targetKcal)
        return ZStack {
            Circle()
                .stroke(lineWidth: lineWidth)
                .foregroundStyle(.gray.opacity(0.3))
            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .foregroundStyle(progress >= 1.0 ? WidgetInk.green(colorScheme) : deltiqOrangeInk(colorScheme))
                .widgetAccentable()
            VStack(spacing: 0) {
                // Auf getöntem Home-Bildschirm fällt der Farbwechsel weg.
                if progress >= 1.0 {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.13, weight: .bold))
                }
                Text("\(safeInt(entry.kcal))")
                    .font(.system(size: size * 0.22, weight: .bold).monospacedDigit())
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                Text("kcal")
                    .font(.system(size: size * 0.11))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Kalorien"))
        .accessibilityValue(spokenProgress(entry.kcal, entry.targetKcal, isEnergy: true))
    }

    /// `label` ist bewusst `LocalizedStringKey`, nicht `String`: `Text(_:)`
    /// hat getrennte Ueberladungen fuer beide — ein `String`-Parameter
    /// bindet innen an die VERBATIM-Variante (`Text(_ content:
    /// some StringProtocol)`, kein Catalog-Lookup, zeigt immer den
    /// Aufrufer-Literal-Text unabhaengig von der Geraetesprache). Mit
    /// `LocalizedStringKey` bindet der Aufruf unten an die
    /// lokalisierende Ueberladung, und die Aufrufer-Literale
    /// ("Kalorien"/"Protein"/...) werden ganz normal als Catalog-Keys
    /// inferiert — exakt die vier neuen Eintraege in Localizable.xcstrings.
    private func macroColumn(
        value: Double, target: Double, label: LocalizedStringKey, color: Color, isEnergy: Bool = false
    ) -> some View {
        VStack(spacing: 4) {
            Text("\(safeInt(value))")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            ProgressView(value: fraction(value, target))
                .progressViewStyle(.linear)
                .tint(color)
                .widgetAccentable()
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(spokenProgress(value, target, isEnergy: isEnergy))
    }

    /// Für VoiceOver „Protein, 90 von 150 Gramm“ statt zweier Zahlen ohne Einheit und Ziel.
    private func spokenProgress(_ value: Double, _ target: Double, isEnergy: Bool) -> Text {
        isEnergy
            ? Text("\(safeInt(value)) von \(safeInt(target)) Kilokalorien")
            : Text("\(safeInt(value)) von \(safeInt(target)) Gramm")
    }
}

// MARK: - Widget

struct MacroProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: SharedStore.macroWidgetKind,
            provider: MacroWidgetProvider()
        ) { entry in
            HomeWidgetAppearance(preference: entry.appearance) {
                MacroWidgetEntryView(entry: entry)
            }
            // Tap -> fitnessapp://nutrition (Scheme in der App-Info.plist,
            // siehe DeepLink.swift). Ohne das oeffnet ein Tap die App nur
            // auf ihrem aktuellen Tab, nicht gezielt auf Ernaehrung.
            .widgetURL(DeltiqDeepLink.nutrition)
        }
        .configurationDisplayName("Makro-Fortschritt")
        .description("Tägliche Kalorien- und Makro-Bilanz — direkt vom Homescreen im Blick.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
