#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// Reiner Profil-Editor: Speichern aendert ausschliesslich `profile.environment`/
/// `equipmentProfile`/`equipmentProfileConfirmedComplete` — NIE bestehende
/// Plaene direkt. Die Plan-Anpassung (`PlanEnvironmentMigrator` ueber die
/// `envSwap`/`envRestore`-Dialoge) lebt vollstaendig in DIESEM Editor: die
/// `pendingEnvSwap`/`pendingEnvRestore`-Dialoge unten werden in `save()` gesetzt,
/// sobald `profile.environment` tatsaechlich geschrieben wird — eine separate,
/// ausdruecklich vom User bestaetigte Aktion. `ProfileEditorView` haelt keinen
/// eigenen `onChange`-Handler mehr (waere ein Doppeltrigger desselben Dialogs).
///
/// Lokaler Draft mit explizitem Speichern/Abbrechen (Vorgabe Punkt 3). Die
/// bestehende `EquipmentProfileEditor`-Komponente (Phase 6, EINZIGE UI fuer
/// Equipment-Erfassung) wird unveraendert wiederverwendet — kein zweiter
/// Equipment-Editor.
@available(iOS 17.0, macOS 14.0, *)
struct TrainingLocationEquipmentEditorView: View {
    @Bindable var profile: UserBodyProfile

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var plans: [TrainingPlan]

    @State private var draftEnvironment: EnvironmentType
    @State private var draftEquipmentProfile: UserEquipmentProfile
    /// Non-nil zeigt den Equipment-Aenderungs-`confirmationDialog` unten —
    /// gesetzt NACH dem eigentlichen Profil-Save, wenn mindestens ein Plan
    /// gegen das NEUE Equipment nicht mehr `.available` ist.
    @State private var pendingEquipmentAdaptation: UserEquipmentProfile?
    /// Analog `BodyDataEditorView.weightTouched`: nur eine tatsaechliche
    /// Interaktion mit dem Equipment-Editor darf `confirmEquipmentProfileComplete()`
    /// ausloesen — ein reiner Trainingsort-Wechsel ohne Equipment-Beruehrung
    /// darf eine vorhandene Gym-Annahme nicht ungefragt in eine volle
    /// Bestaetigung umwandeln.
    @State private var equipmentTouched = false
    /// Angaben je Trainingsort, solange der Editor offen ist (`LocationDrafts`).
    @State private var equipmentDrafts = LocationDrafts<(equipment: UserEquipmentProfile, touched: Bool)>()
    @State private var showingDiscardConfirm = false
    @State private var isSaving = false
    @State private var saveErrorMessage: String?
    /// Analog `ProfileEditorView.pendingProfileEnvSwap`: non-nil zeigt den
    /// Env-Wechsel-Dialog. Muss hier leben statt in `ProfileEditorView`,
    /// weil `dismiss()` und `confirmationDialog` nicht gleichzeitig korrekt
    /// funktionieren (Sheet-Dismiss-Animation blockiert neuen Dialog).
    @State private var pendingEnvSwap: PendingEnvSwap?
    @State private var pendingEnvRestore: PendingEnvSwap?
    /// Zwischengespeichertes Flag aus `save()` — nach dem env-frühen Return
    /// wissen die Dialog-Handler nicht mehr, ob Equipment auch geändert wurde.
    @State private var equipmentChangedOnSave = false
    /// Snapshots der drei Equipment-Felder vor dem letzten save() —
    /// damit envSwap/envRestore-Abbrechen alle vier Felder wiederherstellt,
    /// nicht nur profile.environment.
    @State private var preSaveEquipmentProfile: UserEquipmentProfile? = nil
    @State private var preSaveEquipmentConfirmed: Bool? = nil
    @State private var preSaveEquipmentPreferences: Set<Equipment>? = nil
    @State private var preSaveEquipmentByLocationRaw: [String]? = nil
    /// Vollständige Vorschau-Daten für EquipmentAdaptationPreviewSheet.
    @State private var adaptationDrafts: [(planName: String, replacements: [(original: String, replacement: String)], unresolved: [String])] = []
    @State private var envSwapPreviews: [EnvSwapPlanPreview] = []
    @State private var envRestorePreviews: [EnvSwapPlanPreview] = []

    private struct PendingEnvSwap: Equatable {
        let oldEnv: EnvironmentType
        let newEnv: EnvironmentType
    }

    init(profile: UserBodyProfile) {
        self.profile = profile
        _draftEnvironment = State(initialValue: profile.environment)
        // Gym: die bestaetigten Angaben, sonst die Standardannahme MIT den ausdruecklichen Ausschluessen des Nutzers -
        // Speichern schreibt den Entwurf zurueck und vergaesse sie sonst. Bestaetigt wird dadurch nichts, siehe
        // `onChange` unten.
        let initialEquipment = profile.environment == .gym
            ? LocationEquipment.editorStart(at: .gym, stored: profile.equipment(at: .gym)).equipment
            : profile.equipmentProfile
        _draftEquipmentProfile = State(initialValue: initialEquipment)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DeltiqHeader(
                    eyebrow: String(localized: "tab.more", bundle: .module).uppercased(with: .current),
                    title: String(localized: "profile.trainingLocation.title", bundle: .module),
                    onBack: { isDirty ? (showingDiscardConfirm = true) : dismiss() },
                    actions: [
                        DeltiqHeaderAction(
                            systemImage: "checkmark",
                            isDisabled: isSaving,
                            accessibilityLabel: String(localized: "common.save", bundle: .module)
                        ) {
                            save()
                        }
                    ]
                )
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let saveErrorMessage {
                            errorRow(saveErrorMessage)
                        }
                        locationSection
                        equipmentSection
                    }
                    .padding()
                }
            }
            .background(Color.Deltiq.background.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
            .navigationBarBackButtonHidden(true)
            .discardChangesConfirmation(isPresented: $showingDiscardConfirm) {
                dismiss()
            }
            // Interaktives Wegziehen des
            // Sheets ist sonst ein ungesicherter Verlassen-Weg am Discard-
            // Dialog vorbei. Ohne Aenderungen (`!isDirty`) bleibt es normal
            // moeglich (direktes Schliessen).
            .interactiveDismissDisabled(isDirty || pendingEquipmentAdaptation != nil || pendingEnvSwap != nil || pendingEnvRestore != nil)
            // P0 Evidenzbasierte Planung: das reine Oeffnen und Speichern des Editors bestaetigt die Gym-Standardannahme
            // NICHT mehr (vorher setzte `.onAppear` die Beruehrung - ein unveraendertes Speichern machte aus der Annahme
            // eine "bestaetigte" Ausstattung und stufte acht Spezialgeraete als nicht vorhanden ein, woraufhin die
            // Plan-Anpassung Uebungen tauschen konnte). Bestaetigt wird nur, was der Nutzer wirklich anfasst.
            .onChange(of: draftEnvironment) { oldValue, newValue in
                // Was fuer den Ort gespeichert ist, sonst sein Standard (Gym: Annahme, Home-Gym: nichts angekreuzt).
                let start = LocationEquipment.editorStart(at: newValue, stored: profile.equipment(at: newValue))
                // Den gespeicherten, bestaetigten Ort als "beruehrt" merken: bleibt der Editor nach dem Speichern offen,
                // speicherte ein Zurueckwechseln ihn sonst als nicht bestaetigt.
                let leavingConfirmed = oldValue == profile.environment && profile.equipmentProfileConfirmedComplete
                let next = equipmentDrafts.switchLocation(
                    from: oldValue, to: newValue,
                    current: (draftEquipmentProfile, equipmentTouched || leavingConfirmed), start: start
                )
                draftEquipmentProfile = next.equipment
                equipmentTouched = next.touched
            }
            // Analog `ProfileEditorView`s `envSwap`-Dialog (siehe
            // dortige Button-Texte, hier wiederverwendet — gleiche
            // Ja/Nein-Semantik, nur ein anderer Ausloeser). Erscheint ERST
            // nachdem `save()` das Profil bereits geschrieben hat — die
            // Equipment-Praeferenz selbst ist nie von dieser Entscheidung
            // abhaengig, nur die PLAN-Anpassung ist es.
            .sheet(isPresented: Binding(
                get: { pendingEquipmentAdaptation != nil },
                set: { if !$0 { pendingEquipmentAdaptation = nil } }
            )) {
                EquipmentAdaptationPreviewSheet(
                    drafts: adaptationDrafts,
                    onConfirm: {
                        var archived: [String] = []
                        let saved = saveOrRollbackPlanMutation {
                            if let newProfile = pendingEquipmentAdaptation {
                                archived = applyEquipmentAdaptations(against: newProfile)
                            }
                        }
                        pendingEquipmentAdaptation = nil
                        guard saved else { return }
                        if archived.isEmpty {
                            dismiss()
                        } else {
                            saveErrorMessage = String(localized: "profile.equipmentAdaptation.conflict", bundle: .module)
                                + " " + archived.joined(separator: ", ")
                        }
                    },
                    onCancel: {
                        pendingEquipmentAdaptation = nil
                        dismiss()
                    }
                )
            }
            .sheet(isPresented: Binding(
                get: { pendingEnvSwap != nil },
                set: { isPresented in
                    guard !isPresented else { return }
                    // Button-Handler nullen pendingEnvSwap vor dem Dismiss;
                    // non-nil hier ⟹ Swipe-Dismiss ohne Auswahl → rollback.
                    if let swap = pendingEnvSwap { rollbackEnvChange(to: swap.oldEnv) }
                    pendingEnvSwap = nil
                }
            )) {
                if let swap = pendingEnvSwap {
                    EnvChangePreviewSheet(
                        newEnv: swap.newEnv,
                        previews: envSwapPreviews,
                        mode: .swap,
                        onConfirm: {
                            let saved = saveOrRollbackPlanMutation {
                                applyEnvironmentSwapToAllPlans(newEnv: swap.newEnv)
                            }
                            pendingEnvSwap = nil
                            if saved {
                                checkAndHandleEquipmentGap()
                            }
                        },
                        onSecondary: {
                            pendingEnvSwap = nil
                            checkAndHandleEquipmentGap()
                        },
                        onCancel: {
                            let oldEnv = swap.oldEnv
                            pendingEnvSwap = nil  // Sheet schließen; Binding.set findet nil → kein Rollback
                            rollbackEnvChange(to: oldEnv)
                        }
                    )
                }
            }
            .sheet(isPresented: Binding(
                get: { pendingEnvRestore != nil },
                set: { isPresented in
                    guard !isPresented else { return }
                    if let swap = pendingEnvRestore { rollbackEnvChange(to: swap.oldEnv) }
                    pendingEnvRestore = nil
                }
            )) {
                if let swap = pendingEnvRestore {
                    EnvChangePreviewSheet(
                        newEnv: swap.newEnv,
                        previews: envRestorePreviews,
                        mode: .restore,
                        onConfirm: {
                            // Bewusst OHNE
                            // `saveOrRollbackPlanMutation` — restoreOriginals()
                            // loescht bestehende Ersatz-Uebungen hart, siehe
                            // dessen Doc-Kommentar fuer die Begruendung.
                            applyEnvironmentRestoreToAllPlans(newEnv: swap.newEnv, from: swap.oldEnv)
                            pendingEnvRestore = nil
                            do {
                                try modelContext.save()
                                checkAndHandleEquipmentGap()
                            } catch {
                                saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
                            }
                        },
                        onSecondary: {
                            let saved = saveOrRollbackPlanMutation {
                                applyEnvironmentSwapToAllPlans(newEnv: swap.newEnv)
                            }
                            pendingEnvRestore = nil
                            if saved {
                                checkAndHandleEquipmentGap()
                            }
                        },
                        onCancel: {
                            let oldEnv = swap.oldEnv
                            pendingEnvRestore = nil  // Sheet schließen; Binding.set findet nil → kein Rollback
                            rollbackEnvChange(to: oldEnv)
                        }
                    )
                }
            }
        }
    }

    /// Gemeinsamer Rollback für Swipe-Dismiss und Cancel-Button beider EnvChange-Sheets.
    /// Stellt alle vier Profil-Felder und Draft-State auf oldEnv zurück und dismisst
    /// nur bei erfolgreichem Save. Bei Save-Fehler werden Profil und Draft wieder auf den
    /// persistierten Neu-Zustand gesetzt, damit In-Memory und Store konsistent bleiben.
    private func rollbackEnvChange(to oldEnv: EnvironmentType) {
        // Snap des tatsächlich gespeicherten (neuen) Zustands für den Fehlerfall.
        let snapEnv = profile.environment
        let snapEquipmentProfile = profile.equipmentProfile
        let snapEquipmentConfirmed = profile.equipmentProfileConfirmedComplete
        let snapEquipmentPreferences = profile.equipmentPreferences
        let snapEquipmentByLocationRaw = profile.equipmentByLocationRaw

        profile.environment = oldEnv
        draftEnvironment = oldEnv
        if let stored = preSaveEquipmentByLocationRaw { profile.equipmentByLocationRaw = stored }
        if let ep = preSaveEquipmentProfile {
            profile.equipmentProfile = ep
            draftEquipmentProfile = ep
        }
        if let ec = preSaveEquipmentConfirmed { profile.equipmentProfileConfirmedComplete = ec }
        if let prefs = preSaveEquipmentPreferences { profile.equipmentPreferences = prefs }
        do {
            try modelContext.save()
            dismiss()
        } catch {
            // Save gescheitert: In-Memory auf persistierten Neu-Stand zurücksetzen
            // damit Speicher und Store konsistent bleiben (isDirty == false).
            profile.environment = snapEnv
            draftEnvironment = snapEnv
            profile.equipmentProfile = snapEquipmentProfile
            draftEquipmentProfile = snapEquipmentProfile
            profile.equipmentProfileConfirmedComplete = snapEquipmentConfirmed
            profile.equipmentPreferences = snapEquipmentPreferences
            profile.equipmentByLocationRaw = snapEquipmentByLocationRaw
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
        }
    }

    /// Gemeinsamer Rollback-Rahmen fuer
    /// Plan-Mutationen, die NUR Felder aendern + frische Uebungen einfuegen
    /// (nie bestehende Objekte loeschen) — `applyEquipmentAdaptations` und
    /// `applyEnvironmentSwapToAllPlans` liefen bisher ohne jeden Rollback:
    /// schlug der Save danach fehl, blieben Uebungen archiviert + frische
    /// Ersatz-Uebungen eingefuegt im geteilten Context haengen, bis ein
    /// spaeterer, unabhaengiger Save sie stillschweigend mitgespuelt haette.
    ///
    /// Bewusst NICHT fuer `applyEnvironmentRestoreToAllPlans` genutzt: der
    /// Restore-Pfad loescht bestehende (frueher committete) Ersatz-Uebungen
    /// hart (`PlanEnvironmentMigrator.restoreOriginals`). Ein Delete
    /// zurueckzurollen braucht `context.rollback()`, was in dieser Codebase
    /// projektweit verboten ist (wuerde auch fremde unabhaengige Aenderungen
    /// zerstoeren) — derselbe, bereits etablierte Fall wie
    /// `DayEditorView.deleteExercises`/`PlansListView.deletePlans`: dort
    /// bleibt ein gescheiterter Delete-Save ebenfalls unrollbackt, nur der
    /// Fehler wird angezeigt, Retry ist sicher.
    ///
    /// Snapshot ist bewusst grosszuegig (ALLE Uebungen aller Plaene, nicht
    /// nur die vom jeweiligen Migrator/Applier tatsaechlich angefassten) —
    /// das macht die Logik unabhaengig von deren internem
    /// Entscheidungs-Detail, auf Kosten ein paar harmloser No-Op-Zuweisungen
    /// fuer unberuehrte Uebungen.
    @discardableResult
    private func saveOrRollbackPlanMutation(_ mutate: () -> Void) -> Bool {
        struct ExerciseSnapshot {
            let isArchived: Bool
            let archivedByEnvironmentChange: Bool
            let orderIndex: Int
        }
        var exerciseSnapshots: [PersistentIdentifier: ExerciseSnapshot] = [:]
        var planEnvironments: [PersistentIdentifier: EnvironmentType] = [:]

        for plan in plans {
            planEnvironments[plan.persistentModelID] = plan.targetEnvironment
            for day in plan.days {
                for exercise in day.exercises {
                    exerciseSnapshots[exercise.persistentModelID] = ExerciseSnapshot(
                        isArchived: exercise.isArchived,
                        archivedByEnvironmentChange: exercise.archivedByEnvironmentChange,
                        orderIndex: exercise.orderIndex
                    )
                }
            }
        }

        mutate()

        do {
            try modelContext.save()
            return true
        } catch {
            var freshlyInserted: [Exercise] = []
            for plan in plans {
                if let oldEnv = planEnvironments[plan.persistentModelID] {
                    plan.targetEnvironment = oldEnv
                }
                for day in plan.days {
                    for exercise in day.exercises {
                        if let snap = exerciseSnapshots[exercise.persistentModelID] {
                            exercise.isArchived = snap.isArchived
                            exercise.archivedByEnvironmentChange = snap.archivedByEnvironmentChange
                            exercise.orderIndex = snap.orderIndex
                        } else {
                            // Kein Snapshot vorhanden -> von `mutate()` gerade erst
                            // eingefuegt. Erst nach der Feld-Wiederherstellung
                            // oben loeschen, nicht waehrend der Iteration ueber
                            // `day.exercises`.
                            freshlyInserted.append(exercise)
                        }
                    }
                }
            }
            for exercise in freshlyInserted {
                modelContext.delete(exercise)
            }
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            return false
        }
    }

    private var isDirty: Bool {
        draftEnvironment != profile.environment || draftEquipmentProfile != profile.equipmentProfile
    }

    private var locationSection: some View {
        DeltiqSection(String(localized: "onboarding.field.environment", bundle: .module).uppercased(with: .current)) {
            DeltiqControlRow(label: String(localized: "onboarding.field.environment", bundle: .module), showsDivider: false) {
                Picker(selection: $draftEnvironment) {
                    Text("environment.gym", bundle: .module).tag(EnvironmentType.gym)
                    Text("environment.home_gym", bundle: .module).tag(EnvironmentType.homeGym)
                    Text("environment.no_equipment", bundle: .module).tag(EnvironmentType.noEquipment)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.menu)
            }
            hintRow(String(localized: "profile.goal.footer", bundle: .module))
        }
    }

    private var equipmentSection: some View {
        DeltiqSection(String(localized: "profile.equipment.header", bundle: .module).uppercased(with: .current)) {
            hintRow(equipmentStatusText)
            EquipmentProfileEditor(equipmentProfile: Binding(
                get: { draftEquipmentProfile },
                set: { draftEquipmentProfile = $0; equipmentTouched = true }
            ), showsCounts: draftEnvironment != .gym)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    /// Identische Logik zu `ProfileEditorView.equipmentStatusText`, auf den
    /// Draft-Werten statt dem live gebundenen Profil — ein nicht individuell
    /// eingerichtetes Gym zeigt nie "nicht erfasst" (`EquipmentPlanningContext`).
    private var equipmentStatusText: String {
        // Speichert `save()` "nicht bestaetigt" (Ortswechsel ohne neue Angaben, Home-Gym ohne jede Aussage), so auch
        // anzeigen.
        guard profile.equipmentProfileConfirmedComplete
                  || profile.equipment(at: draftEnvironment)?.confirmedComplete == true,
              equipmentTouched ? draftEquipmentProfile.canBeConfirmed(at: draftEnvironment)
                  : draftEnvironment == profile.environment else {
            let hasAnySelection = EquipmentItem.allCases.contains { draftEquipmentProfile.availability(for: $0) == .available }
            if hasAnySelection {
                return String(localized: "profile.equipment.status.inProgress", bundle: .module)
            }
            if draftEnvironment == .gym {
                return String(localized: "profile.equipment.status.gymAssumption", bundle: .module)
            }
            return String(localized: "profile.equipment.status.notSet", bundle: .module)
        }
        let isBodyweightOnly = EquipmentItem.allCases.allSatisfy { draftEquipmentProfile.availability(for: $0) == .unavailable }
        return String(localized: isBodyweightOnly ? "profile.equipment.status.bodyweightOnly" : "profile.equipment.status.confirmed", bundle: .module)
    }

    private func save() {
        guard !isSaving else { return }
        // Review PL1-17: der Ortswechsel baut die Uebungen aller Plaene um - nicht, solange ein Training offen ist.
        if draftEnvironment != profile.environment, plans.contains(where: \.hasOpenSession) {
            saveErrorMessage = String(localized: "planEditor.environment.blockedActiveSession", bundle: .module)
            return
        }
        isSaving = true

        // VOR dem Schreiben erfassen — danach ist `profile.equipmentProfile`
        // bereits der neue Wert und ein Vergleich waere immer `false`.
        let equipmentChanged = draftEquipmentProfile != profile.equipmentProfile

        // Audit-Fund (Laufcoaching-Folgeauftrag, gleicher Fehler wie Finding 3 in
        // `CardioGoalEditorView.save()`, Commit 8bdb416): Schnappschuss ALLER vier Felder, die
        // gleich mutiert werden - inklusive der drei, die `confirmEquipmentProfileComplete()`
        // selbst anfasst (siehe dortige Doku: `equipmentProfile`/`equipmentProfileConfirmedComplete`/
        // `equipmentPreferences` zusammen), nicht nur die zwei direkt sichtbaren Zeilen darunter.
        // Ohne das blieb `profile` nach einem fehlgeschlagenen `context.save()` mit den nie
        // bestaetigten Entwurfswerten stehen.
        let originalEnvironment = profile.environment
        let originalEquipmentProfile = profile.equipmentProfile
        let originalEquipmentProfileConfirmedComplete = profile.equipmentProfileConfirmedComplete
        let originalEquipmentPreferences = profile.equipmentPreferences
        let originalEquipmentByLocationRaw = profile.equipmentByLocationRaw

        preSaveEquipmentProfile = originalEquipmentProfile
        preSaveEquipmentConfirmed = originalEquipmentProfileConfirmedComplete
        preSaveEquipmentPreferences = originalEquipmentPreferences
        preSaveEquipmentByLocationRaw = originalEquipmentByLocationRaw

        // Legt die Liste des alten Orts ab, bevor der Entwurf die Felder ueberschreibt.
        profile.switchTrainingLocation(to: draftEnvironment)
        profile.equipmentProfile = draftEquipmentProfile
        if equipmentTouched, draftEquipmentProfile.canBeConfirmed(at: draftEnvironment) {
            profile.confirmEquipmentProfileComplete()
        } else if equipmentTouched || draftEnvironment != originalEnvironment {
            // Ort gewechselt ohne neue Angaben, oder im Home-Gym nichts Konkretes angegeben: eine fruehere
            // Bestaetigung gilt nicht (Gym: Standardannahme, Home-Gym: noch nichts erfasst) - nie als bestaetigt
            // gespeichert.
            profile.equipmentProfileConfirmedComplete = false
        }

        // Vorher GAR kein `context.save()` — `profile` ist
        // `@Bindable` und mutiert nur den Live-Objektgraphen. Besonders
        // wichtig: der Equipment-Anpassungs-Dialog (und damit
        // `applyEquipmentAdaptations`) darf erst NACH einem bestaetigten
        // Save ueberhaupt in Betracht gezogen werden — sonst wuerde ein
        // fehlgeschlagener Profil-Save trotzdem einen Plan-Uebungs-Tausch
        // anbieten, der auf einem nie persistierten Profilstand basiert.
        do {
            try modelContext.save()
        } catch {
            // KEIN `modelContext.rollback()` - das wuerde auch andere, unabhaengige, noch
            // ausstehende Aenderungen im (typischerweise app-weit geteilten) Context verwerfen.
            profile.environment = originalEnvironment
            profile.equipmentProfile = originalEquipmentProfile
            profile.equipmentProfileConfirmedComplete = originalEquipmentProfileConfirmedComplete
            profile.equipmentPreferences = originalEquipmentPreferences
            profile.equipmentByLocationRaw = originalEquipmentByLocationRaw
            saveErrorMessage = String(localized: "day.editor.save.failed", bundle: .module)
            isSaving = false
            return
        }

        // Env-Wechsel-Dialog muss VOR dismiss() gezeigt werden — iOS kann
        // keinen neuen Dialog zeigen, waehrend das Sheet-Dismiss animiert.
        let environmentChanged = originalEnvironment != draftEnvironment
        // Auch ein Plan ohne aktive Uebung kann etwas wiederherzustellen haben.
        let canRestore = plans.contains { PlanEnvironmentMigrator.shouldRestore(plan: $0, toEnvironment: draftEnvironment, profileMovedFrom: originalEnvironment) }
        if environmentChanged, canRestore || plans.contains(where: { $0.days.contains(where: { !$0.activeExercises.isEmpty }) }) {
            let pending = PendingEnvSwap(oldEnv: originalEnvironment, newEnv: draftEnvironment)
            // Für die Dialog-Handler merken, ob Equipment ebenfalls geändert wurde —
            // nach dem frühen Return ist `equipmentChanged` aus dem Dialog nicht mehr zugänglich.
            equipmentChangedOnSave = equipmentChanged
            if canRestore {
                envRestorePreviews = PlanEnvironmentMigrator.previewRestoreOrMigrateAll(plans: plans, toEnvironment: draftEnvironment, profileMovedFrom: originalEnvironment)
                pendingEnvRestore = pending
            } else {
                envSwapPreviews = PlanEnvironmentMigrator.previewMigrateAll(plans: plans, toEnvironment: draftEnvironment)
                pendingEnvSwap = pending
            }
            isSaving = false
            return
        }

        // Ab hier IMMER `profile.equipmentProfile` verwenden, nie mehr den
        // lokalen `draftEquipmentProfile` — beim Bestaetigen hat
        // `confirmEquipmentProfileComplete()` oben jedes noch unberuehrte
        // Item von `.unknown` auf `.unavailable` gezogen (Pflicht-Test 6).
        // `PlanEquipmentChecker`/`ExerciseSubstitutionEngine` ersetzen aber
        // AUSSCHLIESSLICH definitiv `.unavailable` Luecken (`report.missing`)
        // — ein `.unknown`-Item zaehlt nur als "ungeklaert" und wuerde nie
        // ersetzt. Mit dem alten Draft haette der Dialog zwar erscheinen
        // koennen (`!isAvailable` ist fuer `.unknown` ebenfalls wahr), ein
        // Bestaetigen waere aber wirkungslos geblieben, weil `preview(...)`
        // dieselbe (noch unbestaetigte) Uebung erneut nur als "ungeklaert"
        // einstuft.
        let resolvedProfile = profile.equipmentProfile
        if equipmentChanged {
            if computeAdaptationPreview(against: resolvedProfile) {
                pendingEquipmentAdaptation = resolvedProfile
                // Fix-Runde 1 (Befund 1): dieser Zweig dismisst NICHT -- der
                // `confirmationDialog` unten kann durch Wegtippen (ausserhalb,
                // ohne Confirm/Cancel-Button) geschlossen werden, ohne dass
                // `dismiss()` je aufgerufen wird. Ohne dieses Reset bliebe der
                // Speichern-Haken dann fuer immer deaktiviert.
                isSaving = false
                return
            }
        }
        dismiss()
    }

    /// Pre-compute adaptation drafts für das Preview-Sheet — keine Mutation.
    /// Gibt `true` zurück, wenn mindestens ein Plan eine Equipment-Lücke hat.
    @discardableResult
    private func computeAdaptationPreview(against newProfile: UserEquipmentProfile) -> Bool {
        // Nichts erfasst (Home-Gym ohne Kreuze) ist keine Aussage: nichts anzupassen - sonst listete das Sheet jede
        // Geraeteuebung als offen.
        guard !newProfile.statesNothing else { return false }
        let context = SubstitutionContext(goal: profile.trainingGoal, experienceTrack: profile.experienceTrack)
        var haGap = false
        var newDrafts: [(planName: String, replacements: [(original: String, replacement: String)], unresolved: [String])] = []
        for plan in plans where !plan.hasOpenSession && plan.days.contains(where: { !$0.activeExercises.isEmpty }) {
            guard !PlanEquipmentAdaptationApplier.check(plan: plan, against: newProfile).isAvailable else { continue }
            let draft = PlanEquipmentAdaptationApplier.preview(plan: plan, against: newProfile, context: context)
            // Nur was `archiveUnresolved` wirklich ausblendet; Ungeklaertes und Cardio bleiben unveraendert.
            let hidden = draft.unresolved.filter { $0.reason == .noApprovedSubstitute }.map(\.exerciseName)
            guard !draft.replacements.isEmpty || !hidden.isEmpty else { continue }
            haGap = true
            newDrafts.append((
                planName: plan.name,
                replacements: draft.replacements.map { ($0.originalName, $0.replacementName) },
                unresolved: hidden
            ))
        }
        adaptationDrafts = newDrafts
        return haGap
    }

    /// Nach einem Env-Dialog: Equipment-Gap-Prüfung, die `save()` wegen des
    /// frühen Returns nicht mehr erreicht hat.
    private func checkAndHandleEquipmentGap() {
        guard equipmentChangedOnSave else { dismiss(); return }
        let resolvedProfile = profile.equipmentProfile
        if computeAdaptationPreview(against: resolvedProfile) {
            pendingEquipmentAdaptation = resolvedProfile
        } else {
            dismiss()
        }
    }

    /// `profile.trainingGoal`/`.experienceTrack` beschreiben DIESEN User,
    /// nicht einen frei erfundenen Plan-Kontext — derselbe Wert, den
    /// `ProgramTemplatePickerView.instantiate`s eigener Veraltungs-Resolve-
    /// Pfad bereits nutzt (kein neu eingefuehrtes Muster).
    ///
    /// Gibt die Namen archivierter Uebungen zurueck (`.noApprovedSubstitute`),
    /// damit die UI einen Konflikt-Hinweis zeigen kann statt still zu dismissen.
    @discardableResult
    private func applyEquipmentAdaptations(against newProfile: UserEquipmentProfile) -> [String] {
        let context = SubstitutionContext(goal: profile.trainingGoal, experienceTrack: profile.experienceTrack)
        var allArchived: [String] = []
        for plan in plans where !plan.hasOpenSession && plan.days.contains(where: { !$0.activeExercises.isEmpty }) {
            let draft = PlanEquipmentAdaptationApplier.preview(plan: plan, against: newProfile, context: context)
            if !draft.replacements.isEmpty {
                PlanEquipmentAdaptationApplier.apply(plan: plan, draft: draft, modelContext: modelContext)
            }
            let archived = PlanEquipmentAdaptationApplier.archiveUnresolved(plan: plan, draft: draft, modelContext: modelContext)
            allArchived.append(contentsOf: archived)
        }
        return allArchived
    }

    private func applyEnvironmentSwapToAllPlans(newEnv: EnvironmentType) {
        _ = PlanEnvironmentMigrator.migrateAll(plans: plans, toEnvironment: newEnv, modelContext: modelContext)
    }

    private func applyEnvironmentRestoreToAllPlans(newEnv: EnvironmentType, from oldEnv: EnvironmentType) {
        // Plaene ohne Original zum Zurueckholen werden angepasst, nicht nur umgestempelt.
        _ = PlanEnvironmentMigrator.restoreOrMigrateAll(
            plans: plans, toEnvironment: newEnv, profileMovedFrom: oldEnv, modelContext: modelContext)
    }

    private func errorRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Color.Deltiq.error)
    }
}

// MARK: - Preview-Sheet

@available(iOS 17.0, macOS 14.0, *)
private struct EquipmentAdaptationPreviewSheet: View {
    let drafts: [(planName: String, replacements: [(original: String, replacement: String)], unresolved: [String])]
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(drafts.indices, id: \.self) { i in
                    let d = drafts[i]
                    Section(d.planName) {
                        ForEach(d.replacements.indices, id: \.self) { j in
                            let r = d.replacements[j]
                            HStack(spacing: 6) {
                                Text(r.original).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                                Text(r.replacement)
                            }
                            .font(.subheadline)
                        }
                        ForEach(d.unresolved.indices, id: \.self) { j in
                            Label(d.unresolved[j], systemImage: "archivebox")
                                .font(.subheadline)
                                .foregroundStyle(Color.Deltiq.error)
                        }
                    }
                }
            }
            .navigationTitle(Text("profile.equipmentSwap.title", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel, action: onCancel) {
                        Text("common.cancel", bundle: .module)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onConfirm) {
                        Text("profile.envSwap.confirm", bundle: .module)
                    }
                }
            }
        }
    }
}

// MARK: - Env-Change Preview-Sheet

@available(iOS 17.0, macOS 14.0, *)
private struct EnvChangePreviewSheet: View {
    enum Mode { case swap, restore }

    let newEnv: EnvironmentType
    let previews: [EnvSwapPlanPreview]
    let mode: Mode
    var onConfirm: () -> Void
    var onSecondary: () -> Void
    var onCancel: () -> Void

    private var confirmKey: LocalizedStringKey {
        mode == .swap ? "profile.envSwap.confirm" : "profile.envRestore.confirm"
    }
    private var secondaryKey: LocalizedStringKey {
        mode == .swap ? "profile.envSwap.keep" : "profile.envRestore.adjustNew"
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(previews) { preview in
                    Section(preview.planName) {
                        // Ueber den Index: zwei Tage koennen denselben Uebungsnamen liefern.
                        ForEach(preview.swaps.indices, id: \.self) { i in
                            let swap = preview.swaps[i]
                            HStack(spacing: 6) {
                                Text(swap.original).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                                Text(swap.replacement)
                            }
                            .font(.subheadline)
                        }
                        ForEach(preview.archived.indices, id: \.self) { i in
                            Label(preview.archived[i], systemImage: "archivebox")
                                .font(.subheadline)
                                .foregroundStyle(Color.Deltiq.error)
                        }
                        // .keep-archivierte Exercises, die beim Restore reaktiviert werden.
                        ForEach(preview.restored.indices, id: \.self) { i in
                            Label(preview.restored[i], systemImage: "arrow.uturn.backward.circle")
                                .font(.subheadline)
                                .foregroundStyle(Color.Deltiq.success)
                        }
                    }
                }
            }
            .navigationTitle(mode == .swap
                ? Text("profile.envSwap.title", bundle: .module)
                : Text("profile.envRestore.title", bundle: .module))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel, action: onCancel) {
                        Text("common.cancel", bundle: .module)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: onConfirm) {
                        Text(confirmKey, bundle: .module)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: onSecondary) {
                    Text(secondaryKey, bundle: .module)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderless)
                .padding()
            }
        }
    }
}
#endif
