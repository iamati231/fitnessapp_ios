#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth
import DeltiqActivities
#if canImport(UIKit)
import UIKit
#endif

/// Settings hub / "Mehr"-Tab. Settings-Epic Phase 3 (docs/SETTINGS_UX_AUDIT.md,
/// Teil 3): gruppierte Navigation statt flacher Sections — jede Gruppe ihre
/// eigene Seite (`SettingsAppExperienceView`/`SettingsLibraryEquipmentView`/
/// `SettingsDataConnectionsView`/`SettingsHelpInfoView`), reine Verschiebung
/// bestehender Inhalte — dieselben `NavigationLink`+`DeltiqRow`-Konventionen
/// wie ueberall sonst, MIT EINER Ausnahme: main-navigation Plan, 2026-10-22,
/// Task 3 (Fix-Runde 1) macht die "Werkzeuge"-Zeile wertbasiert
/// (`NavigationLink(value: CalculatorsRoute.calculators)` statt eines
/// plain `NavigationLink { ... }`) — sie muss per Deep-Link aus der
/// Wasser-Erinnerung direkt bis zum WaterTracker durchgeschaltet werden
/// koennen, die anderen 4 Gruppen-Zeilen brauchen das nicht und bleiben
/// view-basiert.
@available(iOS 17.0, macOS 14.0, *)
public struct SettingsView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation
    /// Dieselbe
    /// Instanz, die `RootView` injiziert (`.environment(restTimerActivity)`)
    /// — `SettingsView` sitzt im selben `MainTabView`-Teilbaum.
    @Environment(RestTimerActivityController.self) private var restTimerActivity

    @Query private var profiles: [UserBodyProfile]

    /// Globaler Reset-Gate-Flag. Wird in `resetApp()` auf true
    /// gesetzt vor der SwiftData-Deletion, RootView checkt ihn und
    /// rendert eine sichere ProgressView statt MainTabView. Ohne den
    /// Flag kann jede View, die @Query auf gleich-zu-loeschende Objekte
    /// hat, mid-render crashen.
    @AppStorage("isResetting") private var isResetting: Bool = false

    /// Gegenstueck zu `isResetting` fuer den
    /// Fall, dass der eigentliche Delete-Save scheitert. SettingsView ist
    /// dann schon durch `RootView.resettingPlaceholder` ersetzt — die
    /// Fehlermeldung muss also dort (nicht hier lokal) angezeigt werden,
    /// deshalb AppStorage statt @State.
    @AppStorage("resetSaveFailureMessage") private var resetSaveFailureMessage: String = ""

    /// Nur noch fuer die Profil-Zusammenfassung (Groesse/Gewicht-Einheit)
    /// gebraucht — der editierbare Picker lebt in `SettingsAppExperienceView`.
    @AppStorage("weight_unit") private var weightUnitRaw: String = "kg"

    @State private var showingResetConfirm = false
    @State private var resetErrorMessage: String?
    @State private var settingsScrollID: String?

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.more", bundle: .module).uppercased(with: .current),
                title: String(localized: "settings.title", bundle: .module)
            )

            ScrollView {
                VStack(spacing: 18) {
                    profileSection
                    groupNavigationSection
                    dangerZoneSection
                }
                .id("settings-top")
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 100)
            }
            .scrollContentBackground(.hidden)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .scrollPosition(id: $settingsScrollID, anchor: .top)
            .onChange(of: navigation.scrollToTopTrigger[.settings]) { _, _ in
                settingsScrollID = nil
                Task { @MainActor in withAnimation(.smooth(duration: 0.5)) { settingsScrollID = "settings-top" } }
            }
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // Nach dem Zurueckswipen von einer
        // Sub-View, die .deltiqSwipeBackEnabled() hat, bleibt
        // interactivePopGestureRecognizer.isEnabled == true auf der Root-View.
        // Der native iOS-Recognizer feuert dann beim naechsten Edge-Swipe und
        // startet eine Pop-Transition ohne Ziel — Navigation-Stack inkonsistent.
        // SwipeBackController.viewWillAppear setzt isEnabled=false jedes Mal,
        // wenn SettingsView sichtbar wird, auch nach einem Back-Swipe.
        .deltiqSwipeBackEnabled(false)
        .alert(
            Text("settings.reset.errorTitle", bundle: .module),
            isPresented: Binding(
                get: { resetErrorMessage != nil },
                set: { if !$0 { resetErrorMessage = nil } }
            )
        ) {
            Button("OK") { resetErrorMessage = nil }
        } message: {
            Text(resetErrorMessage ?? "")
        }
        .confirmationDialog(
            Text("settings.confirm.reset.title", bundle: .module),
            isPresented: $showingResetConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { await resetApp(removingFiles: false) }
            } label: {
                Text("settings.confirm.reset.action", bundle: .module)
            }
            Button(role: .destructive) {
                Task { await resetApp(removingFiles: true) }
            } label: {
                Text("settings.confirm.reset.actionWithFiles", bundle: .module)
            }
            Button(role: .cancel) {} label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            Text("settings.confirm.reset.message", bundle: .module)
        }
    }

    // MARK: Sections

    private var profileSection: some View {
        DeltiqSection(String(localized: "settings.section.profile_goals", bundle: .module).uppercased(with: .current)) {
            profileSectionContent
        }
    }

    @ViewBuilder
    private var profileSectionContent: some View {
        if let profile = profiles.first {
            NavigationLink {
                ProfileEditorView(profile: profile)
            } label: {
                DeltiqRow(
                    icon: "person.crop.circle",
                    label: profileHeadline(profile),
                    subtitle: profileSubtitle(profile),
                    showsChevron: true
                )
            }
        } else {
            DeltiqRow(
                label: String(localized: "settings.profile.missing", bundle: .module)
            )
        }
        NavigationLink {
            GearListView()
        } label: {
            DeltiqRow(
                icon: "shoe",
                label: String(localized: "settings.preferences.gear", bundle: .module),
                showsChevron: true,
                showsDivider: false
            )
        }
    }

    private func profileHeadline(_ profile: UserBodyProfile) -> String {
        let sex = String(localized: profile.profile == .male ? "sex.male" : "sex.female", bundle: .module)
        let years = String(format: String(localized: "settings.profile.years", bundle: .module), profile.ageYears)
        return "\(sex) • \(years)"
    }

    private func profileSubtitle(_ profile: UserBodyProfile) -> String {
        var parts = [formattedHeight(profile.heightCm)]
        if let goal = profile.goalWeightKg {
            parts.append(String(format: String(localized: "settings.profile.goal", bundle: .module), formattedWeight(goal)))
        }
        parts.append(environmentLabel(profile.environment))
        return parts.joined(separator: " • ")
    }

    private var groupNavigationSection: some View {
        Group {
            toolsSection
            libraryEquipmentSection
            nutritionPreferencesSection
            appExperienceSection
            dataConnectionsSection
            appTourSection
            helpInfoSection
        }
    }

    // main-navigation Plan, 2026-10-22, Task 3, Fix-Runde 1: CalculatorsView
    // zieht vom entfallenen Werkzeuge-Tab eine Ebene tief unter "Mehr" ein.
    // Anders als die anderen 4 Gruppen hier wertbasiert (`NavigationLink(value:)`
    // + `CalculatorsRoute`/`navigationDestination(for:)`, registriert in
    // RootView) statt view-basiert — dieselbe Route-Maschinerie, die der
    // Wassertracker-Deep-Link benutzt. Damit landet jeder Zustand auf diesem
    // Teilpfad zuverlaessig in `toolsPath`, und ein Reset+Append des
    // Deep-Links trifft garantiert exakt den WaterTracker, egal wie der User
    // vorher manuell navigiert hat — kein Mix aus wert- und view-basierten
    // Pushes mehr zwischen SettingsView und WaterTrackerView.
    private var toolsSection: some View {
        DeltiqSection(String(localized: "settings.group.tools", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: CalculatorsRoute.calculators) {
                DeltiqRow(
                    icon: "wrench.and.screwdriver",
                    label: String(localized: "settings.group.tools", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    private var libraryEquipmentSection: some View {
        DeltiqSection(String(localized: "settings.group.libraryEquipment", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: SettingsRoute.libraryEquipment) {
                DeltiqRow(
                    icon: "figure.strengthtraining.traditional",
                    label: String(localized: "settings.group.libraryEquipment", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    private var nutritionPreferencesSection: some View {
        DeltiqSection(String(localized: "settings.group.nutritionPreferences", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: SettingsRoute.nutritionPreferences) {
                DeltiqRow(
                    icon: "fork.knife.circle",
                    label: String(localized: "settings.group.nutritionPreferences", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    private var appExperienceSection: some View {
        DeltiqSection(String(localized: "settings.group.appExperience", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: SettingsRoute.appExperience) {
                DeltiqRow(
                    icon: "slider.horizontal.3",
                    label: String(localized: "settings.group.appExperience", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    private var appTourSection: some View {
        DeltiqSection(String(localized: "settings.group.appTour", bundle: .module).uppercased(with: .current)) {
            Button {
                navigation.tourStartsFromInvitation = false
                navigation.showingTour = true
            } label: {
                DeltiqRow(
                    icon: "sparkles",
                    label: String(localized: "settings.action.restartTour", bundle: .module),
                    showsChevron: false,
                    showsDivider: false
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var dataConnectionsSection: some View {
        DeltiqSection(String(localized: "settings.group.dataConnections", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: SettingsRoute.dataConnections) {
                DeltiqRow(
                    icon: "icloud",
                    label: String(localized: "settings.group.dataConnections", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    private var helpInfoSection: some View {
        DeltiqSection(String(localized: "settings.group.helpInfo", bundle: .module).uppercased(with: .current)) {
            NavigationLink(value: SettingsRoute.helpInfo) {
                DeltiqRow(
                    icon: "questionmark.circle",
                    label: String(localized: "settings.group.helpInfo", bundle: .module),
                    showsChevron: true,
                    showsDivider: false
                )
            }
        }
    }

    /// Abschnitt 1.6: Hinweistext unter einer Zeile, wie es bereits
    /// `DeltiqFormSection`s Footer-Slot vorsah — nur jetzt IN der Karte
    /// als letzte Zeile statt darunter. 12pt, sekundaerer Text, keine
    /// Trennlinie darueber.
    private var dangerZoneSection: some View {
        DeltiqSection(String(localized: "settings.section.danger_zone", bundle: .module).uppercased(with: .current)) {
            Button(role: .destructive) {
                showingResetConfirm = true
            } label: {
                Label {
                    Text("settings.action.reset", bundle: .module)
                } icon: {
                    Image(systemName: "trash")
                }
                .font(.system(size: 15))
                .foregroundStyle(Color.Deltiq.error)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            hintRow(String(localized: "settings.dangerZone.footer", bundle: .module))
        }
    }

    // MARK: Reset

    /// Wipes all SwiftData entities and our `@AppStorage` keys, then resets navigation
    /// so the app re-renders into Onboarding. Apple-Health-Daten bleiben unangetastet
    /// (sind Eigentum des Users in einer separaten Datenbank).
    ///
    /// **Settings-Epic Phase 5 (Befund RS-02):** vor jeder destruktiven
    /// Loeschung steht jetzt eine automatische Vorab-Sicherung — wie beim
    /// Replace-Import (`BackupListView.restore`/`DataImportView.runImport`,
    /// Grund `.preImport`, hier `.preReset`). Schlaegt sie fehl, wird NICHT
    /// trotzdem geloescht: `resetApp` kehrt dann VOR `isResetting = true` und
    /// vor jeder Mutation zurueck, zeigt stattdessen den Fehler. Die neue
    /// Generation landet in `Documents/Backups` — einem von der SwiftData-
    /// Loeschung voellig unabhaengigen Verzeichnis, kann vom nachfolgenden
    /// Reset also nicht mitgeloescht werden.
    ///
    /// **Crash-safe Reset-Pattern** (v0.1.17 DEL-017-Fix): Wir leeren ERST
    /// `navigation.workoutPath` und schicken den Tab auf Dashboard — das raeumt
    /// jede `@Bindable`-Referenz auf gleich zu loeschende Models aus dem
    /// SwiftUI-View-Tree. ERST DANACH stossen wir die Loeschungen via
    /// `DispatchQueue.main.async` an. Synchrones Delete + Save HIER wuerde
    /// SwiftUI mid-render mit halb-leerem Model-Graph konfrontieren und einen
    /// EXC_BREAKPOINT-Crash ausloesen, weil @Bindable/@Query-Subscriber auf
    /// gerade geloeschte UserBodyProfile-Refs zugreifen. Dieser Teil bleibt
    /// bewusst unveraendert (GCD, nicht Swift Concurrency) — er loest ein
    /// spezifisches Render-Timing-Problem, kein generisches Threading-Problem.
    ///
    /// **Per-instance statt batch-delete** (v0.1.13 DEL-006-Fix): SwiftData's
    /// bulk `delete(model:)` baut intern ein NSBatchDeleteRequest und umgeht
    /// die @Relationship-Cascade/Nullify-Regeln → "mandatory OTO nullify
    /// inverse"-Violations. Fetch + delete-each respektiert die Regeln.
    ///
    /// **Settings-Epic Phase 5 (Befund RS-03a):** die 10 Typen, deren
    /// Loeschumfang mit dem destruktiven Replace-Import identisch ist, kommen
    /// jetzt aus der gemeinsamen `UserDataWipe.deleteSharedUserData` (Core).
    /// `ExerciseTemplate` bleibt bewusst SEPARAT: Reset loescht ALLE Templates
    /// (System eingeschlossen) und reseedet sie danach, ein Replace-Import
    /// loescht nur Custom-Templates und laesst die System-Library unberuehrt
    /// — zwei tatsaechlich unterschiedliche Umfaenge, die nicht in eine
    /// gemeinsame Funktion gezwungen werden.
    ///
    /// Neue `@Model`-Typen MUESSEN nach `UserDataWipe` (falls der Reset-Umfang
    /// mit dem Replace-Import uebereinstimmt) oder hier direkt (falls nicht) —
    /// sonst "Geist"-Daten nach dem vermeintlichen Reset.
    private func resetApp(removingFiles: Bool) async {
        if removingFiles {
            // Auf dem Ersatz-Speicher traefe das die Sicherungen, aber nicht die
            // aktuellen Daten. Der andere Weg scheitert hier an der Sicherung.
            if case .fellBackAfterGroupStoreFailure = SharedStore.health {
                resetErrorMessage = String(localized: "backups.unhealthy.description", bundle: .module)
                return
            }
            // „Auch Sicherungen“: keine neue Vorab-Sicherung. Die Dateien
            // zuerst, damit ein Fehlschlag keinen halben Reset hinterlaesst.
            do {
                let files = FileManager.default
                try UserFileWipe.remove(
                    documents: files.urls(for: .documentDirectory, in: .userDomainMask)[0],
                    caches: files.urls(for: .cachesDirectory, in: .userDomainMask)[0],
                    applicationSupport: files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0],
                    removingOldStore: SharedStore.health == .ok
                )
            } catch {
                resetErrorMessage = String(
                    format: String(localized: "settings.reset.filesFailed", bundle: .module),
                    error.localizedDescription
                )
                return
            }
        } else {
            do {
                _ = try await BackupService.createBackupAsync(context: modelContext, reason: .preReset)
            } catch {
                resetErrorMessage = String(
                    format: String(localized: "settings.reset.backupFailed", bundle: .module),
                    error.localizedDescription
                )
                return
            }
        }

        // isResetting-Gate. Vorher konnten Views, die zwischen
        // dem Navigation-Reset und dem async-deferred Delete neu rendern,
        // auf SwiftData-Objekte zugreifen, die im naechsten Frame
        // verschwinden — Crash mit "Object was deleted from context"
        // / Dangling-Pointer. Der AppStorage-Flag wird VOR der Deletion
        // gesetzt; RootView checkt ihn und rendert eine ProgressView
        // statt MainTabView, sodass keine Views mehr @Query-Resultate
        // beruehren.
        isResetting = true

        // Ein laufender Zeitformat-Lauf (stilles Hintergrund-Audio + Live Activity)
        // hat danach keinen Player mehr, der ihn beendete - nach einem Tab-Wechsel
        // kam bei dessen Abbau auch kein `onDisappear` mehr. Hier explizit beenden.
        TimedWorkoutBackground.shared.endAll()
        restTimerActivity.endRestTimer(reason: .skipped)
        Task { await ReminderScheduler.cancelRestTimerEnd() }

        // 1) Navigation-State sofort zuruecksetzen — entfernt @Bindable-
        //    References auf gleich-zu-loeschende UserBodyProfile/Plan/Day.
        navigation.workoutPath = NavigationPath()
        navigation.toolsPath = NavigationPath()
        navigation.nutritionPath = NavigationPath()
        navigation.progressPath = NavigationPath()
        navigation.selectedTab = .dashboard

        // 2) AppStorage-Keys sofort wegwerfen (synchron OK, kein Model).
        //    DEL-219: `deload_until` und `lastDataExportAt` kommen dazu. Beide
        //    beschreiben DATEN-Zustand, nicht Praeferenzen — nach einem Wipe
        //    behaupten sie etwas, das es nicht mehr gibt: eine laufende
        //    Deload-Woche (Banner auf einem frischen Account) bzw. ein
        //    Backup, das nie existierte (unterdrueckt den Backup-Hinweis des
        //    Coaches). Echte Praeferenzen (Erscheinungsbild, Coaching-Ton,
        //    Erinnerungen, Chart-Zeitraeume) bleiben absichtlich stehen — der
        //    User loescht seine Daten, nicht seine Einstellungen.
        // Die beiden Absenz-Deload-Keys sind DATEN-Zustand (wann
        // wurde reduziert, bei welcher Luecke wurde abgelehnt) und gehoeren
        // damit hierher — nicht in die SettingsPortability-Whitelist. Nach
        // einem Wipe gibt es keine Trainings-Historie mehr, also auch keine
        // Absenz, auf die sie sich beziehen koennten.
        for key in ["deload_until", "lastDataExportAt",
                    AbsenceDeload.lastAppliedKey, AbsenceDeload.suppressedUntilGapKey, AbsenceDeload.suppressedAtKey,
                    AbsenceDeload.declaredPauseKey,
                    WorkoutPauseStore.defaultsKey, WorkoutPauseStore.seenMinutesKey,
                    // Nach dem Zuruecksetzen ist der Bestand leer: Der Health-Import darf alles wieder holen.
                    DeletedHealthWorkouts.defaultsKey,
                    AppTourStatus.initialInvitationHandledKey,
                    // Merker zum geloeschten Bestand (Review ES-16).
                    "pref_checkin_card_skip_until", "plateau_insight_last_shown_at",
                    "coaching_rotation_index", "pref_bar_type_by_exercise",
                    BackupService.lastAutoBackupKey, BackupService.lastAutoBackupErrorKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        // Die gemerkten KI-Texte zum Ernaehrungstag haben je einen eigenen Schluessel.
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("nut_insight_") {
            UserDefaults.standard.removeObject(forKey: key)
        }

        // 3) Die eigentlichen SwiftData-Loeschungen ans Ende des aktuellen
        //    Render-Cycles schicken. Erst wenn SwiftUI den Tab-Switch
        //    verarbeitet hat (und die alten Subscriber aufgeloest sind),
        //    fahren wir die Deletes durch und savnen — der RootView-@Query
        //    sieht dann das Empty-State und swappt sauber auf Onboarding.
        DispatchQueue.main.async {
            do {
                try UserDataWipe.deleteSharedUserData(in: self.modelContext)
                // ExerciseTemplate bleibt reset-spezifisch: ALLE Templates
                // (System eingeschlossen) weg, danach Neu-Seed unten — ein
                // Replace-Import loescht stattdessen nur Custom-Templates
                // (siehe `DataImportService.wipeAllUserData`).
                try UserDataWipe.deleteEach(of: ExerciseTemplate.self, in: self.modelContext)
                try self.modelContext.save()
            } catch {
                // Ab hier ist `isResetting` schon
                // true, RootView hat SettingsView also bereits durch
                // `resettingPlaceholder` ersetzt — ein hier gesetztes
                // @State wie vorher `self.resetErrorMessage` sieht niemand
                // mehr, die Fehlermeldung ging also bislang spurlos
                // verloren. Schlimmer: die oben gequeueten Deletes bleiben
                // im geteilten Context haengen, bis irgendein spaeterer,
                // voellig unabhaengiger save() sie mitspuelt — stiller
                // Totalverlust ohne jede Vorwarnung, nachdem der Nutzer
                // dachte, nichts sei passiert. Kein `context.rollback()`
                // (projektweite Regel, siehe PlansListView.deletePlans —
                // wuerde auch fremde unabhaengige Aenderungen zerstoeren).
                // Stattdessen bleibt `isResetting` bewusst auf true:
                // RootView zeigt weiter die blockierende Placeholder-
                // Ansicht (jetzt mit Fehlertext + Retry), bis der Save
                // tatsaechlich gelingt oder die App beendet wird (dann ist
                // nichts commitet, DEL-134-Recovery raeumt beim naechsten
                // Start sicher auf).
                self.resetSaveFailureMessage = error.localizedDescription
                return
            }
            // Die System-Uebungsbibliothek gehoert zum frischen Zustand:
            // RootView seedet sie nur beim App-START, ohne das blieben
            // Bibliothek und Uebungs-Picker bis zum naechsten Neustart
            // leer (auch im Onboarding direkt nach dem Reset). `try?`
            // mit Absicht: Das Zuruecksetzen selbst ist gelungen, und
            // scheitert nur das Speichern der Bibliothek, seedet
            // RootView.task sie beim naechsten Start nach.
            _ = LibrarySeeder.seedIfNeeded(in: self.modelContext)
            try? self.modelContext.save()
            HomeWidgets.reload()
            // Release-Gate nur auf dem Erfolgspfad. RootView
            // swappt dann automatisch zur OnboardingView (profiles.isEmpty
            // == true).
            self.isResetting = false
        }
    }

    // MARK: Formatters

    /// Always reads cm from DB; converts to inches when the user prefers imperial.
    private func formattedHeight(_ cm: Double) -> String {
        if weightUnitRaw == "lbs" {
            let inches = cm / 2.54
            return "\(inches.truncated(to: 1).formattedWeightInput()) in"
        }
        return "\(cm.formattedWeightInput()) cm"
    }

    private func formattedWeight(_ kg: Double) -> String {
        if weightUnitRaw == "lbs" {
            let lbs = WeightUnit.lbs.fromKg(kg)
            return "\(lbs.formattedWeightInput()) lbs"
        }
        return "\(kg.formattedWeightInput()) kg"
    }

    private func environmentLabel(_ env: EnvironmentType) -> String {
        String(localized: env.localizedName)
    }
}

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Mit Profil") {
    NavigationStack {
        SettingsView()
            // Werkzeuge-Zeile ist jetzt wertbasiert (Fix-Runde 1) — ohne diese
            // Registrierung wuerde der Tap im Preview ins Leere laufen.
            .navigationDestination(for: CalculatorsRoute.self) { route in
                switch route {
                case .calculators:
                    CalculatorsView()
                case .waterTracker:
                    WaterTrackerView()
                }
            }
    }
    .modelContainer(PreviewSeed.dashboardContainer)
    .environment(AppNavigation())
    .environment(HealthKitController())
}

@available(iOS 17.0, macOS 14.0, *)
#Preview("Ohne Profil") {
    NavigationStack {
        SettingsView()
            .navigationDestination(for: CalculatorsRoute.self) { route in
                switch route {
                case .calculators:
                    CalculatorsView()
                case .waterTracker:
                    WaterTrackerView()
                }
            }
    }
    .modelContainer(PreviewSeed.emptyContainer)
    .environment(AppNavigation())
    .environment(HealthKitController())
}
#endif
#endif
