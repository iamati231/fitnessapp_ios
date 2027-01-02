#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth
import DeltiqActivities

/// App entry point. Reads the singleton `UserBodyProfile` via `@Query`; when none
/// exists yet, shows `OnboardingView` so the user can create one. Once SwiftData
/// fires the @Query update with the inserted profile, the view re-renders and we
/// drop into the main app — no manual navigation push needed.
///
/// Owns the singleton `AppNavigation` and provides it to the environment so any
/// child view can switch tabs / manipulate the workout-tab navigation stack.
@available(iOS 17.0, macOS 14.0, *)
public struct RootView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase

    @Query private var profiles: [UserBodyProfile]

    @State private var navigation = AppNavigation()
    @State private var healthKit = HealthKitController()
    @State private var restTimerActivity = RestTimerActivityController()
    @State private var prNotifications = PRNotificationCenter()

    /// User-Praeferenz fuer Hell/Dunkel/System. Wird in SettingsView
    /// per Picker gesetzt und hier global via .preferredColorScheme() auf die
    /// ganze App angewandt. "system" → nil (folgt iOS-Einstellung).
    @AppStorage("pref_appearance") private var appearanceRaw: String = "system"

    /// Globaler Reset-Gate-Flag. SettingsView.resetApp() setzt
    /// das auf true VOR der SwiftData-Deletion. Solange true, rendern
    /// wir eine sichere ProgressView statt MainTabView/OnboardingView —
    /// kein Sub-View kann waehrend der Deletion-Async-Phase auf stale
    /// @Query-Refs zugreifen + crashen. Wenn `resetApp()` erfolgreich war,
    /// wird der Flag wieder auf false gesetzt und RootView swappt
    /// automatisch zur Onboarding-View (profiles leer). Bei einem
    /// gescheiterten Delete-Save bleibt er bewusst auf true — siehe
    /// `resetSaveFailureMessage`.
    @AppStorage("isResetting") private var isResetting: Bool = false

    /// Gesetzt von `SettingsView.resetApp()`, wenn
    /// der Delete-Save nach dem Loeschen scheitert. Solange nicht leer,
    /// bleibt `isResetting` bewusst auf true (siehe dortiger Kommentar) und
    /// `resettingPlaceholder` zeigt statt des Spinners Fehlertext + Retry —
    /// die bereits gequeueten Deletes duerfen nicht unbemerkt per
    /// spaeterem, unabhaengigem Save verschwinden.
    @AppStorage("resetSaveFailureMessage") private var resetSaveFailureMessage: String = ""

    /// The recovery in `.task` is for the launch only. The task hangs on each branch of the `Group` and would run
    /// again when the placeholder comes up during a reset, lifting the gate (Review UI2-24).
    @State private var recoveredAtLaunch = false

    /// Siehe SettingsView — Opt-in fuer den automatischen Import von Lauf-/
    /// Rad-Workouts aus Fremd-Apps via Apple Health.
    @AppStorage("pref_healthkit_workout_import") private var externalWorkoutImportEnabled: Bool = false

    /// Das Start-Bild (`LaunchIntroView`) liegt noch ueber der App.
    private let isLaunchIntroShowing: Bool

    public init(isLaunchIntroShowing: Bool = false) {
        self.isLaunchIntroShowing = isLaunchIntroShowing
    }

    public var body: some View {
        Group {
            if isResetting {
                resettingPlaceholder
            } else if profiles.isEmpty && !navigation.isReplacingData {
                // Beim Ersetzen gibt es kurz kein Profil; das darf die Tabs nicht gegen das Onboarding tauschen.
                OnboardingView()
            } else {
                MainTabView(isLaunchIntroShowing: isLaunchIntroShowing)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: profiles.isEmpty)
        .animation(.easeInOut(duration: 0.25), value: isResetting)
        .environment(navigation)
        .environment(healthKit)
        .environment(restTimerActivity)
        .environment(prNotifications)
        .preferredColorScheme(preferredColorScheme)
        // Widgets und Live-Aktivitaeten lesen „Darstellung“ aus der App-Gruppe. `initial` holt beim Start nach,
        // was vorher schon eingestellt war; spaeter greifen Auswahl und Import.
        .onChange(of: appearanceRaw, initial: true) {
            let group = UserDefaults(suiteName: SharedStore.appGroupIdentifier)
            if AppearancePreference.mirror(from: .standard, to: group) { HomeWidgets.reload() }
        }
        // Deep-Link-Bridge. App-Layer-Handler posted Notifications,
        // wir routen hier auf AppNavigation. `.onReceive` mit
        // `NotificationCenter.default.publisher(for:)` ist die kanonische
        // SwiftUI-Form fuer Foundation-Notifications.
        .onReceive(NotificationCenter.default.publisher(for: .deltiqOpenActiveWorkout)) { _ in
            handleOpenActiveWorkout()
        }
        .onReceive(NotificationCenter.default.publisher(for: .deltiqOpenDashboard)) { _ in
            navigation.returnToDashboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: .deltiqOpenNutrition)) { _ in
            navigation.selectedTab = .nutrition
        }
        .onChange(of: scenePhase) { _, phase in
            // Die Widgets sieht man erst ausserhalb der App: beim Verlassen neu laden.
            if phase == .background { HomeWidgets.reload() }
            // Wer die Mitteilungen erst jetzt in iOS erlaubt hat, bekaeme sonst bis zum
            // naechsten Kaltstart keine Erinnerung. Ohne Erlaubnis tut der Aufruf nichts.
            guard phase == .active, !profiles.isEmpty else { return }
            Task { await ReminderPreferencesApplier.applyStoredSchedules() }
        }
        .task {
            // DEL-134-Recovery: wenn der vorige Reset-Versuch mid-flight
            // crashed (sehr selten — z.B. iOS-Background-Termination kurz
            // nach `modelContext.save`), bleibt `isResetting=true` in
            // AppStorage stehen. Beim naechsten Launch wuerde RootView
            // dann auf der ProgressView haengen. Defensive reset.
            if !recoveredAtLaunch, isResetting {
                isResetting = false
                // War der vorige Versuch im
                // Fehler-Retry-Zustand haengen geblieben, ist das nach
                // einem Neustart hinfaellig — nichts wurde commitet, siehe
                // `resetSaveFailureMessage`-Doc-Kommentar oben.
                resetSaveFailureMessage = ""
            }
            recoveredAtLaunch = true

            // Eine Live Activity, die ein frueherer Prozess zurueckgelassen hat (App
            // waehrend eines AMRAP/EMOM/Auf-Zeit/Zirkel-Laufs beendet), hat keinen
            // Player mehr, der sie fuehrt - wegraeumen. Ein schon laufender Lauf (z.B.
            // per Tipp auf die Live Activity geoeffnet) bleibt unberuehrt.
            TimedWorkoutBackground.shared.endOrphans()

            // Review PL2-15: eigene Uebungsmedien aus dem sichtbaren Dokumente-Ordner holen.
            CustomExerciseMediaStore.moveLegacyFiles()

            // Audit S6-01: Pausenstaende beendeter oder verworfener Trainings wegraeumen. Nicht im
            // Notfall-Store: dort waere "nichts offen" falsch und ein laufender Stand ginge verloren.
            if SharedStore.health == .ok || SharedStore.health == .legacyStoreOnly,
               let open = try? modelContext.fetch(
                   FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.isCompleted == false })
               ) {
                WorkoutPauseStore.prune(keeping: open.map(\.startTime))
                // Review TR1-07: die Anzeige eines Krafttrainings, das es nicht mehr offen gibt, beenden.
                restTimerActivity.endOrphans(openSessionKeys: Set(open.map(\.backgroundSessionKey)))
            }

            // Refresh per-launch availability for native integrations. Both checks
            // are cheap; both are no-ops when their frameworks aren't present.
            await healthKit.refreshAuthorizationStatus()
            restTimerActivity.refreshAvailability()
            await prNotifications.refreshAuthorizationStatus()

            // Deutsche Katalognamen aelterer Installationen zuerst auf die kanonischen englischen Namen heben.
            LibrarySeeder.renameLegacySystemTemplatesIfNeeded(in: modelContext)

            // Raeumt vor jedem weiteren Seeder-Aufruf
            // bereits entstandene System-Template-Dubletten auf (siehe Doc
            // dort fuer die Ursache). MUSS vor `seedIfNeeded`/
            // `backfillNewLibraryEntriesIfNeeded` laufen — sonst wuerden
            // bestehende Dubletten jeden Start als "schon vorhanden" gelten,
            // ohne je bereinigt zu werden. Idempotent.
            LibrarySeeder.deduplicateTemplatesIfNeeded(in: modelContext)
            LibrarySeeder.seedIfNeeded(in: modelContext)
            FoodCatalogSeeder.seedIfNeeded(in: modelContext)
            // UX-Katalog-Erweiterung: Backfill fuer System-Katalogeintraege,
            // die NACH dem ersten Seed hinzugekommen sind (130 -> 234
            // Eintraege) — ohne das waeren sie fuer jeden Bestandsnutzer
            // dauerhaft unsichtbar, weil `seedIfNeeded` einen nicht-leeren
            // Katalog nie erneut befuellt. Idempotent — Diff gegen bereits
            // vorhandene `.seeded`-catalogIDs.
            FoodCatalogSeeder.backfillNewCatalogEntriesIfNeeded(in: modelContext)
            // README 2.35: Backfill fuer Library-Eintraege, die NACH dem
            // ersten Seed hinzugekommen sind (z.B. "Run Interval"/
            // "Cycling Interval") - ohne das waeren sie fuer jeden
            // Bestandsnutzer dauerhaft unsichtbar im Bibliotheks-Picker.
            // Idempotent — Diff gegen bereits vorhandene System-Namen.
            LibrarySeeder.backfillNewLibraryEntriesIfNeeded(in: modelContext)
            // Synchronisiert isDeactivated bei JEDEM Start neu
            // (kein Nil-Gate — siehe Doc dort), da die GIF-Bibliotheks-
            // Bereinigung Uebungen schrittweise ueber mehrere PRs deaktiviert.
            LibrarySeeder.syncDeactivationFlagsIfNeeded(in: modelContext)
            // Katalogkorrekturen (Muskel, Geraet, Faktoren, Schluessel) auf bestehende System-Vorlagen.
            LibrarySeeder.syncCatalogMetadataIfNeeded(in: modelContext)
            // Schreibt enduranceSportKind auf bestehende System-
            // Templates nach, die vor diesem Feld angelegt wurden. Idempotent.
            LibrarySeeder.backfillEnduranceSportKindIfNeeded(in: modelContext)
            // Snapshot-Backfill fuer Pre-DEL-051-Logs. Idempotent —
            // FetchDescriptor filtert auf nil-Snapshot, also lauft das nach
            // dem ersten Erfolg leer durch.
            LibrarySeeder.backfillLogSnapshotsIfNeeded(in: modelContext)
            // localizationKey-Backfill fuer Pre-DEL-123 Plans + Days.
            // Idempotent — Predicate filtert auf nil-Key. User mit
            // Custom-renamen Plaenen bleibt unangetastet (Match-Check).
            LibrarySeeder.backfillPlanLocalizationKeysIfNeeded(in: modelContext)
            // customName-Backfill — User-renamte Eintraege werden
            // aus `name` nach `customName` migriert, damit die System-Name/
            // User-Name Trennung sauber wird. Idempotent.
            LibrarySeeder.backfillCustomNamesIfNeeded(in: modelContext)
            // Phase 5: Wizard-Tage mit Fingerprint-Stempel aus der Formel
            // vor #227 umstempeln, damit "Neu rechnen" sie nicht als editiert
            // ueberspringt. MUSS NACH backfillCustomNamesIfNeeded laufen
            // (`customName` steckt im Fingerprint). Idempotent.
            LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded(in: modelContext)
            // Foreign-Locale-Exercise-Name-Repair. Eintraege die
            // unter einer anderen Locale gespeichert wurden (z.B. "Koşu
            // Bandı" statt "Treadmill"), werden via Reverse-Lookup auf den
            // DE-Base umgeschrieben. MUSS NACH backfillCustomNamesIfNeeded
            // laufen, damit der dort potenziell faelschlich gesetzte
            // `customName` hier wieder bereinigt werden kann. Idempotent.
            ExerciseNameBackfill.runIfNeeded(in: modelContext)
            // Stabile Vorlagen-ID
            // rueckwirkend verknuepfen, wo eindeutig moeglich. MUSS NACH
            // ExerciseNameBackfill laufen (siehe dortige Begruendung) —
            // sonst wuerden Fremdsprach-Namens-Snapshots faelschlich als
            // unaufloesbar durchfallen. Idempotent.
            ExerciseTemplateIDBackfill.runIfNeeded(in: modelContext)
            // Propagiert enduranceSportKind auf bestehende Exercises.
            // MUSS NACH ExerciseTemplateIDBackfill laufen — nur dann sind
            // exerciseTemplateIDs auf Altbestand vorhanden.
            LibrarySeeder.backfillExerciseEnduranceSportKindIfNeeded(in: modelContext)
            // Kennung fuer `Exercise`-Zeilen aus Builds ohne `instanceID`, damit ein offenes Training sie
            // nach dem Loeschen einer Uebung wiederfindet. Idempotent.
            ExerciseInstanceIDBackfill.runIfNeeded(in: modelContext)
            // Ad-Hoc-Workout-Titel-Repair. Spontane Sessions, deren
            // ephemerer TrainingDay noch ohne localizationKey gespeichert
            // wurde, bekommen `session.adHoc.dayName` nachgezogen — damit
            // rendert der Verlauf sprachfest. Idempotent.
            LibrarySeeder.backfillAdHocDayLocalizationIfNeeded(in: modelContext)
            // Custom-Exercise-Metadaten-Repair. Bereits adoptierte
            // Custom-Uebungen ohne Muskel/Equipment-Override bekommen die
            // Werte aus ihrem Custom-Template nachgezogen. Idempotent.
            LibrarySeeder.backfillCustomExerciseMetadataIfNeeded(in: modelContext)
            // Bereinigt bereits gespeicherte, aus einem
            // BMI-Naeherungswert erfundene KFA/FFM/FFMI-Werte (keine echten
            // Umfaenge vorhanden). Idempotent — Predicate filtert auf
            // vorhandenen Deurenberg-Wert, der nach dem Nullen verschwindet.
            BodyMeasurementMigrator.backfillFabricatedBodyCompositionIfNeeded(in: modelContext)
            // Nachgetragene Laeufe mit der Wanduhr-Dauer von ein, zwei Minuten
            // bekommen die eingetragene Laufzeit. Einmalig, nur die Dauer.
            SessionDurationRepair.runIfNeeded(in: modelContext)
            // Smart-Onboarding-Epic: Bestandsnutzer ohne OnboardingProfile-
            // Antwort bekommen einmalig einen aus der Trainingshistorie
            // genaeherten ExperienceTrack statt dauerhaft eines blinden
            // Defaults. Idempotent — Predicate filtert auf
            // experienceTrackRaw == nil.
            ExperienceTrackBackfill.runIfNeeded(in: modelContext)

            // Sonst bleibt z.B. nach einem App-Update der alte Stand oder "App einmal oeffnen" stehen.
            HomeWidgets.reload()

            // Erinnerungen gegen die gespeicherten Schalter abgleichen: Die
            // geplanten Benachrichtigungen liegen im System und gehen z.B. bei
            // einer Geraete-Wiederherstellung verloren, die Schalter in
            // UserDefaults dagegen nicht. Ohne Profil laeuft noch das
            // Onboarding, dort wird erst nach der Berechtigungsabfrage
            // geplant. Bewusst VOR dem HealthKit-Sync: der Abgleich ist billig
            // und soll nicht hinter einer potenziell langen Abfrage warten.
            if !profiles.isEmpty {
                await ReminderPreferencesApplier.applyStoredSchedules()
            }

            // Auto-Sync externer HealthKit-Workouts (z.B. Adidas Running) —
            // nur wenn der User das in Settings explizit aktiviert hat. Nach
            // den Library-Backfills oben, damit die "Outdoor Run"/"Radfahren
            // (outdoor)"-Templates fuer die synthetischen Exercises sicher
            // existieren.
            if externalWorkoutImportEnabled {
                await ExternalWorkoutImportService.syncExternalWorkouts(
                    healthKit: healthKit,
                    context: modelContext
                )
            }
        }
    }

    /// User hat in der Live-Activity getappt → wir wollen ihn in
    /// die laufende Session zurueck navigieren. Pfad:
    ///   1. Swap zur Plan-Tab (`selectedTab = .plan`).
    ///   2. Wenn eine offene Session existiert (`isCompleted == false`), zu ihrem
    ///      Player. Liegt er schon im Stapel, bleibt er stehen (Audit S1-02).
    ///   3. Ohne offene Session (z.B. App-Cold-Start aus alter Live-Activity nach
    ///      Crash, oder Tap kurz nach dem Abschluss) bleibt der Stapel, wie er ist.
    private func handleOpenActiveWorkout() {
        navigation.selectedTab = .plan
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.isCompleted == false && $0.isRestDay == false },
            sortBy: [SortDescriptor(\.startTime, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        if let session = try? modelContext.fetch(descriptor).first {
            navigation.showPlayer(for: session)
        }
    }

    /// Safe-Mode-Placeholder waehrend der App-Reset-Sequenz.
    /// Alle @Query-basierten Sub-Views sind hier komplett ausgeklinkt —
    /// damit es keine dangling-pointer-crash mehr beim Reset gibt.
    /// Sobald SettingsView.resetApp() den isResetting-Flag wieder auf
    /// false setzt, swappt RootView automatisch auf OnboardingView. Bei
    /// einem gescheiterten Delete-Save (Bugfix, Audit Modul 11) bleibt der
    /// Flag dagegen bewusst auf true — siehe `resetSaveFailureMessage`.
    private var resettingPlaceholder: some View {
        VStack(spacing: 16) {
            if resetSaveFailureMessage.isEmpty {
                ProgressView()
                    .scaleEffect(1.4)
                Text("root.resetting.label", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                // Siehe `resetSaveFailureMessage`-
                // Doc-Kommentar und `retryFailedReset()`.
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(Color.deltiqOrangeText)
                Text("root.resetting.failed.title", bundle: .module)
                    .font(.headline)
                Text(resetSaveFailureMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button {
                    retryFailedReset()
                } label: {
                    Text("root.resetting.failed.retry", bundle: .module)
                }
                .buttonStyle(.deltiqProminent)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Deltiq.background.ignoresSafeArea())
    }

    /// Runs the whole reset deletion again before saving: the first attempt may have stopped while marking the
    /// records, and saving alone would keep the rest without a word (Review UI2-24).
    private func retryFailedReset() {
        do {
            try UserDataWipe.deleteForReset(in: modelContext)
            try modelContext.save()
        } catch {
            resetSaveFailureMessage = error.localizedDescription
            return
        }
        _ = LibrarySeeder.seedIfNeeded(in: modelContext)
        try? modelContext.save()
        HomeWidgets.reload()
        resetSaveFailureMessage = ""
        isResetting = false
    }

    private var preferredColorScheme: ColorScheme? {
        switch appearanceRaw {
        case "light": return .light
        case "dark":  return .dark
        default:      return nil
        }
    }
}

/// Top-level container for the post-onboarding flow. Tab order (Issue #49,
/// 2026-11-20): Heute → Training → Fortschritt → Ernaehrung → Mehr. Cross-tab
/// navigation runs through `AppNavigation`.
@available(iOS 17.0, macOS 14.0, *)
struct MainTabView: View {
    @Environment(AppNavigation.self) private var navigation

    /// Beobachtet den NotificationRouter und routet Notification-Taps
    /// (Cold-Start + Background) auf die richtige Tab. Eine `@State`-Property,
    /// damit SwiftUI das @Observable-Tracking automatisch einrichtet.
    @State private var notificationRouter = NotificationRouter.shared

    @AppStorage("hasHandledInitialAppTour") private var hasHandledInitialAppTour: Bool = false

    private let isLaunchIntroShowing: Bool

    init(isLaunchIntroShowing: Bool = false) {
        self.isLaunchIntroShowing = isLaunchIntroShowing
        // Vor dem ersten Render konfigurieren — sonst wechselt iOS von
        // Default-Appearance zu Custom beim onAppear und triggert ein
        // Re-Layout, das den Content sichtbar nach oben springen lässt.
        Self.configureTabBarAppearance()
    }

    var body: some View {
        @Bindable var navigation = navigation
        TabView(selection: Binding(
            get: { navigation.selectedTab },
            set: { newTab in
                if newTab == navigation.selectedTab {
                    navigation.triggerScrollToTop(for: newTab)
                }
                navigation.selectedTab = newTab
            }
        )) {
            unlessReplacingData {
                NavigationStack {
                    DashboardView()
                }
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            .tabItem {
                Label {
                    Text("tab.dashboard", bundle: .module)
                } icon: {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                }
            }
            .tag(AppTab.dashboard)

            // WorkoutRootView owns its own NavigationStack via AppNavigation.workoutPath
            // so finish-flows can clear the stack from anywhere in the workout tab.
            unlessReplacingData {
                WorkoutRootView()
            }
            .tabItem {
                Label {
                    Text("tab.plan", bundle: .module)
                } icon: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                }
            }
            .tag(AppTab.plan)

            unlessReplacingData {
                NavigationStack(path: $navigation.progressPath) {
                    ProgressHomeView()
                        .navigationDestination(for: ProgressRoute.self) { route in
                            switch route {
                            case .overview:
                                ProgressOverviewView(eyebrowLocKey: "tab.progress")
                            case .addMeasurement:
                                MeasurementView()
                            case .prHistory:
                                PRHistoryView()
                            case .workoutHistory:
                                WorkoutHistoryView()
                            case .strengthProgress:
                                StrengthProgressView()
                            case .cardioProgress:
                                CardioProgressView()
                            case .muscleVolumeProgress:
                                MuscleVolumeProgressView()
                            }
                        }
                }
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            .tabItem {
                Label {
                    Text("tab.progress", bundle: .module)
                } icon: {
                    Image(systemName: "chart.bar.fill")
                }
            }
            .tag(AppTab.progress)

            unlessReplacingData {
                NavigationStack(path: $navigation.nutritionPath) {
                    NutritionDayView(isTabRoot: true)
                        .navigationDestination(for: MealPlannerRoute.self) { route in
                            switch route {
                            case .planner:
                                MealPlannerView()
                            case .weekOverview:
                                WeekPlannerView()
                            case .plannerDay(let date):
                                MealPlannerView(initialDate: date)
                            case .goals:
                                NutritionGoalsView()
                            case .nutritionPreferences:
                                NutritionPreferencesView()
                            case .recipeDetail(let recipeID, let mealType, let portionMultiplier, let date):
                                RecipeDetailView(recipeID: recipeID, mealType: mealType, initialPortionMultiplier: portionMultiplier, date: date)
                            }
                        }
                        .navigationDestination(for: AddMealRoute.self) { route in
                            switch route {
                            case .addMeal(let date, let mealType):
                                AddMealView(date: date, mealType: mealType)
                            case .editMeal(let meal):
                                AddMealView(editing: meal)
                            }
                        }
                }
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            .tabItem {
                Label {
                    Text("tab.nutrition", bundle: .module)
                } icon: {
                    Image(systemName: "fork.knife")
                }
            }
            .tag(AppTab.nutrition)

            NavigationStack(path: $navigation.toolsPath) {
                SettingsView()
                    .navigationDestination(for: CalculatorsRoute.self) { route in
                        switch route {
                        case .calculators:
                            CalculatorsView()
                        case .waterTracker:
                            WaterTrackerView()
                        }
                    }
                    .navigationDestination(for: SettingsRoute.self) { route in
                        switch route {
                        case .libraryEquipment:
                            ExerciseLibraryView()
                        case .nutritionPreferences:
                            NutritionPreferencesView()
                        case .appExperience:
                            SettingsAppExperienceView()
                        case .dataConnections:
                            SettingsDataConnectionsView()
                        case .helpInfo:
                            SettingsHelpInfoView()
                        }
                    }
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            .tabItem {
                Label {
                    Text("tab.more", bundle: .module)
                } icon: {
                    Image(systemName: "gearshape")
                }
            }
            .tag(AppTab.settings)
        }
        // DEL-028 — Notification-Tap-Routing. Wird sowohl beim Cold-Start
        // (Router-Set vor MainTabView-First-Render) als auch im Background-
        // Path (Router-Set waehrend App schon laeuft) sauber gehandelt.
        .onAppear {
            applyPendingRouteIfAny()
            offerInitialTourIfDue()
        }
        // Bei Bestandsnutzern stehen die Tabs schon unter dem Start-Bild; die Tour wartet, bis es weg ist (OB-19).
        .onChange(of: isLaunchIntroShowing) { _, _ in offerInitialTourIfDue() }
        .onChange(of: notificationRouter.pendingRoute) { _, _ in
            applyPendingRouteIfAny()
        }
        .sheet(isPresented: Binding(
            get: { navigation.showingTour },
            set: { navigation.showingTour = $0 }
        ), onDismiss: {
            // Erst HIER als behandelt markieren (nicht schon im .onAppear oben) —
            // sonst gilt die Einladung bereits als beantwortet, bevor der Nutzer
            // das Sheet ueberhaupt gesehen hat (z.B. bei App-Kill/Crash direkt
            // nach dem Onboarding verliert der Nutzer die Einladung dann
            // permanent, ohne sie je gesehen zu haben).
            hasHandledInitialAppTour = true
        }) {
            AppTourSheet(showInvitation: navigation.tourStartsFromInvitation) {
                navigation.showingTour = false
            }
        }
    }

    private func offerInitialTourIfDue() {
        guard !isLaunchIntroShowing, !hasHandledInitialAppTour else { return }
        navigation.tourStartsFromInvitation = true
        navigation.showingTour = true
    }

    private func applyPendingRouteIfAny() {
        guard let route = notificationRouter.consumePendingRoute() else { return }
        switch route {
        case .waterTracker:
            // main-navigation Plan, 2026-10-22, Task 3: CalculatorsView haengt
            // jetzt eine Ebene tief unter "Mehr" statt einer eigenen Tab-
            // Wurzel. Reset + Push auf `toolsPath` (gebunden an die Settings-
            // NavigationStack) landet ueber die oben registrierte
            // `navigationDestination(for: CalculatorsRoute.self)` weiterhin
            // in einem einzigen Schritt direkt im WaterTracker, ohne
            // CalculatorsView sichtbar zu durchlaufen — derselbe Ein-Tap-
            // Sprung wie vor dem Werkzeuge-Tab (Nachtrag 6. August).
            navigation.selectedTab = .settings
            navigation.toolsPath = NavigationPath()
            navigation.toolsPath.append(CalculatorsRoute.waterTracker)
        case .measurement:
            navigation.selectedTab = .progress
            navigation.progressPath = NavigationPath()
            navigation.progressPath.append(ProgressRoute.overview)
        }
    }


    /// Tab-Inhalt, der waehrend eines Datenaustauschs verschwindet und danach frisch aufgebaut wird (Review ES-01).
    @ViewBuilder
    private func unlessReplacingData<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if navigation.isReplacingData {
            ProgressView {
                Text("root.replacingData.label", bundle: .module)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content()
        }
    }

    /// Signature-Geruest 1.11: Hintergrund #1C1C1E @ 92%, aktiver Tab Orange,
    /// inaktiv Weiss ~60% (die ~35% der Vorgabe waren mit rund 2,4:1 schlecht lesbar, Review UI2-09). Native `TabView`/`Label`-Styling laesst sich nur
    /// bis zu einem gewissen Grad treffen — `UITabBarAppearance` kommt der
    /// Vorgabe deutlich naeher als reines SwiftUI-`.tint()`, aber Blur-Radius
    /// und die 1pt-Oberkante aus dem Handoff sind damit nicht exakt
    /// erreichbar. Braucht Sichtpruefung im Simulator.
    private static func configureTabBarAppearance() {
        #if canImport(UIKit)
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(Color.Deltiq.surface).withAlphaComponent(0.92)

        // Dieselbe Hell/Dunkel-Verzweigung wie `Color.Deltiq.surface`
        // (Theme.swift) — der Tab-Bar-Hintergrund ist adaptiv, die
        // Icon-Farbe muss es also ebenfalls sein.
        let normalColor = UIColor(Color(deltiqLight: .black.opacity(0.6), deltiqDark: .white.opacity(0.6)))
        let selectedColor = UIColor(Color.deltiqOrangeText)
        appearance.stackedLayoutAppearance.normal.iconColor = normalColor
        appearance.stackedLayoutAppearance.normal.titleTextAttributes = [
            .foregroundColor: normalColor,
            .font: UIFont.systemFont(ofSize: 10, weight: .medium)
        ]
        appearance.stackedLayoutAppearance.selected.iconColor = selectedColor
        appearance.stackedLayoutAppearance.selected.titleTextAttributes = [
            .foregroundColor: selectedColor,
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold)
        ]

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        #endif
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit Profil (Main)") {
    RootView()
        .modelContainer(PreviewSeed.maleProfileContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Ohne Profil (Onboarding)") {
    RootView()
        .modelContainer(PreviewSeed.emptyContainer)
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit PPL-Plan + Historie") {
    RootView()
        .modelContainer(PreviewSeed.activeSessionContainer)
}
#endif
#endif
