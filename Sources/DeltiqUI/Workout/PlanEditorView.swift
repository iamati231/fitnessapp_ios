#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// Edits a single `TrainingPlan` — name, weeks, environment, isActive flag, plus the
/// list of `TrainingDay`s. Setting a plan to "active" unsets the flag on every other
/// plan so there's always at most one active plan at a time.
@available(iOS 17.0, macOS 14.0, *)
public struct PlanEditorView: View {

    @Bindable public var plan: TrainingPlan
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    // `editMode` ist auf macOS/watchOS unavailable (SwiftUI.EnvironmentValues.
    // editMode). Das Package deklariert macOS 14 als Mindestversion, damit
    // `swift test` auf dem macOS-CI-Runner baut - eine echte macOS-Deployment
    // dieser View gibt es nicht. Guard reicht daher als reiner Compile-Fix.
    #if os(iOS)
    @Environment(\.editMode) private var editMode
    #endif

    @Query private var allPlans: [TrainingPlan]

    /// Alle aktuell als `isActive == true` markierten Plaene. Wenn das
    /// genau {self} oder leer ist, syncen wir den Profile-Env still mit; sonst
    /// stellen wir dem User die Multi-Plan-Frage.
    @Query(filter: #Predicate<TrainingPlan> { $0.isActive == true })
    private var activePlans: [TrainingPlan]

    /// Source of Truth fuer den globalen Trainingsort. Ein Profil-
    /// Eintrag pro App-Install (Singleton-Convention). Wenn nil, ist der User
    /// noch im Onboarding und es gibt keinen globalen Env zu syncen — der
    /// Bottom-Up-Pfad bleibt dann lokal.
    @Query private var userProfiles: [UserBodyProfile]

    @State private var pendingEnvironmentSwap: PendingEnvironmentSwap?
    @State private var showingExerciseLibrary = false
    // DEL-049 — Restore-Prompt-State (Urlaubs-Modus zu Ende). Separat vom
    // adapt-State, weil das UI-Wording, die Buttons UND die ausgefuehrte
    // Aktion komplett andere sind.
    @State private var pendingEnvironmentRestore: PendingEnvironmentSwap?
    /// DEL-050 — Multi-Plan-Sync-Prompt-State. Nur gesetzt wenn der User
    /// mehrere aktive Plaene hat und EINEN davon umstellt.
    @State private var pendingGlobalSync: PendingEnvironmentSwap?
    @State private var swapResultToast: String?
    /// Jeder Toast-Aufruf erhoeht dies und merkt sich
    /// seinen eigenen Wert - der verzoegerte Clear darf `swapResultToast`
    /// nur loeschen, wenn seither kein neuerer Toast gesetzt wurde (sonst
    /// loescht ein aelterer Clear-Task eine juengere, noch aktive Meldung).
    @State private var swapResultToastGeneration = 0

    @State private var showingDiscardConfirm = false
    @State private var pendingDeleteDayOffsets: IndexSet?

    /// Deckt ALLE Felder dieses Formulars ab,
    /// inklusive `targetEnvironment` und `isActive` — "Verwerfen" muss die
    /// Formular-Aenderungen vollstaendig zuruecknehmen, kein Teil-Rollback.
    /// Die Tage-Liste bleibt aus demselben Grund wie in `DayEditorView`
    /// aussen vor (eigene sofort wirksame Aktionen ohne Save/Cancel-Konzept).
    @State private var snapshot: PlanMetaSnapshot

    /// Nur eine Wahl im eigenen Picker startet den Wechsel-Ablauf (Wert, den `.onChange` noch abzuarbeiten hat).
    /// Stellt "Abbrechen"/"Verwerfen" den Ort zurueck, oder stellt eine Unteransicht ihn um ("Plan umstellen" im
    /// Tag-Editor, Einstellungen), ist das keine neue Eingabe (Review PL1-15).
    @State private var pickedEnvironment: EnvironmentType?
    /// Profil-Ort vor dem stillen Angleichen an diesen Plan: vor dem letzten Wechsel ("Abbrechen") und vor dem ersten
    /// noch nicht uebernommenen ("Verwerfen"). Mit dem Ort kommt auch dessen Geraeteliste zurueck.
    @State private var profileLocationBeforeChange: EnvironmentType?
    @State private var profileLocationAtBaseline: EnvironmentType?

    /// Welche ANDEREN Plaene beim Oeffnen aktiv waren (uebernommene Vorlagen
    /// bleiben alle aktiv, Review PL1-08) — noetig, um einen
    /// `isActive`-Toggle sauber zurueckzurollen: `setActive(true)`
    /// deaktiviert global alle anderen Plaene, ein reines
    /// `plan.isActive = false` beim Verwerfen wuerde diese Plaene
    /// NICHT reaktivieren und den Store ohne jeden aktiven Plan zuruecklassen.
    /// Kann erst in `.onAppear` erfasst werden, nicht in `init` — `@Query
    /// allPlans` ist zum Init-Zeitpunkt noch nicht befuellt.
    @State private var otherActivePlanIDsAtOpen: Set<PersistentIdentifier> = []
    @State private var didCaptureOtherActivePlanBaseline = false

    /// `weekday` pro Tag-ID beim Oeffnen, NUR fuer
    /// die Reihenfolge-Erkennung. `plan.days` ist ein direkter Init-Parameter
    /// (kein `@Query`), deshalb hier in `init` erfassbar statt erst in
    /// `.onAppear`. Intersection-basiert: neu angelegte Tage haben keinen
    /// Eintrag (werden beim Verwerfen nicht angefasst - Anlegen/Loeschen
    /// bleiben bewusst sofort wirksame Aktionen, siehe `snapshot`-Doc), nur
    /// bereits beim Oeffnen vorhandene UND noch existierende Tage werden auf
    /// ihren urspruenglichen Wochentag zurueckgesetzt.
    @State private var dayWeekdayAtOpen: [PersistentIdentifier: Int]
    /// Wochentage beim Verlassen. Was sich bis zum Zurueckkommen geaendert hat, kam aus einer Unteransicht, die selbst
    /// speichert (Tag-Editor), und wird zur neuen Baseline (Review PL1-01).
    @State private var dayWeekdayAtLeave: [PersistentIdentifier: Int] = [:]
    /// Trainingsort beim Verlassen. Hat ihn eine Unteransicht umgestellt, ist das schon wirksam (Review PL1-15).
    @State private var environmentAtLeave: EnvironmentType?

    /// TestFlight-Crash (0.1.0/38, 2026-11-15): Navigation+Delete-Race —
    /// `navigationDestination(for: TrainingPlan.self)` (siehe
    /// `WorkoutRootView`) kann mit einem `plan` feuern, der zwischen Tap und
    /// Push bereits geloescht+gesaved wurde. JEDER Lesezugriff auf eine
    /// `@Attribute`/`@Relationship`-Property eines so invalidierten Models
    /// (z.B. `plan.targetEnvironment` in `PlanMetaSnapshot.capture`) crasht
    /// mit einem nicht per do/catch fangbaren SwiftData-Fatal-Error — exakt
    /// dieselbe Fehlerklasse wie die bereits dokumentierten Crashes in
    /// `PlansListView.deletePlans`. `modelContext` ist (anders als die
    /// Schema-Properties) sicher lesbar und wird von SwiftData beim Delete+
    /// Save synchron auf `nil` gesetzt — der etablierte, nicht-crashende
    /// Gueltigkeits-Check. Einmalig in `init` erfasst, damit `body` bei
    /// `false` ganz auf Plan-Lesezugriffe verzichtet (siehe dort).
    /// `internal` (nicht `private`) aus demselben Grund wie `dayOrderIsDirty`
    /// u.a. in dieser Datei — direkt pruefbar per `@testable import` ohne
    /// lebenden SwiftUI-Graph (siehe `Tests/DeltiqUITests`).
    ///
    /// War vorher ein `let`, einmalig in `init` erfasst — ein
    /// `plan`, der ZWISCHEN `init` und einem SPAETEREN `body`-Durchlauf
    /// geloescht wird, haette diese Pruefung nicht mehr erneut gesehen. Ein
    /// `body`-Rerun (z.B. durch `@Query allPlans`/`activePlans` oder jedes
    /// `@State` hier in der View) ruft NICHT erneut `init` auf — SwiftUI
    /// haelt die Property-Wrapper-Storage ueber die View-Identitaet hinweg
    /// und wertet nur `body` neu aus (anders als eine echte Neukonstruktion
    /// durch den Elternteil, z.B. `NavigationStack.navigationDestination`,
    /// die `init` tatsaechlich erneut durchlaeuft). Jetzt eine computed
    /// Property statt eines einmalig gecachten Werts: jeder `body`-Zugriff
    /// liest `plan.modelContext` frisch, deckt also auch eine Loeschung
    /// zwischen zwei `body`-Durchlaeufen derselben View-Instanz ab.
    ///
    /// CI-Fund (Apple-Runner, nach der obigen Korrektur): `init` darf diese
    /// computed Property NICHT lesen, bevor ALLE gespeicherten Properties
    /// (hier `_snapshot`/`_dayWeekdayAtOpen`) gesetzt sind - Swifts Definite-
    /// Initialization verbietet jeden `self`-Zugriff (auch ueber eine
    /// computed Property) davor ("variable 'self.snapshot' used before
    /// being initialized"). `init` prueft deshalb `plan.modelContext` direkt
    /// ueber eine lokale Konstante statt ueber `isPlanStillValid`.
    internal var isPlanStillValid: Bool { plan.modelContext != nil }

    public init(plan: TrainingPlan) {
        self.plan = plan
        let isValid = plan.modelContext != nil
        guard isValid else {
            _snapshot = State(initialValue: PlanMetaSnapshot(
                customName: nil, weeks: 1, progressionTargetRIROverride: nil,
                targetEnvironment: .gym, isActive: false, activatedAt: nil
            ))
            _dayWeekdayAtOpen = State(initialValue: [:])
            return
        }
        _snapshot = State(initialValue: PlanMetaSnapshot.capture(from: plan))
        _dayWeekdayAtOpen = State(initialValue: Dictionary(
            uniqueKeysWithValues: plan.days.map { ($0.persistentModelID, $0.weekday) }
        ))
    }

    public var body: some View {
        if isPlanStillValid {
            validBody
        } else {
            // Kein Plan-Lesezugriff hier (siehe `isPlanStillValid`-Doc) — die
            // View schliesst sich selbst, der User landet wieder auf der Liste.
            Color.clear.onAppear { dismiss() }
        }
    }

    @ViewBuilder
    private var validBody: some View {
        // Signature-Geruest: eigene Kopfzone statt navigationTitle/Toolbar.
        // `List` bleibt Container (DEL-095: .onMove/.onDelete fuer die
        // Tage-Reihenfolge brauchen sie) - alle drei Sektionen bleiben
        // deshalb in EINER List statt metaSection/settingsSection auf eine
        // separate ScrollView auszulagern (gleiches Prinzip wie
        // DashboardSettingsView).
        VStack(spacing: 0) {
            DeltiqHeader(
                eyebrow: String(localized: "tab.plan", bundle: .module).uppercased(with: .current),
                title: plan.name.isEmpty ? String(localized: "tab.plan", bundle: .module) : plan.displayName,
                onBack: { isDirty ? (showingDiscardConfirm = true) : dismiss() },
                actions: headerActions
            )

            List {
                metaSection
                equipmentGapSection
                daysSection
                settingsSection
            }
            .scrollContentBackground(.hidden)
        }
        .background(Color.Deltiq.background.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .navigationBarBackButtonHidden(true)
        // .navigationBarBackButtonHidden(true) nimmt auf iOS die
        // Swipe-Back-Geste als Nebenwirkung mit runter - siehe
        // deltiqSwipeBackEnabled()-Dokumentation in Theme.swift.
        // Bei Aenderungen bleibt die Geste
        // bewusst AUS — ein ungesicherter Verlassen-Weg wuerde am Discard-
        // Dialog vorbei. Ohne Aenderungen funktioniert sie weiter normal.
        .deltiqSwipeBackEnabled(!isDirty)
        .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
            revertToSnapshot()
        }
        .onDisappear {
            dayWeekdayAtLeave = currentWeekdays
            environmentAtLeave = isPlanStillValid ? plan.targetEnvironment : nil
        }
        .onAppear {
            if let left = environmentAtLeave, left != plan.targetEnvironment {
                rebaselineTargetEnvironment()
            }
            environmentAtLeave = nil
            dayWeekdayAtOpen = DiscardBaseline.absorbing(dayWeekdayAtOpen, left: dayWeekdayAtLeave, now: currentWeekdays)
            guard !didCaptureOtherActivePlanBaseline else { return }
            didCaptureOtherActivePlanBaseline = true
            otherActivePlanIDsAtOpen = Set(allPlans
                .filter { $0.isActive && $0.persistentModelID != plan.persistentModelID }
                .map(\.persistentModelID))
        }
        // DEL-022 + DEL-031 + DEL-049 + DEL-050 — Trainingsort-Wechsel feuert
        // einen mehrstufigen Flow:
        //
        //   * SCHRITT A: je nach Anzahl anderer
        //     aktiver Plaene entweder still den Profile-Env synchronisieren
        //     ODER den User mit dem Multi-Plan-Sync-Dialog fragen, ob alle
        //     anderen Plaene mit umgestellt werden sollen. Nur wenn der User
        //     "Nur fuer diesen Plan" waehlt, bleibt der globale Wert wie er
        //     war.
        //
        //   * SCHRITT B: Frage nach den
        //     Uebungen DIESES Plans. Restore wenn archivierte Originale im
        //     neuen Env wieder passen, sonst klassischer Adapt-Prompt. Wird
        //     vom Schritt-A-Flow direkt im Anschluss aufgerufen.
        //
        // Leerer Plan (keine aktiven Uebungen) skipped Schritt B, aber
        // Schritt A laeuft trotzdem — Metadaten-Sync ist auch ohne Uebungen
        // relevant (User koennte spaeter welche hinzufuegen wollen).
        .onChange(of: plan.targetEnvironment) { oldValue, newValue in
            guard pickedEnvironment == newValue else { return }
            pickedEnvironment = nil
            guard oldValue != newValue else { return }
            profileLocationBeforeChange = nil
            let pending = PendingEnvironmentSwap(oldEnv: oldValue, newEnv: newValue)

            // SCHRITT A — DEL-050.
            // `otherActivePlans` = aktive Plaene OHNE den Plan, den wir gerade
            // editieren. Wenn leer, sind wir entweder der einzige aktive Plan
            // oder gar keiner ist aktiv → silent sync.
            let others = otherActivePlans
            if others.isEmpty {
                if let profile = userProfiles.first {
                    profileLocationBeforeChange = profile.environment
                    profileLocationAtBaseline = profileLocationAtBaseline ?? profile.environment
                    profile.switchTrainingLocation(to: newValue)
                }
                continueWithAdaptOrRestorePrompt(pending)
            } else {
                pendingGlobalSync = pending
            }
        }
        .confirmationDialog(
            Text("planEditor.globalSync.title", bundle: .module),
            isPresented: Binding(
                get: { pendingGlobalSync != nil },
                set: { if !$0 { pendingGlobalSync = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingGlobalSync
        ) { swap in
            Button {
                continueWithAdaptOrRestorePrompt(PendingEnvironmentSwap(
                    oldEnv: swap.oldEnv, newEnv: swap.newEnv, appliesToAllPlans: true))
                pendingGlobalSync = nil
            } label: {
                Text("planEditor.globalSync.allPlans", bundle: .module)
            }
            Button {
                continueWithAdaptOrRestorePrompt(swap)
                pendingGlobalSync = nil
            } label: {
                Text("planEditor.globalSync.thisOnly", bundle: .module)
            }
            Button(role: .cancel) {
                revertTargetEnvironment(to: swap.oldEnv)
                pendingGlobalSync = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { swap in
            Text(String(format: String(localized: "planEditor.globalSync.message", bundle: .module), environmentLabel(swap.newEnv)))
        }
        .confirmationDialog(
            Text("profile.envSwap.title", bundle: .module),
            isPresented: Binding(
                get: { pendingEnvironmentSwap != nil },
                set: { if !$0 { pendingEnvironmentSwap = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingEnvironmentSwap
        ) { swap in
            Button {
                confirmEnvironmentChange(swap) { performEnvironmentSwap(to: $0) }
                pendingEnvironmentSwap = nil
            } label: {
                Text("planEditor.envSwap.adapt", bundle: .module)
            }
            Button {
                confirmEnvironmentChange(swap)
                pendingEnvironmentSwap = nil
            } label: {
                Text("planEditor.envSwap.justEnv", bundle: .module)
            }
            Button(role: .cancel) {
                revertTargetEnvironment(to: swap.oldEnv)
                pendingEnvironmentSwap = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { swap in
            Text("planEditor.envSwap.message", bundle: .module)
        }
        .confirmationDialog(
            Text("profile.envRestore.title", bundle: .module),
            isPresented: Binding(
                get: { pendingEnvironmentRestore != nil },
                set: { if !$0 { pendingEnvironmentRestore = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingEnvironmentRestore
        ) { swap in
            Button {
                confirmEnvironmentChange(swap) { performEnvironmentRestore(to: $0) }
                pendingEnvironmentRestore = nil
            } label: {
                Text("profile.envRestore.confirm", bundle: .module)
            }
            Button {
                confirmEnvironmentChange(swap) { performEnvironmentSwap(to: $0) }
                pendingEnvironmentRestore = nil
            } label: {
                Text("profile.envRestore.adjustNew", bundle: .module)
            }
            Button(role: .cancel) {
                revertTargetEnvironment(to: swap.oldEnv)
                pendingEnvironmentRestore = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { swap in
            Text("planEditor.envRestore.message", bundle: .module)
        }
        .confirmationDialog(
            Text("day.delete.confirm.title", bundle: .module),
            isPresented: Binding(
                get: { pendingDeleteDayOffsets != nil },
                set: { if !$0 { pendingDeleteDayOffsets = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                if let offsets = pendingDeleteDayOffsets { deleteDays(at: offsets) }
                pendingDeleteDayOffsets = nil
            } label: {
                Text("common.delete", bundle: .module)
            }
            Button(role: .cancel) { pendingDeleteDayOffsets = nil } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            Text("day.delete.confirm.message", bundle: .module)
        }
        .overlay(alignment: .bottom) {
            if let msg = swapResultToast {
                Label(msg, systemImage: "checkmark.seal.fill")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(isPresented: $showingExerciseLibrary) {
            NavigationStack {
                ExerciseLibraryView()
            }
        }
    }

    /// Bundle der zwei Environments fuer den ConfirmationDialog. Equatable
    /// damit der Dialog korrekt presenting-binden kann.
    private struct PendingEnvironmentSwap: Equatable {
        let oldEnv: EnvironmentType
        let newEnv: EnvironmentType
        /// "Fuer alle anpassen" gewaehlt: Profil und andere Plaene folgen mit der letzten Bestaetigung.
        var appliesToAllPlans = false
    }

    // MARK: - DEL-050 Bottom-Up Sync helpers

    /// Aktive Plaene ohne den, den wir gerade editieren. Wenn leer →
    /// silent-sync zum Profile-Env; sonst Multi-Plan-Frage.
    private var otherActivePlans: [TrainingPlan] {
        activePlans.filter { $0.persistentModelID != plan.persistentModelID }
    }

    /// Stage 2 vom DEL-050-Flow: Nachdem der globale Sync-Pfad entschieden
    /// wurde (silent oder via Dialog), entscheidet diese Methode zwischen
    /// dem DEL-049-Restore- und dem DEL-022-Adapt-Prompt fuer DIESEN Plan.
    /// Ein leerer Plan skippt den Adapt-Prompt, nicht den Restore-Prompt:
    /// seine Uebungen koennen alle ausgeblendet sein.
    private func continueWithAdaptOrRestorePrompt(_ swap: PendingEnvironmentSwap) {
        if PlanEnvironmentMigrator.hasRestorableOriginals(
            plan: plan, forEnvironment: swap.newEnv
        ) {
            pendingEnvironmentRestore = swap
        } else if plan.days.contains(where: { !$0.activeExercises.isEmpty }) {
            pendingEnvironmentSwap = swap
        } else {
            confirmEnvironmentChange(swap)
        }
    }

    /// Letzte Bestaetigung eines Ortswechsels. Erst hier ziehen bei "Fuer alle anpassen" Profil und andere Plaene mit,
    /// damit "Abbrechen" im Folgedialog nichts zuruecklaesst (Review PL1-12); was umgebaut wurde, wird gleich
    /// gespeichert (Review PL1-11). Ohne beides bleibt der Ortswechsel eine verwerfbare Eingabe.
    private func confirmEnvironmentChange(
        _ swap: PendingEnvironmentSwap, adjustingThisPlan adjust: ((EnvironmentType) -> String)? = nil
    ) {
        let synced = swap.appliesToAllPlans ? applyGlobalSync(newEnv: swap.newEnv) : nil
        let own = adjust?(swap.newEnv)
        guard swap.appliesToAllPlans || own != nil else { return }
        do {
            try modelContext.save()
        } catch {
            showTransientToast(String(localized: "planEditor.save.failed", bundle: .module))
            return
        }
        let message = [synced, own].compactMap { $0 }.joined(separator: " · ")
        if !message.isEmpty { showTransientToast(message) }
    }

    /// "Cancel" in den drei Umgebungswechsel-Dialogen oben. Die Rueckschreibung
    /// ist keine Wahl im Picker und startet den Ablauf deshalb nicht erneut
    /// (frueher ein Adapt<->Restore-Dialog-Ping-Pong, aus dem "Cancel" nicht
    /// herausfuehrte; docs/DELTIQ_DEVICE_ACCEPTANCE.md, D06).
    internal func revertTargetEnvironment(to oldEnv: EnvironmentType) {
        plan.targetEnvironment = oldEnv
        if let previous = profileLocationBeforeChange {
            userProfiles.first?.switchTrainingLocation(to: previous)
        }
    }

    /// User hat "Fuer alle anpassen" gewaehlt → globaler Trainingsort UND
    /// alle anderen aktiven Plaene werden synchron mitgezogen. Der Migrator
    /// laeuft auf den anderen Plaenen direkt durch (wiederherstellen, wo das
    /// geht, sonst anpassen), damit der Ex-Bestand auch dort konsistent wird.
    /// Liefert die Meldung dazu, `nil` ohne andere Plaene.
    private func applyGlobalSync(newEnv: EnvironmentType) -> String? {
        if let profile = userProfiles.first {
            profile.switchTrainingLocation(to: newEnv)
            // Ausdruecklich fuer alle gewaehlt: "Verwerfen" nimmt den Profil-Ort nicht mehr zurueck.
            profileLocationAtBaseline = nil
        }
        let others = otherActivePlans
        // Review PL1-17: ein Plan mit offenem Training behaelt seine Uebungen.
        let idle = others.filter { !$0.hasOpenSession }
        var parts: [String] = []
        if !idle.isEmpty {
            let outcome = PlanEnvironmentMigrator.restoreOrMigrateAll(
                plans: idle,
                toEnvironment: newEnv,
                modelContext: modelContext
            )
            // Aggregat-Ergebnis der OTHERS (ohne diesen Plan, der seine eigenen Counts hat).
            parts.append(String(format: String(localized: "planEditor.sync.plansCount", bundle: .module), outcome.plansTouched))
            if outcome.result.restored > 0 { parts.append(String(format: String(localized: "planEditor.result.restored", bundle: .module), outcome.result.restored)) }
            if outcome.result.swapped > 0 { parts.append(String(format: String(localized: "planEditor.result.swapped", bundle: .module), outcome.result.swapped)) }
            if outcome.result.kept > 0 { parts.append(String(format: String(localized: "planEditor.result.noAlternative", bundle: .module), outcome.result.kept)) }
        }
        if idle.count < others.count {
            parts.append(String(localized: "planEditor.sync.skippedRunningWorkout", bundle: .module))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - README 2.20 "Plan bauen": neu rechnen

    /// Rechnet den am Plan gespeicherten `generatorInput` neu (siehe
    /// `PlanGeneratorInstantiator.recalculate`) und meldet per Toast, wie
    /// viele Tage tatsaechlich ueberschrieben wurden - alle vom User seither
    /// bearbeiteten Tage bleiben unangetastet stehen.
    /// Phase-2-Spezifikation, Punkt 10: uebergibt denselben
    /// frisch aufgeloesten `equipmentPlanningContext` wie die Luecken-Warnung
    /// oben (`equipmentGapSection`), damit seither geaendertes Equipment auch
    /// tatsaechlich in die Neuberechnung einfliesst statt nur angezeigt zu werden.
    /// Identisches
    /// manuelles `.one`/`.other`-Muster wie `PlansListView.pluralizedCount`/
    /// `WorkoutSummaryView.formatBreakdownFooter` — bewusst NICHT xcstrings
    /// `variations.plural`, an denen Xcode 26.4.1s `GenerateStringSymbols`
    /// sich nachweislich verschluckt (DEL-121 Build-Saga, siehe dortige
    /// Kommentare). Lokal dupliziert statt geteilt, gleiche Begruendung wie
    /// dort: ein gemeinsamer Helper fuer so wenige Aufrufstellen lohnt
    /// keinen dritten Ort.
    private func pluralizedRecalculateToast(_ baseKey: String, count: Int) -> String {
        let suffix = count == 1 ? "one" : "other"
        let key = String.LocalizationValue(stringLiteral: "\(baseKey).\(suffix)")
        let raw = String(localized: key, bundle: .module)
        return raw.replacingOccurrences(of: "%lld", with: "\(count)")
    }

    private func recalculateFromGenerator() {
        // `recalculate` wirft jetzt,
        // wenn die Session-Sicherheitspruefung selbst fehlschlaegt (keine
        // Mutation in diesem Fall) — und meldet separat, wie viele Tage
        // wegen bestehender Trainingshistorie bewusst uebersprungen wurden
        // (konservativ, bis es eine Inhalts-/Versionsabsicherung dafuer
        // gibt), statt das in der Gesamtzahl verschwinden zu lassen.
        let message: String
        do {
            // Audit A4: auch der aktuelle Start-Check und Erfahrungs-Track fliessen ein (`nil` = unveraendert).
            let summary = try PlanGeneratorInstantiator.recalculate(
                plan, in: modelContext, equipmentProfile: statedEquipmentProfile,
                baselineBands: userProfiles.first?.baselineAssessment.map { BaselineAssessmentEvaluator.evaluate($0) },
                baselineSafetyStatus: userProfiles.first?.baselineAssessment?.safetyStatus,
                experienceTrack: userProfiles.first?.experienceTrack
            )
            // Unabhaengiges Review PR #309 ("Equipment-Wechsel bei Recalculate", Issue #308):
            // dritter, unabhaengiger Baustein fuer `skippedDueToUnresolvableEquipmentCount` -
            // ein zurueckgegebener, aber nirgends angezeigter Zaehler waere kein "sichtbarer
            // Konflikt" im Sinne der Vorgabe. Teile statt eines Tupel-Switches (der fuer drei
            // Dimensionen auf 8 Faelle waechst), produziert fuer alle vier bisherigen
            // (rewritten, skipped)-Kombinationen exakt denselben Text wie vorher.
            if summary.rewrittenCount == 0 && summary.skippedDueToHistoryCount == 0
                && summary.skippedDueToUnresolvableEquipmentCount == 0 {
                message = String(localized: "planEditor.recalculate.toast.none", bundle: .module)
            } else {
                var parts: [String] = []
                if summary.rewrittenCount > 0 {
                    parts.append(pluralizedRecalculateToast("planEditor.recalculate.toast.rewritten", count: summary.rewrittenCount))
                }
                if summary.skippedDueToHistoryCount > 0 {
                    parts.append(pluralizedRecalculateToast("planEditor.recalculate.toast.skipped", count: summary.skippedDueToHistoryCount))
                }
                if summary.skippedDueToUnresolvableEquipmentCount > 0 {
                    parts.append(pluralizedRecalculateToast(
                        "planEditor.recalculate.toast.unresolvableEquipment",
                        count: summary.skippedDueToUnresolvableEquipmentCount
                    ))
                }
                message = parts.joined(separator: ", ")
            }
        } catch {
            // Fail-safe (Punkt 1): kein Tag wurde angefasst — verstaendlicher
            // Fehlerzustand statt eines stillen No-Ops oder einer falschen
            // Erfolgsmeldung.
            message = String(localized: "planEditor.recalculate.toast.failed", bundle: .module)
        }
        showTransientToast(message)
    }

    private func environmentLabel(_ env: EnvironmentType) -> String {
        String(localized: env.localizedName)
    }

    /// Rollt ALLE Formular-Felder vollstaendig
    /// zurueck, inklusive `targetEnvironment` (ohne Migrations-Dialog, siehe
    /// `pickedEnvironment`), `isActive`
    /// und (Korrektur V1) die Tage-Reihenfolge. Bereits separat bestaetigte
    /// Migrationen (Adapt/Restore ueber die eigenen Dialoge oben) sind davon
    /// NICHT betroffen — die haben sich per `rebaselineTargetEnvironment()`
    /// schon als neue Baseline festgeschrieben, bevor dieser Pfad ueberhaupt
    /// erreichbar ist (siehe dort).
    private func revertToSnapshot() {
        snapshot.apply(to: plan)
        revertDayOrder(usingSnapshot: dayWeekdayAtOpen)
        // `setActive(true)` schaltet alle anderen Plaene ab: die beim Oeffnen
        // aktiven werden wieder aktiv (ein nie angefasster bleibt es ohnehin).
        for other in plansToReactivateOnDiscard(otherActivePlanIDsAtOpen: otherActivePlanIDsAtOpen, amongCandidates: allPlans) {
            other.isActive = true
        }
        if let previous = profileLocationAtBaseline {
            userProfiles.first?.switchTrainingLocation(to: previous)
        }
        // Audit-Fix Modul 21 (Nachtrag): ohne dies kann ein zwischenzeitlicher
        // impliziter Autosave (siehe saveAndDismiss()-Doku) den eigentlich zu
        // verwerfenden Zwischenstand schon persistiert haben - der Rueckbau
        // hier muss also ebenso explizit gespeichert werden.
        do {
            try modelContext.save()
        } catch {
            showTransientToast(String(localized: "planEditor.save.failed", bundle: .module))
        }
        dismiss()
    }

    private var currentWeekdays: [PersistentIdentifier: Int] {
        guard isPlanStillValid else { return [:] }
        return Dictionary(uniqueKeysWithValues: plan.days.map { ($0.persistentModelID, $0.weekday) })
    }

    /// Reine Rueckschreib-Logik mit explizitem
    /// `weekdayAtOpen`-Parameter statt direktem `@State`-Zugriff — testbar
    /// ohne lebende SwiftUI-Umgebung (siehe Tests/DeltiqUITests).
    internal func revertDayOrder(usingSnapshot weekdayAtOpen: [PersistentIdentifier: Int]) {
        for day in plan.days {
            if let original = weekdayAtOpen[day.persistentModelID] {
                day.weekday = original
            }
        }
        // Review PL1-06: neu angelegte Tage bleiben, weichen aber von belegten Wochentagen aus.
        let added = plan.days
            .filter { weekdayAtOpen[$0.persistentModelID] == nil }
            .sorted { PlanNavigator.europeanWeekdayOrder($0.weekday) < PlanNavigator.europeanWeekdayOrder($1.weekday) }
        let moves = WeekdaySlots.relocated(
            added: added.map { (id: $0.persistentModelID, weekday: $0.weekday) },
            keeping: Set(plan.days.filter { weekdayAtOpen[$0.persistentModelID] != nil }.map(\.weekday))
        )
        for day in added {
            if let weekday = moves[day.persistentModelID] { day.weekday = weekday }
        }
    }

    /// Macht NUR `targetEnvironment` zur neuen
    /// Baseline — nicht den kompletten Snapshot. Aufgerufen direkt nachdem
    /// eine der eigenen, bereits explizit bestaetigten Umgebungs-Migrationen
    /// (Adapt/Restore) tatsaechlich gelaufen ist: dieses eine Feld (plus die
    /// migrierten Uebungen, die ohnehin ausserhalb von `snapshot` liegen)
    /// ist dann kein "ausstehender, per Verwerfen rueckrollbarer
    /// Formular-Edit" mehr. Ein volles Re-Capture wuerde hier faelschlich
    /// JEDE andere zu diesem Zeitpunkt noch offene Formular-Aenderung (z.B.
    /// `customName`) mit bestaetigen, obwohl der User die nie separat
    /// freigegeben hat — genau das "Ein vollstaendiges rebaselineSnapshot()
    /// darf nicht unbeabsichtigt andere offene Aenderungen mitbestaetigen"
    /// aus der Korrektur-Vorgabe. Ein reiner Picker-Wechsel ohne Migration
    /// (leerer Plan, oder "justEnv" ohne Anpassung) bleibt bewusst normal
    /// ueber `snapshot`/`isDirty` revertierbar — dort ist nichts inkonsistent
    /// zurueckzulassen.
    private func rebaselineTargetEnvironment() {
        snapshot.targetEnvironment = plan.targetEnvironment
        profileLocationAtBaseline = nil
    }

    /// Plaene sind jetzt IMMER editierbar. `plan.isTemplate` bleibt
    /// im Model fuer eventuelle zukuenftige Read-Only-Surface (z.B. App-Store-
    /// Curated-Showcase-Plaene), aktuell aber durchgehend false nach
    /// ProgramInstantiator. Diese Property ist daher legacy-stub, gibt
    /// immer `false` zurueck. DayEditor + ExerciseEditor referenzieren sie
    /// noch und werden in einer Aufraeumwelle entfernt.
    private var isReadOnly: Bool {
        false
    }

    /// Vergleich gegen `PlanMetaSnapshot`
    /// vom Oeffnen des Sheets — siehe dessen Scope-Begruendung oben. Plus
    /// (Korrektur V1/V3) die beiden Faelle, die ein reiner Feld-Vergleich
    /// nicht sieht: Tage-Reihenfolge und ein nur zwischenzeitlich
    /// umgeschalteter anderer aktiver Plan.
    private var isDirty: Bool {
        snapshot != PlanMetaSnapshot.capture(from: plan) || isDayOrderDirty || isOtherActivePlanStateDirty
    }

    /// True, wenn mindestens ein beim Oeffnen
    /// vorhandener Tag seitdem einen anderen Wochentag bekommen hat
    /// (Drag&Drop-Reorder, siehe `moveDays`). Neue/geloeschte Tage zaehlen
    /// bewusst nicht mit (siehe `dayWeekdayAtOpen`-Doc). Live-Property reicht
    /// nur `dayWeekdayAtOpen` durch — die eigentliche Pruefung steckt in der
    /// `internal` Funktion darunter, die ohne `@State`-Zugriff direkt testbar
    /// ist (siehe Tests/DeltiqUITests).
    private var isDayOrderDirty: Bool {
        dayOrderIsDirty(comparedTo: dayWeekdayAtOpen)
    }

    /// Reine Pruef-Logik mit explizitem
    /// `weekdayAtOpen`-Parameter statt direktem `@State`-Zugriff — testbar
    /// ohne lebende SwiftUI-Umgebung. Bewusst NICHT `isDayOrderDirty`
    /// genannt (anderer Name als die Property direkt darueber), um jede
    /// Zweideutigkeit zwischen Property- und Funktionsreferenz zu vermeiden.
    internal func dayOrderIsDirty(comparedTo weekdayAtOpen: [PersistentIdentifier: Int]) -> Bool {
        plan.days.contains { day in
            guard let original = weekdayAtOpen[day.persistentModelID] else { return false }
            return original != day.weekday
        }
    }

    /// Faengt eine An-Aus-Toggle-Sequenz ab, die
    /// ein reiner `snapshot.isActive`-Vergleich nicht sieht. Beispiel: Plan A
    /// ist beim Oeffnen aktiv, User schaltet diesen Plan an (verdraengt A) und
    /// wieder aus — `plan.isActive` ist danach wieder `false`, identisch zur
    /// Baseline, obwohl A jetzt faelschlich inaktiv geblieben ist.
    private var isOtherActivePlanStateDirty: Bool {
        otherActivePlanStateIsDirty(otherActivePlanIDsAtOpen: otherActivePlanIDsAtOpen, amongCandidates: allPlans)
    }

    /// Reine Entscheidungslogik, direkt testbar (explizite Parameter statt
    /// `@State`/`@Query`): dirty, sobald ein beim Oeffnen aktiver anderer Plan
    /// jetzt inaktiv ist.
    internal func otherActivePlanStateIsDirty(
        otherActivePlanIDsAtOpen: Set<PersistentIdentifier>,
        amongCandidates candidates: [TrainingPlan]
    ) -> Bool {
        plansToReactivateOnDiscard(otherActivePlanIDsAtOpen: otherActivePlanIDsAtOpen, amongCandidates: candidates)
            .contains { !$0.isActive }
    }

    /// Reine Entscheidungslogik fuer "welche anderen Plaene muessen beim
    /// Verwerfen wieder aktiv sein". Nicht mehr auffindbare fehlen.
    internal func plansToReactivateOnDiscard(
        otherActivePlanIDsAtOpen: Set<PersistentIdentifier>,
        amongCandidates candidates: [TrainingPlan]
    ) -> [TrainingPlan] {
        candidates.filter { otherActivePlanIDsAtOpen.contains($0.persistentModelID) }
    }

    /// Der Save-Checkmark muss immer ganz rechts
    /// erreichbar sein — darf weder durch den 2-Action-Cap verdraengt
    /// werden noch (waehrend des Reorder-Modus) Icon/Position mit einem
    /// "Reorder fertig"-Haekchen teilen. "Neu rechnen" (README 2.20) UND
    /// der Tage-Reorder-Toggle wandern deshalb BEIDE in EIN
    /// Ellipsis-Menu — `saveAction` ist dadurch immer genau 1 der
    /// hoechstens 2 Actions und immer die LETZTE (am weitesten rechts,
    /// `ForEach(actions)` rendert in Array-Reihenfolge, siehe Theme.swift).
    private var headerActions: [DeltiqHeaderAction] {
        let menuAction = planMenuAction
        return menuAction != nil ? [menuAction!, saveAction] : [saveAction]
    }

    /// Ellipsis-Menu: "Neu rechnen" (nur fuer Plaene mit `generatorInput`),
    /// Reorder-Start/-Ende (nur iOS, nur wenn nicht readOnly und Tage
    /// vorhanden), plus (UI-Ticket "Mehr-Informationsarchitektur") immer
    /// "Uebungsbibliothek" — anders als die ersten beiden kein bedingter
    /// Eintrag, deshalb zeigt der Header ab jetzt IMMER dieses Menu (nicht
    /// mehr `nil`, wenn weder Neu-rechnen noch Reorder zutrifft).
    private var planMenuAction: DeltiqHeaderAction? {
        // Audit A8: auch bei nicht mehr lesbarer Vorgabe zeigen - `recalculate` meldet dann den Fehler
        // sichtbar, statt dass der Menuepunkt spurlos fehlt.
        let showsRecalculate = plan.generatorInputRaw != nil
        #if os(iOS)
        let isEditing = editMode?.wrappedValue.isEditing == true
        let showsReorder = !isReadOnly && !plan.days.isEmpty
        #else
        let isEditing = false
        let showsReorder = false
        #endif
        return DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
            if showsRecalculate {
                Button {
                    recalculateFromGenerator()
                } label: {
                    Label {
                        Text("planEditor.recalculate.action", bundle: .module)
                    } icon: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
            }
            #if os(iOS)
            if showsReorder {
                Button {
                    withAnimation {
                        editMode?.wrappedValue = isEditing ? .inactive : .active
                    }
                } label: {
                    Label {
                        Text(isEditing
                             ? "editor.reorder.done"
                             : "editor.reorder.start",
                             bundle: .module)
                    } icon: {
                        Image(systemName: isEditing ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
            }
            #endif
            Button {
                showingExerciseLibrary = true
            } label: {
                Label {
                    Text("planBuilder.exerciseLibrary.action", bundle: .module)
                } icon: {
                    Image(systemName: "books.vertical")
                }
            }
        })
    }

    private var saveAction: DeltiqHeaderAction {
        DeltiqHeaderAction(
            systemImage: "checkmark",
            accessibilityLabel: String(localized: "common.done", bundle: .module)
        ) {
            saveAndDismiss()
        }
    }

    /// Bugfix (Plan-Editor-Persistenzbug, derselbe Musterfehler wie beim
    /// Day-Editor, siehe `DayEditorView.saveAndDismiss()`): `plan` ist
    /// `@Bindable` und wurde von allen Formular-Feldern (Wochen-Stepper,
    /// Trainingsort-Picker, Name-Feld, Active-Toggle, Progressions-RIR, ...)
    /// bereits direkt im Live-Objektgraphen mutiert, BEVOR der Haekchen-Tap
    /// hier ankommt. `@Bindable` ruft dabei selbst NIE `context.save()` auf
    /// — die Typ-Doku oben an `DayRow`/dieser View nannte das faelschlich
    /// "autosaved direkt in SwiftData". Der implizite SwiftData-Autosave ist
    /// nicht zuverlaessig garantiert, VOR einem direkt anschliessenden
    /// Kaltstart/App-Kill schon gelaufen zu sein. Ein fehlgeschlagener Save
    /// dismisst deshalb jetzt NICHT mehr — der User soll nicht glauben,
    /// seine Aenderung sei gesichert, waehrend sie es nicht ist (sichtbarer
    /// Fehlerhinweis ueber den bereits bestehenden `showTransientToast`-Pfad
    /// statt eines irrefuehrenden "Fertig"). Die bereits mutierten Felder
    /// bleiben dabei unveraendert im Objektgraphen stehen (kein Revert) —
    /// `isDirty` vergleicht weiterhin gegen `snapshot` und bleibt deshalb
    /// nach einem fehlgeschlagenen Save korrekt `true`, der Discard-Dialog
    /// bleibt also intakt. Erneutes Tippen ruft `context.save()` einfach
    /// nochmal auf demselben, bereits mutierten Objekt auf — ein Update,
    /// kein Insert, also idempotent (kein Duplikat, kein zweiter Datensatz).
    private func saveAndDismiss() {
        do {
            try modelContext.save()
            dismiss()
        } catch {
            showTransientToast(String(localized: "planEditor.save.failed", bundle: .module))
        }
    }

    // MARK: Sections

    /// Legacy Template-Banner — wird nicht mehr aus body referenziert.
    /// Bleibt fuer eventuell zukuenftige Showcase-Plaene als Stub erhalten.
    private var templateBanner: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.title3)
                    .foregroundStyle(Color.deltiqOnOrange)
                    .frame(width: 32, height: 32)
                    .background(Color.deltiqOrange.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text("planEditor.template.banner.title", bundle: .module)
                        .font(.body.weight(.semibold))
                    Text("planEditor.template.banner.subtitle", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
            }
        }
        .listRowBackground(Color.Deltiq.surface)
    }

    /// Nur noch der Plan-Name in der Meta-Section. `programType` ist
    /// ein interner Identifier (z.B. "full_body", "ppl") fuer Recommendation-
    /// Logik und gehoert nicht ins User-UI. `descriptionText` lebt nur im
    /// Template-Picker, im PlanEditor unnoetig.
    private var metaSection: some View {
        Section {
            TextField(
                text: Binding(
                    get: { plan.customName ?? "" },
                    set: { plan.customName = $0.isEmpty ? nil : $0 }
                ),
                prompt: Text(plan.localizedSystemName)
            ) {
                Text("day.editor.field.name", bundle: .module)
            }
            .font(.system(size: 15))
            .listRowBackground(Color.Deltiq.surface)
        } header: {
            sectionHeaderForKey("planEditor.section.info")
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    /// Equipment-Vielfalt Phase 1 Task 4: macht eine Equipment-Luecke auf
    /// einem BEREITS GESPEICHERTEN Plan sichtbar, nicht nur in der Adopt-
    /// Vorschau (Decision 1 — warnen, nicht blockieren). Computed property,
    /// bei JEDEM `body`-Render frisch aus der bestehenden `userProfiles`-
    /// Query gelesen (gleiches Prinzip wie `ProgramTemplatePickerView.
    /// resolvedSelection`/`equipmentStatusBanner`) — NIEMALS in `@State`
    /// zwischengespeichert, damit eine Profil-Aenderung an anderer Stelle
    /// sofort hier ankommt.
    /// Final-Review Fix 3: muss denselben EFFEKTIVEN Kontext wie
    /// `ProgramTemplatePickerView.equipmentPlanningContext` nutzen, nicht das
    /// rohe, individuelle Profil — sonst liest ein Default-User ohne eigene
    /// Einrichtung (`equipmentProfile` komplett `.unknown`) hier faelschlich
    /// jede annotierte Uebung als "unsicher" und zeigt die harte Luecken-
    /// Warnung dauerhaft an, obwohl der Picker fuer denselben Fall nur die
    /// neutrale "Annahme"-Anzeige zeigt (siehe `EquipmentPlanningResolver`).
    private var equipmentPlanningContext: EquipmentPlanningContext? {
        guard let profile = userProfiles.first else { return nil }
        return EquipmentPlanningResolver.resolve(
            environment: profile.environment,
            individualProfile: profile.equipmentProfile,
            confirmedComplete: profile.equipmentProfileConfirmedComplete
        )
    }

    /// `nil` auch bei einem Home-Gym, in dem noch nichts angekreuzt ist: Neuberechnen behaelt dann die Vorgabe des
    /// Plans, und es gibt keine Luecken-Warnung.
    private var statedEquipmentProfile: UserEquipmentProfile? {
        userProfiles.first.flatMap { equipmentPlanningContext?.statedProfile(at: $0.environment) }
    }

    private var equipmentGapReport: PlanEquipmentReport? {
        guard let context = equipmentPlanningContext, !context.isAssumption,
              let profile = statedEquipmentProfile else { return nil }
        return SavedPlanEquipmentCheck.report(for: plan, against: profile)
    }

    @ViewBuilder
    private var equipmentGapSection: some View {
        if let report = equipmentGapReport, !report.isFullyAvailable {
            Section {
                DeltiqCard {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.deltiqOrangeText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("planEditor.equipmentGap.title", bundle: .module)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color.primary)
                            Text(String(format: String(localized: "planEditor.equipmentGap.detail", bundle: .module), equipmentGapExerciseNames(report).joined(separator: ", ")))
                                .font(.footnote)
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
        }
    }

    /// Dieselbe Formatierung wie `ProgramTemplatePickerView.missingGapDetail`
    /// im Prinzip (konkrete Uebungen nennen statt pauschal "Equipment fehlt")
    /// — hier auf Uebungsnamen statt Geraete-Items, weil `PlanEquipmentReport`
    /// pro Uebung, nicht pro Geraet aggregiert.
    private func equipmentGapExerciseNames(_ report: PlanEquipmentReport) -> [String] {
        (report.missing + report.uncertain).map(\.exerciseName)
    }

    private var settingsSection: some View {
        // Wochen + Trainingsort bleiben editierbar — der User kann sein
        // Template kuerzen oder die Equipment-Auswahl anpassen, ohne die
        // Uebungs-Struktur zu zerschiessen. Active-Toggle bleibt fuer Plan-
        // Wechsel offen.
        Section {
            Stepper(value: $plan.weeks, in: 1...52) {
                LabeledContent {
                    Text("\(plan.weeks)")
                        .foregroundStyle(Color.Deltiq.textSecondary)
                } label: {
                    Text("planEditor.field.weeks", bundle: .module)
                        .font(.system(size: 15))
                }
            }
            .listRowBackground(Color.Deltiq.surface)

            Picker(selection: Binding(
                get: { plan.targetEnvironment },
                set: { newValue in
                    if newValue != plan.targetEnvironment { pickedEnvironment = newValue }
                    plan.targetEnvironment = newValue
                }
            )) {
                Text("environment.gym", bundle: .module).tag(EnvironmentType.gym)
                Text("environment.home_gym", bundle: .module).tag(EnvironmentType.homeGym)
                Text("environment.no_equipment", bundle: .module).tag(EnvironmentType.noEquipment)
            } label: {
                Text("onboarding.field.environment", bundle: .module)
                    .font(.system(size: 15))
            }
            // Review PL1-17: ein offenes Training behaelt seine Uebungen.
            .disabled(plan.hasOpenSession)
            .listRowBackground(Color.Deltiq.surface)

            Toggle(isOn: Binding(
                get: { plan.isActive },
                set: { setActive($0) }
            )) {
                Text("planEditor.toggle.setActive", bundle: .module)
                    .font(.system(size: 15))
            }
            .tint(Color.deltiqOrange)
            .listRowBackground(Color.Deltiq.surface)

            // DEL-053 — globaler Plan-Override fuer die RIR-Schwelle der
            // Smart-Progression: der letzte Satz muss mindestens so viele
            // Wiederholungen in Reserve gehabt haben (`lastSet.rir >=
            // Schwelle`). Auto = pro-Uebung-Default (Compound: RIR>=2,
            // Isolation: RIR>=1). User kann den Override hier auf einen
            // strengeren Wert setzen, z.B. RIR>=3 fuer alle Uebungen.
            Picker(selection: progressionRIRBinding) {
                Text("planEditor.progressRIR.auto", bundle: .module).tag(Optional<Float>.none)
                Text("planEditor.progressRIR.rir0", bundle: .module).tag(Optional<Float>.some(0))
                Text("planEditor.progressRIR.rir1", bundle: .module).tag(Optional<Float>.some(1))
                Text("planEditor.progressRIR.rir2", bundle: .module).tag(Optional<Float>.some(2))
                Text("planEditor.progressRIR.rir3", bundle: .module).tag(Optional<Float>.some(3))
            } label: {
                Text("planEditor.progressRIR.label", bundle: .module)
                    .font(.system(size: 15))
            }
            .listRowBackground(Color.Deltiq.surface)
        } header: {
            sectionHeaderForKey("planEditor.section.settings")
        } footer: {
            if plan.hasOpenSession {
                Text("planEditor.environment.blockedActiveSession", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    private var progressionRIRBinding: Binding<Float?> {
        Binding(
            get: { plan.progressionTargetRIROverride },
            set: { plan.progressionTargetRIROverride = $0 }
        )
    }

    @ViewBuilder
    private var daysSection: some View {
        Section {
            if plan.days.isEmpty {
                Text(isReadOnly
                     ? "planEditor.days.empty.template"
                     : "planEditor.days.empty.user",
                     bundle: .module)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .listRowBackground(Color.Deltiq.surface)
            } else if isReadOnly {
                ForEach(orderedDays) { day in
                    NavigationLink(value: day) {
                        DayRow(day: day)
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
                // onDelete bewusst NICHT registriert — Template-Tage sind gesetzt
            } else {
                ForEach(orderedDays) { day in
                    NavigationLink(value: day) {
                        DayRow(day: day)
                    }
                    .listRowBackground(Color.Deltiq.surface)
                }
                .onMove(perform: moveDays)
                .onDelete { offsets in
                    // Review PL1-03: ein Tag mit offenem Training bleibt (wie ganze Plaene in der Plan-Liste).
                    guard !offsets.contains(where: { orderedDays[$0].hasOpenSession }) else {
                        showTransientToast(String(localized: "planEditor.day.delete.blockedActiveSession", bundle: .module))
                        return
                    }
                    pendingDeleteDayOffsets = offsets
                }
            }
        } header: {
            HStack {
                sectionHeaderForKey("planEditor.section.trainingDays")
                Spacer()
                if !isReadOnly {
                    Menu {
                        Button {
                            createNewDay(type: .custom)
                        } label: {
                            Label {
                                Text("planEditor.days.add.training", bundle: .module)
                            } icon: {
                                Image(systemName: "figure.strengthtraining.traditional")
                            }
                        }
                        Button {
                            createNewDay(type: .rest)
                        } label: {
                            Label {
                                Text("day.restDay.title", bundle: .module)
                            } icon: {
                                Image(systemName: "bed.double.fill")
                            }
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(Color.deltiqOrangeText)
                            .font(.system(size: 18))
                    }
                    .accessibilityLabel(Text("common.add", bundle: .module))
                }
            }
        } footer: {
            Text(isReadOnly
                 ? "planEditor.days.footer.template"
                 : "planEditor.days.footer.user",
                 bundle: .module)
                .font(.system(size: 12))
                .foregroundStyle(Color.Deltiq.textSecondary)
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    // MARK: Derived

    private var orderedDays: [TrainingDay] {
        PlanNavigator.sortByWeekdayMondayFirst(plan.days)
    }

    // MARK: Actions

    private func setActive(_ active: Bool) {
        if active {
            for other in allPlans where other.persistentModelID != plan.persistentModelID {
                other.isActive = false
            }
            // Eine echte Re-Aktivierung ueber diesen Schalter ist ein
            // neuer, realer Zeitpunkt — kein erfundenes Datum. Wird bei
            // einem Discard der gesamten Editor-Sitzung zusammen mit
            // `isActive` wieder auf den Baseline-Wert zurueckgesetzt (siehe
            // `PlanMetaSnapshot`), ueberlebt also nur bei tatsaechlicher
            // Bestaetigung.
            plan.activatedAt = Date()
        }
        plan.isActive = active
    }

    /// Legt einen neuen Tag (Trainings- ODER Ruhetag) im Plan an. Bei
    /// Trainingstagen navigieren wir direkt in den DayEditor, damit der User
    /// gleich Uebungen hinzufuegen kann. Ruhetage werden nur in der Liste
    /// gespeichert — kein Editor noetig.
    private func createNewDay(type: DayType) {
        // Ohne dieses Gate kollidiert der Wochentag-
        // Fallback unten deterministisch mit einem bereits vorhandenen Tag,
        // sobald alle 7 Wochentage vergeben sind - ein Plan hat nie mehr als
        // einen Tag pro Wochentag.
        guard plan.days.count < 7 else {
            showTransientToast(String(localized: "planEditor.days.add.limitReached", bundle: .module))
            return
        }
        // Ein numerisches max() ueber `weekday` behandelt
        // Sonntag (1) faelschlich als kleinsten statt letzten Wochentag
        // (siehe `PlanNavigator.sortByWeekdayMondayFirst`) - bei einem Plan
        // mit Samstag(7)+Sonntag(1) landete der naechste Tag wieder auf
        // Sonntag statt auf dem tatsaechlich freien Montag. Erster freier
        // Wochentag in Montag-first-Reihenfolge, sonst deterministischer
        // Fallback ueber die Tagesanzahl.
        let mondayFirstCycle = [2, 3, 4, 5, 6, 7, 1]
        let usedWeekdays = Set(plan.days.map(\.weekday))
        let nextWeekday = mondayFirstCycle.first { !usedWeekdays.contains($0) }
            ?? mondayFirstCycle[plan.days.count % mondayFirstCycle.count]
        // Review PL1-13/PL1-24: erste freie Nummer, und ein Schluessel, damit die Anzeige der Sprache folgt.
        let named = type == .rest ? DefaultDayName.rest : DefaultDayName.numbered(taken: plan.takenDayNames)
        let day = TrainingDay(
            name: named.name,
            weekday: nextWeekday,
            type: type,
            plan: plan,
            localizationKey: named.localizationKey
        )
        modelContext.insert(day)
        // Derselbe Musterfehler wie bei
        // `deleteDays(at:)` oben (siehe dortige Doku) - ohne sofortigen Save
        // haengt der neue Tag am impliziten Autosave. Bei einem Ruhetag gibt
        // es danach keine Folge-Aktion, die das erzwingen wuerde.
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(day)
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
            return
        }
        if type != .rest {
            navigation.workoutPath.append(day)
        }
    }

    /// TestingBot-Regressionscheck (Block A, Deltiq-Abnahme) fand denselben
    /// Musterfehler in `PlansListView.deletePlans` (siehe dortige Doku):
    /// Loeschen ohne sofortigen `context.save()` verlaesst sich auf
    /// SwiftDatas impliziten Autosave und kann einen kurz danach folgenden
    /// Kaltstart nicht ueberstehen — ein Tag mit laufender Session nullifiziert
    /// dabei genau wie ein ganzer Plan. Gleicher Fix, gleiche Begruendung
    /// gegen `context.rollback()` (siehe `PlansListView.deletePlans`).
    private func deleteDays(at offsets: IndexSet) {
        let toDelete = offsets.map { orderedDays[$0] }
        for day in toDelete {
            modelContext.delete(day)
        }
        do {
            try modelContext.save()
        } catch {
            showTransientToast(String(localized: "planEditor.day.delete.saveFailed", bundle: .module))
        }
    }

    /// Gemeinsamer Helfer fuer die bestehende `swapResultToast`-Konvention
    /// (siehe `switchPlanEnvAndAdd`) — identisches Muster wie
    /// `DayEditorView.showTransientToast`. Einziger Ort, der `swapResultToast`
    /// setzt/loescht (siehe `swapResultToastGeneration`-Doku).
    private func showTransientToast(_ message: String) {
        swapResultToastGeneration += 1
        let generation = swapResultToastGeneration
        withAnimation(.easeOut(duration: 0.2)) {
            swapResultToast = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            guard swapResultToastGeneration == generation else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                swapResultToast = nil
            }
        }
    }

    /// Drag&Drop-Reorder fuer Trainingstage. `TrainingDay` hat
    /// keinen `orderIndex`, sondern wird per `weekday`-Wert (1=So, 2=Mo, ...
    /// 7=Sa) sortiert. Beim Reorder rotieren wir die EXISTING weekday-Werte
    /// auf die neue Position-Reihenfolge — z.B. Mo/Mi/Fr-Plan (wd 2/4/6),
    /// User zieht Fr-Day auf Position 0 → neue Zuordnung Fr→Mo (2),
    /// Mo→Mi (4), Mi→Fr (6). User-Intent "ich will diesen Tag zuerst" wird
    /// damit auf die existierenden Wochentage gemapped, ohne neue Slots zu
    /// erfinden oder Slots zu kollidieren.
    private func moveDays(from source: IndexSet, to destination: Int) {
        var arr = orderedDays
        // Snapshot der Wochentage in der aktuellen (Mo-first-)Reihenfolge —
        // diese Liste bleibt fix; wir verteilen sie auf die neu sortierte
        // Tag-Reihenfolge.
        let originalWeekdays = arr.map(\.weekday)
        arr.move(fromOffsets: source, toOffset: destination)
        for (i, day) in arr.enumerated() {
            day.weekday = originalWeekdays[i]
        }
    }

    /// Delegiert an `PlanEnvironmentMigrator`.
    /// Die eigentliche Swap-Logik lebt dort, damit Profil-Sync, Bottom-Up
    /// und Urlaubs-Modus-Restore alle den selben Algorithmus nutzen.
    /// Archive-statt-delete-Semantik: die alten Uebungen werden NICHT
    /// geloescht, sondern als `isArchived = true` zur Seite gelegt; die
    /// neue Ersatz-Uebung haelt eine Referenz auf das Original via
    /// `swappedFromOriginal`.
    private func performEnvironmentSwap(to newEnv: EnvironmentType) -> String {
        let result = PlanEnvironmentMigrator.migrate(
            plan: plan,
            toEnvironment: newEnv,
            modelContext: modelContext
        )
        // Diese Migration ist bereits ueber ihren
        // eigenen Dialog explizit bestaetigt — ab jetzt neue Baseline statt
        // ausstehender, nur per Discard scheinbar rueckrollbarer Aenderung.
        // Nur das betroffene Feld, siehe Doc an `rebaselineTargetEnvironment`.
        rebaselineTargetEnvironment()
        return swapSummary(result)
    }

    /// Gegen-Operation zu `performEnvironmentSwap`. Reaktiviert die
    /// archivierten Originale, entsorgt die Urlaubs-Modus-Ersatzuebungen und
    /// passt an, was am neuen Ort immer noch nicht geht.
    private func performEnvironmentRestore(to newEnv: EnvironmentType) -> String {
        let result = PlanEnvironmentMigrator.restoreAndAdapt(
            plan: plan,
            toEnvironment: newEnv,
            modelContext: modelContext
        )
        rebaselineTargetEnvironment()
        return swapSummary(result)
    }

    private func swapSummary(_ result: PlanEnvironmentSwapResult) -> String {
        var parts: [String] = []
        if result.restored > 0   { parts.append(String(format: String(localized: "planEditor.result.restored", bundle: .module), result.restored)) }
        if result.swapped > 0    { parts.append(String(format: String(localized: "planEditor.result.swapped", bundle: .module), result.swapped)) }
        if result.kept > 0       { parts.append(String(format: String(localized: "planEditor.result.noAlternative", bundle: .module), result.kept)) }
        if result.compatible > 0 { parts.append(String(format: String(localized: "planEditor.result.unchanged", bundle: .module), result.compatible)) }
        return parts.isEmpty ? String(localized: "planEditor.result.none", bundle: .module) : parts.joined(separator: " · ")
    }
}

// MARK: - Subviews

@available(iOS 17.0, macOS 14.0, *)
private struct DayRow: View {
    let day: TrainingDay

    var body: some View {
        HStack(spacing: 12) {
            VStack {
                Text(weekdayShort(day.weekday))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.deltiqOrangeText)
            }
            .frame(width: 36, height: 36)
            .background(Color.deltiqOrange.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.deltiqOrange.opacity(0.35), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(day.planTitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.primary)
                let exerciseKey = day.activeExercises.count == 1 ? "plan.dayRow.exerciseCount.one" : "plan.dayRow.exerciseCount"
                Text(String(format: String(localized: .init(stringLiteral: exerciseKey), bundle: .module),
                            day.activeExercises.count,
                            intensityLabel(day.nextIntensity)))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func weekdayShort(_ weekday: Int) -> String {
        let symbols = Calendar.current.shortStandaloneWeekdaySymbols
        guard (1...7).contains(weekday) else { return "?" }
        return symbols[weekday - 1]
    }

    private func intensityLabel(_ intensity: DayIntensity) -> String {
        String(localized: intensity.localizedName)
    }
}

/// `TrainingPlan` ist `@Bindable` — die Bindings
/// mutieren den LIVE-Objektgraphen sofort, aber `@Bindable` ruft dabei
/// selbst NIE `context.save()` auf (siehe `PlanEditorView.saveAndDismiss()`
/// fuer den Persistenzbugfix, der diese frueher hier stehende, falsche
/// "autosaved direkt in SwiftData"-Annahme korrigiert hat). Deckt ALLE
/// Formular-Felder ab (inklusive `targetEnvironment`/`isActive`) — siehe die
/// Begruendung bei `PlanEditorView.snapshot`/`revertToSnapshot()`.
/// `internal` statt `private`, damit gezielte Tests (siehe
/// `Tests/DeltiqUITests`) die Capture/Apply-Logik per `@testable import`
/// direkt pruefen koennen.
@available(iOS 17.0, macOS 14.0, *)
struct PlanMetaSnapshot: Equatable {
    var customName: String?
    var weeks: Int
    var progressionTargetRIROverride: Float?
    var targetEnvironment: EnvironmentType
    var isActive: Bool
    /// Muss zusammen mit `isActive` erfasst/zurueckgeschrieben werden
    /// — sonst wuerde ein verworfener Re-Aktivierungs-Tap (`setActive(true)`
    /// stempelt sofort `Date()`, siehe dort) beim Discard zwar `isActive`,
    /// nicht aber den dabei gesetzten Zeitstempel zuruecksetzen.
    var activatedAt: Date?

    static func capture(from plan: TrainingPlan) -> PlanMetaSnapshot {
        PlanMetaSnapshot(
            customName: plan.customName,
            weeks: plan.weeks,
            progressionTargetRIROverride: plan.progressionTargetRIROverride,
            targetEnvironment: plan.targetEnvironment,
            isActive: plan.isActive,
            activatedAt: plan.activatedAt
        )
    }

    func apply(to plan: TrainingPlan) {
        plan.customName = customName
        plan.weeks = weeks
        plan.progressionTargetRIROverride = progressionTargetRIROverride
        plan.targetEnvironment = targetEnvironment
        plan.isActive = isActive
        plan.activatedAt = activatedAt
    }
}
#endif
