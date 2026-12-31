#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqActivities
import DeltiqCore
import DeltiqData
import DeltiqHealth

/// Edits a single `TrainingDay`: name, weekday, type, intensity, plus the ordered list
/// of exercises. Hosts the "Training starten" action — creates a `WorkoutSession` and
/// navigates straight into `ActiveWorkoutView`.
@available(iOS 17.0, macOS 14.0, *)
public struct DayEditorView: View {

    @Bindable public var day: TrainingDay
    @Environment(\.modelContext) private var modelContext
    @Environment(AppNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    /// Dieselbe Instanz, die RootView injiziert (`.environment(restTimerActivity)`) -
    /// gebraucht, um die Live Activity einer hier verworfenen offenen
    /// Session zu beenden (siehe `discardOpenSessionAndStartNew`).
    @Environment(RestTimerActivityController.self) private var restTimerActivity
    /// Health-Eintrag beim "Speichern & neu starten"; optional, damit eine Umgebung ohne nicht abstuerzt.
    @Environment(HealthKitController.self) private var healthKit: HealthKitController?

    // `editMode` ist auf macOS/watchOS unavailable (SwiftUI.EnvironmentValues.
    // editMode). Das Package deklariert macOS 14 als Mindestversion, damit
    // `swift test` auf dem macOS-CI-Runner baut - eine echte macOS-Deployment
    // dieser View gibt es nicht. Guard reicht daher als reiner Compile-Fix.
    #if os(iOS)
    @Environment(\.editMode) private var editMode
    #endif

    @State private var showingPicker = false
    @State private var exerciseToEdit: Exercise?

    // Bottom-Up Konflikt-Detection. Wenn der User eine Uebung aus
    // dem Picker waehlt, deren Equipment im aktuellen Plan-Env nicht
    // funktioniert (z.B. Beinpresse in einem Bodyweight-Plan), halten wir
    // sie hier zwischen und zeigen einen Confirmation-Dialog.
    @State private var pendingEquipmentConflict: PendingEquipmentConflict?
    @State private var swapResultToast: String?
    @State private var swapResultToastGeneration = 0
    @State private var undoAction: (() -> Void)?
    @State private var pendingExerciseDeleteIDs: Set<PersistentIdentifier> = []
    @State private var pendingExercisesToDelete: [Exercise] = []
    @State private var pendingExerciseDeleteSnapshot: [Exercise] = []
    @State private var pendingExerciseDeletionTask: Task<Void, Never>?

    private struct PendingEquipmentConflict: Equatable {
        let template: ExerciseTemplate
        let requiredEnv: EnvironmentType   // minimal-fitting env (.gym oder .homeGym)
        let planEnv: EnvironmentType
    }

    /// Laeuft eine WorkoutSession noch im Hintergrund (z.B. wegen
    /// App-Crash oder vergessenes Speichern)? Wenn ja, blockiert ein Confirm-
    /// Dialog den Direktstart und gibt dem User drei Optionen.
    @Query(filter: #Predicate<WorkoutSession> { $0.isCompleted == false && $0.isRestDay == false },
           sort: \WorkoutSession.startTime, order: .reverse)
    private var openSessions: [WorkoutSession]

    @Query private var userProfiles: [UserBodyProfile]

    @State private var showingOpenSessionDialog = false

    /// PR #309-Review: der Picker braucht das AKTUELLE
    /// Equipment-Profil, nicht `day.plan?.generatorInput?.equipmentProfile`
    /// (eingefrorener Generator-Snapshot von der Planerstellung) — gleiches
    /// Prinzip wie `PlanEditorView.equipmentPlanningContext`, hier NICHT in
    /// `@State` zwischengespeichert, damit eine Profil-Aenderung sofort
    /// ankommt.
    private var equipmentPlanningContext: EquipmentPlanningContext? {
        guard let profile = userProfiles.first else { return nil }
        return EquipmentPlanningResolver.resolve(
            environment: profile.environment,
            individualProfile: profile.equipmentProfile,
            confirmedComplete: profile.equipmentProfileConfirmedComplete
        )
    }

    /// Deload-Automatik + Absenz-Rueckfrage. Gleiche Semantik wie
    /// im Dashboard; der Schalter gated nur die Frage, nie einen laufenden
    /// Deload.
    @AppStorage("pref_deload_enabled") private var deloadEnabled: Bool = true
    @State private var comebackAssessment: AbsenceDeload.Assessment?
    @State private var pendingComebackStart: (() -> Void)?

    /// README 2.35: schuetzt einen Ad-Hoc-Zeitformat-Tag (`day.plan == nil`)
    /// vor `sweepAbandonedAdHocDayIfNeeded()`, sobald `actuallyStartNewSession()`
    /// tatsaechlich eine Session angelegt hat - analog zu
    /// `ActiveWorkoutView.sweepEmptyAdHocSession()`s `!session.isCompleted`-
    /// Check: `.onDisappear` feuert auch dann, wenn dieser Editor nur von
    /// `TimedWorkoutPlayerView` UEBERDECKT (nicht wirklich vom Stack
    /// entfernt) wird - dieses Flag unterscheidet "erfolgreich gestartet"
    /// von "abgebrochen".
    @State private var didStartSessionForAdHocDay = false

    /// Tiefe des Stapels, waehrend der Editor sichtbar ist. Kleiner beim Verschwinden heisst: er wurde verlassen.
    @State private var pathDepth = 0

    @State private var showingDiscardConfirm = false

    /// Zustand der
    /// `metaSection`-Felder beim Oeffnen — siehe `TrainingDaySnapshot`. Die
    /// Uebungsliste (Hinzufuegen/Loeschen/Reorder/Training starten) bleibt
    /// bewusst ausserhalb: das sind eigene, sofort wirksame Aktionen ohne
    /// Save/Cancel-Konzept, kein Teil dieses "Formulars".
    @State private var snapshot: TrainingDaySnapshot

    /// `orderIndex` pro Uebung beim Oeffnen, NUR
    /// fuer die Reihenfolge-Erkennung — analog zu `PlanEditorView.
    /// dayWeekdayAtOpen`. `day.activeExercises` ist ueber den direkten
    /// `day`-Init-Parameter (kein `@Query`) schon in `init` verfuegbar.
    /// Intersection-basiert: neu hinzugefuegte/geloeschte Uebungen haben
    /// keinen Eintrag — Hinzufuegen/Loeschen bleiben eigene, sofort wirksame
    /// Aktionen ohne Save/Cancel-Konzept (siehe `snapshot`-Doc oben). Beim
    /// Verwerfen behalten sie ihre Nummer, ausser sie ist dann belegt. "Plan
    /// umstellen" setzt den Stand neu, wenn vorher nicht umsortiert wurde.
    @State private var exerciseOrderIndexAtOpen: [PersistentIdentifier: Int]

    /// Audit-Fund (identische Crash-Klasse wie der bereits gefixte
    /// `PlanEditorView`, siehe dortige Doku an `isPlanStillValid`):
    /// `WorkoutRootView.navigationDestination(for: TrainingDay.self)` sowie
    /// mehrere `NavigationLink(value: day)`/`workoutPath.append(day)`-Stellen
    /// (PlanEditorView, DashboardView) halten das `TrainingDay`-Model direkt
    /// im Navigation-Path. Wird der Tag (z.B. ueber PlanEditorViews
    /// Tag-Loeschen) zwischen Tap und Push geloescht+gesaved, crasht `init`
    /// beim ersten Lesezugriff auf eine Schema-Property (`TrainingDaySnapshot.
    /// capture`, `day.activeExercises`) mit einem nicht fangbaren SwiftData-
    /// Fatal-Error. `modelContext` ist sicher lesbar und wird beim Delete+
    /// Save synchron `nil` — derselbe etablierte Gueltigkeits-Check.
    /// `internal` (nicht `private`), damit Tests dies ohne lebenden
    /// SwiftUI-Graph pruefen koennen (siehe `EditorDiscardSnapshotTests`).
    ///
    /// CI-Fund (identischer Fund wie PR #54, Apple-Runner): `init` darf diese
    /// computed Property NICHT lesen, bevor ALLE gespeicherten Properties
    /// (hier `_snapshot`/`_exerciseOrderIndexAtOpen`) gesetzt sind - Swifts
    /// Definite-Initialization verbietet jeden `self`-Zugriff davor. `init`
    /// prueft deshalb `day.modelContext` direkt ueber eine lokale Konstante
    /// statt ueber `isDayStillValid`.
    internal var isDayStillValid: Bool { day.modelContext != nil }

    public init(day: TrainingDay) {
        self.day = day
        let isValid = day.modelContext != nil
        guard isValid else {
            _snapshot = State(initialValue: TrainingDaySnapshot(
                customName: nil, weekday: 2, type: .custom, nextIntensity: .normal,
                timeFormat: nil, timeCapMinutes: nil, circuitRounds: nil,
                circuitRestSeconds: nil, circuitMode: nil, name: "", localizationKey: nil
            ))
            _exerciseOrderIndexAtOpen = State(initialValue: [:])
            return
        }
        _snapshot = State(initialValue: TrainingDaySnapshot.capture(from: day))
        _exerciseOrderIndexAtOpen = State(initialValue: day.activeOrderIndices)
    }

    public var body: some View {
        if isDayStillValid {
            validBody
        } else {
            // Kein Tag-Lesezugriff hier (siehe `isDayStillValid`-Doc) — die
            // View schliesst sich selbst, der User landet wieder im Plan-Editor.
            Color.clear.onAppear { dismiss() }
        }
    }

    @ViewBuilder
    private var validBody: some View {
        VStack(spacing: 0) {
            // Signature-Geruest 1.2: aus dem Plan-Tab gepusht - "alles im
            // Plan-Tab bekommt tab.plan" (OFFENE-VIEWS.md), auch wenn der
            // unmittelbare Aufrufer PlanEditorView ist.
            DeltiqHeader(
                eyebrow: String(localized: "tab.plan", bundle: .module).uppercased(with: .current),
                title: day.name.isEmpty ? String(localized: "day.editor.untitled", bundle: .module) : day.planTitle,
                onBack: { isDirty ? (showingDiscardConfirm = true) : dismiss() },
                actions: headerActions
            )

            if isRestDay {
                // Ruhetag bekommt eine drastisch reduzierte Layout-Variante
                // — nur der Typ-Picker, keine Übungen-Section, Hero-
                // Icon + Skip-Button. Vermeidet die irritierenden "0 Übungen"-
                // und "Intensität: Keine"-Eintraege.
                restDayLayout
            } else {
                // Signature-Geruest: `List` bleibt Container - .onMove/.onDelete
                // fuer die Uebungs-Reihenfolge sowie die Superset-Swipe-Action
                // brauchen ihn (siehe PlanEditorView/WorkoutSummaryView, gleiches
                // Prinzip). .scrollContentBackground(.hidden) + .listRowBackground
                // je Zeile machen daraus optisch eine Deltiq-Karten-Reihe.
                List {
                    metaSection
                    startSection
                    exercisesSection
                    dayAnalysisSection
                }
                .scrollContentBackground(.hidden)
            }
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
        // bewusst AUS — die Wisch-Geste ist sonst ein ungesicherter
        // Verlassen-Weg, der am Discard-Dialog vorbeigeht. Ohne Aenderungen
        // (`!isDirty`) funktioniert sie weiter normal (direktes Schliessen).
        .deltiqSwipeBackEnabled(!isDirty)
        .keyboardDismissToolbar()
        .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
            revertToSnapshot()
        }
        .sheet(isPresented: $showingPicker) {
            ExerciseLibraryPickerSheet(
                planEnvironment: day.plan?.targetEnvironment,
                equipmentProfile: equipmentPlanningContext?.effectiveProfile,
                onSelect: { template in handleExerciseSelection(template) },
                onCreateCustom: { draft in addCustomExercise(draft) }
            )
        }
        .confirmationDialog(
            Text("day.editor.equipmentConflict.title", bundle: .module),
            isPresented: Binding(
                get: { pendingEquipmentConflict != nil },
                set: { if !$0 { pendingEquipmentConflict = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingEquipmentConflict
        ) { conflict in
            // Option A: Plan-Env auf Gym/Home umstellen UND Uebung adden.
            Button(String(format: String(localized: "day.editor.equipmentConflict.switchPlan", bundle: .module), environmentLabel(conflict.requiredEnv))) {
                switchPlanEnvAndAdd(conflict: conflict)
                pendingEquipmentConflict = nil
            }
            // Option B: Trotzdem adden, Plan-Env unveraendert lassen. Die
            // Uebung wird vermutlich beim ersten Workout-Start als "kein
            // Equipment vorhanden" stossen, aber der User hat die freie Wahl.
            Button {
                addExercise(from: conflict.template)
                pendingEquipmentConflict = nil
            } label: {
                Text("day.editor.equipmentConflict.justAdd", bundle: .module)
            }
            Button(role: .cancel) {
                pendingEquipmentConflict = nil
            } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: { conflict in
            let template = String(localized: "day.editor.equipmentConflict.message", bundle: .module)
            Text(template
                .replacingOccurrences(of: "%1$@", with: conflict.template.name)
                .replacingOccurrences(of: "%2$@", with: environmentLabel(conflict.planEnv)))
        }
        .overlay(alignment: .bottom) {
            if let msg = swapResultToast {
                Group {
                    if let undo = undoAction {
                        HStack(spacing: 8) {
                            Text(msg)
                            Button(String(localized: "common.undo", bundle: .module)) { undo() }
                                .bold()
                                .foregroundStyle(Color.deltiqOrangeText)
                        }
                    } else {
                        Label(msg, systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .sheet(item: $exerciseToEdit) { exercise in
            NavigationStack {
                ExerciseEditorView(exercise: exercise)
            }
        }
        .sheet(item: $comebackAssessment) { assessment in
            ComebackPromptSheet(assessment: assessment) { factor in
                let pending = comebackAssessment
                comebackAssessment = nil
                if let factor {
                    // Fehler geschluckt: ein fehlgeschlagener Schreibvorgang
                    // darf den Start nicht blockieren — dann trainiert der
                    // Nutzer mit unveraenderten Gewichten weiter.
                    try? AbsenceDeload.apply(in: modelContext, factor: factor)
                } else if let pending {
                    AbsenceDeload.remember(declinedAtGapDays: pending.gapDays)
                }
                let start = pendingComebackStart
                pendingComebackStart = nil
                start?()
            }
        }
        .confirmationDialog(
            Text("plans.active.title", bundle: .module),
            isPresented: $showingOpenSessionDialog,
            titleVisibility: .visible
        ) {
            Button { resumeOpenSession() } label: {
                Text("session.recovery.resume", bundle: .module)
            }
            Button { completeOpenSessionAndStartNew() } label: {
                Text("session.recovery.saveAndRestart", bundle: .module)
            }
            Button(role: .destructive) { discardOpenSessionAndStartNew() } label: {
                Text("session.recovery.discardAndRestart", bundle: .module)
            }
            Button(role: .cancel) { } label: {
                Text("common.cancel", bundle: .module)
            }
        } message: {
            if let open = openSessions.first {
                // displayDayName liefert hier den lokalisierten
                // Day-Title, sodass der Recovery-Dialog im EN/TR-Mode den
                // richtigen Namen statt eines stale DE-Snapshots zeigt.
                let dayName = (open.day != nil || open.dayName != nil)
                    ? open.displayDayName
                    : String(localized: "session.recovery.dayName.unknown", bundle: .module)
                let stamp = open.startTime.formatted(.relative(presentation: .named))
                let template = String(localized: "session.recovery.message.withInfo", bundle: .module)
                Text(template
                    .replacingOccurrences(of: "%1$@", with: dayName)
                    .replacingOccurrences(of: "%2$@", with: stamp))
            } else {
                Text("session.recovery.message.fallback", bundle: .module)
            }
        }
        // Nutzer-Feedback (README 2.35): der Ad-Hoc-Zeitformat-Start
        // (`DashboardView.beginTimedAdHocWorkout`) legt den Tag OHNE Session
        // an und navigiert direkt hierher - anders als jeder bisherige Weg
        // zu diesem Editor (immer ein bereits bestehender Plan-Tag).
        // Verlaesst der User diesen Editor, BEVOR "Training starten"
        // erfolgreich lief (Zurueck-Chevron, Swipe-Back), bliebe der
        // eingefuegte Tag sonst verwaist im Store - er taucht in keiner
        // PlansListView/keinem PlanEditor auf, es gibt keinen anderen Weg
        // zurueck zu ihm. Gleiches Muster wie
        // `ActiveWorkoutView.sweepEmptyAdHocSession()`.
        .onAppear { pathDepth = navigation.workoutPath.count }
        .onDisappear {
            // Review PL1-10: ein Tab-Wechsel oder das darueber gelegte Training lassen den Entwurf stehen.
            guard navigation.selectedTab == .plan, navigation.workoutPath.count < pathDepth else { return }
            sweepAbandonedAdHocDayIfNeeded()
        }
    }

    /// Der Save-Checkmark muss auf jedem
    /// bearbeitbaren Formular immer ganz rechts erreichbar sein — er darf
    /// weder durch den 2-Action-Cap von `DeltiqHeader` verdraengt werden
    /// noch (waehrend des Reorder-Modus) dasselbe Icon/dieselbe Position
    /// wie ein "Reorder fertig"-Haekchen teilen (eindeutige Bedeutung,
    /// stabile Position). Deshalb wandert der bisherige Top-Level-Reorder-
    /// Toggle (DEL-095, Ersatz fuer EditButton()) in ein Ellipsis-Menu —
    /// Start UND Ende des Reorder-Modus sind beides Menu-Eintraege, nie der
    /// Save-Slot selbst. `saveAction` ist dadurch immer genau 1 der
    /// hoechstens 2 Actions und immer die LETZTE (= am weitesten rechts,
    /// `ForEach(actions)` rendert in Array-Reihenfolge, siehe Theme.swift).
    private var headerActions: [DeltiqHeaderAction] {
        var actions: [DeltiqHeaderAction] = []
        #if os(iOS)
        if !isReadOnly, !day.activeExercises.isEmpty, !isRestDay {
            actions.append(reorderMenuAction)
        }
        #endif
        actions.append(saveAction)
        return actions
    }

    #if os(iOS)
    /// Reorder-Start/-Ende als EIN stabiler
    /// Ellipsis-Menu-Eintrag statt eines eigenen Top-Level-Icons — das
    /// Menu selbst traegt immer dasselbe `"ellipsis"`-Icon (Konvention
    /// dieses Repos, siehe z.B. `WorkoutSummaryView`/`PRHistoryView`),
    /// nur der Eintrag darin wechselt Label/Icon je nach `editMode`.
    private var reorderMenuAction: DeltiqHeaderAction {
        let isEditing = editMode?.wrappedValue.isEditing == true
        return DeltiqHeaderAction(systemImage: "ellipsis", accessibilityLabel: String(localized: "common.moreOptions", bundle: .module), menu: {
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
        })
    }
    #endif

    /// Autosave-Screen (siehe
    /// `ExerciseEditorView`). Kein Validitaets-Gate auf diesem Screen → kein
    /// `isDisabled`. Ruft seit dem Day-Editor-Persistenzbugfix `saveAndDismiss()`
    /// auf (siehe dortige Dokumentation) — vorher war das ein reines "Fertig"
    /// ohne eigenen Speicher-Schritt.
    private var saveAction: DeltiqHeaderAction {
        DeltiqHeaderAction(
            systemImage: "checkmark",
            accessibilityLabel: String(localized: "common.done", bundle: .module)
        ) {
            saveAndDismiss()
        }
    }

    /// Die
    /// `metaSection`-Felder (u.a. `timeFormat`/`circuitRounds`/
    /// `circuitRestSeconds`, siehe `TrainingDaySnapshot`) galten laut
    /// Typ-Doku als "autosaved direkt in SwiftData" ueber `@Bindable` —
    /// tatsaechlich mutiert `@Bindable` nur den LIVE-Objektgraphen im
    /// Speicher, ohne selbst `context.save()` aufzurufen. Ein reines
    /// `dismiss()` verliess sich bislang komplett auf SwiftDatas impliziten
    /// Autosave, der nach einem direkt anschliessenden App-Kaltstart nicht
    /// zuverlaessig schon gelaufen sein muss (derselbe Musterfehler wie bei
    /// `deleteExercises`, siehe dortige Dokumentation). Ein fehlgeschlagener
    /// Save dismisst jetzt NICHT mehr — der User soll nicht glauben, seine
    /// Aenderung sei gesichert, waehrend sie es nicht ist (sichtbarer
    /// Fehlerhinweis statt irrefuehrendem "Fertig").
    private func saveAndDismiss() {
        do {
            try modelContext.save()
            dismiss()
        } catch {
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
        }
    }

    /// Hero-Card-Layout fuer Ruhetage: grosses Sofa-Icon, klare Botschaft,
    /// prominenter "Abschliessen"-Button. Versteckt alle Editor-Metadaten,
    /// die fuer einen "Tag-ohne-Training" sinnlos sind, bis auf den Tagestyp:
    /// ohne ihn kaeme man aus "Ruhetag" nicht mehr heraus (Audit S7-02).
    @ViewBuilder
    private var restDayLayout: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: "figure.mind.and.body")
                .font(.system(size: 96))
                .foregroundStyle(Color.deltiqOnOrange)
                .frame(width: 140, height: 140)
                .background(Color.deltiqOrange.gradient)
                .clipShape(RoundedRectangle(cornerRadius: 28))

            VStack(spacing: 8) {
                Text(day.name.isEmpty ? String(localized: "day.restDay.title", bundle: .module) : day.planTitle)
                    .font(.title.weight(.bold))
                Text("day.restDay.heroMessage", bundle: .module)
                    .font(.callout)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            // Ausserhalb einer List blendet der Menu-Picker sein Label aus.
            LabeledContent {
                dayTypePicker.labelsHidden()
            } label: {
                Text("day.editor.field.type", bundle: .module)
            }
            .padding()
            .background(Color.Deltiq.surface, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal)

            Spacer()

            Button {
                markRestDaySkipped()
            } label: {
                Label {
                    Text("day.restDay.complete.button", bundle: .module)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Sections

    /// True wenn der Tag aus einem Template-basierten Plan stammt
    /// (`plan.isTemplate`). Editor-Felder werden dann disabled um die
    /// kuratierte Library-Struktur nicht versehentlich zu zerschiessen.
    private var isReadOnly: Bool {
        day.plan?.isTemplate ?? false
    }

    /// True nur wenn der Tag explizit als `.rest` markiert ist. Frueher
    /// haben wir `exercises.isEmpty` als Fallback genommen, was leere Tage
    /// faelschlich als Ruhetag detektierte — User konnte gar keinen
    /// Trainingstag mehr anlegen. Jetzt strikt nach Typ.
    private var isRestDay: Bool {
        day.type == .rest
    }

    /// Vergleich gegen `TrainingDaySnapshot`
    /// vom Oeffnen des Sheets — nur die `metaSection`-Felder, siehe dort. Plus
    /// (Korrektur V1) die Uebungs-Reihenfolge, die ein reiner Feld-Vergleich
    /// nicht sieht.
    private var isDirty: Bool {
        snapshot != TrainingDaySnapshot.capture(from: day) || isExerciseOrderDirty
    }

    /// True, wenn mindestens eine beim Oeffnen
    /// vorhandene Uebung seitdem einen anderen `orderIndex` bekommen hat
    /// (Drag&Drop-Reorder, siehe `moveExercises`). Neue/geloeschte Uebungen
    /// zaehlen bewusst nicht mit (siehe `exerciseOrderIndexAtOpen`-Doc).
    /// Live-Property reicht nur `exerciseOrderIndexAtOpen` durch — die
    /// eigentliche Pruefung steckt in der `internal` Funktion darunter, die
    /// ohne `@State`-Zugriff direkt testbar ist (siehe Tests/DeltiqUITests).
    private var isExerciseOrderDirty: Bool {
        exerciseOrderIsDirty(comparedTo: exerciseOrderIndexAtOpen)
    }

    /// Reine Pruef-Logik mit explizitem
    /// `orderIndexAtOpen`-Parameter statt direktem `@State`-Zugriff — testbar
    /// ohne lebende SwiftUI-Umgebung. Bewusst NICHT `isExerciseOrderDirty`
    /// genannt (anderer Name als die Property direkt darueber), um jede
    /// Zweideutigkeit zwischen Property- und Funktionsreferenz zu vermeiden.
    internal func exerciseOrderIsDirty(comparedTo orderIndexAtOpen: [PersistentIdentifier: Int]) -> Bool {
        day.activeExercises.contains { exercise in
            guard let original = orderIndexAtOpen[exercise.persistentModelID] else { return false }
            return original != exercise.orderIndex
        }
    }

    private func selectDayType(_ type: DayType) {
        // Zurueck zum Ruhetag im selben Formular: auch sein Name kommt zurueck.
        if type == .rest, snapshot.type == .rest {
            day.name = snapshot.name
            day.localizationKey = snapshot.localizationKey
        }
        day.changeType(to: type)
    }

    private var dayTypePicker: some View {
        Picker(selection: Binding(get: { day.type }, set: { selectDayType($0) })) {
            ForEach(DayType.allCases, id: \.self) { type in
                Text(typeLabel(type)).tag(type)
            }
        } label: {
            Text("day.editor.field.type", bundle: .module)
        }
        .disabled(isReadOnly)
    }

    private var metaSection: some View {
        Section {
            TextField(
                text: Binding(
                    get: { day.customName ?? "" },
                    set: { day.customName = $0.isEmpty ? nil : $0 }
                ),
                prompt: Text(day.localizedSystemName)
            ) {
                Text("day.editor.field.name", bundle: .module)
            }
                .disabled(isReadOnly)
                .listRowBackground(Color.Deltiq.surface)

            Picker(selection: $day.weekday) {
                ForEach(weekdayOptions, id: \.self) { weekday in
                    Text(weekdayName(weekday)).tag(weekday)
                }
            } label: {
                Text("day.editor.field.weekday", bundle: .module)
            }
            .disabled(isReadOnly)
            .listRowBackground(Color.Deltiq.surface)

            dayTypePicker
                .listRowBackground(Color.Deltiq.surface)

            Picker(selection: $day.nextIntensity) {
                Text("day_intensity.light", bundle: .module).tag(DayIntensity.light)
                Text("day_intensity.normal", bundle: .module).tag(DayIntensity.normal)
                Text("day_intensity.heavy", bundle: .module).tag(DayIntensity.heavy)
            } label: {
                Text("day.editor.field.nextIntensity", bundle: .module)
            }
            .listRowBackground(Color.Deltiq.surface)

            // README 2.35 (43a): eigene Trainings konnten `timeFormat` bisher
            // gar nicht setzen - nur die kuratierten Templates (Cindy,
            // CrossFit/Kettlebell) tragen es. Gleiches Picker-Muster wie Typ/
            // Intensitaet direkt darueber, inklusive derselben (in der Praxis
            // wirkungslosen) `isReadOnly`-Sperre: `day.plan?.isTemplate` ist
            // seit `ProgramInstantiator.instantiate` durchgehend `false`,
            // auch fuer adoptierte kuratierte Plaene (siehe `isReadOnly`-
            // Kommentar in `PlanEditorView.swift`) - kein neues Problem
            // dieses Pickers, nur keine echte Sperre, obwohl der Name das
            // suggeriert. Die Dauer-/Zeit-Deckel-Zeile direkt darunter
            // reagiert bereits automatisch auf `day.timeFormat`.
            Picker(selection: $day.timeFormat) {
                Text("day.editor.field.structure.sets", bundle: .module).tag(nil as WorkoutTimeFormat?)
                ForEach(WorkoutTimeFormat.allCases, id: \.self) { format in
                    Text(timedFormatDisplayName(format)).tag(format as WorkoutTimeFormat?)
                }
            } label: {
                Text("day.editor.field.structure", bundle: .module)
            }
            .disabled(isReadOnly)
            .listRowBackground(Color.Deltiq.surface)

            // Feature (Dauer/Time-Cap konfigurierbar): AMRAP/EMOM brauchen
            // eine feste Dauer fuer den Countdown, Auf Zeit dagegen nur ein
            // OPTIONALES Abbruch-Cap (0 = kein Limit, der bisherige
            // Bestandsfall fuer alle bisherigen Auf-Zeit-Tage).
            if let format = day.timeFormat {
                switch format {
                case .amrap, .emom:
                    Stepper(value: Binding(
                        get: { day.timeCapMinutes ?? defaultTimedFormatDurationMinutes(for: format) },
                        set: { day.timeCapMinutes = $0 }
                    ), in: 5...60) {
                        LabeledContent {
                            Text("\(day.timeCapMinutes ?? defaultTimedFormatDurationMinutes(for: format)) " + String(localized: "unit.minutes.short", bundle: .module))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        } label: {
                            Text("day.editor.field.duration", bundle: .module)
                        }
                    }
                    .disabled(isReadOnly)
                    .listRowBackground(Color.Deltiq.surface)
                case .forTime:
                    Stepper(value: Binding(
                        get: { day.timeCapMinutes ?? 0 },
                        set: { day.timeCapMinutes = $0 > 0 ? $0 : nil }
                    ), in: 0...60, step: 5) {
                        LabeledContent {
                            Text(day.timeCapMinutes.map { "\($0) " + String(localized: "unit.minutes.short", bundle: .module) }
                                ?? String(localized: "day.editor.field.timeCap.noLimit", bundle: .module))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        } label: {
                            Text("day.editor.field.timeCap", bundle: .module)
                        }
                    }
                    .disabled(isReadOnly)
                    .listRowBackground(Color.Deltiq.surface)
                case .circuit:
                    // Zirkel hat kein Minuten-Dauer-Konzept - stattdessen
                    // Rundenzahl, Pause zwischen den Runden, und der Modus
                    // (feste Wdh. je Runde vs. bis zur Ausbelastung).
                    Stepper(value: Binding(
                        get: { day.circuitRounds ?? defaultCircuitRounds() },
                        set: { day.circuitRounds = $0 }
                    ), in: 1...20) {
                        LabeledContent {
                            Text("\(day.circuitRounds ?? defaultCircuitRounds())")
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        } label: {
                            Text("day.editor.field.circuitRounds", bundle: .module)
                        }
                    }
                    .disabled(isReadOnly)
                    .listRowBackground(Color.Deltiq.surface)

                    Stepper(value: Binding(
                        get: { day.circuitRestSeconds ?? defaultCircuitRestSeconds() },
                        set: { day.circuitRestSeconds = $0 }
                    ), in: 10...300, step: 5) {
                        LabeledContent {
                            Text("\(day.circuitRestSeconds ?? defaultCircuitRestSeconds())" + String(localized: "unit.seconds.short", bundle: .module))
                                .foregroundStyle(Color.Deltiq.textSecondary)
                        } label: {
                            Text("day.editor.field.circuitRest", bundle: .module)
                        }
                    }
                    .disabled(isReadOnly)
                    .listRowBackground(Color.Deltiq.surface)

                    Picker(selection: Binding(
                        get: { day.circuitMode ?? .fixedReps },
                        set: { day.circuitMode = $0 }
                    )) {
                        Text("day.editor.field.circuitMode.fixedReps", bundle: .module).tag(CircuitRoundMode.fixedReps)
                        Text("day.editor.field.circuitMode.toFailure", bundle: .module).tag(CircuitRoundMode.toFailure)
                    } label: {
                        Text("day.editor.field.circuitMode", bundle: .module)
                    }
                    .disabled(isReadOnly)
                    .listRowBackground(Color.Deltiq.surface)
                case .enduranceIntervals:
                    enduranceIntervalsFields
                }
            }
        } header: {
            sectionHeader(String(localized: "day.editor.section.info", bundle: .module))
        } footer: {
            if isReadOnly {
                Text("day.editor.templateLocked.footer", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    /// Paket 2: reine UI-Auswahl, nicht persistiert - leitet sich aus
    /// `day.enduranceWorkDurationSeconds`/`enduranceWorkDistanceKm` ab.
    /// Genau eines der beiden Felder ist je Modus gesetzt (nie beide, siehe
    /// `TrainingDay`-Doku) - das Setzen eines neuen Modus loescht das jeweils
    /// andere Feld, statt einen veralteten Wert stehen zu lassen.
    private enum EnduranceWorkTargetMode { case time, distance, open }

    private var enduranceWorkTargetModeBinding: Binding<EnduranceWorkTargetMode> {
        Binding(
            get: {
                if day.enduranceWorkDurationSeconds != nil { return .time }
                if day.enduranceWorkDistanceKm != nil { return .distance }
                return .open
            },
            set: { newMode in
                switch newMode {
                case .time:
                    day.enduranceWorkDistanceKm = nil
                    day.enduranceWorkDurationSeconds = defaultEnduranceWorkDurationSeconds()
                case .distance:
                    day.enduranceWorkDurationSeconds = nil
                    day.enduranceWorkDistanceKm = 1.0
                case .open:
                    day.enduranceWorkDurationSeconds = nil
                    day.enduranceWorkDistanceKm = nil
                }
            }
        )
    }

    // Paket 2: in eigene @ViewBuilder-Properties ausgelagert statt inline im
    // grossen `switch format`-Block - sechs zusaetzliche Views in einem
    // einzigen Switch-Case ueberforderte den Swift-Typchecker auf dem
    // CI-Runner (Build haengt bei "Swift-Package bauen" statt in
    // angemessener Zeit durchzulaufen, siehe docs/DELTIQ_DEVICE_ACCEPTANCE.md).
    @ViewBuilder
    private var enduranceIntervalsFields: some View {
        // Paket 2 (Sportart-Unterscheidung, docs/DELTIQ_DEVICE_ACCEPTANCE.md):
        // bewusst OHNE stillen Default (`?? .running`) - ein nil-Wert zeigt
        // den eigenen "nicht festgelegt"-Eintrag, statt beim blossen Oeffnen
        // des Editors unbemerkt auf eine Sportart festzulegen. Bei
        // Erstellung aus dem Generator-Pfad ist der Wert hier bereits
        // gesetzt (siehe `PlanGenerator.cardioCandidates`) und wird nur
        // angezeigt, nicht erneut abgefragt.
        Picker(selection: $day.enduranceSportKind) {
            if day.enduranceSportKind == nil {
                Text("day.editor.field.enduranceSportKind.notSet", bundle: .module).tag(TrainingTypeKind?.none)
            }
            Text(String(localized: String.LocalizationValue(TrainingTypeKind.running.titleKey), bundle: .module))
                .tag(TrainingTypeKind?.some(.running))
            Text(String(localized: String.LocalizationValue(TrainingTypeKind.cycling.titleKey), bundle: .module))
                .tag(TrainingTypeKind?.some(.cycling))
        } label: {
            Text("day.editor.field.enduranceSportKind", bundle: .module)
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)

        Stepper(value: Binding(
            get: { (day.enduranceWarmupDurationSeconds ?? defaultEnduranceWarmupSeconds()) / 60 },
            set: { day.enduranceWarmupDurationSeconds = $0 * 60 }
        ), in: 0...30) {
            LabeledContent {
                Text("\((day.enduranceWarmupDurationSeconds ?? defaultEnduranceWarmupSeconds()) / 60) " + String(localized: "unit.minutes.short", bundle: .module))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            } label: {
                Text("day.editor.field.enduranceWarmup", bundle: .module)
            }
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)

        Stepper(value: Binding(
            get: { day.enduranceIntervalRounds ?? defaultEnduranceIntervalRounds() },
            set: { day.enduranceIntervalRounds = $0 }
        ), in: 1...20) {
            LabeledContent {
                Text("\(day.enduranceIntervalRounds ?? defaultEnduranceIntervalRounds())")
                    .foregroundStyle(Color.Deltiq.textSecondary)
            } label: {
                Text("day.editor.field.enduranceRounds", bundle: .module)
            }
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)

        Picker(selection: enduranceWorkTargetModeBinding) {
            Text("day.editor.field.enduranceWorkTarget.time", bundle: .module).tag(EnduranceWorkTargetMode.time)
            Text("day.editor.field.enduranceWorkTarget.distance", bundle: .module).tag(EnduranceWorkTargetMode.distance)
            Text("day.editor.field.enduranceWorkTarget.open", bundle: .module).tag(EnduranceWorkTargetMode.open)
        } label: {
            Text("day.editor.field.enduranceWorkTarget", bundle: .module)
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)

        enduranceWorkTargetFields

        Stepper(value: Binding(
            get: { day.enduranceRestDurationSeconds ?? defaultEnduranceRestDurationSeconds() },
            set: { day.enduranceRestDurationSeconds = $0 }
        ), in: 15...300, step: 15) {
            LabeledContent {
                Text("\(day.enduranceRestDurationSeconds ?? defaultEnduranceRestDurationSeconds())" + String(localized: "unit.seconds.short", bundle: .module))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            } label: {
                Text("day.editor.field.enduranceRest", bundle: .module)
            }
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)

        Stepper(value: Binding(
            get: { (day.enduranceCooldownDurationSeconds ?? defaultEnduranceCooldownSeconds()) / 60 },
            set: { day.enduranceCooldownDurationSeconds = $0 * 60 }
        ), in: 0...30) {
            LabeledContent {
                Text("\((day.enduranceCooldownDurationSeconds ?? defaultEnduranceCooldownSeconds()) / 60) " + String(localized: "unit.minutes.short", bundle: .module))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            } label: {
                Text("day.editor.field.enduranceCooldown", bundle: .module)
            }
        }
        .disabled(isReadOnly)
        .listRowBackground(Color.Deltiq.surface)
    }

    @ViewBuilder
    private var enduranceWorkTargetFields: some View {
        switch enduranceWorkTargetModeBinding.wrappedValue {
        case .time:
            Stepper(value: Binding(
                get: { day.enduranceWorkDurationSeconds ?? defaultEnduranceWorkDurationSeconds() },
                set: { day.enduranceWorkDurationSeconds = $0 }
            ), in: 15...600, step: 15) {
                LabeledContent {
                    Text("\(day.enduranceWorkDurationSeconds ?? defaultEnduranceWorkDurationSeconds())" + String(localized: "unit.seconds.short", bundle: .module))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                } label: {
                    Text("day.editor.field.enduranceWorkDuration", bundle: .module)
                }
            }
            .disabled(isReadOnly)
            .listRowBackground(Color.Deltiq.surface)
        case .distance:
            TextField(String(localized: "day.editor.field.enduranceWorkDistance", bundle: .module),
                      value: Binding(
                        get: { day.enduranceWorkDistanceKm },
                        set: { day.enduranceWorkDistanceKm = $0 }
                      ),
                      format: .number,
                      prompt: Text("editor.exercise.field.distanceExample", bundle: .module))
                .decimalKeyboard()
                .disabled(isReadOnly)
                .listRowBackground(Color.Deltiq.surface)
        case .open:
            EmptyView()
        }
    }

    @ViewBuilder
    private var startSection: some View {
        if isRestDay {
            Section {
                Button {
                    markRestDaySkipped()
                } label: {
                    HStack {
                        Spacer()
                        Label {
                            Text("day.restDay.complete.button", bundle: .module)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill")
                        }
                            .font(.headline)
                        Spacer()
                    }
                }
                .listRowBackground(Color.Deltiq.surface)
            } footer: {
                Text("day.restDay.complete.footer", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            .listRowSeparatorTint(Color.Deltiq.divider)
        } else {
            adaptiveStartSection
        }
    }

    /// Ausgelagerter Builder fuer den adaptiven Start-CTA. Wird in
    /// eine eigene @ViewBuilder-Property gezogen, damit das `let openForThisDay`
    /// nicht in einem if-else-Branch der parent-ViewBuilder steht (Swift-5.9-
    /// ResultBuilder-Quirk — Bindings innerhalb verschachtelter Branches
    /// koennen je nach Build-Konfiguration zicken).
    @ViewBuilder
    private var adaptiveStartSection: some View {
        let openForThisDay = openSessionForCurrentDay
        Section {
            // Primaerer Hero-CTA statt gruen-hinterlegter Row -
            // .deltiqButtonStyle() bringt Gradient/Glow/Rundung schon mit,
            // listRowBackground/-Insets werden geleert, damit Listens eigenes
            // Zeilen-Chrome die Button-Optik nicht doppelt umrahmt.
            Button {
                // UX-204: Medium-Impact-Haptik — der "Training starten"-
                // Klick ist ein bewusster Commitment-Schritt, das verdient
                // ein satteres haptisches Feedback als ein Set-Tap.
                DeltiqHaptics.impact(.medium)
                if let open = openForThisDay {
                    resumeOpenSession(open)
                } else {
                    startSession()
                }
            } label: {
                Label {
                    Text(openForThisDay != nil
                         ? "day.editor.start.resume"
                         : "day.editor.start.button",
                         bundle: .module)
                } icon: {
                    Image(systemName: openForThisDay != nil
                        ? "play.circle.fill"
                        : "play.fill")
                }
            }
            .buttonStyle(.plain)
            .deltiqButtonStyle()
            .disabled(day.activeExercises.isEmpty)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        } footer: {
            if day.activeExercises.isEmpty {
                Text("day.editor.start.hintEmpty", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            } else if openForThisDay != nil {
                Text("day.editor.start.resumeHint", bundle: .module)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    /// Liefert die offene Session, deren `.day` mit dem aktuell
    /// editierten Tag uebereinstimmt. Wenn nil → kein Resume-Pfad,
    /// regulaerer Start-Button wird gerendert.
    private var openSessionForCurrentDay: WorkoutSession? {
        openSessions.first { $0.day?.persistentModelID == day.persistentModelID }
    }

    @ViewBuilder
    private var exercisesSection: some View {
        Section {
            if day.activeExercises.isEmpty {
                Text(isRestDay
                     ? "day.editor.exercises.restDayEmpty"
                     : "day.editor.exercises.empty",
                     bundle: .module)
                    .foregroundStyle(Color.Deltiq.textSecondary)
                    .font(.callout)
                    .listRowBackground(Color.Deltiq.surface)
            } else if isReadOnly {
                // Template — Reorder/Delete deaktiviert. Einzelne Übung tappen
                // führt weiterhin in den ExerciseEditor (der seinerseits read-
                // only ist und nur die Trainings-Parameter sichtbar macht).
                ForEach(orderedExercises) { exercise in
                    Button {
                        exerciseToEdit = exercise
                    } label: {
                        ExerciseRow(exercise: exercise)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.Deltiq.surface)
                }
            } else {
                ForEach(Array(orderedExercises.enumerated()), id: \.element.forEachIdentity) { idx, exercise in
                    Button {
                        exerciseToEdit = exercise
                    } label: {
                        ExerciseRow(exercise: exercise, isInSuperset: exercise.supersetId != nil)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.Deltiq.surface)
                    // Swipe-Action "Mit oberer verbinden" / "Trennen".
                    // Nur sinnvoll ab Index 1 (es muss eine Uebung darueber
                    // existieren). Toggle-Verhalten: angeklickt → verbinden,
                    // erneut angeklickt → wieder aus Superset rausnehmen.
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        if idx > 0 {
                            Button {
                                toggleSupersetWithPrevious(at: idx)
                            } label: {
                                Label {
                                    Text(exercise.supersetId == nil
                                         ? "day.editor.superset.link"
                                         : "day.editor.superset.unlink",
                                         bundle: .module)
                                } icon: {
                                    Image(systemName: exercise.supersetId == nil
                                        ? "link"
                                        : "link.badge.plus")
                                }
                            }
                            .tint(Color.deltiqOrangeSwipe)
                        }
                    }
                }
                .onMove(perform: moveExercises)
                .onDelete(perform: deleteExercises)
            }
        } header: {
            HStack {
                sectionHeader(String(localized: "day.editor.section.exercises", bundle: .module))
                // README 2.10/19c-19d: Format + Deckel als neutrale Kapsel
                // neben dem Section-Header, statt dass die Zeilen darunter
                // eine erfundene Pausen-Angabe zeigen.
                if let format = day.timeFormat {
                    DeltiqPill(timedFormatPillText(format), style: .neutral)
                }
                Spacer()
                if !isReadOnly {
                    Button {
                        showingPicker = true
                    } label: {
                        Label {
                            Text("common.add", bundle: .module)
                        } icon: {
                            Image(systemName: "plus")
                        }
                            .labelStyle(.iconOnly)
                    }
                    .foregroundStyle(Color.deltiqOrangeText)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                // README 2.10/19c-19d: ersetzt die (bei Zeitformaten
                // erfundene) Pausen-Angabe durch einen ehrlichen Fusshinweis.
                if let format = day.timeFormat {
                    Text(String(localized: String.LocalizationValue(timedFormatHintKey(for: format)), bundle: .module))
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
                if isReadOnly {
                    Text("day.editor.templateLocked.exercises", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                } else if !day.activeExercises.isEmpty {
                    Text("day.editor.exercises.editHint", bundle: .module)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.Deltiq.textSecondary)
                }
            }
        }
        .listRowSeparatorTint(Color.Deltiq.divider)
    }

    // MARK: - DEL-142 Tagesanalyse

    /// Form-Section um die `DayAnalysisCard`. Drei Branches:
    ///   * Übungs-Liste leer → `.empty`-Card mit Hint
    ///   * `DayAnalyzer.analyze(...)` liefert nil (Edge-Case, wenn alle
    ///     Übungen archived oder Warmup/Cooldown) → ebenfalls `.empty`
    ///   * Sonst → `.analysis(...)`-Card mit den berechneten Werten
    ///
    /// Section-Header bleibt leer — die Card hat ihren eigenen Header
    /// mit Icon + Titel. listRowInsets removed so the Bento-Card-Look
    /// dasselbe Padding-System hat wie auf dem Dashboard.
    @ViewBuilder
    private var dayAnalysisSection: some View {
        Section {
            let exercises = day.activeExercises
            let analysis = DayAnalyzer.analyze(
                exercises: exercises,
                timeFormat: day.timeFormat,
                timeCapMinutes: day.timeCapMinutes,
                circuitRounds: day.circuitRounds,
                circuitRestSeconds: day.circuitRestSeconds
            )

            if let analysis {
                DayAnalysisCard(mode: .analysis(analysis))
            } else {
                DayAnalysisCard(mode: .empty)
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
        .listRowBackground(Color.clear)
    }

    // MARK: Derived

    /// Archivierte Snapshots (Urlaubs-Modus) sind aus der UI raus —
    /// nur aktive Uebungen anzeigen + sortieren.
    private var orderedExercises: [Exercise] {
        day.activeExercises
            .filter { !pendingExerciseDeleteIDs.contains($0.persistentModelID) }
            .sorted { $0.orderIndex < $1.orderIndex }
    }

    private var weekdayOptions: [Int] {
        // Review PL1-06: ein Tag je Wochentag - von anderen Tagen belegte stehen nicht zur Wahl (tauschen geht im
        // Plan-Editor per Ziehen).
        let taken = Set(day.plan?.days.filter { $0.persistentModelID != day.persistentModelID }.map(\.weekday) ?? [])
        return WeekdaySlots.mondayFirst.filter { $0 == day.weekday || !taken.contains($0) }
    }

    // MARK: Actions

    /// Entry-Point fuer eine Picker-Auswahl. Checked, ob das
    /// Template-Equipment zum aktuellen Plan-Env passt. Bei Konflikt wird
    /// statt sofortigem Insert der Confirmation-Dialog aufgemacht.
    /// Custom-Templates werden NIE als Konflikt gewertet — der User hat sie
    /// bewusst angelegt.
    private func handleExerciseSelection(_ template: ExerciseTemplate) {
        guard let planEnv = day.plan?.targetEnvironment,
              !template.isCustom,
              !ExerciseLibraryData.isEquipment(template.equipment, compatibleWith: planEnv)
        else {
            addExercise(from: template)
            return
        }
        let required = minimumEnvironment(for: template.equipment)
        pendingEquipmentConflict = PendingEquipmentConflict(
            template: template,
            requiredEnv: required,
            planEnv: planEnv
        )
    }

    /// Mappt Equipment auf das niedrigst-passende Env, das der User
    /// braucht, um die Uebung sinnvoll auszufuehren. Dumbbells/Kettlebells/
    /// Bands gehen schon in HomeGym; Barbell/Machine/Cable brauchen Gym.
    private func minimumEnvironment(for equipment: Equipment) -> EnvironmentType {
        switch equipment {
        case .bodyweight:                                return .noEquipment
        case .dumbbell, .kettlebell, .band:              return .homeGym
        case .barbell, .machine, .cable:                 return .gym
        }
    }

    /// User waehlt "Plan umstellen". Der `PlanEnvironmentMigrator` stellt den
    /// Plan um (wiederherstellen, wo das geht, sonst anpassen) - damit z.B. eine
    /// KH-Variante nicht neben einer auf einmal hinfaelligen BW-Variante stehen
    /// bleibt. Dann adden wir die ausloesende Uebung als ganz normale neue Exercise.
    private func switchPlanEnvAndAdd(conflict: PendingEquipmentConflict) {
        guard let plan = day.plan else {
            addExercise(from: conflict.template)
            return
        }
        // Review PL1-17: ein offenes Training behaelt seine Uebungen.
        guard !plan.hasOpenSession else {
            showTransientToast(String(localized: "planEditor.environment.blockedActiveSession", bundle: .module))
            return
        }
        // Der Wechsel loescht und ersetzt Zeilen: eine per Wischen wartende Loeschung gilt ab jetzt, sonst trifft ihr
        // Timer danach auf geloeschte Zeilen und nimmt das zurueckgeholte Original mit.
        commitPendingExerciseDeletion()
        let hadUnsavedOrder = isExerciseOrderDirty
        // Gleiche Regel wie Einstellungen und Plan-Editor. Sie setzt auch den neuen Ort und braucht dafuer den alten.
        let outcome = PlanEnvironmentMigrator.switchPlan(
            plan,
            toEnvironment: conflict.requiredEnv,
            adding: conflict.template,
            to: day,
            modelContext: modelContext
        )
        let r = outcome.result
        if outcome.broughtPick {
            // Die Wahl ist mit dem Zurueckholen wieder da: nicht noch einmal anlegen, aber speichern.
            do {
                try modelContext.save()
            } catch {
                showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
                return
            }
        } else {
            // Eigentliche neue Uebung adden (NACH dem Migrator, sonst wird sie
            // selber gleich umsortiert/ersetzt).
            addExercise(from: conflict.template)
        }
        // Der Wechsel ist sofort wirksam und kann Zeilen verschieben. Ohne eigenes Umsortieren davor ist das der neue
        // Ausgangsstand, sonst stuende der Tag danach als geaendert da.
        if !hadUnsavedOrder { exerciseOrderIndexAtOpen = day.activeOrderIndices }

        var parts: [String] = []
        parts.append(
            String(localized: "day.editor.switchPlan.toast.environment", bundle: .module)
                .replacingOccurrences(of: "%1$@", with: environmentLabel(conflict.requiredEnv))
        )
        if r.restored > 0 {
            parts.append(String(format: String(localized: "planEditor.result.restored", bundle: .module), r.restored))
        }
        if r.swapped > 0 {
            parts.append(
                String(localized: "day.editor.switchPlan.toast.swapped", bundle: .module)
                    .replacingOccurrences(of: "%1$lld", with: "\(r.swapped)")
            )
        }
        let message = parts.joined(separator: " · ")
        withAnimation(.easeOut(duration: 0.2)) {
            swapResultToast = message
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            withAnimation(.easeIn(duration: 0.2)) {
                swapResultToast = nil
            }
        }
    }

    private func environmentLabel(_ env: EnvironmentType) -> String {
        String(localized: env.localizedName)
    }

    /// Verbindet die Uebung an `idx` mit der direkt darueber zum
    /// Superset. Beide bekommen die selbe `supersetId`. Wenn die obere
    /// bereits in einem Superset ist, schliessen wir uns dem an statt einen
    /// neuen anzulegen. Erneuter Aufruf → loest die Verbindung.
    private func toggleSupersetWithPrevious(at idx: Int) {
        let arr = orderedExercises
        guard idx > 0, idx < arr.count else { return }
        let current = arr[idx]
        let previous = arr[idx - 1]

        if current.supersetId != nil {
            // Trennen: Wenn current als einziger Teil ihrer Gruppe bleibt
            // (gruppe-size <= 2 nach dem entfernen), nullen wir auch den
            // verbleibenden Partner — denn ein "Superset of 1" macht
            // semantisch keinen Sinn.
            let id = current.supersetId!
            current.supersetId = nil
            Self.exercisesToUnlinkAfterSupersetSplit(arr, groupID: id).forEach { $0.supersetId = nil }
        } else {
            let id = previous.supersetId ?? UUID()
            previous.supersetId = id
            current.supersetId = id
        }
        // Review PL1-25: gilt sofort, wie Hinzufuegen und Loeschen.
        try? modelContext.save()
    }

    private func addExercise(from template: ExerciseTemplate) {
        // NUR der deutsche Library-Base-Name landet in
        // `Exercise.name`. Frueher wurde hier `template.displayName`
        // genommen — das fror die aktuelle Locale ein und produzierte
        // Eintraege wie "Koşu Bandı"/"Treadmill" in der DB, die nach einem
        // Sprachwechsel falsch gerendert wurden. Der DE-Base ist der stabile
        // Library-Anchor; die UI-Sicht macht den Lookup ueber
        // `displayName` (Extension) wieder lokalisiert.
        let exercise = Exercise(
            name: template.name,
            // Stabile Rueckreferenz,
            // ueberlebt ein spaeteres Umbenennen der Vorlage.
            exerciseTemplateID: template.id,
            // Cardio- + Time-Based-Uebungen starten mit genau 1 Satz
            // (eine Distanz-/Dauer- bzw. Halte-Zeile). Die Standard-3-Saetze
            // ergeben fuer einen Lauf/Plank keinen Sinn. Strength bleibt 3.
            sets: (template.isCardio || template.isTimeBased) ? 1 : 3,
            orderIndex: day.nextOrderIndex(),
            // Picker-Pick einer Cardio-Uebung (z.B. "Outdoor Run") soll
            // direkt mit `isCardio = true` im Plan landen — sonst kriegt
            // der User die falsche SetRow-UI.
            isCardio: template.isCardio,
            isTimeBased: template.isTimeBased,
            // Compound-Flag aus dem Library-Template ziehen. Die
            // 5 kanonischen Barbell-Lifts werden als Compound markiert,
            // alles andere als Isolation. User kann's spaeter im
            // ExerciseEditor manuell ueberschreiben.
            isCompound: template.isSystemCompound,
            // Belastungsfaktoren aus dem Library-Template ziehen,
            // damit Recovery-/Fatigue-Scoring schon ab dem ersten Workout
            // mit den richtigen Werten rechnet.
            systemicFatigueFactor: template.systemicFatigueFactor,
            localMuscleDamageFactor: template.localMuscleDamageFactor,
            cnsDemandFactor: template.cnsDemandFactor,
            axialLoadFactor: template.axialLoadFactor,
            technicalComplexityFactor: template.technicalComplexityFactor,
            recoveryClass: template.recoveryClass,
            primaryMuscle: template.primaryMuscle,
            equipment: template.equipment,
            day: day
        )
        modelContext.insert(exercise)
        // Sportart aus dem Library-Template propagieren (analog
        // ProgramInstantiator), damit spontane Cardio-Einheiten denselben
        // resolvedEnduranceSportKind liefern wie plan-generierte.
        exercise.enduranceSportKind = template.enduranceSportKind
        // Dieser Screen ist laut Typ-Doku ein
        // "Autosave-Screen ohne eigenen Save-Schritt" - man verlaesst ihn
        // normal ueber den Zurueck-Chevron, nicht nur ueber "Fertig". Ohne
        // expliziten Save hing die neue Uebung am impliziten Autosave -
        // derselbe Musterfehler wie bei `deleteExercises` oben (siehe
        // dortige Doku), hier aber uebersehen.
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(exercise)
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
        }
    }

    private func addCustomExercise(_ draft: CustomExerciseDraft) {
        let trimmed = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // Persist as a custom template too — the exercise reappears in the picker
        // next time so the user doesn't have to retype it.
        // Metadaten aus dem Erstell-Sheet (Muskel/Equipment/Compound)
        // statt neutraler Defaults — Picker zeigt sie korrekt an, DayAnalyzer
        // kann den Muscle-Focus berechnen.
        let loadFactors = ExerciseTemplate.customLoadFactors(isCompound: draft.isCompound)
        let template = ExerciseTemplate(
            name: trimmed,
            equipment: draft.equipment,
            primaryMuscle: draft.primaryMuscle,
            isCustom: true,
            isSystemCompound: draft.isCompound,
            systemicFatigueFactor: loadFactors.systemicFatigueFactor,
            localMuscleDamageFactor: loadFactors.localMuscleDamageFactor,
            cnsDemandFactor: loadFactors.cnsDemandFactor,
            axialLoadFactor: loadFactors.axialLoadFactor,
            technicalComplexityFactor: loadFactors.technicalComplexityFactor,
            recoveryClass: loadFactors.recoveryClass
        )
        modelContext.insert(template)

        let exercise = Exercise(
            name: trimmed,
            exerciseTemplateID: template.id,
            orderIndex: day.nextOrderIndex(),
            isCompound: draft.isCompound,
            primaryMuscle: draft.primaryMuscle,
            equipment: draft.equipment,
            day: day
        )
        modelContext.insert(exercise)
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(exercise)
            modelContext.delete(template)
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
        }
    }

    /// Name/Struktur analog zu
    /// `PlanEditorView.revertToSnapshot()` — rollt die `metaSection`-Felder
    /// UND (neu) die Uebungs-Reihenfolge zurueck.
    private func revertToSnapshot() {
        snapshot.apply(to: day)
        revertExerciseOrder(usingSnapshot: exerciseOrderIndexAtOpen)
        // Audit-Fund Modul 21: ohne dies kann ein zwischenzeitlicher impliziter
        // Autosave (App-Hintergrund) den verworfenen Wert ueberleben - best-
        // effort speichern, aber den Dismiss nie wegen eines Save-Fehlers
        // blockieren (der Nutzer hat den Discard bereits bestaetigt).
        try? modelContext.save()
        dismiss()
    }

    /// Reine Rueckschreib-Logik mit explizitem
    /// `orderIndexAtOpen`-Parameter statt direktem `@State`-Zugriff — testbar
    /// ohne lebende SwiftUI-Umgebung (siehe Tests/DeltiqUITests).
    /// Uebungen, die beim Oeffnen schon da waren, zurueck auf ihren
    /// urspruenglichen Platz — ignoriert seitdem neu hinzugefuegte/geloeschte
    /// Uebungen (siehe `exerciseOrderIndexAtOpen`-Doc).
    internal func revertExerciseOrder(usingSnapshot orderIndexAtOpen: [PersistentIdentifier: Int]) {
        day.restoreOrderIndices(orderIndexAtOpen)
    }

    /// Reorder via Drag&Drop. Per `Array.move` umschichten, dann
    /// alle `orderIndex` neu kontinuierlich 0..n-1 vergeben — sonst entstehen
    /// Luecken, die nach dem naechsten Delete unstable sortieren.
    /// **Superset-aware**: Wenn der User eine Uebung zieht, die zu einem
    /// Superset gehoert (`supersetId != nil`), nehmen wir den Partner
    /// automatisch mit. Sonst zerreisst ein versehentlicher Drag die
    /// DEL-083-Kopplung lautlos.
    private func moveExercises(from source: IndexSet, to destination: Int) {
        // Review PL1-21: eine nur ausgeblendete Zeile behielte sonst ihre Nummer.
        commitPendingExerciseDeletion()
        var arr = orderedExercises
        let expandedSource = expandSupersetGroups(in: arr, base: source)
        arr.move(fromOffsets: expandedSource, toOffset: destination)
        for (i, exercise) in arr.enumerated() {
            exercise.orderIndex = i
        }
    }

    /// Erweitert eine Drag-Source-IndexSet um alle Geschwister-Indices, die
    /// denselben `supersetId` tragen — Superset-Bloecke bleiben so beim
    /// Reorder zusammen.
    private func expandSupersetGroups(in arr: [Exercise], base: IndexSet) -> IndexSet {
        var expanded = base
        for index in base {
            guard index < arr.count, let supersetId = arr[index].supersetId else { continue }
            for (i, ex) in arr.enumerated() where ex.supersetId == supersetId {
                expanded.insert(i)
            }
        }
        return expanded
    }

    /// Loescht aktive Uebungen (`ExerciseDeletion`: die ersetzte Uebung bleibt fuer den Rueckweg erhalten).
    ///
    /// Loeschen/Reorder
    /// sind bewusst "sofort wirksame Aktionen ohne Save/Cancel-Konzept"
    /// (siehe `snapshot`-Typ-Doku) — sie haengen deshalb NICHT am
    /// "Fertig"-Checkmark (`saveAndDismiss()`), sondern muessen SOFORT
    /// selbst dauerhaft werden, da weder "Fertig" noch der Zurueck-Chevron
    /// (`isDirty` ignoriert Loeschen/Reorder ausdruecklich) danach noch
    /// garantiert ausgeloest werden. Ohne diesen expliziten Save verliess
    /// sich die Loeschung bislang auf SwiftDatas impliziten Context-
    /// Autosave — ein App-Kaltstart kurz danach konnte die Loeschung
    /// dadurch verlieren (derselbe, bereits an anderer Stelle TestingBot-
    /// bestaetigte Musterfehler, siehe `TrainingDayContentSnapshotWriter-
    /// Tests.testCapturePersistsWithoutAnyAdditionalCallerSave`).
    ///
    /// Scheitert der Save: KEIN automatischer Wiederaufbau der geloeschten
    /// Uebung(en). Ein `context.rollback()` ist in dieser App bewusst
    /// ausgeschlossen (wirkt auf den GESAMTEN, geteilten Context und wuerde
    /// unabhaengige, anderswo bereits bestaetigte Aenderungen mit zerstoeren
    /// — siehe `PlanGeneratorInstantiator`-Typ-Doku). Eine manuell neu
    /// angelegte Ersatz-Uebung waere ebenfalls KEINE echte Wiederherstellung
    /// — sie bekaeme eine neue `instanceID` und wuerde damit die ueber P8
    /// Stufe-2 abgesicherte Resume-Identitaet einer eventuell gerade
    /// offenen Session brechen. Stattdessen nur sichtbarer Fehlerhinweis
    /// (bestehende `swapResultToast`-Konvention) — der User sieht die
    /// geloeschte Uebung weiterhin als entfernt und kann sie bei Bedarf wie
    /// jede andere Uebung ueber den Bibliotheks-Picker erneut hinzufuegen.
    /// Pure-Logic-Helfer fuer den Crash-Fix (Block C, TestingBot, 2/2
    /// reproduziert): liefert die nach dem Loeschen verbleibenden Uebungen,
    /// berechnet AUSSCHLIESSLICH aus der uebergebenen Momentaufnahme
    /// `snapshot` (vor dem `modelContext.delete(...)` erfasst). `internal`
    /// und ohne `modelContext`-Zugriff, daher direkt testbar — siehe
    /// `DayEditorDeleteReindexTests`.
    internal static func remainingAfterDeletion(
        _ snapshot: [Exercise], removing offsets: IndexSet
    ) -> [Exercise] {
        snapshot.enumerated()
            .filter { !offsets.contains($0.offset) }
            .map(\.element)
    }

    /// Audit-Fund Modul 21: bei 3+ Mitgliedern trennt das Loesen des
    /// mittleren Elements die Gruppe in zwei nicht mehr benachbarte Teile —
    /// reine Groessenpruefung (count <= 1) uebersieht das. `internal` und
    /// ohne `modelContext`-Zugriff, daher direkt testbar — siehe
    /// `remainingAfterDeletion` oben fuer dasselbe Muster.
    internal static func exercisesToUnlinkAfterSupersetSplit(
        _ ordered: [Exercise], groupID: UUID
    ) -> [Exercise] {
        let remainingIndices = ordered.indices.filter { ordered[$0].supersetId == groupID }
        let isContiguous = remainingIndices.last.map { $0 - remainingIndices[0] + 1 == remainingIndices.count } ?? true
        guard remainingIndices.count <= 1 || !isContiguous else { return [] }
        return remainingIndices.map { ordered[$0] }
    }

    private func deleteExercises(at offsets: IndexSet) {
        // Commit any previously pending deletion immediately (user swiped again).
        if !pendingExercisesToDelete.isEmpty {
            pendingExerciseDeletionTask?.cancel()
            commitExerciseDeletion(exercises: pendingExercisesToDelete, snapshot: pendingExerciseDeleteSnapshot)
        }

        let arr = orderedExercises
        let toDelete = offsets.map { arr[$0] }
        let snapshot = arr

        // Hide visually; actual deletion is deferred so the user can undo.
        for ex in toDelete { pendingExerciseDeleteIDs.insert(ex.persistentModelID) }
        pendingExercisesToDelete = toDelete
        pendingExerciseDeleteSnapshot = snapshot

        undoAction = {
            pendingExerciseDeletionTask?.cancel()
            pendingExerciseDeletionTask = nil
            for ex in toDelete { pendingExerciseDeleteIDs.remove(ex.persistentModelID) }
            pendingExercisesToDelete = []
            pendingExerciseDeleteSnapshot = []
            undoAction = nil
            swapResultToast = nil
        }

        showTransientToast(String(localized: "day.editor.exercise.deleted", bundle: .module))

        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            commitExerciseDeletion(exercises: toDelete, snapshot: snapshot)
            pendingExercisesToDelete = []
            pendingExerciseDeleteSnapshot = []
            undoAction = nil
        }
        pendingExerciseDeletionTask = task
    }

    /// Fuehrt eine noch im 3-s-Fenster wartende Loeschung sofort aus. Bis dahin ist die Zeile nur ausgeblendet: wer den
    /// Tag liest oder umbaut, ruft das zuerst auf.
    private func commitPendingExerciseDeletion() {
        guard !pendingExercisesToDelete.isEmpty else { return }
        pendingExerciseDeletionTask?.cancel()
        pendingExerciseDeletionTask = nil
        commitExerciseDeletion(exercises: pendingExercisesToDelete, snapshot: pendingExerciseDeleteSnapshot)
        pendingExercisesToDelete = []
        pendingExerciseDeleteSnapshot = []
        undoAction = nil
    }

    private func commitExerciseDeletion(exercises: [Exercise], snapshot: [Exercise]) {
        // Ein verworfener Spontan-Tag kann waehrend der 3 s schon weggeraeumt sein.
        guard !day.isDeleted, day.modelContext != nil else { return }
        let hadUnsavedOrder = isExerciseOrderDirty
        let deletedIDs = Set(exercises.map(\.persistentModelID))
        let groups = Set(exercises.compactMap(\.supersetId))
        for exercise in exercises {
            ExerciseDeletion.delete(exercise, in: modelContext)
        }
        // Re-index from pre-delete snapshot to avoid SwiftData sync race (DEL-Day-Editor-Swipe crash).
        // Audit-Fund Modul 21: nach orderIndex sortieren, nicht nach der im snapshot
        // eingefrorenen Array-Position - sonst ueberschreibt ein Commit eine
        // zwischenzeitliche Drag&Drop-Umsortierung (moveExercises) wieder mit der
        // Reihenfolge von VOR dem Loeschen.
        let remaining = snapshot
            .filter { !deletedIDs.contains($0.persistentModelID) && !pendingExerciseDeleteIDs.contains($0.persistentModelID) }
            .sorted { $0.orderIndex < $1.orderIndex }
        for (i, exercise) in remaining.enumerated() {
            exercise.orderIndex = i
        }
        // Review PL1-25: wer jetzt allein oder getrennt steht, verliert seinen Supersatz.
        for group in groups {
            Self.exercisesToUnlinkAfterSupersetSplit(remaining, groupID: group).forEach { $0.supersetId = nil }
        }
        do {
            try modelContext.save()
            // Audit-Fund Modul 21: erst nach erfolgreichem Save freigeben -
            // sonst zeigt orderedExercises die Uebung bei einem Save-Fehlschlag
            // sofort wieder an, obwohl sie im modelContext bereits geloescht ist.
            for id in deletedIDs { pendingExerciseDeleteIDs.remove(id) }
            // Review PL1-20: die neuen Nummern sind kein Umsortieren.
            if !hadUnsavedOrder { exerciseOrderIndexAtOpen = day.activeOrderIndices }
        } catch {
            showTransientToast(String(localized: "day.editor.exercise.delete.saveFailed", bundle: .module))
        }
    }

    private func showTransientToast(_ message: String) {
        // Review PL1-22: ein aelterer Timer blendet keinen neueren Hinweis aus, wie im Plan-Editor.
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

    /// Triggered vom "Training starten"-Button. Wenn eine ungespeicherte
    /// Session existiert, oeffnet sich der Recovery-Dialog —
    /// erst nach User-Entscheidung wird tatsaechlich neu gestartet.
    private func startSession() {
        if !openSessions.isEmpty {
            showingOpenSessionDialog = true
        } else {
            actuallyStartNewSession()
        }
    }

    /// Erstellt + navigiert in eine neue Session. Wird sowohl direkt
    /// (kein Konflikt) als auch nach Recovery-Entscheidung aufgerufen.
    private func actuallyStartNewSession() {
        // `TrainingDayContentSnapshotWriter.capture` unten liest `day.activeExercises` live: eine noch wartende
        // Loeschung wuerde mit eingefroren und dort als "waehrend der Session entfernt" erscheinen.
        commitPendingExerciseDeletion()
        // Rueckfrage nach langer Pause, VOR dem Insert. Derselbe
        // Abfang wie in DashboardView — sonst waere das Verhalten davon
        // abhaengig, von welchem Screen aus gestartet wird.
        // Reine
        // Zeitformat-Tage (AMRAP/EMOM/Auf Zeit) haben keine Zielgewichte,
        // die eine Reduktion betreffen koennte — die Rueckfrage waere hier
        // irrefuehrend. `timeFormat` ist ein einzelnes Feld pro TrainingDay,
        // ein Tag ist also nie "gemischt": entweder komplett Zeitformat
        // oder komplett normales Satz/Wiederholungs-Training.
        // #318 Punkt 5: ohne Historie gilt die im Onboarding angegebene Pause.
        if day.timeFormat == nil, deloadEnabled, comebackAssessment == nil,
           let assessment = AbsenceDeload.assess(in: modelContext)
            ?? AbsenceDeload.assessDeclaredPause(in: modelContext) {
            pendingComebackStart = { actuallyStartNewSession() }
            comebackAssessment = assessment
            return
        }
        let session = WorkoutSession(
            startTime: Date(),
            endTime: Date(),
            durationMinutes: 0,
            exerciseCount: day.activeExercises.count,
            isCompleted: false,
            // Bugfix (README 2.35, Ad-Hoc-Zeitformat-Start ueber diesen Editor):
            // `isAdHoc` galt bisher als stabiler Marker mit GENAU einem
            // Erzeugungspfad (`startAdHocWorkout`, siehe Kommentar in
            // `WorkoutSession+DisplayName.swift`) - das stimmt seit dem Ad-Hoc-
            // Zeitformat-Start nicht mehr, der ebenfalls einen planlosen Tag
            // hier her navigiert. Ohne dieses Flag wuerde z.B.
            // `TimedWorkoutPlayerView.discardTimedSession` den verwaisten Tag
            // beim Abbrechen nicht mitloeschen (die Bedingung dort prueft
            // `session.isAdHoc`, nicht `day.plan == nil`).
            isAdHoc: day.plan == nil,
            dayName: day.name,
            day: day
        )
        modelContext.insert(session)
        TrainingDayContentSnapshotWriter.capture(for: session, in: modelContext)
        didStartSessionForAdHocDay = true
        navigation.workoutPath.append(ActiveSessionRoute(session: session))
    }

    /// README 2.35: siehe Doc-Kommentar bei `didStartSessionForAdHocDay` und
    /// beim `.onDisappear`-Aufruf in `body`. Loescht NUR einen planlosen Tag,
    /// fuer den nie erfolgreich eine Session angelegt wurde - egal wie viele
    /// Uebungen ueber den Bibliotheks-Picker schon hinzugefuegt wurden, ohne
    /// Session ist davon nichts "echt" (kein anderer Weg fuehrt je wieder zu
    /// diesem Tag zurueck).
    private func sweepAbandonedAdHocDayIfNeeded() {
        // Audit S1-08: ein Tag mit Training darunter ist nicht verwaist, auch wenn dieser
        // Editor es nicht selbst gestartet hat.
        guard day.modelContext != nil, day.plan == nil, !didStartSessionForAdHocDay, day.sessions.isEmpty else { return }
        // `TrainingDay.swift` cascade-deletes its `Exercise`s — a still-
        // pending 3s undo-grace deletion Task (`deleteExercises`) would
        // otherwise fire ~3s later against a model whose row this sweep
        // already removed. Cancelling here (not unconditionally in
        // `.onDisappear`) leaves the normal, non-swept case untouched: a
        // pending delete still commits in the background as usual when the
        // user navigates away from a REAL day.
        pendingExerciseDeletionTask?.cancel()
        modelContext.delete(day)
        // Siehe `ActiveWorkoutView.discardWorkout()` -
        // .onDisappear hat keinen sinnvollen Toast-Ort mehr, best-effort
        // speichern reicht fuer diesen Low-Stakes-Sweep.
        try? modelContext.save()
    }

    /// DEL-042 "Fortsetzen": navigiere in die existing offene Session ohne
    /// eine neue zu erstellen.
    ///
    /// Optionaler `session`-Parameter — wenn vom Dialog-Pfad
    /// (Recovery) ohne Argument aufgerufen, fallbacked es auf
    /// `openSessions.first`. Aus dem adaptiven Plan-Detail-CTA wird die
    /// konkrete `openSessionForCurrentDay` reingereicht, damit auch bei
    /// mehreren offenen Sessions (selten, aber moeglich) die richtige
    /// fortgesetzt wird.
    private func resumeOpenSession(_ session: WorkoutSession? = nil) {
        guard let open = session ?? openSessions.first else { return }
        navigation.workoutPath.append(ActiveSessionRoute(session: open))
    }

    /// DEL-042 "Speichern & neu starten": schliesst die alte Session ab wie "Workout beenden" (Rekorde, Progression,
    /// Health) und startet dann eine neue.
    private func completeOpenSessionAndStartNew() {
        guard let open = openSessions.first else {
            actuallyStartNewSession()
            return
        }
        // Die Pausen-Ablage haengt am Beginn, den der Abschluss bei einem nachgetragenen Training zuruecksetzt.
        let startedAt = open.startTime
        // Ein vergessenes Training endet mit seinem letzten Satz, nicht jetzt (Review TR3-04).
        let end = SessionDurationEstimator.closingDate(
            start: startedAt, lastLogged: open.loggedSets.map(\.date).max(), now: Date()
        )
        // Audit S6-01: die Pausen eines Zeit-Trainings zaehlen nicht zur Dauer.
        let paused = WorkoutPauseStore.load(sessionStart: startedAt).total(now: end)
        // Review TR1-02: ein Zeit-Training endet spaetestens an seinem Deckel.
        let cappedEnd = PlayerTiming.runEnd(
            start: startedAt, pausedSeconds: paused,
            activeLimit: PlayerTiming.activeLimitSeconds(
                format: open.contentSnapshotTimeFormat, capMinutes: open.contentSnapshotTimeCapMinutes,
                finishTimeSeconds: open.finishTimeSeconds
            ),
            now: end
        )
        // Scheitert das Speichern, nimmt der Abschluss alles zurueck, und es geht NICHT in eine neue Session.
        do {
            try SessionCompletion.complete(open, endingAt: cappedEnd, pausedSeconds: paused, in: modelContext)
        } catch {
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
            return
        }
        WorkoutPauseStore.clear(sessionStart: startedAt)
        // Die Live Activity der alten Session liefe sonst verwaist weiter.
        restTimerActivity.endRestTimer(reason: .skipped)
        TimedWorkoutBackground.shared.cancelOrphanedSignals()
        if let healthKit {
            HealthWorkoutWriter.pushLive(session: open, healthKit: healthKit, context: modelContext)
        }
        actuallyStartNewSession()
    }

    /// DEL-042 "Verwerfen": lösche die alte Session samt ihrer Logs und starte neu.
    private func discardOpenSessionAndStartNew() {
        guard let open = openSessions.first else {
            actuallyStartNewSession()
            return
        }
        // Siehe `DashboardView.discardOtherOpenSessionsAndStartNew()` -
        // dieselbe Session-weite Live Activity kann hier verwaist
        // zurueckbleiben, wenn sie nicht explizit beendet wird.
        restTimerActivity.endRestTimer(reason: .skipped)
        open.deleteWithLogs(in: modelContext)
        // Gleiches Muster wie
        // `completeOpenSessionAndStartNew` oben - kein stilles Weitermachen,
        // kein Rollback des bereits vorgemerkten Deletes.
        do {
            try modelContext.save()
        } catch {
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
            return
        }
        TimedWorkoutBackground.shared.cancelOrphanedSignals()
        actuallyStartNewSession()
    }

    /// Schreibt eine isRestDay=true-Session in den Store. Der PlanNavigator zaehlt
    /// alle completed-Sessions, also rueckt der Pointer auf den naechsten echten
    /// Tag. Da isRestDay=true, taucht der Eintrag NICHT in History/Trophy-Room
    /// /Recent-Workouts auf. Nach dem Insert poppen wir ein Step im NavigationStack
    /// zurueck zum Plan-Editor, damit der User direkt sieht, dass der Tag erledigt
    /// ist.
    private func markRestDaySkipped() {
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
        // Anders als `actuallyStartNewSession()`
        // oben ruft dieser Pfad nie `TrainingDayContentSnapshotWriter.capture`
        // auf (wo der andere Insert seinen Save "gratis" bekommt) - ohne
        // expliziten Save hing die "uebersprungen"-Session komplett am
        // impliziten Autosave. Bei Fehler NICHT zurueck navigieren, sonst
        // sieht der User einen bereits bestaetigten Skip, der sich nach
        // einem Kaltstart wieder loest.
        do {
            try modelContext.save()
        } catch {
            modelContext.delete(session)
            showTransientToast(String(localized: "day.editor.save.failed", bundle: .module))
            return
        }
        // Aus dem DayEditor zurueck ins parent (PlanEditor) — der naechste echte
        // Trainings-Tag steht dann direkt im Dashboard-Plan-Day-Card.
        if !navigation.workoutPath.isEmpty {
            navigation.workoutPath.removeLast()
        }
    }

    // MARK: Labels

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.standaloneWeekdaySymbols
        guard (1...7).contains(weekday) else { return "?" }
        return symbols[weekday - 1]
    }

    // DEL-121 Final: delegieren an DayType.localizedName statt eigene
    // dayType.*-Keys. Die collidierten via snake_case/camelCase-Normalization
    // mit den legacy day_type.*-Keys (selbes Swift-Symbol). Die EN-Strings
    // wurden ins day_type.* Catalog-Namespace gemerged (Upper Body / Lower
    // Body / Rest Day statt Upper / Lower / Rest), dayType.* Keys deleted.
    private func typeLabel(_ type: DayType) -> String {
        String(localized: type.localizedName)
    }

    /// README 2.10/19c-19d: "AMRAP · 20 MIN"-Kapsel neben dem Uebungen-
    /// Section-Header. `DeltiqPill` grossschreibt nicht selbst (siehe dessen
    /// Doc-Kommentar), darum hier explizit `.uppercased()`.
    private func timedFormatPillText(_ format: WorkoutTimeFormat) -> String {
        var parts = [timedFormatDisplayName(format)]
        if let cap = day.timeCapMinutes {
            parts.append("\(cap) " + String(localized: "unit.minutes.short", bundle: .module))
        }
        // Zirkel hat kein `timeCapMinutes` - die Rundenzahl uebernimmt hier
        // dieselbe Rolle als knapper Kontext-Zusatz.
        if format == .circuit, let rounds = day.circuitRounds {
            parts.append("\(rounds)×")
        }
        return parts.joined(separator: " · ").uppercased(with: .current)
    }

}

// MARK: - Subviews

@available(iOS 17.0, macOS 14.0, *)
private struct ExerciseRow: View {
    let exercise: Exercise
    var isInSuperset: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            // Superset-Indikator — farbige Klammer/Linie am
            // linken Rand. Nur sichtbar, wenn die Uebung Teil einer
            // verknuepften Gruppe ist.
            Rectangle()
                .fill(isInSuperset ? Color.deltiqOrange : Color.clear)
                .frame(width: 3)
                .accessibilityHidden(true)

            Text("\(exercise.orderIndex + 1)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(Color.Deltiq.textSecondary)
                .frame(width: 22, alignment: .trailing)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(exercise.displayName)
                        .font(.body)
                    if let pillText = exercise.role.localizedPillText {
                        Text(pillText)
                            .font(.caption2.weight(.bold))
                            .tracking(0.8)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.18))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }
                }
                Text(detailLine)
                    .font(.caption)
                    .foregroundStyle(Color.Deltiq.textSecondary)
            }
            Spacer()
            if isInSuperset {
                Image(systemName: "link")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .accessibilityLabel(Text("day.editor.superset.linkIcon", bundle: .module))
            }
            if exercise.isCardio {
                // Handoff: kein echter Apple-Health-Bezug (nur dekoratives
                // "Cardio"-Symbol) - Akzent-Orange statt .pink.
                Image(systemName: "heart.fill").foregroundStyle(Color.deltiqOrangeText)
            }
            if exercise.isTimeBased {
                Image(systemName: "stopwatch").foregroundStyle(Color.deltiqOrangeText)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.Deltiq.textTertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    // README 2.10/19c-19d: Zeitformat-Tage (`exercise.day?.timeFormat`)
    // zeigen stattdessen nur das Ziel pro Runde (`timedFormatCircuitLabel`,
    // TimedWorkoutPlayerView.swift - dieselbe Fassung wie im Player und in
    // WorkoutSummaryView/TemplatePreviewView).
    private var detailLine: String {
        if let format = exercise.day?.timeFormat {
            return timedFormatCircuitLabel(
                repsMin: exercise.repsMin, isTimeBased: exercise.isTimeBased,
                sets: exercise.sets, format: format
            )
        }
        if exercise.isCardio {
            if let mins = exercise.targetDurationMinutes, mins > 0 {
                // Review PL1-24: Einheit und Dezimalzeichen in der App-Sprache.
                let duration = "\(mins) " + String(localized: "unit.minutes.short", bundle: .module)
                if let pace = exercise.targetPaceMinutesPerKm {
                    return "\(duration) · \(PaceCalculator.formatPace(pace))"
                }
                return duration
            }
            if let km = exercise.targetDistanceKm {
                return "\(km.formattedOneDecimal) " + String(localized: "unit.km.lower", bundle: .module)
            }
            return String(format: String(localized: "workout.detail.cardio", bundle: .module), exercise.restSeconds)
        }
        let repsText = exercise.repsMin == exercise.repsMax
            ? "\(exercise.repsMin)"
            : "\(exercise.repsMin)-\(exercise.repsMax)"
        // DEL-118-Nachtrag (README 2.10): manuelle .one/.other-Auswahl statt
        // eines einzelnen Format-Strings - sonst bleibt "Sätze"/"Sek" (DE)
        // fuer exercise.sets == 1 stehen (replacingOccurrences loest keine
        // echten Plurals auf, siehe PlanRow.pluralized fuer dasselbe Muster).
        let baseKey = exercise.isTimeBased ? "workout.detail.seconds" : "workout.detail.reps"
        let key = exercise.sets == 1 ? "\(baseKey).one" : "\(baseKey).other"
        let template = String(localized: String.LocalizationValue(key), bundle: .module)
        return template
            .replacingOccurrences(of: "%1$lld", with: "\(exercise.sets)")
            .replacingOccurrences(of: "%2$@",   with: repsText)
            .replacingOccurrences(of: "%3$lld", with: "\(exercise.restSeconds)")
    }
}

/// `TrainingDay` ist
/// `@Bindable` und autosaved direkt in SwiftData. Haelt nur die `metaSection`-
/// Felder fest (Name/Wochentag/Typ/Intensitaet/Zeitformat + dessen Unterfelder)
/// — NICHT die Uebungsliste, deren Hinzufuegen/Loeschen/Reorder/Training-
/// Starten eigene, sofort wirksame Aktionen ohne Save/Cancel-Konzept sind.
/// `internal` statt `private`, damit gezielte Tests (siehe
/// `Tests/DeltiqUITests`) die Capture/Apply-Logik per `@testable
/// import` direkt pruefen koennen.
@available(iOS 17.0, macOS 14.0, *)
struct TrainingDaySnapshot: Equatable {
    var customName: String?
    var weekday: Int
    var type: DayType
    var nextIntensity: DayIntensity
    var timeFormat: WorkoutTimeFormat?
    var timeCapMinutes: Int?
    var circuitRounds: Int?
    var circuitRestSeconds: Int?
    var circuitMode: CircuitRoundMode?
    /// Audit S7-02: ein umgewandelter Ruhetag wird umbenannt, Verwerfen muss beides zurueckholen.
    var name: String
    var localizationKey: String?
    /// Review PL1-07: die Ausdauer-Intervalle.
    var enduranceWarmupDurationSeconds: Int?
    var enduranceCooldownDurationSeconds: Int?
    var enduranceIntervalRounds: Int?
    var enduranceWorkDurationSeconds: Int?
    var enduranceWorkDistanceKm: Double?
    var enduranceRestDurationSeconds: Int?
    var enduranceSportKind: TrainingTypeKind?

    static func capture(from day: TrainingDay) -> TrainingDaySnapshot {
        TrainingDaySnapshot(
            customName: day.customName,
            weekday: day.weekday,
            type: day.type,
            nextIntensity: day.nextIntensity,
            timeFormat: day.timeFormat,
            timeCapMinutes: day.timeCapMinutes,
            circuitRounds: day.circuitRounds,
            circuitRestSeconds: day.circuitRestSeconds,
            circuitMode: day.circuitMode,
            name: day.name,
            localizationKey: day.localizationKey,
            enduranceWarmupDurationSeconds: day.enduranceWarmupDurationSeconds,
            enduranceCooldownDurationSeconds: day.enduranceCooldownDurationSeconds,
            enduranceIntervalRounds: day.enduranceIntervalRounds,
            enduranceWorkDurationSeconds: day.enduranceWorkDurationSeconds,
            enduranceWorkDistanceKm: day.enduranceWorkDistanceKm,
            enduranceRestDurationSeconds: day.enduranceRestDurationSeconds,
            enduranceSportKind: day.enduranceSportKind
        )
    }

    func apply(to day: TrainingDay) {
        day.customName = customName
        day.weekday = weekday
        day.type = type
        day.nextIntensity = nextIntensity
        day.timeFormat = timeFormat
        day.timeCapMinutes = timeCapMinutes
        day.circuitRounds = circuitRounds
        day.circuitRestSeconds = circuitRestSeconds
        day.circuitMode = circuitMode
        day.name = name
        day.localizationKey = localizationKey
        day.enduranceWarmupDurationSeconds = enduranceWarmupDurationSeconds
        day.enduranceCooldownDurationSeconds = enduranceCooldownDurationSeconds
        day.enduranceIntervalRounds = enduranceIntervalRounds
        day.enduranceWorkDurationSeconds = enduranceWorkDurationSeconds
        day.enduranceWorkDistanceKm = enduranceWorkDistanceKm
        day.enduranceRestDurationSeconds = enduranceRestDurationSeconds
        day.enduranceSportKind = enduranceSportKind
    }
}
#endif
