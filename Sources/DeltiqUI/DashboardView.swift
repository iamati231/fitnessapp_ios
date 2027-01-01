#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import Charts
import DeltiqActivities
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// `waterEntries`/`mealEntries`
/// below compare against this cutoff inside `#Predicate` - Swift's `#Predicate`
/// macro fails to expand ("cannot convert value of type ... to closure result
/// type 'any StandardPredicateExpression<Bool>'") when the right-hand side is a
/// `TypeName.staticMember` access; it only accepts a plain captured value. Kept
/// as a file-scope constant instead of a `static let` on the type for
/// exactly that reason - do not move this back onto `DashboardView` itself.
/// Frozen once per process launch (same lifetime as the view's own @Query/@State
/// initial values, since DashboardView stays mounted for the app's lifetime) -
/// shortcut: the 40-day window does NOT slide during a session longer than that;
/// in practice iOS restarts the app regularly. Switch to a periodically-refreshed
/// cutoff if that ever matters.
private let recentNutritionCutoff: Date =
    Calendar.current.date(byAdding: .day, value: -40, to: Date()) ?? Date()

/// Home screen — landing surface answering three questions on app open:
///   1. Where am I (latest weight + body-fat + FFMI)?
///   2. What's next (today's training day from the active plan)?
///   3. What did I do recently (last completed workouts + weight trend)?
@available(iOS 17.0, macOS 14.0, *)
public struct DashboardView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation
    /// Dieselbe Instanz, die RootView injiziert (`.environment(restTimerActivity)`) -
    /// gebraucht, um eine Live Activity einer per Konflikt-Dialog
    /// verworfenen, fremden offenen Session zu beenden (die laeuft seit der
    /// Session-weiten Activity ggf. auch ausserhalb von Pausen).
    @Environment(RestTimerActivityController.self) private var restTimerActivity
    /// HealthKit-Controller fuer Hero-Metric-Slots
    /// `.restingHR` + `.stepsToday`. Wird in RootView injected; falls
    /// nicht vorhanden (extrem unwahrscheinlich), bleiben die HK-Cards
    /// auf "—" stehen.
    @Environment(HealthKitController.self) private var healthKit
    /// Fuer den Auto-Ablauf der Deload-Woche beim Fortsetzen der App
    /// (siehe `.onChange(of: scenePhase)` unten).
    @Environment(\.scenePhase) private var scenePhase

    /// Reverse-chronological so `.first` is the latest measurement.
    @Query(sort: \BodyMeasurement.date, order: .reverse)
    private var measurements: [BodyMeasurement]

    @Query private var profiles: [UserBodyProfile]

    @Query(filter: #Predicate<TrainingPlan> { $0.isActive == true })
    private var activePlans: [TrainingPlan]

    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == true },
           sort: \WorkoutSession.startTime, order: .reverse)
    private var completedSessions: [WorkoutSession]

    /// Trophy-Room teaser uses this to show count + latest exercise.
    ///
    /// War ein `@Query` ueber
    /// die KOMPLETTE, unsortiert wachsende `PersonalRecordEntry`-Tabelle - siehe
    /// Diagnose-Notiz oben an `measurements`/`waterEntries`/`mealEntries`:
    /// SwiftData refeuert jedes mitgeschriebene `@Query` auf JEDEN Write
    /// irgendwo in der App (z.B. ununterbrochen waehrend eines laufenden
    /// Workouts auf dem Plan-Tab), nicht nur bei Writes aufs eigene Modell.
    /// Nur 2 Verbraucher unten (`prCount`, `latestPRSummary`) - beide zeigen
    /// nur dem Dashboard selbst etwas an und vertragen "aktualisiert sich beim
    /// naechsten Dashboard-Erscheinen" problemlos: ein neuer PR entsteht nie
    /// direkt auf diesem Screen, sondern immer ueber einen abgeschlossenen
    /// Workout anderswo. Einmaliger Fetch via `.task` unten (gleiches Muster
    /// wie `lastCheckInDate`) statt Live-`@Query` entkoppelt die Fetch-Kosten
    /// von der Schreib-Frequenz anderer Modelle.
    @State private var personalRecords: [PersonalRecordEntry] = []

    /// Laufende, nicht-abgeschlossene Sessions. Wenn `.first` nicht
    /// nil ist, gibt's eine offene Session, die der User entweder fortsetzen
    /// oder verwerfen sollte. Die PlanDayCard adaptiert daraufhin den
    /// Start-Button-Text + Farbe, und beim Klick auf eine andere-Plan-Session
    /// erscheint ein Conflict-Dialog.
    @Query(filter: #Predicate<WorkoutSession> {
        $0.isCompleted == false && $0.isRestDay == false
    }, sort: \WorkoutSession.startTime, order: .reverse)
    private var openSessions: [WorkoutSession]

    /// `waterEntries` +
    /// `mealEntries` waren komplett unfiltered - volles Tabellen-Fetch+Sort bei
    /// JEDEM SwiftData-Write irgendwo in der App (siehe Diagnose: DashboardView
    /// ist Tab-Root, bleibt die gesamte App-Lebensdauer gemountet, und alle hier
    /// deklarierten `@Query` refeuern zusammen bei JEDEM Write, z.B. waehrend
    /// eines laufenden Workouts auf dem Plan-Tab). Beide Verbraucher unten
    /// (`todayWaterMl`/`todayMeals` = heute, der Absenz-Check = letzte 7 Tage)
    /// brauchen nie etwas Aelteres - ein Datums-Filter begrenzt das Fetch+Sort
    /// auf ein kleines, konstantes Fenster statt der kompletten, unbegrenzt
    /// wachsenden Historie, OHNE die Live-Reaktivitaet zu verlieren (bleibt
    /// `@Query`, aktualisiert sich also weiterhin sofort z.B. nach dem
    /// Add-Meal-Sheet).
    ///
    /// WaterEntries fuer den `.waterTodayMl`-Hero-Slot.
    /// Predicate auf `date >= startOfToday` waere theoretisch effizienter,
    /// aber SwiftData's `#Predicate` macht bei `Calendar.current.startOfDay`
    /// Aerger (siehe WaterTrackerView Line 22-23) — daher weiterhin
    /// in-memory-filter im `todayWaterMl`-Computed unten, nur jetzt ueber ein
    /// vorgefiltertes 40-Tage-Fenster statt der kompletten Tabelle.
    @Query(filter: #Predicate<WaterEntry> { $0.date >= recentNutritionCutoff },
           sort: \WaterEntry.date, order: .reverse)
    private var waterEntries: [WaterEntry]

    /// Alle `MealEntry`s fuer die `nutritionCard`-Tagessumme.
    /// Gleiches In-Memory-Filter-Prinzip wie `waterEntries`/`todayWaterMl`
    /// oben — SwiftData-`#Predicate` mit `Calendar.startOfDay` ist
    /// unzuverlaessig (siehe WaterTrackerView).
    @Query(filter: #Predicate<MealEntry> { $0.date >= recentNutritionCutoff },
           sort: \MealEntry.date, order: .reverse)
    private var mealEntries: [MealEntry]

    /// ConfirmationDialog-State fuer den Konflikt-Pfad.
    /// pendingNewStart-Closure wird aufgerufen wenn der User "Altes verwerfen"
    /// waehlt — sie liefert die Aktion fuer einen frischen Insert.
    @State private var showingActiveSessionConflict = false
    @State private var pendingNewStart: (() -> Void)?
    @State private var saveErrorMessage: String?
    @State private var showsNothingToReduce = false

    /// Nachtrag 6. August (README 2.1): Umschaltzustand fuer die
    /// aufklappbare Uebungsliste der Plan-Karte. View-lokal und bewusst
    /// nicht persistiert - faellt beim Verlassen des Dashboards zurueck
    /// auf zugeklappt. Nur eine Plan-Karte ist je Dashboard sichtbar
    /// (`activePlans.first`), ein einzelner Bool reicht.
    @State private var isExercisesExpanded = false

    /// Async-fetched HealthKit-Werte fuer die
    /// entsprechenden Hero-Slots. Werden in `.task(id:)` auf Slot-
    /// Aenderung neu gezogen, sind nil solange noch nicht geholt /
    /// keine Permission / keine Daten.
    @State private var restingHRValue: Double?
    @State private var stepsTodayValue: Double?

    /// Persistierte Zeitfilter pro Trend-Chart. Default `.oneMonth`,
    /// damit lang-genutzte Accounts nicht mit einer ueberladenen X-Achse
    /// starten. Separate Keys pro Chart — Compound- und Cardio-Daten koennen
    /// unterschiedliche Spannweiten haben, der User stellt sie unabhaengig ein.
    @AppStorage("dashboard.compoundChartRange") private var compoundChartRange: ChartTimeRange = .oneMonth
    @AppStorage("dashboard.cardioChartRange") private var cardioChartRange: ChartTimeRange = .oneMonth
    @State private var hiddenCompoundSeries: Set<String> = []
    @State private var hiddenCardioSeries: Set<String> = []
    @State private var selectedTrendDate: Date?
    @State private var selectedCompoundDate: Date?
    @State private var selectedCardioDate: Date?
    @State private var trendDragIsHorizontal: Bool?
    @State private var compoundDragIsHorizontal: Bool?
    @State private var cardioDragIsHorizontal: Bool?

    // "15. Jan. '26" statt "15. Jan." - bei "Gesamt" (ChartTimeRange.max)
    // kann die Historie mehrere Jahre umfassen, zwei Punkte aus
    // verschiedenen Jahren im selben Monat waeren sonst nicht zu
    // unterscheiden. Apostroph + 2-stellige Jahreszahl wie bei
    // monthYearAxisLabel in den Progress-Tab-Charts, damit die Jahreszahl
    // nicht wie ein weiterer Tag gelesen wird.
    private func dayMonthYearAxisLabel(_ date: Date) -> Text {
        Text(date, format: .dateTime.day().month(.abbreviated)) + Text(" '") + Text(date, format: .dateTime.year(.twoDigits))
    }
/// Wochen-Volume-Trend-Chart. Eigener Range, damit der User
    /// pro Chart unabhängig zoomen kann (Compound-Trend evtl. 1M, Volume
    /// langfristig 3M etc.).
    @AppStorage("dashboard.volumeChartRange") private var volumeChartRange: ChartTimeRange = .threeMonths

    /// Letzter erfolgreicher CSV-Export. 0 = noch nie. Wird vom
    /// Soft-Coaching-Trigger gelesen — > 30 Tage her oder noch nie
    /// (mit genug History dahinter) → `.backupOverdue`-Hinweis.
    @AppStorage("lastDataExportAt") private var lastDataExportAt: Double = 0

    /// Ende der laufenden Deload-Woche als Unix-Timestamp.
    /// 0 = kein Deload aktiv. Gesetzt beim Apply-Tap auf der Coaching-
    /// Card; `autoEndDeloadIfExpired()` räumt nach Ablauf auf.
    @AppStorage("deload_until") private var deloadUntil: Double = 0

    /// Deload-Automatik. Gated die Empfehlung UND die
    /// Absenz-Rueckfrage — nie einen laufenden Deload.
    @AppStorage("pref_deload_enabled") private var deloadEnabled: Bool = true
    @AppStorage("pref_plateau_detection_enabled") private var plateauDetectionEnabled: Bool = true
    // Rotation-Index: wächst bei jedem App-Start um 1 und treibt den Pool-Selektor.
    @AppStorage("coaching_rotation_index") private var coachingRotationIndex: Int = 0
    @State private var hasIncrementedRotation = false
    // Plateau-Eligibility wird einmal pro Session geprüft und gecacht (3-Tage-Cooldown).
    @State private var plateauEligibleThisSession = false
    private static let plateauCooldownKey = "plateau_insight_last_shown_at"
    private static let plateauCooldownSeconds: Double = 3 * 86_400

    /// 3A: letztes Check-in-Datum — via .task geladen, nie per @Query (vermeidet Render-Schleife).
    @State private var lastCheckInDate: Date?
    /// Bis wann die Check-in-Karte uebersprungen wird (Unix-Timestamp).
    @AppStorage("pref_checkin_card_skip_until") private var checkInCardSkipUntil: Double = 0
    @State private var showingPeriodicCheckIn = false
    @State private var showingFourWeekReview = false

    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"
    private var dashboardWeightUnit: WeightUnit { WeightUnit(rawSetting: weightUnitRaw) }

    /// Bewertung der Trainingspause, solange die Rueckfrage offen ist.
    @State private var comebackAssessment: AbsenceDeload.Assessment?
    /// Fortsetzung des abgefangenen Trainingsstarts.
    @State private var pendingComebackStart: (() -> Void)?

    /// "Onboarding nicht mit leerem
    /// catch abschliessen" - `OnboardingView.finishOnboarding()` markiert
    /// einen gescheiterten initialen Plan nur noch ueber
    /// `OnboardingPlanCreationNotice`, OHNE selbst einen Alert zu zeigen
    /// (siehe dortige Begruendung: RootView kann zu diesem Zeitpunkt schon
    /// auf MainTabView umgeschaltet haben). Das Dashboard ist der erste
    /// Screen danach und konsumiert den Hinweis GENAU EINMAL.
    @State private var showingOnboardingPlanCreationFailedAlert = false

    /// Getappter Kalender-Tag fürs Tages-Detail-Sheet. Identifiable-
    /// Wrapper, weil `Date` selbst kein Identifiable ist und sheet(item:)
    /// eins verlangt.
    @State private var selectedCalendarDay: CalendarDaySelection?

    private struct CalendarDaySelection: Identifiable {
        let day: Date
        var id: Date { day }
    }

    /// Signature-Geruest: die Kopfzone hat keine native Toolbar mehr, der
    /// Plus-Knopf pusht daher programmatisch statt ueber einen
    /// NavigationLink im `.toolbar`.
    @State private var showingNewMeasurement = false

    @State private var showingAddMealFromDashboard = false

    /// Gecachter Plateau-Befund — wird via .onChange(of: completedSessions, initial: true)
    /// aktualisiert, sodass die O(n·m)-Berechnung nur einmal pro Datenaenderung laeuft
    /// statt bis zu 4× pro SwiftUI-Render-Pass.
    @State private var cachedPlateauFinding: PlateauDetector.Finding?
    /// Review UI1-13: `hadVolumeRecordWeek` laeuft durch alle Saetze - wird je Datenaenderung
    /// berechnet statt bei jedem Neuzeichnen.
    @State private var cachedVolumeRecordWeek = false
    @State private var dashScrollID: String?

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.dashboard", bundle: .module).uppercased(with: .current),
                title: dashboardGreeting,
                actions: [
                    DeltiqHeaderAction(systemImage: "plus", accessibilityLabel: String(localized: "common.add", bundle: .module), menu: {
                        Button {
                            requestAdHocWorkout()
                        } label: {
                            Label {
                                Text("dashboard.quickAdd.workout", bundle: .module)
                            } icon: {
                                Image(systemName: "figure.strengthtraining.traditional")
                            }
                        }
                        Button {
                            showingAddMealFromDashboard = true
                        } label: {
                            Label {
                                Text("dashboard.quickAdd.meal", bundle: .module)
                            } icon: {
                                Image(systemName: "fork.knife")
                            }
                        }
                        Button {
                            showingNewMeasurement = true
                        } label: {
                            Label {
                                Text("dashboard.quickAdd.measurement", bundle: .module)
                            } icon: {
                                Image(systemName: "scalemass.fill")
                            }
                        }
                    })
                ]
            )

            ScrollView(.vertical) {
                // Perf-Fix: LazyVStack statt VStack - compoundLiftChart/
                // muscleHeatmapCard/cardioPaceChart walken je ein Mal pro
                // Render die komplette, unbegrenzte Trainingshistorie (alle
                // completedSessions), und standardmaessig sind alle drei
                // gleichzeitig aktiv (DashboardWidgetType.defaultOrder). Mit
                // VStack lief das bei JEDEM Dashboard-Render eager, auch fuer
                // Karten unterhalb des sichtbaren Bereichs direkt nach dem
                // App-Start. LazyVStack verzoegert die Berechnung jeder
                // Widget-Karte, bis sie tatsaechlich gescrollt wird - verdaechtiger
                // Hauptkandidat fuer zwei 0x8BADF00D-Watchdog-Crashes (Hauptthread
                // haengt mitten im Render fest), die innerhalb von ~20-30s nach
                // App-Start auftraten (Dashboard ist der Standard-Tab beim
                // Start). Nicht zweifelsfrei bestaetigt - die App-eigenen
                // Crash-Frames sind unsymbolisiert.
                LazyVStack(alignment: .leading, spacing: 18) {
                    dashboardContextRow

                    // heroMetrics bleibt statisch ueber den
                    // konfigurierbaren Widgets — zu zentral fuer das Brand,
                    // nicht via Toggle abschaltbar.
                    heroMetrics

                    // Prominente Resume-Tile fuer offene Sessions, die
                    // die PlanDayCard NICHT abdeckt (Ad-hoc-Workouts, Sessions
                    // auf inaktiven Plaenen, oder nextWorkout-Widget vom User
                    // deaktiviert). Statisch ueber den konfigurierbaren Widgets —
                    // ein laufendes Training schlaegt jede Card-Reihenfolge.
                    if let open = unrepresentedOpenSession {
                        resumeSessionTile(open)
                    }

                    // 3A: Kurzer Rückblick — erscheint wenn letzter Check-in >7 Tage zurückliegt.
                    if isCheckInDue && !isCheckInSkipped {
                        checkInDashboardCard
                    }

                    if isFourWeekReviewDue {
                        fourWeekReviewDashboardCard
                    }

                    // Dynamisches Widget-Rendering. Reihenfolge +
                    // Sichtbarkeit kommen aus dem User-Profil; jeder Case
                    // mappt auf den entsprechenden Card-View. Neue Widget-
                    // Typen: hier den switch erweitern UND den enum-Case
                    // anhaengen. Conditional-Rendering (z.B. cardioPaceChart
                    // wird nur sichtbar wenn `shouldShowCardioChart`) bleibt
                    // in den Card-Views selber — der Switch ruft sie nur auf.
                    ForEach(activeDashboardWidgets, id: \.self) { widget in
                        switch widget {
                        case .nextWorkout:     planDayCard
                        case .coachingInsight: coachingInsightCard
                        case .trophyRoom:      trophyRoomCard
                        case .workoutHistory:  historyCard
                        case .weeklyVolume:    weeklySummaryCard
                        case .muscleHeatmap:   muscleHeatmapCard
                        case .weightTrend:     trendChart
                        case .compoundLifts:   compoundLiftChart
                        case .cardioPace:      cardioPaceChart
                        case .volumeOverTime:  volumeOverTimeChart
                        case .trainingCalendar: trainingCalendarCard
                        case .nutrition:       nutritionCard
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 100)
                // Bugfix "Dashboard laesst sich horizontal wischen" —
                // ein zu breites Child (z.B. Chart-Label/monospaced Text) machte
                // den ScrollView-Content breiter als den Viewport, wodurch die
                // vertikale ScrollView horizontal pannte. containerRelativeFrame
                // proposed dem Content exakt die Container-Breite; zu breite
                // Children werden damit eingebremst statt den Canvas zu dehnen.
                .containerRelativeFrame(.horizontal)
                // Nach dem Innenabstand, sonst liegt die erste Zeile unter der Ausblendung.
                .id("dashboard-top")
            }
            .scrollContentBackground(.hidden)
            .deltiqScrollEdgeFade()
            .scrollPosition(id: $dashScrollID, anchor: .top)
            .onChange(of: navigation.scrollToTopTrigger[.dashboard]) { _, _ in
                // Bereits oben → kein nil-Reset nötig (würde Cards kurz nach oben floaten lassen).
                guard dashScrollID != "dashboard-top" else { return }
                dashScrollID = nil
                Task { @MainActor in withAnimation(.smooth(duration: 0.5)) { dashScrollID = "dashboard-top" } }
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        // Ein Tipp irgendwo schliesst offene Chart-Kaestchen. `simultaneous`,
        // damit Buttons und Zeilen darunter weiter reagieren.
        .simultaneousGesture(TapGesture().onEnded { _ in
            selectedTrendDate = nil
            selectedCompoundDate = nil
            selectedCardioDate = nil
        })
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // Dashboard ist
        // immer Stack-Root — kein Screen zum Zurueckswipen. Ohne diesen Aufruf
        // bleibt interactivePopGestureRecognizer.isEnabled == true (geerbt von
        // einer vorherigen Sub-View), startet beim naechsten Swipe eine
        // Pop-Transition ohne Ziel und zeigt ein schwarzes Bild.
        .deltiqSwipeBackEnabled(false)
        .navigationDestination(isPresented: $showingNewMeasurement) {
            MeasurementView()
        }
        .navigationDestination(isPresented: $showingPeriodicCheckIn) {
            PeriodicCheckInView()
        }
        .navigationDestination(isPresented: $showingFourWeekReview) {
            FourWeekReviewEntryView()
        }
        .sheet(isPresented: $showingAddMealFromDashboard) {
            AddMealView()
        }
        // HealthKit-Werte fuer aktive Hero-Slots
        // ziehen. `.task(id:)` schiesst neu, sobald sich die Slot-Liste
        // aendert (z.B. nach Settings-Toggle), zusaetzlich beim ersten
        // Render. Bei fehlender HK-Permission bleiben die @State-
        // Properties auf nil und die Cards zeigen "—".
        .task(id: heroMetricSlots) {
            await refreshHealthKitHeroValues()
        }
        // Abgelaufene Deload-Woche beim Dashboard-Erscheinen
        // aufräumen — Original-Gewichte zurückschreiben. Der typische
        // Pfad: App nach einer Woche wieder öffnen.
        .task {
            autoEndDeloadIfExpired()
        }
        // 3A: letztes Check-in-Datum einmalig laden — kein @Query (vermeidet Render-Schleife, siehe FourWeekReviewView).
        .task {
            var descriptor = FetchDescriptor<PeriodicCheckIn>(
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            lastCheckInDate = (try? modelContext.fetch(descriptor))?.first?.date
        }
        // `personalRecords` einmalig laden
        // statt `@Query` — siehe Doku an der Deklaration oben. Laeuft wie
        // `autoEndDeloadIfExpired()`/der Onboarding-Check bei jedem Dashboard-
        // Erscheinen erneut (kein `id:`) — unschaedlich, holt nur den
        // aktuellen Stand.
        .task {
            let descriptor = FetchDescriptor<PersonalRecordEntry>(
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            personalRecords = (try? modelContext.fetch(descriptor)) ?? []
        }
        // Siehe
        // `showingOnboardingPlanCreationFailedAlert`-Doku. `.task` ohne
        // `id:` laeuft wie `autoEndDeloadIfExpired()` oben bei jedem
        // Dashboard-Erscheinen - unschaedlich, weil `consumeIfPending()`
        // nach dem ersten `true` dauerhaft `false` liefert.
        .task {
            if OnboardingPlanCreationNotice.consumeIfPending() {
                showingOnboardingPlanCreationFailedAlert = true
            }
        }
        // Rotation-Counter: einmalig pro Session-Erscheinen. Plateau-Eligibility
        // wird hier mit einem einfachen UserDefaults-Read gecacht, damit der
        // Pool während der Session stabil bleibt (kein @AppStorage → kein Re-Render).
        .task {
            guard !hasIncrementedRotation else { return }
            hasIncrementedRotation = true
            let now = Date().timeIntervalSince1970
            let last = UserDefaults.standard.double(forKey: Self.plateauCooldownKey)
            plateauEligibleThisSession = now - last >= Self.plateauCooldownSeconds
            coachingRotationIndex += 1
        }
        // Plateau-Cache + Belastungsdichte-Cache: einmal beim Erscheinen und
        // bei jeder Session-Änderung neu berechnen (O(n) statt pro Render-Pass).
        .onChange(of: completedSessions, initial: true) {
            cachedPlateauFinding = computePlateauFinding()
        }
        // `.onAppear` faengt auch Satzaenderungen im Verlauf ab, die `completedSessions` nicht aendern.
        .onAppear { cachedVolumeRecordWeek = hadVolumeRecordWeek }
        .onChange(of: completedSessions) { cachedVolumeRecordWeek = hadVolumeRecordWeek }
        // Review UI1-29: ohne Zeitanker wird der Rueckblick nie faellig; bisher setzten ihn nur
        // Einstellungen und Rueckblick-Seite.
        .task { FourWeekReviewDueStatus.establishObservationAnchorsIfNeeded(in: modelContext) }
        .alert(
            Text("dashboard.onboardingPlanCreationFailed.title", bundle: .module),
            isPresented: $showingOnboardingPlanCreationFailedAlert
        ) {
            Button {
                navigation.selectedTab = .plan
            } label: {
                Text("dashboard.onboardingPlanCreationFailed.goToPlan", bundle: .module)
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("dashboard.onboardingPlanCreationFailed.message", bundle: .module)
        }
        .alert(Text("deload.nothing.title", bundle: .module), isPresented: $showsNothingToReduce) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("deload.nothing.message", bundle: .module)
        }
        // `.task` laeuft nur, wenn das Dashboard erscheint - die App bleibt aber
        // oft tagelang im Speicher und wird nur fortgesetzt. Ohne diesen Hook
        // blieben Banner und halbierte Gewichte nach Ablauf stehen, bis die App
        // neu gestartet oder der Tab gewechselt wird.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            autoEndDeloadIfExpired()
            // Die "letzte volle Woche" wandert auch ohne Datenaenderung.
            cachedVolumeRecordWeek = hadVolumeRecordWeek
            // Review UI1-16: Schritte und Ruhepuls sind nach dem Zurueckkehren veraltet.
            Task { await refreshHealthKitHeroValues() }
        }
        // Rueckfrage nach langer Pause. `sheet(item:)`, damit das
        // Assessment beim Praesentieren feststeht. Die Entscheidung laeuft
        // ueber `resolveComeback`, das anschliessend den abgefangenen
        // Trainingsstart fortsetzt.
        .sheet(item: $comebackAssessment) { assessment in
            ComebackPromptSheet(assessment: assessment) { factor in
                resolveComeback(factor: factor)
            }
        }
        // Conflict-Dialog wenn der User in Plan A starten will,
        // waehrend in Plan B noch eine offene Session lebt.
        .confirmationDialog(
            Text("dashboard.openSession.title", bundle: .module),
            isPresented: $showingActiveSessionConflict,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                discardOtherOpenSessionsAndStartNew()
            } label: {
                Text("dashboard.openSession.discardAndStart", bundle: .module)
            }
            Button {
                resumeAnyOpenFromConflict()
            } label: {
                Text("dashboard.openSession.resume", bundle: .module)
            }
            Button(role: .cancel) {
                pendingNewStart = nil
            } label: {
                Text("dashboard.openSession.cancel", bundle: .module)
            }
        } message: {
            if let open = openSessions.first {
                // %1$@/%2$@ positional placeholders fuer
                // Datums-Stempel und Day-Name (Reihenfolge bleibt in
                // EN/TR identisch — sicherheitshalber positional).
                let stamp = open.startTime.formatted(.relative(presentation: .named))
                let dayName = open.displayDayName
                let template = String(localized: "dashboard.openSession.message.withInfo", bundle: .module)
                Text(template
                        .replacingOccurrences(of: "%1$@", with: stamp)
                        .replacingOccurrences(of: "%2$@", with: dayName))
            } else {
                Text("dashboard.openSession.message.fallback", bundle: .module)
            }
        }
        .overlay(alignment: .bottom) {
            timedWorkoutSaveErrorOverlay(saveErrorMessage)
        }
    }

    // MARK: - Trophy Room teaser

    /// Compact entry-point to `PRHistoryView`. Counts personal-record entries
    /// across the store and shows the latest exercise that produced one — gives
    /// the user something to tap on even when the rest of the dashboard is dense.
    @ViewBuilder
    private var trophyRoomCard: some View {
        if prCount == 0 {
            // UX-Refine 2026-05-21: kein CTA — vermeidet Button-Spam mit
            // dem identischen "Training starten" in History/Compound/Recent.
            // Recent-Workouts-Card uebernimmt den primaeren Train-Anker.
            DashboardEmptyState(
                icon: "trophy.fill",
                title: "dashboard.trophy.emptyTitle",
                description: "dashboard.trophy.emptyDescription"
            )
            .deltiqCardStyle()
        } else {
            NavigationLink {
                PRHistoryView()
            } label: {
                // Apple's format-as-key Plural-Convention
                // (`"%lld Rekorde"`) bricht Xcode 26.4.1's neuen
                // GenerateStringSymbols-Schritt. Statt darauf zu
                // verlassen, switchen wir explizit auf one/other
                // namespace-Keys. Marginal verbosere Swift-Logik,
                // dafuer kompatibel mit dem Symbol-Generator.
                let key: String.LocalizationValue = prCount == 1
                    ? "dashboard.trophy.recordCount.one"
                    : "dashboard.trophy.recordCount.other"
                let countText = String(format: String(localized: key, bundle: .module), prCount)
                let suffix = latestPRSummary.map { " • \($0)" } ?? ""
                DeltiqRow(
                    icon: "trophy.fill",
                    label: String(localized: "dashboard.trophy.title", bundle: .module),
                    subtitle: countText + suffix,
                    showsChevron: true,
                    showsDivider: false
                )
                .deltiqCardStyle()
            }
            .buttonStyle(.plain)
        }
    }

    private var prCount: Int { personalRecords.count }

    /// "Bankdrücken vor 2 Tagen" — short last-PR teaser when the table has rows.
    private var latestPRSummary: String? {
        guard let latest = personalRecords.first else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let relative = formatter.localizedString(for: latest.date, relativeTo: Date())
        // Snapshot-resolver — lokalisierter Name aus dem DE-Base
        // (oder Reverse-Lookup-Hit fuer vor-DEL-149-Snapshots).
        let displayName = Exercise.resolvedDisplayName(forStoredName: latest.exerciseName)
        return "\(displayName) \(relative)"
    }

    // MARK: - History teaser

    /// Prominent entry point to the full WorkoutHistoryView. Mirror der Trophy-
    /// Room-Card: kompakt, klickbar, mit Count und letztem-Workout-Teaser.
    @ViewBuilder
    private var historyCard: some View {
        let hasRealHistory = completedSessions.contains(where: { !$0.isRestDay })
        if !hasRealHistory {
            // UX-Refine 2026-05-21: kein CTA — Recent-Workouts-Card am
            // unteren Ende der Empty-State-Strecke ist der gemeinsame
            // Train-Anker fuer den brand-neuen User.
            DashboardEmptyState(
                icon: "calendar.badge.clock",
                title: "dashboard.history.emptyTitle",
                description: "dashboard.history.emptyDescription"
            )
            .deltiqCardStyle()
        } else {
            NavigationLink {
                WorkoutHistoryView()
            } label: {
                DeltiqRow(
                    icon: "calendar.badge.clock",
                    label: String(localized: "dashboard.history.title", bundle: .module),
                    subtitle: historyTeaserText,
                    showsChevron: true,
                    showsDivider: false
                )
                .deltiqCardStyle()
            }
            .buttonStyle(.plain)
        }
    }

    private var historyTeaserText: String {
        let real = completedSessions.filter { !$0.isRestDay }
        if let latest = real.first {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .short
            let relative = formatter.localizedString(for: latest.startTime, relativeTo: Date())
            let template = String(localized: real.count == 1
                ? "dashboard.history.countWithLast.one" : "dashboard.history.countWithLast.other", bundle: .module)
            return template
                .replacingOccurrences(of: "%1$lld", with: "\(real.count)")
                .replacingOccurrences(of: "%2$@",   with: relative)
        }
        return String(format: String(localized: real.count == 1
            ? "dashboard.history.countOnly.one" : "dashboard.history.countOnly.other", bundle: .module), real.count)
    }

    // MARK: - Nutrition teaser (Task 9)

    /// Dashboard-Einstiegspunkt in die Ernaehrungs-Tagesuebersicht (Task 8).
    /// Gleiche Doppel-Branch-Logik wie `trophyRoomCard`/`historyCard`: ohne
    /// heutige Mahlzeiten rendert `DashboardEmptyState` mit CTA, sonst eine
    /// kompakte Teaser-Row (Tagessumme in kcal) + separater "Mahlzeit
    /// hinzufuegen"-Button. Beide Buttons sind bewusst Geschwister (nicht
    /// verschachtelt) in der VStack — vermeidet den SwiftUI-Gestenkonflikt,
    /// den ein Button innerhalb eines anderen Buttons haben kann.
    ///
    /// Main-navigation plan (2026-10-22), Task 2: der Tap setzt
    /// `navigation.selectedTab = .nutrition` statt einen zweiten
    /// `NutritionDayView` auf den Dashboard-eigenen Stack zu pushen — die
    /// Ernaehrung-Tab hostet `NutritionDayView(isTabRoot: true)` bereits als
    /// eigene Wurzel (Task 1).
    @ViewBuilder
    private var nutritionCard: some View {
        if todayMeals.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    navigation.selectedTab = .nutrition
                } label: {
                    DashboardEmptyState(
                        icon: "fork.knife",
                        title: "nutrition.day.empty.title",
                        description: "nutrition.dashboard.empty.message"
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showingAddMealFromDashboard = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("nutrition.dashboard.addMeal.button", bundle: .module)
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.deltiqOrangeText)
                }
                .buttonStyle(.plain)
            }
            .deltiqCardStyle()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    navigation.selectedTab = .nutrition
                } label: {
                    // OFF-01: unbekannte Tagessumme (fehlende OFF-Werte
                    // in mindestens einer Position) als "–", nie als 0.
                    // DeltiqRow.rowBody traegt bereits .contentShape(Rectangle())
                    // intern (siehe Theme.swift) - kein eigener Zusatz noetig.
                    DeltiqRow(
                        icon: "fork.knife",
                        label: String(localized: "widget.nutrition.name", bundle: .module),
                        value: NutritionDisplay.text(todayNutritionTotal.kcal, unit: "kcal", decimals: 0),
                        showsChevron: true,
                        showsDivider: false
                    )
                }
                .buttonStyle(.plain)

                Button {
                    showingAddMealFromDashboard = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                        Text("nutrition.dashboard.addMeal.button", bundle: .module)
                        Spacer()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.deltiqOrangeText)
                }
                .buttonStyle(.plain)
            }
            .deltiqCardStyle()
        }
    }

    private var todayMeals: [MealEntry] {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return mealEntries.filter { $0.date >= startOfToday }
    }

    private var todayNutritionTotal: NutrientValues {
        NutritionDayAggregator.dailyTotal(meals: todayMeals)
    }

    // MARK: - DEL-109 Widget-Konfiguration

    /// Aktive Dashboard-Widgets aus dem User-Profil. Fallback auf den
    /// Default, wenn kein Profil existiert (Erst-Launch vor Onboarding-
    /// Finish — Edge-Case, weil RootView in dem Fall ohnehin OnboardingView
    /// rendert, nicht Dashboard).
    private var activeDashboardWidgets: [DashboardWidgetType] {
        profiles.first?.activeDashboardWidgets ?? DashboardWidgetType.defaultOrder
    }

    // MARK: - Hero metrics

    /// Hero-Slot-Liste vom User-Profil. Fallback auf
    /// `defaultOrder` falls (sehr selten) kein Profile existiert (Edge-
    /// Case waehrend Onboarding-Race).
    private var heroMetricSlots: [HeroMetricType] {
        profiles.first?.heroMetricSlots ?? HeroMetricType.defaultOrder
    }

    /// Dynamische Begrüßung für den NavigationTitle. Drei Tages-
    /// zeit-Buckets (Morgen 5-12, Tag 12-18, Abend 18-5) × zwei Namen-
    /// Branches (mit/ohne Vornamen) = 6 explicit case-literals statt
    /// String-Interpolation. Grund: das Dead-Catalog-Audit-Tool
    /// (`dead_catalog_v3.py`) catched literale Key-Strings sauber, aber
    /// `"\(timeKey).named"`-Interpolation nur heuristisch. Explizite
    /// Literale halten den Audit auf "UNUSED: 0" ohne komplexere Phase-B-
    /// Patterns im Tool.
    private var dashboardGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        let trimmedName = profiles.first?.firstName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let hasName = !(trimmedName?.isEmpty ?? true)

        switch (hour, hasName) {
        case (5..<12, true):
            return String(format: String(localized: "dashboard.greeting.morning.named", bundle: .module),
                          trimmedName!)
        case (5..<12, false):
            return String(localized: "dashboard.greeting.morning.generic", bundle: .module)
        case (12..<18, true):
            return String(format: String(localized: "dashboard.greeting.afternoon.named", bundle: .module),
                          trimmedName!)
        case (12..<18, false):
            return String(localized: "dashboard.greeting.afternoon.generic", bundle: .module)
        case (_, true):
            return String(format: String(localized: "dashboard.greeting.evening.named", bundle: .module),
                          trimmedName!)
        case (_, false):
            return String(localized: "dashboard.greeting.evening.generic", bundle: .module)
        }
    }

    /// Signature-Geruest 1.3: Marken-Kapsel (aktiver Plan-Name) + neutrale
    /// Kapsel (Wochen-Streak). Beide leer → keine Zeile (Erst-Start ohne
    /// Plan/Historie).
    ///
    /// Der Handoff schlaegt woertlich "WOCHE 3 · PPL 6×" vor — einen
    /// Wochenzaehler im aktuellen Planzyklus. Dafuer gibt es keine
    /// Datenquelle: `TrainingPlan` hat kein Startdatum, und `programType`
    /// ist eine interne Template-ID (bei manuell angelegten Plaenen leer),
    /// keine anzeigefertige Kurzform. Verwendet wird stattdessen der
    /// tatsaechliche, immer vorhandene Plan-Name.
    @ViewBuilder
    private var dashboardContextRow: some View {
        let streakWeeks = TrainingCalendarAggregator.weekStreak(
            workoutDates: completedSessions.filter(\.isRealWorkout).map(\.startTime),
            goalPerWeek: profiles.first?.weeklyWorkoutGoal ?? 1
        )
        let planName = activePlans.first?.displayName

        if planName != nil || streakWeeks > 0 {
            DeltiqContextRow([
                planName.map { DeltiqContextItem($0.uppercased(with: .current), style: .accent) },
                streakWeeks > 0
                    ? DeltiqContextItem(
                        String(
                            format: String(localized: "dashboard.calendar.streakFormat", bundle: .module),
                            streakWeeks
                        ).uppercased(with: .current),
                        style: .neutral
                      )
                    : nil
            ].compactMap { $0 })
        }
    }

    /// Hero-Reihe iteriert jetzt ueber die User-
    /// gewaehlten Slots (vorher hartcodierte 3-Card-HStack). Length-0
    /// versteckt die Reihe komplett — Power-User die "nur Training,
    /// keine Body-Composition" wollen, koennen das Dashboard auf rein
    /// trainings-zentriertes Layout reduzieren.
    @ViewBuilder
    private var heroMetrics: some View {
        if heroMetricSlots.isEmpty {
            EmptyView()
        } else if measurements.isEmpty && heroMetricSlots.allSatisfy(Self.needsMeasurement) {
            EmptyMetricsCard()
        } else {
            // Review UI1-25: Wasser, Trainings, Puls und Schritte brauchen keine Koerpermessung.
            // UX-Fix 2026-05-21: Equal-Height-Cards. `.fixedSize(vertical:
            // true)` auf der HStack nimmt die maximale intrinsische Hoehe
            // ihrer Kinder; in Kombination mit `.frame(maxHeight:
            // .infinity)` innerhalb jeder MetricCard ziehen alle Karten
            // auf die gleiche Hoehe — bleibt fuer beliebige Slot-Counts
            // (1, 2 oder 3) funktional.
            HStack(spacing: 12) {
                ForEach(heroMetricSlots, id: \.self) { slot in
                    heroMetricCard(for: slot, measurement: measurements.first)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.85).combined(with: .opacity),
                            removal: .opacity
                        ))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            // Spring-Animation auf die ganze HStack,
            // sodass auch das Reorder der Cards (Drag-and-Drop in
            // Settings) sanft animiert — sonst springen Cards beim
            // Index-Swap hart in ihre neue Position.
            .animation(.spring(response: 0.45, dampingFraction: 0.78), value: heroMetricSlots)
        }
    }

    private static func needsMeasurement(_ slot: HeroMetricType) -> Bool {
        switch slot {
        case .weight, .bodyFatNavy, .ffmi, .leanMass, .bmi: return true
        case .waterTodayMl, .workoutsThisWeek, .restingHR, .stepsToday: return false
        }
    }

    /// Slot → MetricCard-Mapping. Pro `HeroMetricType`
    /// ein Switch-Case der die richtigen Label/Wert/Unit-Werte aus dem
    /// `BodyMeasurement` + Profile zusammensetzt. Default-Label-
    /// Source ist jetzt `heroMetric.*.label` (statt der alten
    /// `metric.*`-Keys), damit Card-Label und Settings-Picker-Label
    /// aus EINER Catalog-Quelle kommen.
    @ViewBuilder
    private func heroMetricCard(for slot: HeroMetricType,
                                measurement latest: BodyMeasurement?) -> some View {
        let label = String(localized: String.LocalizationValue(slot.localizationKey),
                           bundle: .module)
        switch slot {
        case .weight:
            // Signature-Geruest 2.16: eine Nachkommastelle statt zwei -
            // "70,00 kg" taeuschte eine Praezision vor, die eine
            // Personenwaage (100g-Aufloesung) gar nicht liefert.
            MetricCard(
                label: label,
                // Review UI1-02: eingegebene Gewichte runden - 151 lbs liegen als 68,49 kg im Speicher.
                value: latest.map { latest in
                    dashboardWeightUnit.fromKg(latest.weightKg).rounded(toDecimals: 1).formattedOneDecimal
                } ?? "—",
                unit: latest == nil ? nil : dashboardWeightUnit.weightLabel,
                delta: weeklyWeightDelta().map(dashboardWeightUnit.fromKg),
                deltaUnit: weightUnitRaw == "lbs" ? "lbs" : "kg"
            )
        case .bodyFatNavy:
            let source = fallbackMeasurement(latest: latest) { $0.navyBodyFatPct != nil }
            MetricCard(
                label: label,
                value: source?.navyBodyFatPct?.truncated(to: 1).formattedOneDecimal ?? "—",
                unit: source?.navyBodyFatPct != nil ? "%" : nil,
                delta: nil,
                asOfDate: fallbackDate(source: source, latest: latest)
            )
        case .ffmi:
            let source = fallbackMeasurement(latest: latest) { $0.ffmi != nil }
            MetricCard(
                label: label,
                value: source?.ffmi?.truncated(to: 1).formattedOneDecimal ?? "—",
                unit: nil,
                delta: nil,
                asOfDate: fallbackDate(source: source, latest: latest)
            )
        case .leanMass:
            let source = fallbackMeasurement(latest: latest) { $0.fatFreeMassKg != nil }
            MetricCard(
                label: label,
                // Review UI1-11: in der eingestellten Einheit, gerundet wie das Koerpergewicht.
                value: (source?.fatFreeMassKg).map {
                    dashboardWeightUnit.fromKg($0).rounded(toDecimals: 1).formattedOneDecimal
                } ?? "—",
                unit: source?.fatFreeMassKg != nil ? dashboardWeightUnit.weightLabel : nil,
                delta: nil,
                asOfDate: fallbackDate(source: source, latest: latest)
            )
        case .bmi:
            let bmi = latest.flatMap { computedBMI(measurement: $0) }
            MetricCard(
                label: label,
                value: bmi?.truncated(to: 1).formattedOneDecimal ?? "—",
                unit: nil,
                delta: nil
            )
        case .waterTodayMl:
            // Wasser-Hero. Semantisch-korrekte-
            // Rendering-Iteration 2026-05-21: ml ist eine diskrete
            // Einheit — "1250,00 ml" macht keinen Sinn, weil keine
            // halben ml getrunken werden. Plain Int-String.
            MetricCard(
                label: label,
                value: "\(todayWaterMl)",
                unit: "ml",
                delta: nil
            )
        case .workoutsThisWeek:
            MetricCard(
                label: label,
                value: "\(workoutsThisWeekCount)",
                unit: nil,
                delta: nil
            )
        case .restingHR:
            // Ruhepuls in BPM — diskreter Counter
            // pro Minute, keine "halben Pulse". Round-half-up + Int.
            healthKitGatedCard(
                label: label,
                value: restingHRValue.map { String(Int($0.rounded())) },
                unit: "bpm"
            )
        case .stepsToday:
            healthKitGatedCard(
                label: label,
                value: stepsTodayValue.map { String(Int($0.rounded())) },
                unit: nil
            )
        }
    }

    /// Liefert
    /// `latest` selbst, wenn die gefragte Kennzahl dort vorliegt — sonst die
    /// JUENGSTE AELTERE Zeile mit einem echten Wert. `measurements` ist
    /// bereits rueckwaerts-chronologisch sortiert (`.first(where:)` trifft
    /// daher automatisch die juengste passende Zeile). Verhindert, dass eine
    /// neue Weight-only-Messung eine aeltere, gueltige Koerperkompositions-
    /// Analyse verdeckt — ohne je einen neuen KFA-/FFM-/FFMI-Schaetzwert aus
    /// dem reinen Gewichtseintrag zu erzeugen (der bleibt nil, siehe
    /// `BodyMeasurement.makeWeightOnly`).
    private func fallbackMeasurement(latest: BodyMeasurement?, hasValue: (BodyMeasurement) -> Bool) -> BodyMeasurement? {
        if let latest, hasValue(latest) { return latest }
        return measurements.first(where: hasValue)
    }

    /// Nil, wenn `source` identisch mit `latest` ist (kein Rueckfall noetig,
    /// kein Datum anzeigen) — sonst `source`s eigenes Datum, NIE das von
    /// `latest` uebernommen.
    private func fallbackDate(source: BodyMeasurement?, latest: BodyMeasurement?) -> Date? {
        guard let source, source.date != latest?.date else { return nil }
        return source.date
    }

    /// BMI = weight_kg / (height_m)². Nil-Fallback
    /// wenn entweder kein Measurement existiert oder die Profile-Hoehe
    /// 0 ist (theoretisch unmoeglich nach Onboarding, defensiv weil
    /// SwiftData ja keine Mind-Constraint hat).
    private func computedBMI(measurement: BodyMeasurement) -> Double? {
        guard let profile = profiles.first, profile.heightCm > 0 else { return nil }
        let heightM = profile.heightCm / 100.0
        return measurement.weightKg / (heightM * heightM)
    }

    /// Summe aller heutigen `WaterEntry.amountMl`.
    /// In-memory-Filter weil SwiftData-`#Predicate` mit Calendar-startOfDay
    /// nicht zuverlaessig laeuft (siehe WaterTrackerView). 0 ist valider
    /// Returnwert ("noch nichts getrunken heute").
    private var todayWaterMl: Int {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        return waterEntries
            .filter { $0.date >= startOfToday }
            .reduce(0) { $0 + $1.amountMl }
    }

    /// Anzahl completed-non-rest-day-Sessions in der
    /// aktuellen Kalenderwoche. Calendar.current respektiert das Locale-
    /// Setting (Mo-first in DE, So-first in US). Wenn die Woche im
    /// Calendar-Lookup nil ist (sehr selten — zerstoertes Profil),
    /// 0 zurueck.
    private var workoutsThisWeekCount: Int {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) else {
            return 0
        }
        return completedSessions
            .filter { !$0.isRestDay && week.contains($0.startTime) }
            .count
    }

    /// MetricCard mit HealthKit-Permission-Gating.
    /// Drei Render-Branches:
    ///   1. Value vorhanden → normale MetricCard mit Wert (auch ohne Schreibfreigabe).
    ///   2. Authorized + nil Value (kein Sample) → MetricCard mit "—",
    ///      KEIN Tap-Action (Daten kommen sobald Watch/iPhone schreibt).
    ///   3. Nicht-authorized → tappable Card mit "—" + Lock-Hint,
    ///      onTap triggert `healthKit.requestAuthorization()`. iOS
    ///      zeigt seine native Permission-Sheet; bei Approval refreshed
    ///      die `.task(id:)`-Anbindung automatisch.
    @ViewBuilder
    private func healthKitGatedCard(label: String, value: String?, unit: String?) -> some View {
        // Review UI1-17: `sharingAuthorized` beschreibt nur das Schreiben. Wer nur Lesen erlaubt
        // hat, bekommt Werte - dann werden sie auch gezeigt.
        if value != nil || healthKit.authorizationStatus == .sharingAuthorized {
            MetricCard(
                label: label,
                value: value ?? "—",
                unit: value != nil ? unit : nil,
                delta: nil
            )
        } else {
            Button {
                Task {
                    await healthKit.requestAuthorization()
                    // Nach User-Entscheidung neu fetchen — falls die
                    // Permission gerade gegeben wurde, lebt der Wert
                    // sofort im naechsten Render-Cycle.
                    await refreshHealthKitHeroValues()
                }
            } label: {
                MetricCard(
                    label: label,
                    value: "—",
                    unit: nil,
                    delta: nil
                )
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "lock.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.deltiqOrangeText)
                        .padding(8)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("heroMetric.hk.permissionNeeded.a11y", bundle: .module))
        }
    }

    /// Async refresh fuer HealthKit-gestuetzte Hero-
    /// Slots. Nur die tatsaechlich aktiven Slots werden geholt — wenn
    /// User keinen restingHR/stepsToday-Slot in den Hero-Settings hat,
    /// triggert das gar keinen HK-Read. Parallel via `async let`, weil
    /// die zwei Reads unabhaengig sind.
    private func refreshHealthKitHeroValues() async {
        let slots = heroMetricSlots
        let needsRestingHR = slots.contains(.restingHR)
        let needsSteps     = slots.contains(.stepsToday)
        guard needsRestingHR || needsSteps else { return }

        async let hr: Double?    = needsRestingHR ? await healthKit.latestRestingHeartRateBPM() : nil
        async let steps: Double? = needsSteps     ? await healthKit.stepCountToday()            : nil

        let resolvedHR    = await hr
        let resolvedSteps = await steps

        // Nur setzen wenn Slot aktiv ist — Stale-Reads von vorher-
        // gepulled-jetzt-deaktiviert wuerden sonst auf der UI haengen
        // bleiben. Beim Deaktivieren raeumen wir entsprechend auf nil.
        restingHRValue  = needsRestingHR ? resolvedHR    : nil
        stepsTodayValue = needsSteps     ? resolvedSteps : nil
    }

    /// Thin glue over `BodyCalculations.weeklyWeightDelta`. The Core algorithm
    /// is widget/watch-shareable; this view-side wrapper just adapts the @Query
    /// result to the value-type API.
    private func weeklyWeightDelta() -> Double? {
        BodyCalculations.weeklyWeightDelta(measurements: measurements)
    }

    // MARK: - Trend chart

    private var trendChart: some View {
        // Perf (Audit-Fund 2026-12-02): historicalPoints/forecastPoints/
        // isTrendUnreliable are plain computed properties - Swift re-evaluates
        // them on EVERY access, not once. This body read each of them up to
        // 3-4x (the title legend, the domain calc, the ForEach, the reliability
        // label), and forecastPoints alone runs 2 full BodyCalculations.
        // projectWeightTrend sorts of the whole `measurements` table per
        // access - so a single trendChart render could re-sort the same data
        // 6-8x. Snapshot each once here and reuse, same pattern already
        // shipped in MuscleVolumeProgressView/StrengthProgressView.
        let historicalPoints = self.historicalPoints
        let isTrendUnreliable = self.isTrendUnreliable
        let forecastPoints = self.forecastPoints
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("dashboard.trend.title", bundle: .module)
                    .font(.headline)
                Spacer()
                if !forecastPoints.isEmpty {
                    Text("dashboard.trend.forecast.legend", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if measurements.isEmpty {
                DashboardEmptyState(
                    icon: "chart.line.uptrend.xyaxis",
                    title: "dashboard.trend.emptyTitle",
                    description: "dashboard.trend.emptyDescription",
                    ctaTitle: "dashboard.empty.cta.addMeasurement",
                    ctaAction: {
                        navigation.selectedTab = .progress
                        navigation.progressPath = NavigationPath()
                        navigation.progressPath.append(ProgressRoute.addMeasurement)
                    }
                )
            } else if measurements.count < 3 {
                InsufficientDataCard(currentCount: measurements.count)
            } else {
                let weightSeriesLabel = String(format: String(localized: "chart.axis.weight", bundle: .module),
                                               WeightUnit(rawSetting: weightUnitRaw).weightLabel)
                let selectedTrendPoint: (date: Date, weight: Double)? = selectedTrendDate.flatMap { sel in
                    historicalPoints.min(by: { abs($0.date.timeIntervalSince(sel)) < abs($1.date.timeIntervalSince(sel)) })
                }
                let trendDomainStart = historicalPoints.first?.date ?? Date()
                let trendDomainEnd = ([historicalPoints.last?.date, forecastPoints.last?.date].compactMap { $0 }.max()) ?? Date()
                let trendXDomain: ClosedRange<Date> = trendDomainStart...trendDomainEnd
                Chart {
                    ForEach(historicalPoints, id: \.date) { p in
                        LineMark(
                            x: .value(String(localized: "chart.axis.date", bundle: .module), p.date),
                            y: .value(weightSeriesLabel, p.weight),
                            series: .value(String(localized: "chart.series", bundle: .module), String(localized: "chart.series.actual", bundle: .module))
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Color.deltiqOrange)

                        PointMark(
                            x: .value(String(localized: "chart.axis.date", bundle: .module), p.date),
                            y: .value(weightSeriesLabel, p.weight)
                        )
                        .foregroundStyle(Color.deltiqOrange)
                        .symbolSize(40)
                    }

                    if !forecastPoints.isEmpty {
                        ForEach(forecastPoints, id: \.date) { p in
                            LineMark(
                                x: .value(String(localized: "chart.axis.date", bundle: .module), p.date),
                                y: .value(weightSeriesLabel, p.weight),
                                series: .value(String(localized: "chart.series", bundle: .module), String(localized: "chart.series.forecast", bundle: .module))
                            )
                            .foregroundStyle(.orange)
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        }
                    }

                    if let goal = profiles.first?.goalWeightKg {
                        let goalDisplay = dashboardWeightUnit.fromKg(goal)
                        let goalLineKey = weightUnitRaw == "lbs" ? "dashboard.goal.line.lbs" : "dashboard.goal.line"
                        RuleMark(y: .value(String(localized: "chart.axis.goal", bundle: .module), goalDisplay))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(.green.opacity(0.7))
                            .annotation(position: .top, alignment: .leading) {
                                Text(String(localized: String.LocalizationValue(goalLineKey), bundle: .module)
                                        .replacingOccurrences(of: "%@",
                                                              with: goalDisplay.rounded(toDecimals: 1).formattedOneDecimal))
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                            }
                    }
                    if let point = selectedTrendPoint {
                        RuleMark(x: .value(String(localized: "chart.axis.date", bundle: .module), point.date))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, spacing: 4,
                                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(point.date, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    HStack(spacing: 2) {
                                        Text(point.weight.rounded(toDecimals: 1).formattedOneDecimal)
                                            .font(.caption.weight(.semibold))
                                        Text(weightUnitRaw == "lbs" ? "lbs" : "kg")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .chartCalloutBackground()
                            }
                    }
                }
                .chartXScale(domain: trendXDomain)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisTick()
                        if let d = value.as(Date.self) {
                            AxisValueLabel { dayMonthYearAxisLabel(d) }
                        }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .simultaneousGesture(chartScrubGesture(
                                proxy: proxy, geo: geo, axisLock: $trendDragIsHorizontal
                            ) { selectedTrendDate = $0 })
                    }
                }
                .frame(height: 220)

                if isTrendUnreliable {
                    Label {
                        Text("dashboard.trend.unstable", bundle: .module)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.caption)
                    .foregroundStyle(Color.deltiqOrangeText)
                } else if forecastPoints.isEmpty && measurements.count >= 3 {
                    Label {
                        Text("dashboard.trend.needMore", bundle: .module)
                    } icon: {
                        Image(systemName: "info.circle")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .deltiqCardStyle()
    }

    /// Chronologically-ordered historical points (Charts wants left-to-right by date).
    /// Geraete-Abnahme (Runde 9, kg/lbs): konvertiert fuer die Anzeige - die
    /// zugrunde liegenden `measurements`/`BodyCalculations`-Berechnungen
    /// unten bleiben unveraendert kg.
    private var historicalPoints: [(date: Date, weight: Double)] {
        measurements.reversed().map { ($0.date, dashboardWeightUnit.fromKg($0.weightKg)) }
    }

    /// Forecast series: anchors at the last historical point, then extends to +4w (and
    /// +8w when both projections are available). Empty when the trend is unreliable
    /// or `projectWeightTrend` returns nil — caller branches on that.
    private var forecastPoints: [(date: Date, weight: Double)] {
        guard !isTrendUnreliable,
              let lastHistorical = measurements.first
        else { return [] }

        // `BodyCalculations.projectWeightTrend` rechnet mit den kanonischen
        // kg-`measurements` - erst das fertige Ergebnis wird fuer die
        // Anzeige in die gewaehlte Einheit konvertiert.
        let anchor = (date: lastHistorical.date, weight: dashboardWeightUnit.fromKg(lastHistorical.weightKg))
        let p4 = BodyCalculations.projectWeightTrend(measurements: measurements, weeksAhead: 4)
        let p8 = BodyCalculations.projectWeightTrend(measurements: measurements, weeksAhead: 8)

        var points: [(date: Date, weight: Double)] = [anchor]
        if let p4 {
            points.append((date: lastHistorical.date.addingTimeInterval(4 * 7 * 24 * 3600), weight: dashboardWeightUnit.fromKg(p4)))
        }
        if let p8 {
            points.append((date: lastHistorical.date.addingTimeInterval(8 * 7 * 24 * 3600), weight: dashboardWeightUnit.fromKg(p8)))
        }
        // Just the anchor isn't a useful "forecast line".
        return points.count >= 2 ? points : []
    }

    private var isTrendUnreliable: Bool {
        BodyCalculations.isTrendUnreliable(measurements: measurements)
    }

    // MARK: - Plan Day Card ("Was steht heute an?")

    @ViewBuilder
    private var planDayCard: some View {
        if let plan = activePlans.first, !plan.days.isEmpty {
            // State-Priority-Fix. Wenn eine Session GERADE laeuft
            // (auch wenn sie auf einem ANDEREN Tag als dem regulär-nächsten
            // gestartet wurde), zeigen wir die Running-Session statt der
            // Plan-Sequenz. Vorher rendete das Dashboard stur "Ganzkörper A
            // — direkt starten", waehrend der User in Wirklichkeit
            // "Ganzkörper B" im Plan-Tab gestartet hatte.
            //
            // Priorisierung:
            //   1. Wenn openSession.day im aktuellen Plan existiert →
            //      Zeige diesen Day (User sieht: "Ganzkörper B läuft").
            //      activeWorkoutButton rendert dann den Resume-Button.
            //   2. Sonst (kein Workout aktiv, oder aktiv auf einem anderen
            //      Plan) → Zeige den planmaessig naechsten Tag wie bisher.
            let runningDay: TrainingDay? = openSessions.first.flatMap { open in
                guard let sessionDay = open.liveDay,
                      sessionDay.plan?.persistentModelID == plan.persistentModelID
                else { return nil }
                return sessionDay
            }
            let day = runningDay ?? nextScheduledDay(in: plan)
            // Nur explizit als .rest markierte Tage gelten als Ruhetag.
            // Leere Trainingstage (User noch nicht fertig konfiguriert) sind
            // KEINE Ruhetage — sie zeigen den disabled "Training starten"-
            // Button mit Hint, dass Uebungen fehlen.
            let isRestDay = day.type == .rest
            // TestingBot-Geraetebefund (Crash-Folgerunde, Absturz beim
            // Loeschen des LETZTEN/einzigen Plans): der reale Crash-Log
            // (Appium `crashlog`) zeigte einen Fatal Error in
            // `TrainingDay.activeExercises.getter`, ausgeloest aus einer
            // VERSCHACHTELTEN ViewBuilder-Closure (`exercisesList`), NICHT
            // aus dieser obersten `planDayCard`-Auswertung selbst. SwiftUI/
            // Observation kann so eine verschachtelte Closure unabhaengig
            // vom `isActive = false`-Fix in `PlansListView.deletePlans` neu
            // aufrufen, sobald die Relationship des gerade geloeschten
            // `day` (`.exercises`) ihre eigene Aenderungs-Benachrichtigung
            // feuert — der Re-Run liest dann `day.activeExercises` auf einer
            // bereits invalidierten Instanz. `isRestDay` oben liest `day.type`
            // bereits HIER, auf derselben Ebene wie `activePlans.first` -
            // genau deshalb war das nie betroffen. `displayName`/die
            // Uebungsliste lesen wir jetzt nach demselben Muster EINMAL hier,
            // statt live in den verschachtelten Closures weiter unten -
            // identischer Snapshot-Ansatz wie `PlanRowContent`
            // (PlansListView.swift).
            let displayName = day.planTitle
            let activeExerciseItems = PlanDayExerciseItem.makeList(from: day.activeExercises)
            let isCurrentlyRunning = runningDay != nil
            // Signature-Geruest 1.4: die Plan-Karte traegt die Hauptaussage
            // des Screens - die eine erlaubte Orange-Kante links pro Screen.
            // Geprueft (wiederholt): dieser accentEdge:true und der im
            // else-Zweig unten schliessen sich gegenseitig aus (Normal- vs.
            // Leerzustand desselben Plan-Day-Slots, nie beide gleichzeitig
            // sichtbar) - genau die von Abschnitt 1.4 erlaubte Ausnahme.
            DeltiqCard(accentEdge: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: isCurrentlyRunning
                        ? "play.circle.fill"
                        : (isRestDay ? "bed.double.fill" : "calendar.badge.clock"))
                        .font(.title2)
                        .foregroundStyle(Color.deltiqOnOrange)
                        .frame(width: 38, height: 38)
                        .background(Color.deltiqOrange.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isCurrentlyRunning
                             ? "dashboard.plan.currentlyRunning"
                             : (isRestDay
                                ? "dashboard.plan.todayRestDay"
                                : "dashboard.plan.nextWorkout"),
                             bundle: .module)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(displayName)
                            .font(.title3.weight(.bold))
                    }
                    Spacer()
                }

                if isRestDay {
                    // Ruhetag bekommt KEINEN fetten Call-to-Action mehr.
                    // Der frühere "Ruhetag abschließen"-Button hat User dazu
                    // verleitet, leere isRestDay-Sessions in den Store zu
                    // schreiben, in der Annahme es sei der Start-Button.
                    // Jetzt: ruhiges Label, kein Aktions-Button.
                    Text("dashboard.plan.restDay", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else if !activeExerciseItems.isEmpty {
                    exercisesList(activeExerciseItems)
                }

                if isRestDay {
                    // An Ruhetagen ist "Spontanes Workout" der
                    // primäre Pfad — der User hat den Tag frei vom Plan,
                    // will aber vielleicht trotzdem locker laufen gehen.
                    adHocWorkoutButton(prominent: true)

                    // Sekundärer Skip-Link für User, die den
                    // Plan-Pointer manuell vorwärts schubsen wollen
                    // (z.B. an einem Tag, an dem sie sich doch ausruhen).
                    // Bewusst klein + dezent — nicht der primäre Pfad.
                    Button {
                        markRestDaySkipped(plan: plan, day: day)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "forward.fill")
                            Text("dashboard.plan.checkoffRestDay.button", bundle: .module)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.deltiqOrangeText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("dashboard.plan.checkoffRestDay.a11y", bundle: .module))
                } else {
                    activeWorkoutButton(plan: plan, day: day, hasExercises: !activeExerciseItems.isEmpty)

                    // Sekundärer Ad-Hoc-Link — User darf jederzeit
                    // vom Plan abweichen (z.B. spontan eine Cardio-Einheit
                    // einschieben). Bewusst dezent, kein zweiter Fett-CTA.
                    adHocWorkoutButton(prominent: false)
                }
            }
            }
        } else {
            // No active plan or active plan has no days yet.
            DeltiqCard(accentEdge: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activePlans.isEmpty
                             ? "dashboard.plan.noActivePlan.title"
                             : "dashboard.plan.planEmpty.title",
                             bundle: .module)
                            .font(.body.weight(.semibold))
                        Text(activePlans.isEmpty
                             ? "dashboard.plan.noActivePlan.hint"
                             : "dashboard.plan.planEmpty.hint",
                             bundle: .module)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        navigation.selectedTab = .plan
                    } label: {
                        Text("dashboard.plan.tabShortcut", bundle: .module)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                // Auch ohne Plan soll der User trainieren können —
                // Ad-Hoc ist hier der einzige Trainings-CTA, also prominent.
                adHocWorkoutButton(prominent: true)
            }
            }
        }
    }

    // MARK: - DEL-100 Coaching Insight

    @ViewBuilder
    private var coachingInsightCard: some View {
        // Wenn das Coaching-Widget aktiv geschaltet ist, MUSS die
        // Karte sichtbar sein — egal ob aktuell ein Coaching-Trigger greift.
        // Während einer aktiven Deload-Woche ersetzt der Status-
        // Banner die Coaching-Card komplett — der wichtigste Kontext IST
        // dann der Deload, alles andere wäre Rauschen.
        if isDeloadActive {
            deloadActiveBanner
        } else {
            // Review UI1-13: die Trigger je Aufbau nur einmal auswerten.
            let coaching = coachingCardContent()
            if let message = coaching.message {
                coachingInsightContent(message: message, offersDeload: coaching.offersDeload)
                    // Review UI1-31: die Sperrfrist beginnt erst, wenn der Plateau-Text zu sehen ist.
                    // Plain UserDefaults: kein @AppStorage-Write, kein Re-Render-Trigger.
                    .task(id: coaching.isPlateau) {
                        guard coaching.isPlateau else { return }
                        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.plateauCooldownKey)
                    }
            } else {
                coachingInsightEmptyContent
            }
        }
    }

    // MARK: - DEL-200 Deload-Apply

    /// Der Timer ODER die Daten.
    ///
    /// Vorher hing das allein an `deload_until`. Der Key ist nicht portabel
    /// und ueberlebt keine Neuinstallation — ging er verloren, verschwand das
    /// Banner und mit ihm der einzige Weg zu `endDeload`, waehrend die
    /// Gewichte reduziert blieben. `deloadOriginalWeight != nil` ist die
    /// belastbare Wahrheit, weil es im Backup mitwandert. Die Oder-Verknuepfung
    /// heilt diese Nutzer, ohne das Timer-Verhalten zu aendern.
    private var isDeloadActive: Bool {
        deloadUntil > Date().timeIntervalSince1970
            || DeloadManager.isActive(in: modelContext)
    }

    /// Startet die Deload-Woche: Gewichte via DeloadManager halbieren,
    /// Ablaufdatum setzen. Bei 0 angepassten Übungen (kein aktiver Plan
    /// mit Gewichten) erscheint nur ein Hinweis — kein Phantom-Deload-Banner.
    private func applyDeload() {
        let adjusted: Int
        do {
            adjusted = try DeloadManager.startDeload(in: modelContext)
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
            return
        }
        guard adjusted > 0 else {
            showsNothingToReduce = true
            return
        }
        let until = Date().addingTimeInterval(
            TimeInterval(DeloadManager.defaultDurationDays * 24 * 3600)
        )
        deloadUntil = until.timeIntervalSince1970
    }

    /// Beendet die Deload-Woche (manuell oder via Auto-Expiry):
    /// Original-Gewichte zurück, Flag löschen.
    private func endDeload() {
        // Den Timer nur nach erfolgreicher Rueckstellung loeschen: Da der
        // Auto-Ablauf jetzt wirklich laeuft, wuerde ein fehlgeschlagener Save
        // sonst Snapshots ohne Timer zuruecklassen (Banner "bis 1970", und der
        // Auto-Ablauf versucht es nie wieder).
        do {
            try DeloadManager.endDeload(in: modelContext)
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
            return
        }
        deloadUntil = 0
    }

    /// Auto-Restore beim Dashboard-Erscheinen: Deload abgelaufen → Gewichte
    /// zurückschreiben. Wird in `.task` der View aufgerufen — der typische
    /// "App nach einer Woche wieder öffnen"-Pfad.
    ///
    /// Der Ablauf haengt NUR am Timer (`DeloadAdvisor.hasExpired`).
    /// Vorher stand hier `!isDeloadActive`, und `isDeloadActive` ist seit
    /// DEL-238 auch ueber die Daten wahr (gesicherte Originalgewichte) — also
    /// nach Ablauf weiterhin, solange die Gewichte nicht zurueckgestellt
    /// waren. Der Auto-Ablauf konnte damit nie greifen; Banner und halbierte
    /// Gewichte blieben bis zum manuellen Beenden.
    private func autoEndDeloadIfExpired() {
        guard DeloadAdvisor.hasExpired(untilTimestamp: deloadUntil, now: Date()) else { return }
        endDeload()
    }

    /// Banner-Text: mit Enddatum, solange ein Timer laeuft. Fehlt der Timer
    /// (`deloadUntil <= 0`; der Deload wird dann nur noch an den gesicherten
    /// Gewichten erkannt), gibt es kein Datum, das man nennen koennte — dort
    /// stand frueher "bis 1. Jan. 1970".
    private var deloadBannerText: String {
        guard deloadUntil > 0 else {
            return String(localized: "dashboard.deload.activeBannerNoDate", bundle: .module)
        }
        return String(
            format: String(localized: "dashboard.deload.activeBanner", bundle: .module),
            Date(timeIntervalSince1970: deloadUntil)
                .formatted(date: .abbreviated, time: .omitted)
        )
    }

    private var deloadActiveBanner: some View {
        DeltiqCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.down.heart.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text(deloadBannerText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    Button {
                        withAnimation { endDeload() }
                    } label: {
                        Text("dashboard.deload.endButton", bundle: .module)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.deltiqOrangeText)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - 3A/4B Dashboard Cards

    private var isCheckInDue: Bool {
        guard let last = lastCheckInDate else {
            // Erste Anzeige: 7 Tage nach Planaktivierung UND mindestens eine abgeschlossene Einheit.
            guard !completedSessions.isEmpty,
                  let anchor = activePlans.compactMap(\.activatedAt).min()
            else { return false }
            return Date.now.timeIntervalSince(anchor) > 7 * 86400
        }
        return Date.now.timeIntervalSince(last) > 7 * 86400
    }

    private var isCheckInSkipped: Bool {
        Date.now.timeIntervalSince1970 < checkInCardSkipUntil
    }

    private var isFourWeekReviewDue: Bool {
        FourWeekReviewDueStatus.isAnyDue(among: activePlans)
    }

    @ViewBuilder
    private var checkInDashboardCard: some View {
        DeltiqCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.checkmark")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text("dashboard.checkIn.title", bundle: .module)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button {
                            showingPeriodicCheckIn = true
                        } label: {
                            Text("dashboard.checkIn.startButton", bundle: .module)
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.deltiqOrangeText)
                        Button {
                            checkInCardSkipUntil = Date.now.timeIntervalSince1970 + 7 * 86400
                        } label: {
                            Text("dashboard.checkIn.skipButton", bundle: .module)
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    @ViewBuilder
    private var fourWeekReviewDashboardCard: some View {
        DeltiqCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar.badge.clock")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 6) {
                    Text("dashboard.fourWeekReview.title", bundle: .module)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        showingFourWeekReview = true
                    } label: {
                        Text("dashboard.fourWeekReview.startButton", bundle: .module)
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.deltiqOrangeText)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private struct CoachingCardContent {
        /// Nil: kein Trigger bzw. kein Profil - die Karte zeigt den Empty-State.
        var message: String?
        /// Deload-Vorschlag aktiv: die Karte bekommt den Apply-Button.
        var offersDeload = false
        /// Der gezeigte Text ist der Plateau-Hinweis.
        var isPlateau = false
    }

    /// Liefert den aktuellen Coaching-Text samt dem, was die Karte dazu braucht.
    ///
    /// P1-Warnungen (CNS, Ruhetag) werden sofort zurückgegeben und NICHT
    /// rotiert — sie sind zeitkritische Signale. Alles andere (Plateau,
    /// Goal-Daily, Soft, Edu, Lifestyle) fließt in einen Pool, aus dem
    /// `coachingRotationIndex` pro App-Start einen Eintrag auswählt.
    private func coachingCardContent() -> CoachingCardContent {
        guard let profile = profiles.first else { return CoachingCardContent() }
        let tone = profile.coachingTone
        let goal = profile.trainingGoal

        // Sofortige Warnungen gewinnen immer, keine Rotation.
        let urgent = activeCoachingContext
        if let context = urgent {
            let msg = CoachingMessageProvider.message(for: context, tone: tone, goal: goal)
            if !msg.isEmpty { return CoachingCardContent(message: msg) }
        }

        // Rotation-Pool aufbauen: Plateau → Goal-Daily → Soft → Edu → Lifestyle.
        var pool: [(message: String, isPlateau: Bool)] = []

        // Plateau: nur wenn Cooldown beim Start dieser Session abgelaufen war.
        if plateauEligibleThisSession,
           plateauDetectionEnabled,
           cachedPlateauFinding != nil {
            let msg = CoachingMessageProvider.message(for: .plateauDetected, tone: tone, goal: goal)
            if !msg.isEmpty {
                if let finding = activePlateauFinding {
                    pool.append(("\(Exercise.resolvedDisplayName(forStoredName: finding.exerciseName)): \(msg)", true))
                } else {
                    pool.append((msg, true))
                }
            }
        }

        // Goal-basierte Tages-Empfehlung.
        if let daily = activeGoalCoachingContext {
            let msg = CoachingMessageProvider.message(for: daily, tone: tone, goal: goal)
            if !msg.isEmpty { pool.append((msg, false)) }
        }

        // Soft-Insight.
        let soft = activeSoftCoachingContext
        if let soft {
            let msg = CoachingMessageProvider.softMessage(for: soft, tone: tone)
            if !msg.isEmpty { pool.append((msg, false)) }
        }

        // Edu-Tipp (tag-stabil rotierend).
        let edu = CoachingMessageProvider.eduMessage(for: tone)
        if !edu.isEmpty { pool.append((edu, false)) }

        // Lifestyle-Blindtipp (index-rotierend, unabhängig von Edu).
        let lifestyle = CoachingMessageProvider.lifestyleMessage(rotationIndex: coachingRotationIndex, tone: tone)
        if !lifestyle.isEmpty { pool.append((lifestyle, false)) }

        guard !pool.isEmpty else { return CoachingCardContent() }
        let pick = pool[coachingRotationIndex % pool.count]
        return CoachingCardContent(
            message: pick.message,
            // P1-Kontexte gewinnen: kein Button unter einer CNS-Warnung.
            offersDeload: urgent == nil && soft == .deloadRecommended,
            isPlateau: pick.isPlateau
        )
    }

    // MARK: - DEL-206 Goal-Based Daily Coaching (StateAnalyzer)

    /// Tagesaktueller Trigger für die Goal-Matrix. Priorität laut Ticket:
    /// heutige Morgen-Session > gestrige High-Fatigue. Die zielbasierte
    /// Ausformulierung übernimmt der Provider über
    /// `coaching.{context}.{tone}.{goal}`.
    ///
    ///   * **morningStrengthDone** — heute vor 13:00 ein Workout mit
    ///     Kraft-Anteil abgeschlossen (mixed zählt als Kraft).
    ///   * **morningCardioDone**   — heute vor 13:00 NUR Cardio.
    ///   * **highFatigueYesterday** — gestern >= 20 Sätze ODER eine
    ///     Session > 90 Minuten.
    ///
    /// "Morgen" = startOfDay bis 13:00. Wer die App erst um 14:00 öffnet,
    /// sieht die Empfehlung für den Rest des Tages — das Workout VON
    /// heute Morgen bleibt ja relevant.
    private var activeGoalCoachingContext: CoachingContext? {
        let calendar = Calendar.current
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)
        guard let onePM = calendar.date(bySettingHour: 13, minute: 0, second: 0, of: now) else {
            return nil
        }

        let morningSessions = completedSessions.filter {
            $0.isRealWorkout && $0.startTime >= startOfDay && $0.startTime < onePM
        }
        if !morningSessions.isEmpty {
            // Reines Cardio nur, wenn ALLE Morgen-Sessions pure Cardio
            // waren — eine Mixed-Session hat Kraft-Anteil und triggert
            // die Strength-Variante (Ticket: "bzw. Strength-Profile").
            let allCardio = morningSessions.allSatisfy { $0.sessionCategory == .pureCardio }
            return allCardio ? .morningCardioDone : .morningStrengthDone
        }

        guard let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: startOfDay) else {
            return nil
        }
        let yesterdaySessions = completedSessions.filter {
            $0.isRealWorkout && $0.startTime >= yesterdayStart && $0.startTime < startOfDay
        }
        let totalSets = yesterdaySessions.reduce(0) { $0 + $1.totalSets }
        let hadLongSession = yesterdaySessions.contains { $0.durationMinutes > 90 }
        if totalSets >= 20 || hadLongSession {
            return .highFatigueYesterday
        }
        return nil
    }

    // MARK: - DEL-167 Soft-Coaching-Trigger

    /// Auswahl in Prioritaets-Reihenfolge — erster Treffer gewinnt. Wird nur
    /// erreicht, wenn `activeCoachingContext` nil ist (keine P1-Warnung).
    private var activeSoftCoachingContext: CoachingContext? {
        // Gesundheitsrelevanter als jedes Post-Workout-Kompliment.
        if shouldRecommendDeload { return .deloadRecommended }
        if let days = daysSinceLastRealSession, days >= 5 { return .reEntry }
        // Volumen-Rekord schlägt die generischen Post-Workout-
        // Komplimente — "beste Woche ever" ist die stärkere Nachricht.
        if cachedVolumeRecordWeek { return .volumeRecord }
        if let yKm = yesterdayCardioDistanceKm, let yVol = yesterdayVolumeKg {
            if yVol >= 5_000 { return .postVolume }
            if yKm >= 5      { return .postCardio }
        } else if let yVol = yesterdayVolumeKg, yVol >= 5_000 {
            return .postVolume
        } else if let yKm = yesterdayCardioDistanceKm, yKm >= 5 {
            return .postCardio
        }
        if last7DaysRealSessionCount >= 5 { return .streak }
        // JEDE gestrige reale Session (auch spontane Workouts
        // unter den postVolume-/postCardio-Schwellen) wird anerkannt,
        // BEVOR der Coach den heutigen Plan-Tag ausruft. Vorher: User
        // trainierte gestern moderat → fiel durch alle Gestern-Checks →
        // "Heute ist Trainingstag!" wirkte geschichtsvergessen.
        if !realSessionsOn(daysBeforeToday: 1).isEmpty { return .trainedYesterday }
        // Plan-Vorschau nur, wenn heute noch NICHT trainiert
        // wurde — sonst ruft der Coach abends den Trainingstag aus,
        // den der User gerade hinter sich hat.
        if hasTrainingPlannedToday && realSessionsOn(daysBeforeToday: 0).isEmpty {
            return .planPreview
        }
        // Feature-Nudges — nur für User, die das Feature aktiv
        // nutzen (sonst nerven die Hinweise Nicht-Nutzer).
        if isMeasurementOverdue { return .measurementOverdue }
        if isHydrationLow { return .hydrationLow }
        // Backup-Reminder als letzte Soft-Stufe vor dem Empty-State.
        // Niedrigste Prio — kein Trainings-Insight ist relevanter als eine
        // Backup-Erinnerung. Trigger nur, wenn der User auch echt was zu
        // sichern HAT (sonst nervt der Hinweis frische Installs).
        if shouldShowBackupReminder { return .backupOverdue }
        return nil
    }

    // MARK: - DEL-198 Coach-Trigger

    /// Set-Logs aller realen Workouts, projiziert für `VolumeOverTimeAggregator`.
    /// Geteilt von `hadVolumeRecordWeek` und dem Volumen-Diagramm.
    private var realWorkoutVolumeLogs: [(date: Date, weightKg: Double, reps: Int, isCardio: Bool, isTimeBased: Bool)] {
        Self.volumeLogs(of: completedSessions.filter(\.isRealWorkout))
    }

    private static func volumeLogs(
        of sessions: [WorkoutSession]
    ) -> [(date: Date, weightKg: Double, reps: Int, isCardio: Bool, isTimeBased: Bool)] {
        sessions
            .flatMap(\.workingSetLogs)
            .map { log -> (date: Date, weightKg: Double, reps: Int, isCardio: Bool, isTimeBased: Bool) in
                let when = log.session?.startTime ?? log.date
                return (when, log.weight, log.reps, log.resolvedIsCardio, log.resolvedIsTimeBased)
            }
    }

    /// True wenn die letzte VOLLE Kalenderwoche die volumenstärkste der
    /// gesamten Historie war. Mindestens 4 volle Wochen Daten — sonst ist
    /// "Rekord" trivial. Nutzt den getesteten VolumeOverTimeAggregator
    /// statt eigener Wochen-Bucketing-Logik.
    private var hadVolumeRecordWeek: Bool {
        let calendar = Calendar.current
        let now = Date()
        let logs = realWorkoutVolumeLogs
        guard let oldest = logs.map(\.date).min() else { return false }
        let weeks = VolumeOverTimeAggregator.aggregate(
            logs: logs, windowStart: oldest, now: now, calendar: calendar
        )
        // Laufende (unvollständige) Woche abschneiden.
        let fullWeeks = weeks.dropLast()
        guard fullWeeks.count >= 4,
              let lastFull = fullWeeks.last, lastFull.volumeKg > 0 else { return false }
        return fullWeeks.dropLast().allSatisfy { $0.volumeKg < lastFull.volumeKg }
    }

    /// True wenn die letzte Körpermessung > 14 Tage her ist UND der User
    /// das Feature nachweislich nutzt (>= 2 Messungen). `measurements` ist
    /// reverse-sortiert — first = jüngste.
    private var isMeasurementOverdue: Bool {
        guard measurements.count >= 2, let latest = measurements.first else { return false }
        let fourteenDays: TimeInterval = 14 * 24 * 3600
        return Date().timeIntervalSince(latest.date) > fourteenDays
    }

    /// True wenn der User aktiv Wasser trackt (Eintrag in den letzten 7
    /// Tagen), gestern aber unter 1,5 l geloggt hat. Heute bewerten wir
    /// nicht — der Tag läuft ja noch.
    private var isHydrationLow: Bool {
        let calendar = Calendar.current
        let now = Date()
        guard let weekAgo = calendar.date(byAdding: .day, value: -7, to: now),
              let yesterday = calendar.date(byAdding: .day, value: -1, to: now) else { return false }
        let recentEntries = waterEntries.filter { $0.date >= weekAgo }
        guard !recentEntries.isEmpty else { return false }
        let yesterdayMl = recentEntries
            .filter { calendar.isDate($0.date, inSameDayAs: yesterday) }
            .reduce(0) { $0 + $1.amountMl }
        return yesterdayMl < 1_500
    }

    /// Deload-Trigger. Aggregiert die CNS-Last der letzten drei
    /// vollen Kalenderwochen (älteste zuerst, OHNE die laufende Woche —
    /// die ist unvollständig und würde den Trend fälschlich brechen) plus
    /// die Zahl harter Sessions (Feeling >= 4) der letzten 14 Tage. Die
    /// eigentliche Entscheidung lebt testbar in `DeloadAdvisor`.
    private var shouldRecommendDeload: Bool {
        // Ein Gate, zwei Oberflaechen. Der Apply-Button haengt ueber
        // `offersDeload` an `activeSoftCoachingContext ==
        // .deloadRecommended`, das wiederum an dieser Property — die
        // Coach-Nachricht UND der Button verschwinden also mit derselben
        // Zeile. Ein laufender Deload bleibt davon unberuehrt: Banner und
        // Beenden-Pfad sind bewusst NICHT gegated, sonst entstuende genau die
        // Sackgasse, die DEL-238 schliesst.
        guard deloadEnabled else { return false }
        // Während einer laufenden Deload-Woche keine erneute
        // Empfehlung — die Gewichte sind ja schon reduziert.
        guard !isDeloadActive else { return false }
        let calendar = Calendar.current
        let now = Date()
        guard let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start else {
            return false
        }
        // Drei volle Wochen: [now-3w ... now-2w), [now-2w ... now-1w), [now-1w ... currentWeekStart)
        var weeklyLoads: [Double] = []
        for offset in stride(from: -3, through: -1, by: 1) {
            guard let start = calendar.date(byAdding: .weekOfYear, value: offset, to: currentWeekStart),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { return false }
            // `strengthCNSLoad` statt `totalCNSLoad` — Laufen zaehlt
            // nicht mehr mit. Vorher konnte ein gesteigertes Laufpensum plus
            // zwei anstrengende Laeufe eine Deload-Empfehlung ausloesen, die
            // die LANGHANTEL-Gewichte halbiert, obwohl sich am Krafttraining
            // nichts geaendert hatte.
            let load = completedSessions
                .filter { $0.isRealWorkout && $0.startTime >= start && $0.startTime < end }
                .reduce(0.0) { $0 + $1.strengthCNSLoad }
            weeklyLoads.append(load)
        }
        let fourteenDaysAgo = calendar.date(byAdding: .day, value: -14, to: now) ?? .distantPast
        // Ein zerstoerender Halbmarathon ist eine harte Session, sagt
        // aber nichts ueber die Ermuedung beim Bankdruecken. Nur Sessions mit
        // Kraftanteil zaehlen.
        let hardSessions = completedSessions.filter {
            $0.isRealWorkout
            && $0.startTime >= fourteenDaysAgo
            && DeloadAdvisor.isHardStrengthSession(
                feeling: $0.sessionFeeling,
                containsStrengthWork: $0.containsStrengthWork
            )
        }.count
        return DeloadAdvisor.shouldRecommendDeload(
            weeklyLoads: weeklyLoads,
            hardSessionCount: hardSessions
        )
    }

    /// Trigger-Logik für den 30-Tage-Backup-Reminder.
    ///
    ///   - Nie exportiert UND ≥ 10 reale Sessions (= User hat echt was zu
    ///     sichern) → trigger.
    ///   - Letzter Export > 30 Tage her UND ≥ 1 reale Session seither →
    ///     trigger.
    ///
    /// Wir koppeln den Hinweis an Trainings-Aktivität, damit frische
    /// Installs nicht sofort mit "Backup machen!" empfangen werden.
    private var shouldShowBackupReminder: Bool {
        let totalRealSessions = completedSessions.filter(\.isRealWorkout).count
        if lastDataExportAt == 0 {
            return totalRealSessions >= 10
        }
        let exportDate = Date(timeIntervalSince1970: lastDataExportAt)
        let thirtyDays: TimeInterval = 30 * 24 * 60 * 60
        guard Date().timeIntervalSince(exportDate) >= thirtyDays else {
            return false
        }
        let newSessionsSinceBackup = completedSessions.filter {
            $0.isRealWorkout && $0.startTime > exportDate
        }.count
        return newSessionsSinceBackup >= 1
    }

    /// Maximal-Volumen ueber alle gestern (Kalendertag = today-1) abgeschlossenen
    /// realen Sessions. Nil = keine Session gestern.
    private var yesterdayVolumeKg: Double? {
        let sessions = realSessionsOn(daysBeforeToday: 1)
        guard !sessions.isEmpty else { return nil }
        return sessions.map(\.totalVolumeKg).max()
    }

    /// Maximal-Cardio-Distanz (km) ueber alle gestrigen Sessions.
    /// `WorkoutSession.totalDistanceKm` summiert Logs.
    private var yesterdayCardioDistanceKm: Double? {
        let sessions = realSessionsOn(daysBeforeToday: 1)
        guard !sessions.isEmpty else { return nil }
        return sessions.map(\.totalDistanceKm).max()
    }

    /// Anzahl realer Sessions in den letzten 7 Tagen (rolling, inkl. heute).
    private var last7DaysRealSessionCount: Int {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return completedSessions.filter { $0.isRealWorkout && $0.startTime >= cutoff }.count
    }

    /// Tage seit der juengsten realen Session. `nil` wenn nie trainiert
    /// → triggert reEntry nicht (keine Daten = kein Hinweis).
    private var daysSinceLastRealSession: Int? {
        let realSessions = completedSessions.filter(\.isRealWorkout)
        guard let latest = realSessions.map(\.endTime).max() else { return nil }
        let cal = Calendar.current
        let start = cal.startOfDay(for: latest)
        let today = cal.startOfDay(for: Date())
        return cal.dateComponents([.day], from: start, to: today).day
    }

    /// True wenn der heutige Plan-Eintrag ein Trainings-Tag ist (kein Rest).
    private var hasTrainingPlannedToday: Bool {
        guard let plan = activePlans.first, !plan.days.isEmpty else { return false }
        let day = nextScheduledDay(in: plan)
        return day.type != .rest
    }

    /// Real-Workout-Sessions, deren `startTime` im Kalendertag `today − N`
    /// liegt. Ohne reine Rest-Day-Marker / leere Ad-hoc-Sweeps.
    private func realSessionsOn(daysBeforeToday n: Int) -> [WorkoutSession] {
        let cal = Calendar.current
        guard let dayStart = cal.date(byAdding: .day, value: -n, to: cal.startOfDay(for: Date())),
              let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)
        else { return [] }
        return completedSessions.filter {
            $0.isRealWorkout && $0.startTime >= dayStart && $0.startTime < dayEnd
        }
    }

    private func coachingInsightContent(message: String, offersDeload: Bool) -> some View {
        DeltiqCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if offersDeload {
                        Button {
                            withAnimation { applyDeload() }
                        } label: {
                            Label {
                                Text("dashboard.deload.applyButton", bundle: .module)
                            } icon: {
                                Image(systemName: "arrow.down.heart")
                            }
                            .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.deltiqProminent)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Neutraler Empty-State, wenn das Widget aktiv ist, aber gerade
    /// kein Coaching-Trigger anliegt (kein CNS-Overload, kein Plan-Ruhetag).
    private var coachingInsightEmptyContent: some View {
        DeltiqCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    Text("coaching.empty.title", bundle: .module)
                        .font(.subheadline.weight(.semibold))
                    Text("coaching.empty.message", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Wahlt den passenden Coaching-Context. Prioritaet:
    ///   1. **`.cnsOverloaded`** — isCNSOverloaded-Session in den letzten 48h.
    ///   2. **`.restDay`** — heutiger Plan-Tag ist `.rest`.
    ///   3. **`.plateauDetected`** — Stagnation erkannt (≥4 Expositionen,
    ///      ≥28 Tage, <2 % e1RM-Zuwachs). Greift auch ohne aktiven Plan.
    ///   4. nil — kein Coaching-Card auf dem Dashboard.
    private var activeCoachingContext: CoachingContext? {
        if isRecentSessionCNSOverloaded { return .cnsOverloaded }
        if let plan = activePlans.first, !plan.days.isEmpty {
            let day = nextScheduledDay(in: plan)
            if day.type == .rest { return .restDay }
        }
        return nil
    }

    /// True wenn die JUENGSTE abgeschlossene reale Session (kein Rest-Day-
    /// Marker, kein Adhoc-Empty) innerhalb der letzten 48h liegt UND
    /// `isCNSOverloaded == true`. 48h Fenster, weil das dem 72h-Recovery-
    /// Bucket aus `ExerciseScoring` entspricht — danach ist die ZNS-Last
    /// bereits weitgehend abgebaut.
    private var isRecentSessionCNSOverloaded: Bool {
        let cutoff = Calendar.current.date(byAdding: .hour, value: -48, to: Date()) ?? .distantPast
        // `completedSessions` ist die @Query oben (isCompleted == true). Wir
        // filtern Ruhetag-Marker und Snapshot-Ad-Hoc-Empties zusaetzlich raus
        // via `isRealWorkout`, sonst koennte ein "Tag im Plan abhaken"-Skip
        // den CNS-Status verfaelschen.
        let latest = completedSessions
            .filter { $0.isRealWorkout && $0.endTime >= cutoff }
            .sorted { $0.endTime > $1.endTime }
            .first
        return latest?.isCNSOverloaded ?? false
    }

    /// Gibt den gecachten Plateau-Befund zurück. Der Cache wird via
    /// `.onChange(of: completedSessions, initial: true)` aktuell gehalten.
    private var activePlateauFinding: PlateauDetector.Finding? { cachedPlateauFinding }

    /// Projiziert completedSessions auf Expositionen und gibt den stärksten
    /// Stagnations-Befund zurück — oder nil wenn nichts stagniert oder die Daten
    /// unzureichend sind. Regression (> 10 %) wird bewusst ausgefiltert: keine
    /// xcstrings-Keys vorhanden, Plateau-Meldungen wären inhaltlich falsch. Der Filter greift VOR der Auswahl
    /// (`stagnationOnly`) - ein Rückgang mit längerer Periode darf die Stagnation einer anderen Übung nicht verdrängen.
    private func computePlateauFinding() -> PlateauDetector.Finding? {
        let calendar = Calendar.current
        var exps: [PlateauDetector.Exposition] = []
        for session in completedSessions where session.isRealWorkout {
            let day = calendar.startOfDay(for: session.startTime)
            for log in session.logs {
                guard !log.resolvedIsCardio, !log.resolvedIsTimeBased,
                      log.weight > 0, PlateauDetector.repRange.contains(log.reps),
                      let name = log.resolvedExerciseName, !name.isEmpty,
                      let e1rm = ExerciseCalculations.estimate1RMAverage(
                          weightKg: log.weight, reps: log.reps),
                      e1rm.isFinite
                else { continue }
                exps.append(PlateauDetector.Exposition(
                    exerciseName: name,
                    exerciseTemplateID: log.resolvedExerciseTemplateID,
                    calendarDay: day,
                    bestE1RM: e1rm
                ))
            }
        }
        return PlateauDetector.detect(expositions: exps, stagnationOnly: true)
    }

    /// Sequential-rotation pick. Delegates to `PlanNavigator` (Core) so widgets
    /// + watch can reuse the exact same logic without dragging DeltiqData in.
    ///
    /// Bugfix (TestFlight-Crash Build 164, SwiftData `_InvalidFutureBackingData`
    /// in `TrainingDay.plan.getter`, ausgeloest hier waehrend des ersten
    /// Dashboard-Aufbaus): zaehlt NICHT mehr ueber die globale, `@Query`-
    /// gespeiste `completedSessions` + `$0.day?.plan?.persistentModelID` —
    /// das liest `.plan` auf einem `TrainingDay`, das ausschliesslich ueber
    /// die RUECKWAERTIGE `WorkoutSession.day`-Relationship erreicht wird.
    /// Zeigt diese bei einer (z.B. auf einem Bestandsgeraet noch aus der Zeit
    /// VOR der `TrainingDay.sessions`-Nullify-Inverse-Korrektur stammenden)
    /// Session auf einen bereits geloeschten Tag, liefert SwiftData dafuer
    /// keinen `nil`, sondern bricht beim Lesen JEDER gespeicherten Property
    /// dieses Tages mit einer fatalen, nicht abfangbaren Assertion ab -
    /// weder `try?` noch optionales Verketten helfen dagegen (siehe
    /// `docs/TESTFLIGHT_CRASH_164.md`).
    ///
    /// Stattdessen ausschliesslich ueber den VOM AUFRUFER bereits als lebend
    /// bekannten `plan` vorwaerts gehen: `plan.days` (eigene, per Cascade
    /// konsistente Kinder) -> `day.sessions` (deren eigene, direkte
    /// Ruecktrefferliste). Eine Session, deren `day` verwaist/geloescht ist,
    /// taucht in KEINEM `day.sessions` eines noch existierenden Tages auf
    /// und wird so automatisch nicht mitgezaehlt - ohne die gefaehrliche
    /// Rueckreferenz jemals zu beruehren. Identisches Ergebnis fuer jeden
    /// unbeschaedigten Bestand (dieselbe Menge an Sessions, nur von der
    /// anderen Seite der Relationship gezaehlt).
    internal func nextScheduledDay(in plan: TrainingPlan) -> TrainingDay {
        let sortedDays = PlanNavigator.sortByWeekdayMondayFirst(plan.days)
        let completedCount = plan.days.reduce(0) { count, day in
            count + day.sessions.filter(\.isCompleted).count
        }
        let idx = PlanNavigator.nextScheduledIndex(
            dayCount: sortedDays.count,
            completedSessions: completedCount
        ) ?? 0
        return sortedDays[idx]
    }

    /// Crash-Fix-Snapshot (siehe `planDayCard`-Doku bei `activeExerciseItems`):
    /// plain-value Stand-in fuer die paar Felder, die `exercisesList`
    /// tatsaechlich braucht - niemals das live `Exercise`-Objekt selbst in
    /// dieser verschachtelten `ForEach`-Closure halten. Internal (wie
    /// `PlanRowContent` in `PlansListView.swift`) statt `private`, damit
    /// `makeList(from:)` direkt regressionstestbar ist.
    struct PlanDayExerciseItem: Identifiable, Equatable {
        let id: PersistentIdentifier
        let displayName: String

        /// Archivierte Snapshots (Urlaubs-Modus) gehoeren nicht in
        /// die Dashboard-Vorschau — sonst zeigt der Card "Bankdruecken" auch
        /// wenn der User nur noch Liegestuetze trainiert.
        static func makeList(from exercises: [Exercise]) -> [PlanDayExerciseItem] {
            exercises
                .sorted { $0.orderIndex < $1.orderIndex }
                .map { PlanDayExerciseItem(id: $0.persistentModelID, displayName: $0.displayName) }
        }
    }

    /// Nachtrag 6. August (README 2.1): ersetzt die alte Fliesszeile mit
    /// Auslassungspunkten (`names.joined(separator: ", ")` + " …") durch
    /// echte Zeilen. Erste drei Uebungen sind immer sichtbar; bei mehr als
    /// drei kommt darunter eine Umschaltzeile dazu, die den Rest ein- und
    /// wieder ausblendet.
    @ViewBuilder
    private func exercisesList(_ items: [PlanDayExerciseItem]) -> some View {
        let remaining = items.count - 3
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items.prefix(isExercisesExpanded ? items.count : 3)) { item in
                Text(item.displayName)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            if remaining > 0 {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        isExercisesExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isExercisesExpanded
                             ? String(localized: "dashboard.exerciseList.showLess", bundle: .module)
                             : pluralizedShowMore(remaining: remaining))
                        Image(systemName: isExercisesExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.deltiqOrangeText)
                    .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Gleiches manuelles .one/.other-Muster wie `PlansListView.pluralizedCount`
    /// (siehe DEL-121/DEL-128) - Apple's format-as-key Plural-Convention
    /// chokt Xcode 26.4.1s GenerateStringSymbols-Step.
    private func pluralizedShowMore(remaining: Int) -> String {
        let suffix = remaining == 1 ? "one" : "other"
        let key = String.LocalizationValue(stringLiteral: "dashboard.exerciseList.showMore.\(suffix)")
        let raw = String(localized: key, bundle: .module)
        return raw.replacingOccurrences(of: "%lld", with: "\(remaining)")
    }

    /// Adaptive Start-Button. Drei States:
    ///   1. Keine offene Session       → "Direkt starten" (blau, neu)
    ///   2. Offene Session AUF DEM-Tag → "Fortsetzen" (orange, navigiert in
    ///      die existing Session — kein neuer Insert)
    ///   3. Offene Session AUF ANDEREM Tag → "Anderes Training läuft", Klick
    ///      triggert Conflict-Dialog mit drei Optionen.
    /// Alle Branches nutzen jetzt `.deltiqButtonStyle()` (Hero-CTA-
    /// Modifier aus DEL-102). Mode-Unterscheidung laeuft nur noch ueber Label
    /// + Icon, nicht ueber Farbe — das frueher blau-vs-orange Pattern stoerte
    /// das Markenbild.
    /// `hasExercises` kommt aus dem Schnappschuss in `planDayCard` (siehe dort: `day` nie in
    /// verschachtelten Closures lesen).
    @ViewBuilder
    private func activeWorkoutButton(plan: TrainingPlan, day: TrainingDay, hasExercises: Bool) -> some View {
        let matchingOpen = openSessionForDay(day)
        // Review UI1-03: ohne Uebungen gibt es nichts zu starten. Der Konfliktdialog haette sonst die
        // offenen Trainings verworfen und danach nichts angelegt.
        let nothingToStart = matchingOpen == nil && !hasExercises
        let hasOtherOpen = matchingOpen == nil && !openSessions.isEmpty && !nothingToStart

        Button {
            if let open = matchingOpen {
                resumeSession(open, plan: plan)
            } else if hasOtherOpen {
                pendingNewStart = {
                    actuallyStartNewWorkout(plan: plan, day: day)
                }
                showingActiveSessionConflict = true
            } else {
                actuallyStartNewWorkout(plan: plan, day: day)
            }
        } label: {
            Label {
                Text(matchingOpen != nil
                     ? "dashboard.action.resumeRunning"
                     : (hasOtherOpen ? "dashboard.action.otherRunning" : "dashboard.action.startDirect"),
                     bundle: .module)
            } icon: {
                Image(systemName: matchingOpen != nil ? "play.circle.fill" : (hasOtherOpen ? "exclamationmark.circle.fill" : "play.fill"))
            }
        }
        .buttonStyle(.plain)
        .deltiqButtonStyle()
        .disabled(nothingToStart)
        .opacity(nothingToStart ? 0.5 : 1)

        if nothingToStart {
            Text("day.editor.start.hintEmpty", bundle: .module)
                .font(.caption)
                .foregroundStyle(Color.Deltiq.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Spontanes Workout"-Einstiegspunkt. Zwei Varianten:
    ///   * `prominent == true` — fetter DeltiqOrange-Hero-Button. Wird an
    ///     Ruhetagen + auf der Empty-Plan-Karte gerendert, wo es der einzige
    ///     Trainings-CTA ist.
    ///   * `prominent == false` — dezenter Text-Link unter dem regulaeren
    ///     "Direkt starten". Sekundaerer Pfad fuer User, die vom Plan
    ///     abweichen wollen, ohne dass ein zweiter Fett-CTA das visuelle
    ///     Gewicht des primaeren Plan-Buttons schluckt.
    @ViewBuilder
    private func adHocWorkoutButton(prominent: Bool) -> some View {
        Menu {
            Button {
                requestAdHocWorkout()
            } label: {
                Text("day.editor.field.structure.sets", bundle: .module)
            }
            // Paket 2: `.enduranceIntervals` bewusst ausgeschlossen, gleiche
            // Begruendung wie `DayEditorView`s Struktur-Picker - noch kein
            // Player/keine Konfigurations-UI dafuer.
            ForEach(WorkoutTimeFormat.allCases.filter { $0 != .enduranceIntervals }, id: \.self) { format in
                Button {
                    beginTimedAdHocWorkout(format: format)
                } label: {
                    Text(timedFormatDisplayName(format))
                }
            }
        } label: {
            if prominent {
                HStack {
                    Spacer()
                    Label {
                        Text("dashboard.action.adHoc.primary", bundle: .module)
                    } icon: {
                        Image(systemName: "bolt.fill")
                    }
                    .font(.subheadline.weight(.semibold))
                    Spacer()
                }
                .padding(.vertical, 10)
                .background(Color.deltiqOrange.gradient)
                .foregroundStyle(Color.deltiqOnOrange)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.fill")
                    Text("dashboard.action.adHoc.secondary", bundle: .module)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.deltiqOrangeText)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("dashboard.action.adHoc.a11y", bundle: .module))
    }

    private func openSessionForDay(_ day: TrainingDay) -> WorkoutSession? {
        openSessions.first { $0.day?.persistentModelID == day.persistentModelID }
    }

    /// Navigiert in die existing offene Session, OHNE eine neue zu erstellen.
    private func resumeSession(_ session: WorkoutSession, plan: TrainingPlan) {
        navigation.showPlayer(for: session) { path in
            path.append(plan)
            if let day = session.liveDay {
                path.append(day)
            }
        }
    }

    /// Verwirft alle ANDEREN offenen Sessions + startet eine neue. Wird vom
    /// ConfirmationDialog im Conflict-Path aufgerufen.
    private func discardOtherOpenSessionsAndStartNew() {
        // Eine der verworfenen Sessions kann seit ihrem `beginSession`
        // (ActiveWorkoutView.onAppear) eine Live Activity fuehren, auch
        // wenn sie gerade nicht angezeigt wird (die Activity ueberlebt
        // Navigation weg von der View) - ohne diesen Call bliebe sie
        // verwaist auf dem Lock-Screen stehen.
        restTimerActivity.endRestTimer(reason: .skipped)
        for open in openSessions {
            open.deleteWithLogs(in: modelContext)
        }
        // Bei einem Fehlschlag
        // NICHT `pendingNewStart?()` ausfuehren - der User soll nicht
        // unbemerkt in eine neue Session geschickt werden, waehrend die
        // "verworfenen" alten Sessions noch unklar im ModelContext stehen
        // (gleiches Prinzip wie `DayEditorView.discardOpenSessionAndStartNew`).
        // Kein Rollback der bereits vorgemerkten Deletes - ein erneuter Tap
        // auf "Training starten" versucht denselben Save einfach wieder.
        do {
            try modelContext.save()
        } catch {
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
            return
        }
        TimedWorkoutBackground.shared.cancelOrphanedSignals()
        pendingNewStart?()
        pendingNewStart = nil
    }

    /// Task #252 (TestFlight-Crash-Audit, siehe `docs/TESTFLIGHT_CRASH_164.md`):
    /// findet den Plan, zu dem `sessionID` ueber dessen Tag strukturell
    /// gehoert — ausschliesslich VORWAERTS ueber `plans` (`plan.days` ->
    /// `day.sessions`), NIE rueckwaerts ueber `session.day?.plan`. Eine
    /// verwaiste Tag-Referenz (die urspruengliche Session existiert zwar
    /// noch, aber keiner der uebergebenen Plaene fuehrt mehr zu ihr) liefert
    /// hier einfach `nil` statt eines fatalen `_InvalidFutureBackingData`-
    /// Abbruchs. Bewusst eine reine, Environment-/Query-freie statische
    /// Funktion (wie `nextScheduledDay`), damit sie direkt regressionstestbar
    /// ist — siehe `DashboardNextScheduledDayTests.testOwningPlan...`.
    internal static func owningPlan(forSessionID sessionID: PersistentIdentifier, in plans: [TrainingPlan]) -> TrainingPlan? {
        plans.first { plan in
            plan.days.contains { $0.sessions.contains { $0.persistentModelID == sessionID } }
        }
    }

    /// Resume-Pfad fuer den Conflict-Dialog: springt in die existing Session
    /// (welche auch immer die juengste offene ist).
    ///
    /// `open` stammt aus `openSessions`, einer APP-WEITEN `@Query` ueber ALLE
    /// nicht abgeschlossenen Sessions — strukturell derselbe ungefilterte
    /// Zugriff wie `completedSessions` im urspruenglichen Crash, nur mit
    /// (laut DEL-215-Doku) "deutlich kuerzerer Lebensdauer" — das senkt das
    /// Risiko, schliesst es aber nicht aus (eine liegengelassene offene
    /// Session kann beliebig lange bestehen bleiben).
    private func resumeAnyOpenFromConflict() {
        pendingNewStart = nil
        guard let open = openSessions.first else { return }
        // Audit S1-08: derselbe Weg wie die Resume-Tile. Ein fremder Plan unter einem
        // spontanen Training liess dessen Tag beim Zurueckgehen loeschen.
        resumeOpenSession(open)
    }

    // MARK: - DEL-215 Resume-Tile (spontane / planfremde offene Sessions)

    /// Offene Session, die im Dashboard sonst unsichtbar waere.
    /// Die PlanDayCard zeigt den Running-State nur, wenn die Session zu
    /// einem Tag des AKTIVEN Plans gehoert UND das nextWorkout-Widget
    /// eingeschaltet ist. Alles andere (Ad-hoc-Session, Session auf einem
    /// inaktiven Plan, Widget abgeschaltet) faellt durch — dafuer rendert
    /// das Dashboard die Resume-Tile direkt unter den Hero-Metrics.
    private var unrepresentedOpenSession: WorkoutSession? {
        guard let open = openSessions.first else { return nil }
        let activePlansList = activePlans.first.map { [$0] } ?? []
        let planCardCoversIt = activeDashboardWidgets.contains(.nextWorkout)
            && Self.owningPlan(forSessionID: open.persistentModelID, in: activePlansList) != nil
        return planCardCoversIt ? nil : open
    }

    /// "Aktuelles Training fortsetzen"-Tile. Orange-Gradient als
    /// hoechste visuelle Prioritaet, pulsierender Live-Punkt + mitlaufender
    /// Timer (TimelineView im Sekundentakt). Tap springt in die Session.
    private func resumeSessionTile(_ session: WorkoutSession) -> some View {
        Button {
            resumeOpenSession(session)
        } label: {
            HStack(spacing: 12) {
                PulsingLiveDot()
                VStack(alignment: .leading, spacing: 2) {
                    Text("dashboard.resume.caption", bundle: .module)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.deltiqOnOrange)
                        .textCase(.uppercase)
                    Text(session.displayDayName)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Color.deltiqOnOrange)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(elapsedTimeString(since: session.startTime, now: context.date))
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.deltiqOnOrange)
                }
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.deltiqOnOrange)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.deltiqOrange.gradient,
                in: RoundedRectangle(cornerRadius: Deltiq.Radius.card, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("dashboard.resume.caption", bundle: .module))
    }

    /// Resume fuer beliebige offene Sessions. Plan-gebundene
    /// Sessions bauen den vollen Stack (Plan → Day → Active), Ad-hoc-
    /// Sessions springen direkt in die ActiveWorkoutView — identisch zum
    /// Start-Pfad in `startAdHocWorkout()`.
    private func resumeOpenSession(_ session: WorkoutSession) {
        // Task #252: `owningPlan` statt rueckwaerts `session.day?.plan`
        // (siehe dessen Dokumentation), ALLE Plaene (nicht nur aktive) — wie
        // zuvor kann der Owner ausdruecklich auch ein inaktiver Plan sein
        // (DEL-215-Doku: "Session auf einem inaktiven Plan" ist einer der
        // Faelle, die diese Resume-Tile abdeckt).
        let allPlans = (try? modelContext.fetch(FetchDescriptor<TrainingPlan>())) ?? []
        if let plan = Self.owningPlan(forSessionID: session.persistentModelID, in: allPlans) {
            resumeSession(session, plan: plan)
        } else {
            navigation.showPlayer(for: session)
        }
    }

    /// Laufzeit seit Session-Start als H:MM:SS bzw. MM:SS.
    private func elapsedTimeString(since start: Date, now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }

    // MARK: - DEL-239 Absenz-Deload-Rückfrage

    /// Faengt einen Trainingsstart ab, wenn nach einer langen Pause gefragt
    /// werden soll.
    ///
    /// - Returns: `true`, wenn abgefangen wurde — der Aufrufer bricht dann ab.
    ///   Die uebergebene Fortsetzung laeuft, sobald der Nutzer entschieden hat.
    ///
    /// Spiegelt das bestehende `pendingNewStart`-Muster des Konflikt-Dialogs
    ///, damit hier kein zweites Start-Unterbrechungs-Konzept entsteht.
    /// Reihenfolge bei Kollision: der Konflikt-Dialog laeuft VOR dieser Frage,
    /// weil er ueber `pendingNewStart` ohnehin erst in die Startfunktion
    /// zurueckkehrt — dann greift hier der Abfang.
    private func interceptForComeback(_ continuation: @escaping () -> Void) -> Bool {
        guard deloadEnabled else { return false }
        guard comebackAssessment == nil else { return false }
        // #318 Punkt 5: ohne Historie gilt die im Onboarding angegebene Pause.
        guard let assessment = AbsenceDeload.assess(in: modelContext)
                ?? AbsenceDeload.assessDeclaredPause(in: modelContext) else { return false }
        pendingComebackStart = continuation
        comebackAssessment = assessment
        return true
    }

    /// Der Nutzer hat entschieden. `factor == nil` = volle Last.
    private func resolveComeback(factor: Double?) {
        let assessment = comebackAssessment
        comebackAssessment = nil
        if let factor {
            // Fehler bewusst geschluckt: ein fehlgeschlagener Schreibvorgang
            // darf den Trainingsstart nicht blockieren. Der Nutzer sieht dann
            // seine unveraenderten Gewichte — das ist der sichere Ausgang.
            try? AbsenceDeload.apply(in: modelContext, factor: factor)
        } else if let assessment {
            // Ablehnung merken, damit nicht bei jedem Start erneut gefragt wird.
            AbsenceDeload.remember(declinedAtGapDays: assessment.gapDays)
        }
        // Erst jetzt starten — die Gewichte stehen bereits.
        let start = pendingComebackStart
        pendingComebackStart = nil
        start?()
    }

    /// Deep-link from Dashboard into ActiveWorkout: build a stack [plan, day, active]
    /// on the workout tab so the user can back out to DayEditor (after Discard) or
    /// PlanEditor without losing context.
    private func actuallyStartNewWorkout(plan: TrainingPlan, day: TrainingDay) {
        guard !day.activeExercises.isEmpty else { return }
        // Vor dem Anlegen der Session fragen. Danach ist es zu spaet —
        // `SetRow` sperrt sich per `didInit` gegen ein zweites Befuellen, eine
        // spaetere Gewichtsaenderung erreicht die Felder nicht mehr.
        // Reine
        // Zeitformat-Tage werden nie abgefangen — siehe `actuallyStartNewSession`
        // in DayEditorView fuer die Begruendung.
        if day.timeFormat == nil {
            guard !interceptForComeback({ actuallyStartNewWorkout(plan: plan, day: day) }) else { return }
        }

        let session = WorkoutSession(
            startTime: Date(),
            endTime: Date(),
            durationMinutes: 0,
            exerciseCount: day.activeExercises.count,
            isCompleted: false,
            dayName: day.name,
            day: day
        )
        modelContext.insert(session)
        // P8 Stufe-2: Initial-Snapshot direkt bei Erzeugung — der einzige
        // korrekte Zeitpunkt fuer einen vollen Re-Read des Live-Tages, siehe
        // TrainingDayContentSnapshotWriter-Dokumentation.
        TrainingDayContentSnapshotWriter.capture(for: session, in: modelContext)

        navigation.workoutPath = NavigationPath()
        navigation.workoutPath.append(plan)
        navigation.workoutPath.append(day)
        navigation.workoutPath.append(ActiveSessionRoute(session: session))
        navigation.selectedTab = .plan
    }

    /// Review UI1-12: ein zweites offenes Training waere in der Fortsetzen-Kachel unsichtbar, und der
    /// Konfliktdialog woanders loeschte spaeter alle. Die Pruefung sitzt nur an den Buttons:
    /// `discardOtherOpenSessionsAndStartNew` ruft den Start direkt nach dem Speichern auf, wenn
    /// `openSessions` die verworfenen noch fuehren kann.
    private func requestAdHocWorkout() {
        guard openSessions.isEmpty else {
            pendingNewStart = { startAdHocWorkout() }
            showingActiveSessionConflict = true
            return
        }
        startAdHocWorkout()
    }

    /// Spontanes Ad-Hoc-Workout starten. Erzeugt einen ephemeren
    /// `TrainingDay` ohne Plan-Anbindung (damit der ActiveWorkoutView-
    /// Paginator + Add-Exercise-Flow weiterhin durch die normale
    /// `day.activeExercises`-Pipeline laufen koennen) und eine
    /// `WorkoutSession` mit `isAdHoc = true`. Empty-State-Logik und
    /// Discard-Sweep-Logik in der ActiveWorkoutView lesen diesen Flag.
    private func startAdHocWorkout() {
        guard !interceptForComeback({ startAdHocWorkout() }) else { return }
        // Ephemerer Tag — kein `plan`, taucht in keinem PlanEditor/PlansList
        // auf, weil alle Plan-Queries `plan != nil`-implizit filtern (via
        // `\TrainingPlan.days`-Inverse).
        let todayWeekday = Calendar.current.component(.weekday, from: Date())
        // localizationKey statt nur DE-`name`. Der Display-Pfad
        // (`WorkoutSession.displayDayName` → `TrainingDay.displayName`)
        // resolved den Key in die aktuelle Locale, sodass spontane Workouts
        // im Verlauf nicht als eingefrorenes "Spontanes Workout" haengen
        // bleiben. `name` bleibt als sprachneutraler DE-Anchor erhalten.
        let adHocDay = TrainingDay(
            name: "Spontanes Training",
            weekday: todayWeekday,
            type: .custom,
            plan: nil,
            localizationKey: "session.adHoc.dayName"
        )
        modelContext.insert(adHocDay)

        let session = WorkoutSession(
            startTime: Date(),
            endTime: Date(),
            durationMinutes: 0,
            exerciseCount: 0,
            isCompleted: false,
            isAdHoc: true,
            // Kein DE-Snapshot mehr — die lebende Day-Reference
            // (mit localizationKey) ist die Source-of-Truth fuer den Titel.
            dayName: nil,
            day: adHocDay
        )
        modelContext.insert(session)
        // P8 Stufe-2: Initial-Snapshot — bei einem frischen Ad-hoc-Tag
        // zunaechst eine gueltige, leere Uebungsliste (kein Fehler).
        TrainingDayContentSnapshotWriter.capture(for: session, in: modelContext)

        navigation.workoutPath = NavigationPath()
        navigation.workoutPath.append(ActiveSessionRoute(session: session))
        navigation.selectedTab = .plan
    }

    /// Nutzer-Feedback: der urspruengliche Ein-Uebung-Sofort-Start liess
    /// weder mehrere Uebungen noch das Bearbeiten von Wiederholungen/Zeit
    /// zu. Legt stattdessen einen LEEREN Tag mit gesetztem `timeFormat` an
    /// und navigiert in `DayEditorView` - der bietet bereits alles, was
    /// hier fehlte (Uebungen beliebig oft ueber den bestehenden Bibliotheks-
    /// Picker hinzufuegen, jede einzeln in `ExerciseEditorView` bearbeiten,
    /// die Struktur-Wahl aus 43a jederzeit aendern), plus den bewusst zu
    /// bestaetigenden Start-Moment gratis mit ("Training starten" ist ueber
    /// `day.activeExercises.isEmpty` disabled, bis mindestens eine Uebung
    /// existiert - kein eigener Guard hier noetig). Keine Comeback-
    /// Rueckfrage/Konflikt-Handling noetig: `DayEditorView.actuallyStartNewSession`
    /// deckt beides bereits ab, inklusive des Zeitformat-Tage-Sonderfalls
    /// (keine Zielgewichte, die eine Reduktion betreffen koennte).
    private func beginTimedAdHocWorkout(format: WorkoutTimeFormat) {
        let todayWeekday = Calendar.current.component(.weekday, from: Date())
        // Zirkel hat kein Minuten-Dauer-Konzept (siehe
        // `defaultTimedFormatDurationMinutes`-Kommentar) - bekommt
        // stattdessen die Runden-/Pause-/Modus-Defaults, `timeCapMinutes`
        // bleibt wie bei Auf Zeit `nil`. `.fixedReps` als Vorgabe-Modus, weil
        // das der haeufigere Fall ist - "bis zur Ausbelastung" bleibt in
        // DayEditorView jederzeit umstellbar.
        let adHocDay = TrainingDay(
            name: "Spontanes Training",
            weekday: todayWeekday,
            type: .custom,
            plan: nil,
            localizationKey: "session.adHoc.dayName",
            timeFormat: format,
            timeCapMinutes: (format == .forTime || format == .circuit) ? nil : defaultTimedFormatDurationMinutes(for: format),
            circuitRounds: format == .circuit ? defaultCircuitRounds() : nil,
            circuitRestSeconds: format == .circuit ? defaultCircuitRestSeconds() : nil,
            circuitMode: format == .circuit ? .fixedReps : nil
        )
        // Review PL1-10: liegengebliebene Entwuerfe sind nach dem neuen Pfad unten nicht mehr erreichbar.
        let drafts = (try? modelContext.fetch(FetchDescriptor<TrainingDay>())) ?? []
        drafts.filter { $0.plan == nil && $0.sessions.isEmpty }.forEach { modelContext.delete($0) }
        modelContext.insert(adHocDay)
        // Bei Fehler NICHT navigieren, sonst landet der User auf einem
        // DayEditorView fuer einen Tag, der gar nicht persistiert ist.
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(adHocDay)
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
            return
        }

        navigation.workoutPath = NavigationPath()
        navigation.workoutPath.append(adHocDay)
        navigation.selectedTab = .plan
    }

    /// Erzeugt eine "skipped"-WorkoutSession fuer einen Ruhetag. Die Session
    /// ist `isCompleted=true` (damit der PlanNavigator-Pointer auf den
    /// naechsten echten Tag advanced), `isRestDay=true` (damit History,
    /// Trophy-Room und Recent-Workouts-Card sie nicht anzeigen).
    private func markRestDaySkipped(plan: TrainingPlan, day: TrainingDay) {
        let now = Date()
        let session = WorkoutSession(
            startTime: now,
            endTime: now,
            durationMinutes: 0,
            exerciseCount: 0,
            totalSets: 0,
            totalVolumeKg: 0,
            isCompleted: true,
            isRestDay: true,
            dayName: day.name,
            day: day
        )
        modelContext.insert(session)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(session)
            showTimedWorkoutSaveErrorToast($saveErrorMessage)
        }
    }

    // MARK: - Compound Lift Chart

    /// Die fuenf kanonischen Compound-Lifts fuer den Trend-Chart.
    ///
    /// Der frühere Kommentar behauptete, diese Liste entspreche
    /// `isSystemCompound: true` in `ExerciseLibraryData`. Das stimmt seit
    /// DEL-162 nicht mehr — dort sind inzwischen zehn Langhantel-Verbundlifts
    /// geflaggt (zusaetzlich Box Squat, Trap-Bar-/Deficit-Kreuzheben, Reissen,
    /// Umsetzen & Stossen). Die Auswahl hier ist bewusst eine kuratierte
    /// Fuenfer-Liste und NICHT vom Flag abgeleitet: zehn Serien in einem Chart
    /// waeren unlesbar, und die Big Five sind die Lifts, an denen der User
    /// seinen Fortschritt misst. Wer den Chart erweitern will, entscheidet das
    /// hier — nicht als Nebeneffekt einer Bibliotheks-Erweiterung.
    ///
    /// Hart kodiert, damit der Dashboard-Render nicht bei jedem Durchlauf die
    /// Seed-Bibliothek abfragt.
    private static let compoundLiftNames = [
        "Back Squat",
        "Bench Press",
        "Conventional Deadlift",
        "Standing Overhead Press",
        "Barbell Bent-Over Row"
    ]

    /// Signature-Geruest 2.16: validierte, CVD-sichere Fuenfer-Kategorie-
    /// Palette (dataviz-Skill, adjacent-pairs-Check fuer Linien-Charts,
    /// beide Modi PASS) - feste Reihenfolge, nie zyklisch neu zugeordnet.
    /// Passend zu `compoundLiftNames` per Index gepaart in
    /// `compoundColorScale`, nicht hartcodiert auf einen bestimmten Lift,
    /// weil die Legenden-Beschriftung lokalisiert ist (siehe dort).
    private static let compoundLiftColors: [Color] = [
        Color(deltiqLight: Color(red: 0.165, green: 0.471, blue: 0.839),
              deltiqDark: Color(red: 0.224, green: 0.529, blue: 0.898)),
        Color(deltiqLight: Color(red: 0.922, green: 0.408, blue: 0.204),
              deltiqDark: Color(red: 0.851, green: 0.349, blue: 0.149)),
        Color(deltiqLight: Color(red: 0.106, green: 0.686, blue: 0.478),
              deltiqDark: Color(red: 0.098, green: 0.620, blue: 0.439)),
        Color(deltiqLight: Color(red: 0.929, green: 0.631, blue: 0.000),
              deltiqDark: Color(red: 0.788, green: 0.522, blue: 0.000)),
        Color(deltiqLight: Color(red: 0.910, green: 0.482, blue: 0.643),
              deltiqDark: Color(red: 0.835, green: 0.318, blue: 0.506))
    ]

    /// Bindet jeden Lift-NAMEN (lokalisiert, wie er auch als `.value(String(localized: "chart.series.lift", bundle: .module),
    /// ...)`-Plot-Key verwendet wird) an eine feste Farbe aus
    /// `compoundLiftColors` - `chartForegroundStyleScale` braucht eine
    /// garantierte Zuordnung, sonst kann Swift Charts Farben zwischen
    /// Zeitraum-Filterwechseln neu vergeben (Serie B haette dann nicht mehr
    /// dieselbe Farbe wie vorher). Nimmt bewusst nur die Namen der gerade
    /// SICHTBAREN Serien (nicht immer alle fuenf moeglichen) als Scale-
    /// Domain - eine explizite Scale mit allen fuenf Namen wuerde die
    /// Legende auch dann komplett zeigen, wenn der Zeitraum-Filter nur
    /// zwei der fuenf Lifts mit Daten uebrig laesst. Die Farbe pro Lift
    /// bleibt trotzdem stabil, weil sie immer vom selben, festen Index in
    /// `compoundLiftNames` kommt - nur die Domain schrumpft mit der
    /// aktuellen Auswahl.
    ///
    /// CI-Fix: `chartForegroundStyleScale` hat KEINE Ueberladung, die ein
    /// `[String: Color]`-Dictionary annimmt - nur `KeyValuePairs<...>`
    /// (ausschliesslich per Literal an der Aufrufstelle konstruierbar,
    /// nicht aus einer Variable) oder `domain:`/`range:` als zwei parallele
    /// Arrays. Dieser Fehler war vorher durch den Type-Checker-Timeout im
    /// LineMark-Block DARUEBER maskiert - der Compiler kam nie bis zu
    /// dieser Zeile. Rueckgabetyp deshalb auf das Array-Paar umgestellt.
    private func compoundColorScale(for series: [CompoundSeries]) -> (domain: [String], range: [Color]) {
        let visibleNames = Set(series.map(\.exerciseName))
        let allNames = Self.compoundLiftNames.map { Exercise.resolvedDisplayName(forStoredName: $0) }
        let pairs = zip(allNames, Self.compoundLiftColors).filter { visibleNames.contains($0.0) }
        return (domain: pairs.map(\.0), range: pairs.map(\.1))
    }

    private typealias ChartLineStyle = (color: Color, symbol: BasicChartSymbolShape)

    /// Farbe und Form je Lift, fest nach seiner Position in `compoundLiftNames`:
    /// Ausblenden oder ein anderer Zeitraum aendern daran nichts.
    private var compoundStyles: [String: ChartLineStyle] {
        let symbols: [BasicChartSymbolShape] = [.circle, .square, .triangle, .diamond, .pentagon]
        var styles: [String: ChartLineStyle] = [:]
        for (index, name) in Self.compoundLiftNames.enumerated() {
            styles[Exercise.resolvedDisplayName(forStoredName: name)] = (Self.compoundLiftColors[index], symbols[index])
        }
        return styles
    }

    /// Farbe und Form je Cardio-Linie: Freier Lauf orange mit Kreisen, Laufband
    /// blau mit Quadraten, alle weiteren der Reihe nach. Die Farbe haengt an der
    /// Uebung, nicht an ihrer Position im gerade sichtbaren Zeitraum.
    private func cardioStyles(for allSeries: [CardioPaceSeries]) -> [String: ChartLineStyle] {
        let palette = Self.compoundLiftColors
        let outdoor: ChartLineStyle = (palette[1], .circle)
        let treadmill: ChartLineStyle = (palette[0], .square)
        var fixed: [String: ChartLineStyle] = [Exercise.resolvedDisplayName(forStoredName: "Outdoor Run"): outdoor]
        fixed[Exercise.resolvedDisplayName(forStoredName: "Treadmill")] = treadmill
        let colors: [Color] = [palette[2], palette[3], palette[4]]
        let symbols: [BasicChartSymbolShape] = [.triangle, .diamond, .pentagon, .circle, .square]
        var styles: [String: ChartLineStyle] = [:]
        var next = 0
        // Nach Beschriftung sortiert: eine Linie ohne Equipment-Zusatz kommt vor
        // ihren Varianten und bekommt die feste Farbe.
        for line in allSeries {
            if let style = fixed.removeValue(forKey: line.baseName) {
                styles[line.exerciseName] = style
            } else {
                let pick = ChartLineStyleIndex.pair(forLine: next, colors: colors.count, symbols: symbols.count)
                styles[line.exerciseName] = (colors[pick.color], symbols[pick.symbol])
                next += 1
            }
        }
        return styles
    }

    /// One series per compound lift. Each series carries one point per session
    /// (the best estimated 1RM of any set in that session). A single session
    /// already shows, as a point without a line.
    private var compoundSeries: [CompoundSeries] {
        let liftNames = Set(Self.compoundLiftNames)

        // Performance: ein einziger Scan über die komplette Set-Log-Historie,
        // einmal nach Lift-Name gruppiert. Vorher lief hier pro Eintrag in
        // `compoundLiftNames` (5x) derselbe flatMap über ALLE Sessions erneut
        // — bei langer Trainingshistorie am Dashboard-Start spürbar (jeder
        // Durchlauf faultet dieselben SwiftData-Relationships neu ein).
        let logsByName = Dictionary(grouping: completedSessions.flatMap(\.workingSetLogs).filter { log in
            guard let logName = log.resolvedExerciseName else { return false }
            return liftNames.contains(logName)
        }) { $0.resolvedExerciseName ?? "" }

        return Self.compoundLiftNames.compactMap { name in
            // Snapshot-first — auch wenn die Plan-Uebung
            // inzwischen aus dem Plan geloescht/getauscht wurde, identifizieren
            // sich Logs ueber `resolvedExerciseName` selbst, sodass der
            // Compound-Trend kontinuierlich bleibt.
            let liftLogs = logsByName[name] ?? []

            let bySession = Dictionary(grouping: liftLogs) { log in
                log.session?.persistentModelID
            }

            let points: [CompoundPoint] = bySession.compactMap { (_, logs) -> CompoundPoint? in
                let estimates = logs.compactMap { log -> Double? in
                    ExerciseCalculations.estimate1RMAverage(weightKg: log.weight, reps: log.reps)
                }
                // session.startTime statt log.date als X-Achsen-
                // Wert. log.date ist der Speicher-Timestamp eines Sets —
                // ueberlebt User-Edits am Session-Datum NICHT (Editing-
                // Mode in WorkoutSummaryView updated nur session.startTime,
                // nicht die Child-Logs). Resultat war: User datiert ein
                // Workout zurueck, der Chart-Point bleibt auf dem
                // urspruenglichen Save-Datum hängen. Logs in einer
                // bySession-Gruppe teilen sich denselben Session-Backref,
                // also reicht `logs.first?.session?.startTime`. Orphan-
                // Logs (session-Backref nullified) fallen auf log.date
                // zurück — kein perfekter Wert, aber besser als nil.
                let representativeDate = logs.first?.session?.startTime
                                       ?? logs.map(\.date).min()
                guard let best = estimates.max(),
                      let pointDate = representativeDate else { return nil }
                return CompoundPoint(date: pointDate, oneRM: best)
            }
            .sorted { $0.date < $1.date }

            guard !points.isEmpty else { return nil }
            // Chart-Legend rendert ueber `line.exerciseName` —
            // wir wandeln den DE-Base hier einmalig in die aktuelle Locale,
            // damit die Legende mit dem User-Sprachsetting matched. Stable
            // innerhalb eines Frames, also Series-Grouping bleibt korrekt.
            return CompoundSeries(
                exerciseName: Exercise.resolvedDisplayName(forStoredName: name),
                points: points
            )
        }
    }

    /// Filtert Compound-Serien auf den gewaehlten Zeitbereich.
    /// `cutoff == nil` (`.max`) → unveraendert. Serien behalten ihre Linie
    /// solange >=1 Punkt im Bereich liegt — ein einzelner Punkt rendert als
    /// Dot, sodass kuerzlich begonnene Lifts im 1M-View nicht verschwinden.
    private func filteredCompound(_ series: [CompoundSeries], cutoff: Date?) -> [CompoundSeries] {
        guard let cutoff else { return series }
        return series.compactMap { line in
            let pts = line.points.filter { $0.date >= cutoff }
            guard !pts.isEmpty else { return nil }
            return CompoundSeries(exerciseName: line.exerciseName, points: pts)
        }
    }

    // MARK: - DEL-179 Compound-Forecast

    /// Wieviele Wochen voraus projizieren wir? 4 Wochen sind eine Produktentscheidung (Faustregel, keine belegte
    /// Schwelle): kürzer ist Noise, länger linear-extrapoliert utopisch. UI rendert genau diesen einen Endpunkt; die
    /// gestrichelte Linie verbindet ihn mit dem letzten echten Datenpunkt.
    private static let compoundForecastWeeksAhead = 4

    /// Pro Compound-Series eine Forecast-Mini-Series mit genau ZWEI
    /// Punkten: dem letzten echten + dem projizierten Endpunkt 4 Wochen
    /// in die Zukunft. Lifts, deren Trend als unreliable markiert ist,
    /// fliegen raus.
    private func compoundForecastPoints(for series: [CompoundSeries]) -> [CompoundSeries] {
        series.compactMap { line in
            let samples = line.points.map { OneRMSample(date: $0.date, oneRM: $0.oneRM) }
            guard let lastReal = line.points.last else { return nil }
            // Forecast-Punkt 4 Wochen ab dem letzten REAL-Datum (nicht ab
            // jetzt) — sonst wird ein Lift, der seit 6 Wochen pausiert ist,
            // unter den Forecast-Daten wieder ausgegraben.
            guard let forecast = OneRMForecaster.forecastPoint(
                samples: samples,
                weeksAhead: Self.compoundForecastWeeksAhead,
                now: lastReal.date
            ) else { return nil }
            let connecting = CompoundPoint(date: lastReal.date, oneRM: lastReal.oneRM)
            let projected = CompoundPoint(date: forecast.date, oneRM: forecast.oneRM)
            return CompoundSeries(
                exerciseName: line.exerciseName,
                points: [connecting, projected]
            )
        }
    }

    /// Erweitert die Domain um die Forecast-Endpunkte, damit das Chart die
    /// gestrichelte Linie nicht clipped. Linke Kante bleibt unverändert,
    /// rechte Kante geht bis zum spätesten Forecast-Datum.
    private func compoundDomain(
        base: ClosedRange<Date>,
        forecastPoints: [CompoundSeries]
    ) -> ClosedRange<Date> {
        let allForecastDates = forecastPoints.flatMap(\.points).map(\.date)
        guard let latestForecast = allForecastDates.max(),
              latestForecast > base.upperBound else {
            return base
        }
        return base.lowerBound...latestForecast
    }

    @ViewBuilder
    private var compoundLiftChart: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("dashboard.compoundChart.title", bundle: .module)
                    .font(.headline)
                Spacer()
                Text("dashboard.compoundChart.legend", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            // Zeitfilter — auf alle Serien angewandt, dann
            // auf den Bereich geklemmt. Empty-State greift, wenn nach dem
            // Filter keine Punkte mehr im Bereich liegen.
            // Harte Domain mit `now` als rechtem Ende; fuer `.max`
            // liefert der aelteste Datenpunkt die linke Kante.
            // Forecast-Punkte (4w) erweitern den OLDEST-Lookup nicht,
            // aber das RECHTE Ende der Domain. Wir bauen die Domain manuell,
            // damit die gestrichelte Forecast-Linie sichtbar im Chart-Frame
            // landet, statt rechts überzulaufen.
            let allCompound = compoundSeries
            let oldestCompound = allCompound.flatMap(\.points).map(\.date).min()
            let series = filteredCompound(allCompound, cutoff: compoundChartRange.cutoff())
            let visibleCompound = hiddenCompoundSeries.isEmpty ? series : series.filter { !hiddenCompoundSeries.contains($0.exerciseName) }
            let forecastSamples = compoundForecastPoints(for: visibleCompound)
            let baseDomainCompound = compoundDomain(
                base: compoundChartRange.domain(oldestDataDate: oldestCompound),
                forecastPoints: forecastSamples
            )
            let domain = baseDomainCompound
            let colorScale = compoundColorScale(for: series)
            let styles = compoundStyles
            // Gerechnet wird in kg (die Grenzen der Prognose sind kg), angezeigt
            // in der eingestellten Einheit.
            let unit = dashboardWeightUnit
            let oneRMLabel = "1RM (\(unit.weightLabel))"
            // Signature-Geruest 2.16: datengetriebene y-Achse statt Swift-
            // Charts-Automatik - die rundete bei Werten zwischen 60-110 kg
            // auf "schoene" Ticks wie 0/50/100/150 und liess die obere
            // Haelfte des Charts leer. Sie folgt den sichtbaren Linien: eine
            // schwere Uebung ausblenden zoomt auf die leichten.
            let shownPoints: [CompoundPoint] = visibleCompound.flatMap(\.points) + forecastSamples.flatMap(\.points)
            let allOneRMValues: [Double] = shownPoints.map { unit.fromKg($0.oneRM) }
            let yMin = allOneRMValues.min() ?? 0
            let yMax = allOneRMValues.max() ?? 100
            let yPadding = max((yMax - yMin) * 0.1, 5)
            let yDomain = max(0, yMin - yPadding)...(yMax + yPadding)
            if allCompound.isEmpty {
                // UX-Refine 2026-05-21: kein CTA — Compound-Chart-Empty
                // braucht denselben "starte ein Workout"-Trigger wie History
                // + Trophy, die alle vom Recent-Workouts-CTA bedient werden.
                DashboardEmptyState(
                    icon: "chart.xyaxis.line",
                    title: "dashboard.compoundChart.empty.title",
                    description: "dashboard.compoundChart.empty.description"
                )
            } else {
                ChartTimeRangePicker(selection: $compoundChartRange)
                // Kopfzeile und Werte zeigen immer eine echte Einheit: den dem
                // Finger naechsten Trainingstag, und nur die Lifts von diesem Tag.
                let selectedSessionDate: Date? = selectedCompoundDate.flatMap { sel in
                    ChartDaySelection.nearestDate(to: sel, in: visibleCompound.flatMap(\.points).map(\.date), within: domain)
                }
                let selectedCompoundValues: [(name: String, value: Double)] = {
                    guard let day = selectedSessionDate else { return [] }
                    return visibleCompound.compactMap { s in
                        guard let i = ChartDaySelection.index(onSameDayAs: day, in: s.points.map(\.date)) else { return nil }
                        return (s.exerciseName, unit.fromKg(s.points[i].oneRM))
                    }
                }()
                Chart {
                    ForEach(visibleCompound) { line in
                        let symbol: BasicChartSymbolShape = styles[line.exerciseName]?.symbol ?? .circle
                        ForEach(line.points) { point in
                            // Gleicher Fix wie beim Forecast-Segment unten:
                            // LineMark(x:y:series:) plus zwei weitere
                            // ueberladene `.value(...)`-Aufrufe zwingen den
                            // Type-Checker, alle Ueberladungen gemeinsam
                            // aufzuloesen - erst als eigene, typisierte
                            // `let`s vorab macht jede Aufloesung billig und
                            // unabhaengig.
                            let xValue: PlottableValue<Date> = .value(String(localized: "chart.axis.date", bundle: .module), point.date)
                            let yValue: PlottableValue<Double> = .value(oneRMLabel, unit.fromKg(point.oneRM))
                            let seriesValue: PlottableValue<String> = .value(String(localized: "chart.series.lift", bundle: .module), line.exerciseName)
                            let liftStyleValue: PlottableValue<String> = .value(String(localized: "chart.series.lift", bundle: .module), line.exerciseName)
                            LineMark(x: xValue, y: yValue, series: seriesValue)
                                .interpolationMethod(.monotone)
                                .foregroundStyle(by: liftStyleValue)

                            PointMark(x: xValue, y: yValue)
                                .foregroundStyle(by: liftStyleValue)
                                .symbol(symbol)
                                .symbolSize(40)
                        }
                    }
                    // Gestrichelte Forecast-Linie pro Lift —
                    // verbindet den letzten echten Punkt mit dem
                    // projizierten 4-Wochen-Wert. Nur für Lifts, deren
                    // Trend nicht als "unreliable" markiert ist.
                    // Signature-Geruest 2.16: eigener `series`-Schluessel
                    // ("-forecast"-Suffix) trennt das Prognose-Segment vom
                    // Ist-Verlauf - vorher teilten sich beide denselben
                    // "Lift"-Series-Key, wodurch Swift Charts beide Segmente
                    // als EINEN durchgehenden Pfad interpretieren konnte.
                    // `foregroundStyle(by:)` bleibt auf dem echten Lift-Namen,
                    // damit die Farbe trotzdem an den Ist-Verlauf gekoppelt ist.
                    ForEach(forecastSamples) { line in
                        let forecastSeriesKey = "\(line.exerciseName)-forecast"
                        // Auf DIESER Ebene deklariert (nicht in der inneren
                        // ForEach-Closure) - der Forecast-Endpunkt-PointMark
                        // gleich unten ist ein GESCHWISTER-Statement der
                        // inneren ForEach, braucht also seinen eigenen
                        // Zugriff auf denselben Wert.
                        let liftStyleValue: PlottableValue<String> = .value(String(localized: "chart.series.lift", bundle: .module), line.exerciseName)
                        ForEach(line.points) { point in
                            // Fix Runde 2 (Release-Gate-Log): das Auslagern
                            // der Serien-Strings allein reichte nicht - der
                            // Type-Checker haengt weiterhin an den drei
                            // gemeinsam aufgeloesten `.value(...)`-Ueberladungen
                            // INNERHALB des LineMark-Aufrufs. Jeden Plot-Wert
                            // vorab einzeln binden trennt die Ueberladungs-
                            // Aufloesung in drei billige Einzelschritte statt
                            // einem gemeinsamen.
                            let xValue: PlottableValue<Date> = .value(String(localized: "chart.axis.date", bundle: .module), point.date)
                            let yValue: PlottableValue<Double> = .value(oneRMLabel, unit.fromKg(point.oneRM))
                            let seriesValue: PlottableValue<String> = .value(String(localized: "chart.series", bundle: .module), forecastSeriesKey)
                            LineMark(x: xValue, y: yValue, series: seriesValue)
                                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                                .foregroundStyle(by: liftStyleValue)
                                .opacity(0.6)
                        }
                        // Forecast-Endpunkt als hohler Ring — visuell als
                        // "Projektion" erkennbar, kein voller PointMark.
                        if let last = line.points.last {
                            let lastXValue: PlottableValue<Date> = .value(String(localized: "chart.axis.date", bundle: .module), last.date)
                            let lastYValue: PlottableValue<Double> = .value(oneRMLabel, unit.fromKg(last.oneRM))
                            PointMark(x: lastXValue, y: lastYValue)
                                .symbol(.circle.strokeBorder(lineWidth: 1.5))
                                .symbolSize(50)
                                .foregroundStyle(by: liftStyleValue)
                                .opacity(0.8)
                        }
                    }
                    // Signature-Geruest 2.16: "Heute"-Markierung, damit
                    // gemessene und projizierte Punkte unterscheidbar bleiben.
                    if !forecastSamples.isEmpty {
                        RuleMark(x: .value(String(localized: "chart.axis.today", bundle: .module), Date()))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                            .foregroundStyle(.secondary)
                            .annotation(position: .top, alignment: .trailing) {
                                Text("dashboard.compoundChart.today", bundle: .module)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                    if let day = selectedSessionDate, !selectedCompoundValues.isEmpty {
                        RuleMark(x: .value(String(localized: "chart.axis.date", bundle: .module), day))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, spacing: 4,
                                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(day, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    ForEach(selectedCompoundValues, id: \.name) { entry in
                                        HStack(spacing: 4) {
                                            lineSwatch(styles[entry.name])
                                            Text(entry.name)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text("\(entry.value.truncated(to: 1).formattedOneDecimal) \(unit.weightLabel)")
                                                .font(.caption.weight(.semibold))
                                        }
                                    }
                                }
                                .frame(minWidth: 140)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .chartCalloutBackground()
                            }
                    }
                }
                .chartForegroundStyleScale(domain: colorScale.domain, range: colorScale.range)
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .simultaneousGesture(chartScrubGesture(
                                proxy: proxy, geo: geo, axisLock: $compoundDragIsHorizontal
                            ) { selectedCompoundDate = $0 })
                    }
                }
                .chartXScale(domain: domain)
                .chartXAxis {
                    // Feste Kalender-Anker statt daten-getriebener
                    // Stride — Labels springen nicht mehr je nach Datenlage.
                    if let dates = compoundChartRange.axisDates() {
                        AxisMarks(values: dates) { _ in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                        }
                    } else {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine()
                            AxisTick()
                            if let d = value.as(Date.self) {
                                AxisValueLabel { dayMonthYearAxisLabel(d) }
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel()
                    }
                }
                .chartYScale(domain: yDomain)
                .chartLegend(.hidden)
                .frame(height: 260)
                .fitnessNumberStyle()

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(colorScale.domain, id: \.self) { name in
                        let hidden = hiddenCompoundSeries.contains(name)
                        Button {
                            if hidden {
                                hiddenCompoundSeries.remove(name)
                            } else if visibleCompound.count > 1 {
                                hiddenCompoundSeries.insert(name)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                lineSwatch(styles[name], dimmed: hidden)
                                Text(name)
                                    .font(.caption)
                                    .foregroundStyle(hidden ? .tertiary : .secondary)
                                    .strikethrough(hidden)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .deltiqCardStyle()
    }

    // MARK: - DEL-069 Wochen-Zusammenfassung

    /// "Diese Woche" Aggregat: Strength-Volumen + Cardio-Distanz.
    /// `Calendar.current` mit firstWeekday respektiert das User-Locale —
    /// in DE startet die Woche Mo, in US So. Wir filtern session.logs auf
    /// `date >= startOfCurrentWeek`.
    @ViewBuilder
    private var weeklySummaryCard: some View {
        let startOfWeek = currentWeekStart()
        let weekSessions = completedSessions.filter { $0.isRealWorkout && $0.startTime >= startOfWeek }
        // Review UI1-07: dieselbe Zaehlung wie das Volumen-Diagramm - bei Haltezeiten stehen in
        // `reps` Sekunden. Nur die Woche projizieren, nicht die ganze Historie.
        let volumeKg = VolumeOverTimeAggregator
            .aggregate(logs: Self.volumeLogs(of: weekSessions), windowStart: startOfWeek)
            .reduce(0.0) { $0 + $1.volumeKg }
        let distanceKm = weekSessions.flatMap(\.workingSetLogs).compactMap(\.distanceKm).reduce(0.0, +)

        if volumeKg > 0 || distanceKm > 0 {
            DeltiqCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "dashboard.weeklySummary.title", bundle: .module).uppercased(with: .current))
                        .font(.system(size: 11, weight: .heavy))
                        .tracking(1.5)
                        .foregroundStyle(Color.deltiqOrangeText)
                    HStack(spacing: 12) {
                        if volumeKg > 0 {
                            weeklyStatTile(
                                label: String(localized: "dashboard.weeklySummary.volume", bundle: .module),
                                value: formatVolume(dashboardWeightUnit.fromKgForDisplay(volumeKg)),
                                unit: dashboardWeightUnit.weightLabel,
                                icon: "scalemass.fill",
                                tint: Color.deltiqOrangeText
                            )
                        }
                        if distanceKm > 0 {
                            weeklyStatTile(
                                label: String(localized: "dashboard.weeklySummary.distance", bundle: .module),
                                value: formatDistance(distanceKm),
                                unit: "km",
                                icon: "figure.run",
                                tint: Color.deltiqOrangeText
                            )
                        }
                    }
                }
            }
        }
    }

    private func weeklyStatTile(
        label: String,
        value: String,
        unit: String,
        icon: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(tint)
                Text(label.uppercased(with: .current)).deltiqLabel()
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 22, weight: .bold))
                    .fitnessNumberStyle()
                Text(unit)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        // Tiles sitzen IN einer Bento-Card (Surface-Background), also
        // brauchen sie selbst nur einen ganz leichten Tint, um sich
        // abzuheben — Signature-Geruest-Fuellfarbe statt Ad-hoc-Opacity.
        .background(Color.Deltiq.fill)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// User-Locale-respektierende "Anfang der aktuellen Kalenderwoche".
    private func currentWeekStart() -> Date {
        let cal = Calendar.current
        let components = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return cal.date(from: components) ?? Date()
    }

    private func formatVolume(_ volume: Double) -> String {
        // Signature-Geruest 2.16: Volumen ist eine diskrete Groesse - "0,00 KG"
        // taeuschte eine Praezision vor, die hier niemand braucht.
        volume.truncated(to: 0).formattedNoDecimals
    }

    private func formatDistance(_ km: Double) -> String {
        km.formattedWholeOrTwoDecimals
    }

    // MARK: - DEL-082 Muscle-Heatmap

    /// Vier-Spalten-Grid mit einem Tile pro Muskelgruppe. Farbe nach Wochen-
    /// Volumen-Bucket; Tile zeigt Set-Anzahl + Status-Label.
    ///
    /// PRAGMATISCH-CUT statt Silhouette: Eine echte 2D-Koerper-Map waere
    /// tagelanges Custom-Artwork. Grid-Tiles liefern 80% des Werts (User
    /// sieht sofort welche Gruppe untertrainiert ist) ohne Asset-Pipeline.
    @ViewBuilder
    // MARK: - DEL-178 Volume-Over-Time Chart

    /// Wochen-Strength-Volume als BarMark-Trend. Visualisiert
    /// Volumen-Schwankungen über mehrere Wochen — wird im Hypertrophie-
    /// Coaching gerne als "Bin ich progressively überloading?"-Indikator
    /// genutzt. Cardio-Logs werden ausgeklammert (kein Volume-Begriff).
    private var volumeOverTimeChart: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("dashboard.volumeChart.title", bundle: .module)
                    .font(.headline)
                Spacer()
                Text(String(format: String(localized: "dashboard.volumeChart.legend", bundle: .module),
                            dashboardWeightUnit.weightLabel))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            let logs = realWorkoutVolumeLogs
            // Review UI1-08: die Auswahl bleibt, solange es ueberhaupt Kraftvolumen gibt - sonst
            // laesst sich ein leerer Zeitraum nicht mehr verlassen.
            let hasAnyVolume = logs.contains {
                !$0.isCardio && !$0.isTimeBased && $0.weightKg > 0 && $0.reps > 0
            }
            if !hasAnyVolume {
                DashboardEmptyState(
                    icon: "chart.bar.fill",
                    title: "dashboard.volumeChart.empty.title",
                    description: "dashboard.volumeChart.empty.description"
                )
            } else {
                ChartTimeRangePicker(selection: $volumeChartRange)
                let points = volumeByWeek(from: logs)
                if points.contains(where: { $0.volumeKg > 0 }) {
                    volumeBars(points)
                } else {
                    DashboardEmptyState(
                        icon: "chart.bar.fill",
                        title: "strength.progress.detail.emptyTitle",
                        description: "dashboard.volumeChart.emptyRange.description"
                    )
                }
            }
        }
        .deltiqCardStyle()
    }

    private func volumeBars(_ points: [VolumeWeekPoint]) -> some View {
        // Window-Berechnung analog zum Compound-Chart: harte Domain
        // mit `now` rechts, Range-bedingte linke Kante.
        let rawDomain = volumeChartRange.domain(
            oldestDataDate: points.first?.weekStart
        )
        // Signature-Geruest 2.16: 3 Tage Nachlauf-Puffer rechts -
        // die harte Obergrenze `now` liess Swift Charts das letzte
        // Achsen-Label (Tag + Monat) genau am rechten Plot-Rand
        // zentrieren, wo es ohne reservierten Rand abgeschnitten
        // wurde (nur die fuehrende Tagesziffer blieb sichtbar).
        // Die erste Woche zaehlt ganz (Review AN2-02), ihr Balken darf nicht links aus dem Diagramm ragen.
        let lower = min(rawDomain.lowerBound, points.first?.weekStart ?? rawDomain.lowerBound)
        let domain = lower...rawDomain.upperBound.addingTimeInterval(3 * 86_400)
        // Review UI1-11: Diagrammwerte in der eingestellten Einheit, ungerundet.
        let unit = dashboardWeightUnit
        let volumeLabel = String(format: String(localized: "chart.axis.volume", bundle: .module), unit.weightLabel)
        let maxVolume = points.map { unit.fromKg($0.volumeKg) }.max() ?? 0
        return Chart {
            ForEach(points) { point in
                BarMark(
                    // Wochen-Anker: wir taggen den BarMark auf den
                    // Mittwoch der Woche, damit die Bar visuell
                    // in der Woche zentriert wirkt (BarMark wird
                    // mit point-width gerendert; Mo wäre links-
                    // bündig + sehe wackelig aus, wenn der erste
                    // sichtbare Bucket teilweise außerhalb der
                    // Domain liegt).
                    x: .value(String(localized: "chart.axis.week", bundle: .module), point.weekStart.addingTimeInterval(2.5 * 86_400)),
                    y: .value(volumeLabel, unit.fromKg(point.volumeKg))
                )
                .foregroundStyle(point.volumeKg > 0
                                 ? Color.deltiqOrange.gradient
                                 : Color.secondary.opacity(0.12).gradient)
                .cornerRadius(4)
            }
        }
        .chartXScale(domain: domain)
        .chartXAxis {
            if let dates = volumeChartRange.axisDates(oldestDataDate: points.first?.weekStart) {
                AxisMarks(values: dates) { _ in
                    AxisGridLine()
                    AxisTick()
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            } else {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisTick()
                    if let d = value.as(Date.self) {
                        AxisValueLabel { dayMonthYearAxisLabel(d) }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine()
                AxisTick()
                AxisValueLabel()
            }
        }
        // Signature-Geruest 2.16: Balken starten bei 0 (kein
        // Bar-Chart mit verschobener Grundlinie), oben 15% Puffer
        // statt Swift-Charts-Automatik.
        .chartYScale(domain: 0...(maxVolume * 1.15))
        .frame(height: 220)
        .fitnessNumberStyle()
    }

    /// Wochen-Buckets von Strength-Volume innerhalb des aktuell gewählten
    /// Range-Fensters. Pure-function-Aggregation in Core, View liefert nur
    /// das Tuple-Array.
    private func volumeByWeek(
        from logs: [(date: Date, weightKg: Double, reps: Int, isCardio: Bool, isTimeBased: Bool)]
    ) -> [VolumeWeekPoint] {
        let calendar = Calendar.current
        let now = Date()
        // Linke Fenster-Kante. Bei .max: 26 Wochen zurück als pragmatischer
        // Default — sonst tönen wir hunderte Bars in den Chart, was am
        // iPhone-Screen unleserlich wird. User kann via Range zwischen 1M /
        // 3M / Max wählen; Max ist hier "ein halbes Jahr".
        let windowStart: Date = {
            if let cutoff = volumeChartRange.cutoff(now: now, calendar: calendar) {
                return cutoff
            }
            return calendar.date(byAdding: .weekOfYear, value: -26, to: now) ?? now
        }()
        return VolumeOverTimeAggregator.aggregate(
            logs: logs,
            windowStart: windowStart,
            now: now,
            calendar: calendar
        )
    }

    // MARK: - DEL-197 Trainings-Kalender

    /// Monats-Kalender mit Workout-Dots + Wochen-Streak. Aggregation lebt
    /// testbar in Core (`TrainingCalendarAggregator`), die Card selbst ist
    /// eine eigene Komponente (Components/TrainingCalendarCard.swift) —
    /// bewusst KEINE weitere Inline-View in dieser ohnehin großen Datei.
    private var trainingCalendarCard: some View {
        let realDates = completedSessions
            .filter(\.isRealWorkout)
            .map(\.startTime)
        return TrainingCalendarCard(
            workoutDays: TrainingCalendarAggregator.workoutDays(of: realDates),
            // Streak respektiert das Wochenziel aus dem Profil
            // (Default 1 = altes Verhalten).
            streak: TrainingCalendarAggregator.weekStreak(
                workoutDates: realDates,
                goalPerWeek: profiles.first?.weeklyWorkoutGoal ?? 1
            ),
            onDaySelected: { day in
                selectedCalendarDay = CalendarDaySelection(day: day)
            }
        )
        .sheet(item: $selectedCalendarDay) { selection in
            calendarDaySheet(for: selection.day)
        }
    }

    /// Sessions eines getappten Kalendertags. Eigene
    /// NavigationStack im Sheet, Rows verlinken in die Read-Only-Summary —
    /// gleiche Ziel-View wie die Recent-Workouts-Liste.
    ///
    /// Gruppe B (Sheet): `.sheet(item:)`-praesentiert mit nativem
    /// "Schliessen"-Toolbar-Button, kein Push, daher bewusst KEIN
    /// DeltiqHeader - die List traegt die Deltiq-Karten-Flaeche.
    private func calendarDaySheet(for day: Date) -> some View {
        let sessions = completedSessions.filter {
            $0.isRealWorkout && Calendar.current.isDate($0.startTime, inSameDayAs: day)
        }
        return NavigationStack {
            List {
                ForEach(sessions, id: \.persistentModelID) { session in
                    NavigationLink {
                        WorkoutSummaryView(session: session, isReadOnly: true)
                    } label: {
                        DashboardSessionRow(session: session)
                    }
                }
                .listRowBackground(Color.Deltiq.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Color.Deltiq.background.ignoresSafeArea())
            .navigationTitle(day.formatted(date: .abbreviated, time: .omitted))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        selectedCalendarDay = nil
                    } label: {
                        DeltiqCloseLabel()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // @ViewBuilder explizit nötig, weil der Body let-Bindings + ein
    // `if`-Statement ohne else hat. Xcode 26.4 ist hier strenger als
    // frühere Versionen — ohne den Marker erkennt der Compiler den
    // implicit-return-Pfad nicht und meldet "no return statements".
    @ViewBuilder
    private var muscleHeatmapCard: some View {
        let aggregate = weeklyMuscleVolume
        let anyTraining = aggregate.contains { $0.setsCount > 0 }
        if anyTraining {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("dashboard.heatmap.title", bundle: .module)
                        .font(.headline)
                    Spacer()
                    Text("dashboard.heatmap.legend", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Grid sitzt direkt auf der Bento-Surface — kein
                // zusaetzlicher Container-Background, sonst wirkt es nested.
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 84), spacing: 8)],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(aggregate) { entry in
                        MuscleHeatmapTile(entry: entry)
                    }
                }
            }
            .deltiqCardStyle()
        }
    }

    /// Wochen-Aggregat ueber alle abgeschlossenen Logs der aktuellen
    /// Kalenderwoche. Muscle-Mapping via Exercise-Name-Lookup gegen die
    /// `ExerciseLibraryData.all`-Liste.
    private var weeklyMuscleVolume: [MuscleWeeklyVolume] {
        let weekStart = Self.currentWeekStart()
        let weekLogs = completedSessions
            .filter { $0.startTime >= weekStart }
            .flatMap(\.workingSetLogs)
            .compactMap { log -> (date: Date, exerciseName: String, isCardio: Bool)? in
                guard let name = log.resolvedExerciseName else { return nil }
                return (date: log.date, exerciseName: name, isCardio: log.resolvedIsCardio)
            }
        return MuscleVolumeAggregator.aggregate(
            logs: weekLogs,
            weekStart: weekStart,
            nameToMuscle: Self.muscleForName
        )
    }

    /// Statischer Lookup vom Library-Namen auf MuscleGroup. Custom-Uebungen
    /// und Unbekannte returnen nil → zaehlen nicht ins Volume mit.
    private static func muscleForName(_ name: String) -> MuscleGroup? {
        ExerciseLibraryData.byName[name]?.primaryMuscle
    }

    private static func currentWeekStart() -> Date {
        let cal = Calendar.current
        let components = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        return cal.date(from: components) ?? Date()
    }

    // MARK: - DEL-065 Cardio-Trend-Chart

    /// Pace-Trend ueber Zeit fuer Hybrid-Athleten. Eine Linie pro
    /// Cardio-Uebung (Easy Run / Long Run / Intervalle). Y-Achse als
    /// "min/km" — niedriger = besser. Wir invertieren die Achse NICHT
    /// (waere visuell verwirrend), sondern lassen die Linie nach unten gehen
    /// und beschriften die Achse explizit "min/km · niedriger = besser".
    private var cardioSeries: [CardioPaceSeries] {
        let allCardioLogs = completedSessions.flatMap { session in
            session.workingSetLogs.filter { $0.exerciseIsCardioSnapshot || ($0.exercise?.isCardio == true) }
        }
        // Gruppierung nach (Name, Equipment) — eine Linie pro
        // Modalitaet. Laufband-Laeufe und Fahrradfahrten derselben Uebung
        // bilden getrennte Trend-Linien. Siehe `CardioLineKey`.
        // Lokalisiert wie im Compound-Chart oben, damit die Legende in der
        // aktuellen Sprache erscheint — einmal je Name statt je Log.
        var displayNames: [String: String] = [:]
        for name in Set(allCardioLogs.map { $0.resolvedExerciseName ?? "—" }) {
            displayNames[name] = Exercise.resolvedDisplayName(forStoredName: name)
        }
        let samples: [(templateID: UUID?, name: String, equipment: CardioEquipment, date: Date)] =
            allCardioLogs.map { log in
                (templateID: log.resolvedExerciseTemplateID,
                 name: displayNames[log.resolvedExerciseName ?? "—"] ?? "—",
                 equipment: log.resolvedCardioEquipment,
                 date: log.session?.startTime ?? log.date)
            }
        let keys = CardioLineKey.keys(for: samples)
        let byLine = Dictionary(grouping: zip(allCardioLogs, keys), by: { $0.1 })
        return byLine.compactMap { (key, pairs) -> CardioPaceSeries? in
            // Pro Session aggregieren (Datum = Session-Start, Pace = total/total).
            let bySession = Dictionary(grouping: pairs.map { $0.0 }) { log in
                log.session?.persistentModelID
            }
            let points: [CardioPacePoint] = bySession.compactMap { (_, sessionLogs) -> CardioPacePoint? in
                let totals = CardioPace.totals(
                    sessionLogs.map(\.paceSample), keepWalkingOnlySessions: true)
                // session.startTime statt log.date — selber
                // Bugfix-Pattern wie im Compound-Chart oben (siehe
                // ausführlicher Kommentar dort).
                let representativeDate = sessionLogs.first?.session?.startTime
                                       ?? sessionLogs.map(\.date).min()
                guard let totals,
                      let pace = PaceCalculator.minutesPerKm(
                          distanceKm: totals.distanceKm, durationSeconds: totals.durationSeconds),
                      let date = representativeDate
                else { return nil }
                return CardioPacePoint(date: date, paceMinPerKm: pace, distanceKm: totals.distanceKm)
            }
            .sorted { $0.date < $1.date }
            // Auch ein einzelner Lauf wird gezeigt: als Punkt ohne Linie.
            guard !points.isEmpty else { return nil }
            // Equipment-Suffix in der Legende, damit getrennte
            // Modalitaets-Linien unterscheidbar sind ("Laufen · Laufband").
            let label = key.equipment.addsInformation(toExerciseNamed: key.name)
                ? "\(key.name) · \(String(localized: key.equipment.localizedName))"
                : key.name
            return CardioPaceSeries(
                exerciseName: label,
                baseName: key.name,
                points: points
            )
        }
        .sorted { $0.exerciseName < $1.exerciseName }
    }

    /// True wenn das Cardio-Chart ueberhaupt angezeigt werden darf.
    /// Reine Bodybuilder sollen kein leeres Cardio-Surface sehen; Hybrid-
    /// und Lauf-Athleten kriegen es bedingungslos.
    ///
    /// Sichtbar wenn EINS der zwei zutrifft:
    ///   1. User hat in den letzten 30 Tagen mind. ein Workout mit
    ///      `log.resolvedIsCardio && distanceKm > 0` absolviert.
    ///   2. Aktiver Trainingsplan enthaelt mind. eine Uebung mit
    ///      `isCardio == true`.
    private var shouldShowCardioChart: Bool {
        let thirtyDaysAgo = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date.distantPast
        let hasRecentCardio = completedSessions.contains { session in
            session.startTime >= thirtyDaysAgo
                && session.workingSetLogs.contains { $0.resolvedIsCardio && ($0.distanceKm ?? 0) > 0 }
        }
        if hasRecentCardio { return true }
        return activePlans.first?.days.contains { day in
            day.activeExercises.contains { $0.isCardio }
        } ?? false
    }

    /// Filtert Cardio-Serien auf den gewaehlten Zeitbereich.
    /// Analog zu `filteredCompound` — Serien mit >=1 Punkt im Bereich bleiben.
    private func filteredCardio(_ series: [CardioPaceSeries], cutoff: Date?) -> [CardioPaceSeries] {
        guard let cutoff else { return series }
        return series.compactMap { line in
            let pts = line.points.filter { $0.date >= cutoff }
            guard !pts.isEmpty else { return nil }
            return CardioPaceSeries(exerciseName: line.exerciseName, baseName: line.baseName, points: pts)
        }
    }

    /// Zeichen in Legende und Werte-Kaestchen: Farbe und Form der Linie.
    private func lineSwatch(_ style: ChartLineStyle?, dimmed: Bool = false) -> some View {
        let symbol: BasicChartSymbolShape = style?.symbol ?? .circle
        return symbol
            .fill(dimmed ? Color.secondary.opacity(0.3) : style?.color ?? Color.secondary)
            .frame(width: 8, height: 8)
    }

    @ViewBuilder
    private var cardioPaceChart: some View {
        // Harte Domain mit `now` als rechtem Ende; `.max` nutzt den
        // aeltesten Cardio-Datenpunkt als linke Kante.
        let allCardio = cardioSeries
        let oldestCardio = allCardio.flatMap(\.points).map(\.date).min()
        let baseDomainCardio = cardioChartRange.domain(oldestDataDate: oldestCardio)
        let domain = baseDomainCardio
        let series = filteredCardio(allCardio, cutoff: cardioChartRange.cutoff())
        let visibleCardio = hiddenCardioSeries.isEmpty ? series : series.filter { !hiddenCardioSeries.contains($0.exerciseName) }
        // Stile ueber ALLE Serien vergeben, damit ein Zeitfilter nichts umfaerbt.
        let styles = cardioStyles(for: allCardio)
        let cardioScale = (domain: series.map(\.exerciseName),
                           range: series.map { styles[$0.exerciseName]?.color ?? Color.secondary })
        // Sichtbarkeit haengt an der Gesamt-Datenlage (shouldShowCardioChart +
        // ungefilterte Serien), nicht am gewaehlten Zeitfilter — sonst wuerde
        // ein leerer 1M-Bereich den ganzen Chart verschwinden lassen statt
        // eine leere Achse zu zeigen.
        if shouldShowCardioChart, !allCardio.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("dashboard.cardioChart.title", bundle: .module)
                    .font(.headline)

                ChartTimeRangePicker(selection: $cardioChartRange)
                // Kopfzeile und Werte zeigen immer einen echten Lauf: den dem
                // Finger naechsten Tag, und nur die Linien, die da gelaufen sind.
                let selectedRunDate: Date? = selectedCardioDate.flatMap { sel in
                    ChartDaySelection.nearestDate(to: sel, in: visibleCardio.flatMap(\.points).map(\.date), within: domain)
                }
                let selectedCardioValues: [(name: String, paceMinPerKm: Double)] = {
                    guard let run = selectedRunDate else { return [] }
                    return visibleCardio.compactMap { s in
                        guard let i = ChartDaySelection.index(onSameDayAs: run, in: s.points.map(\.date)) else { return nil }
                        return (s.exerciseName, s.points[i].paceMinPerKm)
                    }
                }()
                Chart {
                    ForEach(visibleCardio) { line in
                        let symbol: BasicChartSymbolShape = styles[line.exerciseName]?.symbol ?? .circle
                        ForEach(line.points) { point in
                            // Gleicher Type-Checker-Fix wie beim Compound-
                            // Lift-Chart oben: LineMark(x:y:series:) plus
                            // zwei weitere ueberladene `.value(...)`-Aufrufe
                            // in `.foregroundStyle(by:)`/`.symbol(by:)`
                            // erst als eigene, typisierte `let`s vorab
                            // aufloesen statt gemeinsam inline.
                            let xValue: PlottableValue<Date> = .value(String(localized: "chart.axis.date", bundle: .module), point.date)
                            let yValue: PlottableValue<Double> = .value(String(localized: "chart.axis.pace", bundle: .module), point.paceMinPerKm)
                            let seriesValue: PlottableValue<String> = .value(String(localized: "chart.series.run", bundle: .module), line.exerciseName)
                            let runStyleValue: PlottableValue<String> = .value(String(localized: "chart.series.run", bundle: .module), line.exerciseName)
                            LineMark(x: xValue, y: yValue, series: seriesValue)
                                .interpolationMethod(.monotone)
                                .foregroundStyle(by: runStyleValue)

                            PointMark(x: xValue, y: yValue)
                                .foregroundStyle(by: runStyleValue)
                                .symbol(symbol)
                                .symbolSize(40)
                        }
                    }
                    if let run = selectedRunDate, !selectedCardioValues.isEmpty {
                        RuleMark(x: .value(String(localized: "chart.axis.date", bundle: .module), run))
                            .foregroundStyle(Color.secondary.opacity(0.3))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, spacing: 4,
                                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(run, style: .date)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    ForEach(selectedCardioValues, id: \.name) { entry in
                                        HStack(spacing: 4) {
                                            lineSwatch(styles[entry.name])
                                            Text(entry.name)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Text(PaceCalculator.truncatedClock(entry.paceMinPerKm) + " /km")
                                                .font(.caption.weight(.semibold))
                                        }
                                    }
                                }
                                .frame(minWidth: 140)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .chartCalloutBackground()
                            }
                    }
                }
                .chartXScale(domain: domain)
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Color.clear.contentShape(Rectangle())
                            .simultaneousGesture(chartScrubGesture(
                                proxy: proxy, geo: geo, axisLock: $cardioDragIsHorizontal
                            ) { selectedCardioDate = $0 })
                    }
                }
                .chartXAxis {
                    if let dates = cardioChartRange.axisDates() {
                        AxisMarks(values: dates) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                        }
                    } else {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine()
                            if let d = value.as(Date.self) {
                                AxisValueLabel {
                                    Text(d, format: .dateTime.month(.abbreviated).day()) + Text(" '") + Text(d, format: .dateTime.year(.twoDigits))
                                }
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let pace = value.as(Double.self) {
                                Text(PaceCalculator.truncatedClock(pace))
                            }
                        }
                    }
                }
                .chartForegroundStyleScale(domain: cardioScale.domain, range: cardioScale.range)
                .chartLegend(.hidden)
                .frame(height: 180)
                .fitnessNumberStyle()

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 4) {
                    ForEach(cardioScale.domain, id: \.self) { name in
                        let hidden = hiddenCardioSeries.contains(name)
                        Button {
                            if hidden {
                                hiddenCardioSeries.remove(name)
                            } else if visibleCardio.count > 1 {
                                hiddenCardioSeries.insert(name)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                lineSwatch(styles[name], dimmed: hidden)
                                Text(name)
                                    .font(.caption)
                                    .foregroundStyle(hidden ? .tertiary : .secondary)
                                    .strikethrough(hidden)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .deltiqCardStyle()
        }
        // Kein Empty-State — der Chart ist optional fuer reine Strength-User
        // und blendet sich einfach aus, wenn keine Cardio-Daten existieren.
    }

}

// MARK: - Compound Lift Chart data

@available(iOS 17.0, macOS 14.0, *)
struct CompoundPoint: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    let oneRM: Double
}

@available(iOS 17.0, macOS 14.0, *)
struct CompoundSeries: Identifiable {
    let id = UUID()
    let exerciseName: String
    let points: [CompoundPoint]
}

// MARK: - DEL-082 Muscle-Heatmap Tile

@available(iOS 17.0, macOS 14.0, *)
private struct MuscleHeatmapTile: View {
    let entry: MuscleWeeklyVolume

    var body: some View {
        // Lokalisierte Strings für Render UND Accessibility.
        // Muscle-Name via existierende DomainEnums+Localization-Extension,
        // Bucket-Label via lokaler Catalog-Lookup. Voher hartcodiert deutsch
        // (Brust/Rücken/etc.) — übersetzte App rendert jetzt sauber TR/EN.
        let muscleName = String(localized: entry.group.localizedName)
        let bucketLabel = entry.bucket.localizedLabel
        VStack(alignment: .leading, spacing: 4) {
            Text(muscleName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(entry.setsCount)")
                    .font(.system(size: 22, weight: .bold))
                    .fitnessNumberStyle()
                    .foregroundStyle(textColor)
                Text(bucketLabel.uppercased(with: .current))
                    .font(.system(size: 8, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(textColor.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tileBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(String(
            format: String(localized: "dashboard.heatmap.a11y.tile", bundle: .module),
            muscleName, entry.setsCount, bucketLabel
        ))
    }


    private var tileBackground: Color {
        switch entry.bucket {
        case .untrained:     return Color.secondary.opacity(0.12)
        case .maintenance:   return Color.deltiqOrange.opacity(0.22)
        case .optimal:       return Color.deltiqOrange.opacity(0.55)
        case .overreaching:  return Color.red.opacity(0.55)
        }
    }

    private var textColor: Color {
        switch entry.bucket {
        case .untrained:     return .secondary
        case .maintenance, .optimal, .overreaching:
            return .primary
        }
    }

}

// MARK: - DEL-065 Cardio-Pace Chart data

@available(iOS 17.0, macOS 14.0, *)
struct CardioPacePoint: Identifiable, Hashable {
    let id = UUID()
    let date: Date
    /// Pace in min/km (lower = better).
    let paceMinPerKm: Double
    /// Aggregierte Distanz dieser Session in km — fuer Tooltip-Reservierung.
    let distanceKm: Double
}

@available(iOS 17.0, macOS 14.0, *)
struct CardioPaceSeries: Identifiable {
    let id = UUID()
    let exerciseName: String
    /// Name der Uebung ohne Equipment-Zusatz — daran haengt die feste Farbe.
    let baseName: String
    let points: [CardioPacePoint]
}

// MARK: - Recent-row subview

@available(iOS 17.0, macOS 14.0, *)
private struct DashboardSessionRow: View {
    let session: WorkoutSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(.green)
                .font(.body)

            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayDayName)
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    Text(session.startTime.formatted(date: .abbreviated, time: .omitted))
                    // Signature-Geruest 2.16: 0 Min ist typischerweise eine
                    // Unter-Minuten-Session (Ganzzahl-Trunkierung bei der
                    // Dauer-Berechnung) oder ein CSV-Import ohne Dauer-
                    // Spalte - beides zeigt man besser gar nicht als eine
                    // irrefuehrende Null.
                    if session.durationMinutes > 0 {
                        Text("•")
                        Text(minutesText)
                    }
                    Text("•")
                    Text(setsText)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private var minutesText: String {
        String(
            format: String(localized: "dashboard.recent.minutesShort", bundle: .module),
            session.durationMinutes
        )
    }

    /// Signature-Geruest 2.16: "Sätze" war hartes Deutsch ohne Katalog-
    /// Schluessel - gleiches .one/.other-Muster wie `PlanRow.pluralized`
    /// bzw. `DashboardView.pluralizedShowMore`.
    private var setsText: String {
        let count = session.totalSets
        let suffix = count == 1 ? "one" : "other"
        let key = String.LocalizationValue(stringLiteral: "dashboard.recent.sets.\(suffix)")
        let raw = String(localized: key, bundle: .module)
        return raw.replacingOccurrences(of: "%lld", with: "\(count)")
    }
}

// MARK: - Subviews

@available(iOS 17.0, macOS 14.0, *)
private struct MetricCard: View {
    let label: String
    let value: String
    let unit: String?
    let delta: Double?
    var deltaUnit: String = "kg"
    /// Gesetzt nur
    /// wenn `value` NICHT aus der neuesten Messung stammt, sondern aus einem
    /// Rueckfall auf eine aeltere Zeile mit echtem Wert — zeigt deren
    /// tatsaechliches Datum, statt den Wert kommentarlos als aktuell
    /// auszugeben.
    var asOfDate: Date? = nil

    var body: some View {
        DeltiqCard(padding: 12) {
            VStack(alignment: .leading, spacing: 4) {
                //   * .lineLimit(2): max 2 Zeilen (wie "Body Fat (Navy)") —
                //     verhindert dass extreme Sprachen unbegrenzt wachsen.
                //   * .minimumScaleFactor(0.85): wenn ein 1-Zeilen-Label knapp
                //     ist, lieber leicht runterskalieren statt umbrechen.
                //   * .fixedSize(vertical: true): zwingt SwiftUI die intrinsische
                //     Hoehe zu reporten (sonst kollabiert das Label bei Equal-
                //     Height-Layouts unsichtbar zusammen).
                Text(label.uppercased(with: .current))
                    .font(.system(size: 9, weight: .heavy))
                    .tracking(1.5)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value)
                        .font(.system(size: 22, weight: .heavy))
                        .fitnessNumberStyle()
                    if let unit {
                        Text(unit)
                            .font(.caption)
                            .foregroundStyle(Color.Deltiq.textSecondary)
                    }
                }
                if let delta {
                    deltaLabel(delta, unit: deltaUnit)
                } else if let asOfDate {
                    Text(String(format: String(localized: "dashboard.hero.asOf", bundle: .module),
                                 asOfDate.formatted(date: .abbreviated, time: .omitted)))
                        .font(.caption2)
                        .foregroundStyle(Color.Deltiq.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                } else {
                    Text(" ")
                        .font(.caption2)
                }
                // UX-Fix 2026-05-21: Spacer drueckt den Card-Inhalt nach oben,
                // wenn der HStack-Container der MetricCard mehr Hoehe gibt als
                // ihr intrinsischer Inhalt braucht. So bleiben Label oben +
                // Wert oben, statt vertikal zentriert zu rendern.
                Spacer(minLength: 0)
            }
            // UX-Fix 2026-05-21: maxHeight: .infinity expandiert jede Card auf
            // die Hoehe der hoechsten Geschwister-Karte im HStack (siehe
            // `heroMetrics` Container-Modifier). topLeading alignment haelt
            // den Inhalt oben-links statt zentriert.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func deltaLabel(_ delta: Double, unit: String) -> some View {
        let prefix = delta > 0 ? "+" : (delta < 0 ? "" : "±")
        let formatted = abs(delta).rounded(toDecimals: 1).formattedOneDecimal
        let arrow = delta > 0 ? "arrow.up" : (delta < 0 ? "arrow.down" : "minus")
        return HStack(spacing: 2) {
            Image(systemName: arrow)
            Text("\(prefix)\(formatted) \(unit)")
            Text("metric.weeklyDelta.suffix", bundle: .module)
                .foregroundStyle(.secondary)
        }
        .font(.caption2)
        .monospacedDigit()
    }
}

@available(iOS 17.0, macOS 14.0, *)
private struct EmptyMetricsCard: View {
    var body: some View {
        DeltiqCard {
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("dashboard.trend.emptyTitle", bundle: .module)
                } icon: {
                    Image(systemName: "scalemass")
                }
                .font(.headline)
                Text("dashboard.trend.emptyDescription", bundle: .module)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
private struct InsufficientDataCard: View {
    let currentCount: Int

    var body: some View {
        // Insufficient-Data-String laesst den Count direkt im
        // String-Format. xcstrings-Key mit %lld erlaubt EN/TR-Uebersetzer
        // den Zahlen-Slot zu positionieren.
        Label {
            Text(
                String(localized: "dashboard.trend.insufficient", bundle: .module)
                    .replacingOccurrences(of: "%lld", with: "\(currentCount)")
            )
        } icon: {
            Image(systemName: "chart.line.uptrend.xyaxis")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
    }
}

/// Pulsierender Live-Indikator fuer die Resume-Tile. Eigener
/// View, damit der repeatForever-Animations-State nicht den Dashboard-
/// Body invalidiert. Reduce-Motion-User bekommen einen statischen Punkt.
@available(iOS 17.0, macOS 14.0, *)
private struct PulsingLiveDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color.deltiqOnOrange)
            .frame(width: 10, height: 10)
            .opacity(pulsing ? 0.35 : 1.0)
            .scaleEffect(pulsing ? 0.8 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Dashboard mit 6 Wochen Daten") {
    NavigationStack {
        DashboardView()
    }
    .modelContainer(PreviewSeed.dashboardContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Dashboard ohne Daten (Empty State)") {
    NavigationStack {
        DashboardView()
    }
    .modelContainer(PreviewSeed.maleProfileContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Dashboard mit nur 1 Wert") {
    NavigationStack {
        DashboardView()
    }
    .modelContainer(PreviewSeed.singleMeasurementContainer)
}
#endif
#endif
