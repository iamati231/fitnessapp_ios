#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData

/// README 2.20 "Plan bauen": 3-Schritte-Assistent, der aus mehreren
/// Trainingsarten (z.B. "3 Tage Kettlebell + 2 Tage Laufen") eine berechnete
/// Wochen-Struktur erzeugt. Shown als Sheet aus `PlansListView`s Plus-Menue,
/// gleiches Muster wie `ProgramTemplatePickerView`: kein Callback-Parameter,
/// `@Environment(\.dismiss)` + `@Environment(AppNavigation.self)` erledigen
/// Sheet-Schluss + Navigation zum neuen Plan selbst.
///
/// Struktur folgt bewusst `OnboardingView` (anderer Multi-Step-Assistent in
/// dieser Codebase): `NavigationStack`, oberer Fortschrittsbalken,
/// `Group { switch step { ... } }`, untere Zurueck/Weiter-Leiste.
///
/// `onGenerated` ist der EINZIGE Weg,
/// dieses Verhalten zu ueberschreiben - `OnboardingView` kann den fertig
/// gerechneten Plan nicht sofort selbst instanziieren (adoptieren wuerde
/// sonst eine verwaiste `TrainingPlan`-Zeile anlegen, BEVOR das
/// `UserBodyProfile` existiert, und `RootView`s Query-basierter Onboarding-
/// Abschluss haengt exakt an diesem Insert, nicht an der Plan-Erzeugung).
/// Ist `onGenerated` gesetzt, liefert `adoptPlan()` `PlanGeneratorInput` +
/// `PlanGenerator.Result` stattdessen nur nach oben durch - der Aufrufer
/// entscheidet selbst, wann/ob `PlanGeneratorInstantiator.build(...)`
/// laeuft (bei `OnboardingView` erst zusammen mit dem Profil in
/// `finishOnboarding()`). `nil` (Default) erhaelt das bisherige, sich
/// selbst adoptierende Verhalten fuer `PlansListView` unveraendert.
///
/// Schritt 3 haelt die bearbeitete Wochenvorschau in einem `PlanDraft`
/// (Core, P2.0) statt in einem zweiten `PlanGenerator.Result`-State. Der
/// Generator-Output wird einmal pro Generierung (`generatePreviewIfNeeded`)
/// in den Draft uebernommen; ab da ist `draft` die massgebliche Quelle fuer
/// Anzeige UND Uebergabe - `currentResult` rekonstruiert bei Bedarf ein
/// `PlanGenerator.Result` daraus, damit sich am `onGenerated`-Vertrag oben
/// nichts aendert. Reorder/Fixierung liefen schon vor P2.4 ueber keine
/// eigene UI hier (siehe `PlanDraft.reorder(to:)`/`setContentFixed`/
/// `setPositionFixed` fuer den spaeteren visuellen Editor, P3.2) - diese
/// Anbindung fuehrt bewusst KEINE zweite Fixierungs-/Identitaets-/Reorder-
/// Logik ein, siehe docs/PLANUNG_BEGLEITUNG_AUDIT.md (P2.4-Abschnitt).
///
/// `currentResult` delegiert die eigentliche Rekonstruktion
/// an `PlanDraftResultAdapter` (Core) - derselbe Adapter, den
/// `PlanDraftResultAdapterTests` direkt und fuer sich (ohne SwiftUI) prueft.
/// `loadLevel`/`explanationKey` sind ABGELEITETE, generatorspezifische
/// Angaben (siehe Adapter-Doku) - P3 MUSS sie nach einer echten
/// Inhaltsaenderung (`replaceContent`) neu berechnen oder ausdruecklich als
/// nicht bewertet kennzeichnen, niemals unveraendert stehen lassen. Diese
/// Runde erzwingt das bereits dort, wo es ohne neue P3-UI moeglich ist: kein
/// stilles `.medium`, falls eine `loadLevel`-Zuordnung fehlt (siehe
/// `loadLevel(for:)`/`resultDayRow`s "nicht bewertet"-Badge-Zweig).
/// Rueckgabewert fuer `PlanBuilderView`s
/// `onGenerated`-Callback. Bewusst KEIN `TrainingPlan`-Payload (anders als
/// `PlanCreationOperation.Outcome` in DeltiqData) - im reinen Entwurfsuebergabe-Fall
/// (`OnboardingView`) existiert zu diesem Zeitpunkt gar kein Plan, nur ein Draft. Bewusst auch
/// KEIN fertiger Text - `PlanBuilderView` leitet ihre eigene, bereits vorhandene lokalisierte
/// Nachricht selbst aus diesem Fall ab (siehe `adoptSaveErrorMessage`-Doku).
public enum PlanBuilderHandoffOutcome {
    case success
    /// Nichts wurde committed - ein erneuter Tap auf "Plan uebernehmen" darf die volle
    /// Operation sicher wiederholen.
    case failedBeforeCommit
    /// Ein Plan WURDE bereits committed, nur die Aufloesung ist (auch nach dem internen Retry
    /// in `createPlan`) gescheitert - ein erneuter Tap darf NIEMALS `build`/`createPlan` erneut
    /// aufrufen. Der Aufrufer (z.B. `CardioFeasibilityCardModel` ueber eine eigene
    /// `PlanCreationOperation`) ist dafuer verantwortlich, einen weiteren Versuch nur noch ueber
    /// `resolveCreatedPlan` aufzuloesen.
    case committedButUnresolved
}

@available(iOS 17.0, macOS 14.0, *)
public struct PlanBuilderView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNavigation.self) private var navigation

    /// Audit-Korrektur P2.1: der explizite Trainingsort + das effektive
    /// Equipment-Profil fuer `PlanGeneratorInstantiator.build` — vorher
    /// setzte `makeTemplate` `.gym` hartcodiert. `PlanBuilderView` fragt kein
    /// eigenes Profil ab (anders als `OnboardingView`/
    /// `CardioFeasibilityCardModel`, die es bereits als Parameter/State
    /// haben), deshalb hier dieselbe `@Query`, wie sie
    /// `ProgramTemplatePickerView.profiles` bereits verwendet.
    @Query private var profiles: [UserBodyProfile]

    // @MainActor explizit statt inferiert: `adoptPlan()` ruft diese Closure
    // synchron auf (kein await) und darf innerhalb selbst @MainActor-
    // isolierte Aufrufe machen (z.B. CardioFeasibilityCardModel.acceptCustom).
    // Ohne die explizite Annotation muesste der Compiler das aus dem
    // lexikalischen Kontext der jeweiligen Closure-Literale ableiten - nach
    // dem @MainActor-CI-Fund an CardioFeasibilityCardModel lieber explizit.
    private let onGenerated: (@MainActor (PlanGeneratorInput, PlanGenerator.Result) -> PlanBuilderHandoffOutcome)?

    /// P3.1 (Doc01 §3 Ziel-Schritt, nur im zielorientierten Pfad erreichbar -
    /// siehe `isPreSeededFlow`): meldet eine im Ziel-Schritt getroffene
    /// Ausdauerform-/Laufcoach-Entscheidung an den Aufrufer zurueck, der
    /// (anders als diese View im `onGenerated`-Handoff-Fall) tatsaechlich
    /// Zugriff auf das relevante `UserBodyProfile` hat (`OnboardingView`:
    /// erst in `finishOnboarding()` existent). Im eigenstaendigen Modus
    /// (`onGenerated == nil`, z.B. `PlansListView`s "+") schreibt diese View
    /// die Entscheidung stattdessen direkt selbst, siehe `adoptPlan()`.
    private let onEnduranceModalityChosen: (@MainActor (EnduranceModality?) -> Void)?

    /// Baseline bands evaluated from the onboarding assessment,
    /// threaded into currentInput so the FIRST generated plan already respects them.
    private let preseededBaselineBands: BaselineBands?

    /// Unabhaengiges Review PR #309 ("Generator ignoriert EquipmentRequirements",
    /// Issue #308): das aufgeloeste `UserEquipmentProfile` des Nutzers (gleiche
    /// Quelle wie `equipmentPlanningContext.effectiveProfile` im Onboarding/
    /// `ProgramTemplatePickerView`), threaded in `currentInput`, damit
    /// `PlanGenerator.strengthCandidates` annotierte `equipmentRequirement`s
    /// tatsaechlich auswertet. `nil` nur fuer den eigenstaendigen "+"-Einstieg
    /// ohne geladenes Profil (siehe `PlansListView`) — dort gilt wie bisher
    /// ausschliesslich die grobe Kategorie-Filterung.
    private let preseededEquipmentProfile: UserEquipmentProfile?

    /// Phase 3 Teil 2: der im Onboarding hergeleitete `ExperienceTrack`
    /// (Wiedereinsteiger bekommen weniger Volumen und mehr RIR-Puffer). `nil` im
    /// eigenstaendigen "+"-Einstieg - dort faellt `currentInput` auf das gespeicherte
    /// `UserBodyProfile.experienceTrack` zurueck.
    private let preseededExperienceTrack: ExperienceTrack?

    /// #318 Punkt 9: der Wunsch "sanfte erste Woche" aus dem Start-Check des Onboardings. Nur dort gesetzt (er gehoert
    /// zu dem Plan, der im Onboarding entsteht); `nil` im eigenstaendigen "+"-Einstieg - dort wird er nie aus dem
    /// Profil nachgeladen.
    private let preseededFirstWeekIntensity: FirstWeekIntensity?

    /// Evidenzbasierte Trainingsplanung: der Nutzer hat im Onboarding die HOECHSTZAHL harter Tage statt der Empfehlung
    /// bestaetigt (`WeeklyLoadPolicy`) - "Ansehen & anpassen" zeigt dann genau diesen Plan. `false` im eigenstaendigen Einstieg.
    private let preseededUseMaximumTrainingDays: Bool
        preseededFocus: TrainingFocus? = nil,
        startAtResult: Bool = false,
        onGenerated: (@MainActor (PlanGeneratorInput, PlanGenerator.Result) -> PlanBuilderHandoffOutcome)? = nil,
        onEnduranceModalityChosen: (@MainActor (EnduranceModality?) -> Void)? = nil
    ) {
        // P0 Onboarding-Planempfehlung: der Onboarding-Plan "Ansehen & anpassen" zeigt den empfohlenen Plan sofort im
        // Ergebnis (Vorschau, Tage/Uebungen aendern, uebernehmen); "Zurueck" fuehrt zu den vorbelegten Antworten. Das
        // Ergebnis rechnet seine Vorschau beim Erscheinen selbst (`generatePreviewIfNeeded`).
        _step = State(initialValue: startAtResult ? .result : .types)
        self.onGenerated = onGenerated
        self.onEnduranceModalityChosen = onEnduranceModalityChosen
        self.preseededBaselineBands = preseededBaselineBands
        self.preseededEquipmentProfile = preseededEquipmentProfile
        self.preseededExperienceTrack = preseededExperienceTrack
        self.preseededFirstWeekIntensity = preseededFirstWeekIntensity
        self.preseededUseMaximumTrainingDays = preseededUseMaximumTrainingDays
    /// Das Profil fuer Generator, Qualitaetsbericht und Ersetzen-Dialog. Eine hier ausdruecklich
    /// angetippte Kategorie (Kettlebell/Band) hebt ein noch unbekanntes Zusatzgeraet der Gym-Annahme an;
    /// `.unavailable` gewinnt immer. Der Generator selbst nimmt das Profil unveraendert.
    private var planningEquipmentProfile: UserEquipmentProfile? {
        preseededEquipmentProfile?.admitting(categories: equipmentPreferences)
    }

    private var currentInput: PlanGeneratorInput {
        let selections: [PlanGeneratorTypeSelection]
        // P0 Onboarding-Planempfehlung: nur der zielorientierte Pfad kennt Erholungstage (`WeeklyLoadPolicy`).
        let recoveryDays: Int?
        if isPreSeededFlow {
            recoveryDays = nil
            // configByKind speichert
            // equipmentPool=nil, weil selectKind() zum Zeitpunkt des Tippens
            // die noch unbekannte Ausstattung nicht kennt. Hier - beim Lesen
            // des finalen Inputs - leiten wir denselben Pool wie der
            // Goal-Driven-Pfad aus equipmentPreferences ab und injizieren
            // ihn in alle Kraft-Selections, damit Gym + alle Geraete auch
            // wirklich gemischte Uebungen erzeugt.
            let strengthKinds = GoalDrivenPlanSelectionBuilder.preferredStrengthKinds(from: equipmentPreferences)
            let mixedPool: Set<Equipment>? = strengthKinds.count > 1
                ? Set(strengthKinds.compactMap(\.equipmentFilter)) : nil
            selections = selectedKinds.compactMap { kind -> PlanGeneratorTypeSelection? in
                guard let config = configByKind[kind] else { return nil }
                guard !kind.isCardio, let pool = mixedPool else { return config }
                return PlanGeneratorTypeSelection(
                    kind: config.kind,
                    daysPerWeek: config.daysPerWeek,
                    sessionDurationMinutes: config.sessionDurationMinutes,
                    experience: config.experience,
                    timeFormat: config.timeFormat,
                    equipmentPool: pool
                )
            }
        } else {
>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
            // P0 Onboarding-Planempfehlung: `WeeklyLoadPolicy.shape` statt `makeSelections` direkt - "5-7 freie Tage"
            // heisst nicht "5-7 harte Einheiten"; die Obergrenze je Erfahrungsstufe und die Erholungstage sind
            // dieselbe Regel wie in der Onboarding-Empfehlung (`OnboardingPlanRecommender`), damit "Anpassen" genau
            // den empfohlenen Plan zeigt.
            let shape = WeeklyLoadPolicy.shape(
                goal: selectedTrainingGoal ?? .hybrid,
                enduranceModality: selectedEnduranceModality,
                totalDaysPerWeek: totalDaysPerWeek,
                sessionDurationMinutes: sessionDurationMinutes,
                experience: experience,
                equipmentPreferences: equipmentPreferences,
                track: preseededExperienceTrack ?? profiles.first?.experienceTrack,
                useMaximumTrainingDays: preseededUseMaximumTrainingDays
            )
            selections = shape.selections
            recoveryDays = shape.activeRecoveryDays
        }
        // Eigenstaendiger "+"-Einstieg (kein `preseededBaselineBands`): der gespeicherte Start-Check zaehlt - wie bei
        // Vorlagen-Picker und "Neu rechnen" -, sonst bekaeme ein "sehr niedrig"-Nutzer hier andere Uebungen und keine
        // Dosierung, und der erste "Neu rechnen" verschoebe den Plan. Als eigene Zeile, damit der Typchecker nicht
        // die ganze Initialisierung auf einmal loesen muss.
        let storedBands = profiles.first?.baselineAssessment.map { BaselineAssessmentEvaluator.evaluate($0) }
        return PlanGeneratorInput(
            selections: selections,
            equipmentPreferences: equipmentPreferences,
            usesFixedWeekdays: usesFixedWeekdays,
            fixedWeekdays: Array(fixedWeekdays),
            trainingGoal: selectedTrainingGoal,
            // Issue #51 P2: use conservative bands when no baseline test was done,
            // so an untested user does not silently receive .moderate-gated exercises.
            baselineBands: preseededBaselineBands ?? storedBands ?? .conservative,
            equipmentProfile: planningEquipmentProfile,
            experienceTrack: preseededExperienceTrack ?? profiles.first?.experienceTrack,
            firstWeekIntensity: preseededFirstWeekIntensity,
<<<<<<< HEAD
            activeRecoveryDays: recoveryDays
=======
            activeRecoveryDays: recoveryDays,
            trainingFocus: planFocus ?? preseededFocus ?? profiles.first?.trainingFocus
        )
    }

    /// P2.4 Punkt 5: ein blosses erneutes Betreten von Schritt 3 (zurueck zu
    /// Schritt 1/2 und wieder vor, OHNE dort etwas zu aendern) darf den
    /// bestehenden Entwurf NICHT mit neuen `DraftDayID`s rekonstruieren -
    /// deshalb der fruehe `guard`. Ein echter Input-Wechsel (Schritt 1/2
    /// tatsaechlich geaendert) ist dagegen bewusst eine NEUE Generierung
    /// (Typ-Doku Punkt 6) und baut den Draft komplett neu auf.
    private func generatePreviewIfNeeded() {
        guard draft == nil || lastGeneratedInput != currentInput else { return }

        let input = currentInput
        let generated = PlanGenerator.generate(from: input)
        let newDraft = PlanDraft(generated: generated.days.map(\.spec))
        // `PlanDraft.init(generated:)` sortiert nach `sequenceIndex` - hier
        // identisch sortieren statt sich auf eine unausgesprochene
        // Reihenfolge-Annahme von `generated.days` selbst zu verlassen, damit
        // das `zip` unten garantiert Tag-zu-Tag korrekt paart.
        let sortedBySequence = generated.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        draft = newDraft
        loadLevelByDayID = Dictionary(
            uniqueKeysWithValues: zip(newDraft.days, sortedBySequence).map { ($0.id, $1.loadLevel) }
        )
        explanationKey = generated.explanationKey
        lastGeneratedInput = input
    }

    /// #318 Punkt 6: Schluessel der Dosierungs-Saetze des gerade gezeigten Vorschlags - aus derselben Eingabe,
    /// aus der er erzeugt wurde (`lastGeneratedInput`), nicht aus der evtl. schon geaenderten Auswahl.
    private var dosingExplanationKeys: [String] {
        lastGeneratedInput.map { DosingExplanation.keys(for: $0, days: draft?.resolvedDaySpecs ?? []) } ?? []
    }

    /// Reines Anzeige-Lookup fuer `resultDayRow`s Badge - bewusst OHNE
    /// `.medium`-Default (Nachbesserung, "kein stilles .medium fuer
    /// fehlende Zuordnung"). `nil` heisst "fuer diesen Tag nicht bewertet"
    /// und wird in `resultDayRow` als eigener, neutraler Badge-Zustand
    /// angezeigt statt eine Einordnung vorzutaeuschen, die es nicht gibt.
    /// Heute IMMER non-nil (siehe `generatePreviewIfNeeded`: jeder Tag im
    /// Draft bekommt dort exakt einen Eintrag) - wird erst relevant, sobald
    /// P3 Tage ohne vollstaendige Neugenerierung aendert/einfuegt.
    private func loadLevel(for dayID: DraftDayID) -> PlanLoadLevel? {
        loadLevelByDayID[dayID]
    }

    /// P5.2 (docs/NEUE_SPEZIFIKATION_P0_AUDIT.md): nur im zielorientierten
    /// Einstieg (`selectedTrainingGoal != nil`) relevant — das ist genau der
    /// Pfad, der beim Uebernehmen jetzt tatsaechlich `PlanSelectionResolver.
    /// resolve` durchlaeuft (siehe `adoptPlan()`). Zeigt den Status VOR jeder
    /// Anpassung (reine `PlanEquipmentChecker`-Pruefung, keine Substitutions-
    /// Simulation hier in der UI) — ehrlich als "so sieht es roh aus",
    /// nicht als Vorwegnahme des Anpassungsergebnisses beim Adopt.
    private var builderEquipmentStatus: PlanEquipmentStatus? {
        guard selectedTrainingGoal != nil, let profile = profiles.first,
              let days = currentResult?.days.map(\.spec), !days.isEmpty
        else { return nil }
        let context = EquipmentPlanningResolver.resolve(
            environment: profile.environment,
            individualProfile: profile.equipmentProfile,
            confirmedComplete: profile.equipmentProfileConfirmedComplete
        )
        let status = PlanEquipmentChecker.check(days: days, against: context.effectiveProfile)
        // Fuer bestaetigt vollstaendige Profile (Gym-Annahme oder manuell
        // bestaetigt): .unknown durch fehlende Katalog-Annotationen ist nicht
        // handlungsbeduerftig. Unabhaengiges Review PR #309 Runde 5 (Issue
        // #308): `!= .unconfirmed` statt `== .confirmed`, seit die Gym-Annahme
        // jetzt korrekt `.gymAssumption` statt `.confirmed` liefert — beide
        // Faelle meinte dieser Kommentar schon immer ("Gym ODER manuell").
        if context.source != .unconfirmed, status.isUnknown { return nil }
        return status
    }

    /// Phase 4: Abdeckungs-Einschraenkungen des gerade angezeigten (ggf. bearbeiteten)
    /// Ergebnisses - dieselbe Analyse, die die Testmatrix bewertet (`PlanCoverageNotice`).
    private var coverageNotices: [PlanCoverageNotice] {
        guard let result = currentResult else { return [] }
        return PlanCoverageNotice.notices(for: result, input: currentInput)
    }

    @ViewBuilder
    private func builderEquipmentStatusRow(_ status: PlanEquipmentStatus) -> some View {
        let (icon, tint, titleKey): (String, Color, String) = switch status {
        case .available:    ("checkmark.circle.fill", .green, "picker.plan.equipment.available.title")
        case .unknown:      ("questionmark.circle.fill", .orange, "picker.plan.equipment.unknown.title")
        case .unavailable:  ("exclamationmark.triangle.fill", .red, "picker.plan.equipment.unavailable.title")
        }
        Label {
            // `titleKey` ist ein zur Laufzeit gewaehlter Schluesselname, kein
            // Compile-Zeit-Literal - `Text(_:bundle:)` erwartet aber ein
            // `LocalizedStringKey`, das sich NICHT implizit aus einer
            // Laufzeit-`String`-Variable ergibt (Apple-only Fehler, Linux
            // SwiftUI-Stub akzeptiert das faelschlich - gleiche Art Divergenz
            // wie der P3.2-Fund). `String.LocalizationValue` ist der
            // etablierte Weg dafuer in dieser Datei/Codebase.
            Text(String(localized: String.LocalizationValue(titleKey), bundle: .module))
        } icon: {
            Image(systemName: icon).foregroundStyle(tint)
        }
        .font(.subheadline.weight(.medium))
    }

    /// P2.4 Punkt 8: die Vorschau UND die Uebergabe an `onGenerated`/
    /// `PlanGeneratorInstantiator.createPlan` muessen den tatsaechlich
    /// bearbeiteten `draft` darstellen - ein bearbeiteter Draft darf beim
    /// Uebernehmen nicht durch das alte, unveraenderte Generatorresultat
    /// ersetzt werden. Rekonstruiert deshalb bei jedem Zugriff frisch aus
    /// `draft` statt ein zweites, potenziell veraltetes `Result` separat
    /// vorzuhalten. `onGenerated`s Signatur bleibt dadurch unveraendert -
    /// siehe Typ-Doku.
    private var currentResult: PlanGenerator.Result? { adoptionReadiness.result }

    private var adoptionReadiness: PlanAdoptionReadiness {
        .evaluate(draft: draft, loadLevels: loadLevelByDayID, explanationKey: explanationKey)
    }

    /// A12 (Paket 1, docs/DELTIQ_DEVICE_ACCEPTANCE.md): sichtbarer Hinweis
    /// statt des stillen Weglassens einer gewaehlten Sportart - UND blockiert
    /// die Uebernahme (siehe `headerActions`s Checkmark-`isDisabled`), bis
    /// der Nutzer aktiv etwas aendert (Tage ueber `alltagsrahmenStep`, oder
    /// Ziel/Ausdauerform ueber `goalStep` - beide ueber die bestehende
    /// Zurueck-Navigation erreichbar, kein eigener Konflikt-Assistent
    /// noetig). Keine Sportart gilt allein durch einen allgemeinen
    /// Uebernehmen-Tap als abgewaehlt. Nur im Ziel-gefuehrten Pfad relevant
    /// (`isPreSeededFlow` waehlt Tage/Art direkt, kein Disziplinen-Konflikt
    /// moeglich). `nil`, solange kein Ziel/keine Ausdauerform gewaehlt ist -
    /// derselbe Default-Fallback wie
    /// `GoalDrivenPlanSelectionBuilder.makeSelections` selbst.
    private var distributionConflict: GoalDrivenPlanSelectionBuilder.DistributionConflict? {
        guard !isPreSeededFlow, let goal = selectedTrainingGoal else { return nil }
        return GoalDrivenPlanSelectionBuilder.distributionConflict(
            goal: goal, enduranceModality: selectedEnduranceModality, totalDaysPerWeek: totalDaysPerWeek
        )
    }

    /// P3.2 (Audit "Wochenuebersicht-UI + Drag&Drop + 'Verschieben nach...'"):
    /// `List`+`.onMove` statt der bisherigen reinen `ScrollView`-Liste - der
    /// EINE native Mechanismus, der Drag&Drop UND eine darauf aufbauende
    /// Barrierefreiheits-Alternative (VoiceOver bekommt automatisch
    /// "nach oben/unten verschieben"-Stellvertreteraktionen fuer `.onMove`)
    /// ohne Custom-Gesture-Code liefert - identisches Muster wie
    /// `PlanEditorView.daysSection`/`moveDays`. Zusaetzlich zur impliziten
    /// VoiceOver-Aktion bekommt jede Zeile ein explizites, sichtbares
    /// "Verschieben nach..."-Menu (Abnahme verlangt eine ZUGAENGLICHE
    /// Alternative, nicht nur eine implizite) + die Fixierungs-UI (P3.2,
    /// Inhalt/Position getrennt, siehe `PlanDraft.setContentFixed`/
    /// `setPositionFixed`).
    private var resultStepView: some View {
        Group {
            if let draft, !draft.days.isEmpty {
                List {
                    if let conflict = distributionConflict {
                        Section {
                            Text(String(
                                format: String(localized: "planBuilder.result.distributionConflict", bundle: .module),
                                conflict.requiredDays, conflict.availableDays
                            ))
                            .font(.callout)
                            .foregroundStyle(.primary)
                        }
                        .listRowBackground(Color.red.opacity(0.1))
                    }

                    if case .missingLoadLevel = adoptionReadiness {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("planBuilder.result.missingLoadLevel.title", bundle: .module)
                                    .font(.callout.weight(.semibold))
                                Text("planBuilder.result.missingLoadLevel.message", bundle: .module)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Button {
                                    requestFreshProposal()
                                } label: {
                                    Text("planBuilder.result.freshProposal.action", bundle: .module)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color.deltiqOrange)
                            }
                        }
                        .listRowBackground(Color.red.opacity(0.1))
                    }

                    if let explanationKey {
                        Section {
                            Text(String(localized: String.LocalizationValue(explanationKey), bundle: .module))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .listRowBackground(Color.deltiqOrange.opacity(0.08))
                    }

                    // Phase 4: was dieser Plan fuer Equipment/Zeitbudget NICHT abdeckt
                    // (`PlanConflictSurface.coverageNotice`) - sonst erfaehrt der Nutzer es nirgends.
                    if case let notices = coverageNotices, !notices.isEmpty {
                        Section {
                            PlanCoverageNoticeView(notices: notices)
                        }
                    }

                    // #318 Punkt 6: warum diese Saetze/Wiederholungen/Pausen/Reserve (nichts fuer reine Cardio-Plaene).
                    if !dosingExplanationKeys.isEmpty {
                        Section {
                            ForEach(dosingExplanationKeys, id: \.self) { key in
                                Text(String(localized: String.LocalizationValue(key), bundle: .module))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .listRowBackground(Color.deltiqOrange.opacity(0.08))
                    }

                    if let builderEquipmentStatus {
                        Section {
                            builderEquipmentStatusRow(builderEquipmentStatus)
                        }
                    }

                    Section {
                        // `DraftDay` ist `Identifiable` (stabile `DraftDayID`)
                        // - kein `.offset`-Hilfsindex noetig.
                        ForEach(draft.days) { day in
                            resultDayRow(day, loadLevel: loadLevel(for: day.id))
                        }
                        .onMove(perform: moveDraftDays)
                    } footer: {
                        Text(String(format: String(localized: "planBuilder.result.weeklyTotal", bundle: .module), weeklyTotalTimeLabel))
                    }

                }
                .scrollContentBackground(.hidden)
                .confirmationDialog(
                    Text("planBuilder.result.alternatives.title", bundle: .module),
                    isPresented: Binding(
                        get: { alternativesDialogDayID != nil },
                        set: { if !$0 { alternativesDialogDayID = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    ForEach(Array(currentAlternativeOptions.enumerated()), id: \.offset) { _, alternative in
                        Button(alternative.displayName) {
                            if let dayID = alternativesDialogDayID {
                                applyAlternative(alternative, to: dayID)
                            }
                            alternativesDialogDayID = nil
                        }
                    }
                    Button(role: .cancel) {
                        alternativesDialogDayID = nil
                    } label: {
                        Text("common.cancel", bundle: .module)
                    }
                }
                .confirmationDialog(
                    Text("planBuilder.result.exerciseAlternatives.title", bundle: .module),
                    isPresented: Binding(
                        get: { exerciseAlternativeTarget != nil },
                        set: { if !$0 { exerciseAlternativeTarget = nil } }
                    ),
                    titleVisibility: .visible
                ) {
                    ForEach(Array(currentExerciseAlternativeOptions.enumerated()), id: \.offset) { _, alternative in
                        Button(localizedExerciseName(alternative.name)) {
                            if let target = exerciseAlternativeTarget {
                                applyExerciseAlternative(alternative, to: target)
                            }
                            exerciseAlternativeTarget = nil
                        }
                    }
                    Button {
                        exerciseAlternativeTarget = nil
                        showingExerciseLibrary = true
                    } label: {
                        Text("planBuilder.exerciseLibrary.action", bundle: .module)
                    }
                    Button(role: .cancel) {
                        exerciseAlternativeTarget = nil
                    } label: {
                        Text("common.cancel", bundle: .module)
                    }
                }
                .sheet(isPresented: $showingExerciseLibrary) {
                    NavigationStack {
                        ExerciseLibraryView()
                    }
                }
                .overlay(alignment: .bottom) {
                    if let footerToastMessage {
                        Label(footerToastMessage, systemImage: footerToastSystemImage)
                            .font(.caption)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.bottom, 24)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else {
                ContentUnavailableViewCompat(
                    title: String(localized: "planBuilder.result.empty.title", bundle: .module),
                    message: String(localized: "planBuilder.result.empty.message", bundle: .module)
                )
                .padding(.top, 40)
            }
        }
        .onAppear {
            generatePreviewIfNeeded()
        }
    }

    /// `.onMove`-Handler fuer die Tages-`List` - `destination` ist (wie bei
    /// `Array.move(fromOffsets:toOffset:)`) eine Einfuegestelle im Array VOR
    /// der Entnahme, NICHT der Endindex; die Umrechnung macht
    /// `PlanDraft.moveDay(fromOffsets:toOffset:)` (Phase 5, Issue #312).
    private func moveDraftDays(from source: IndexSet, to destination: Int) {
        guard var currentDraft = draft else { return }
        if currentDraft.moveDay(fromOffsets: source, toOffset: destination) {
            draft = currentDraft
            explanationKey = nil
        } else {
            // Entwurf bleibt unveraendert (siehe `PlanDraft.reorder(to:)`) -
            // die Zeile "springt" dadurch sichtbar an ihren alten Platz
            // zurueck statt sich lautlos nicht zu bewegen (Abnahme B01).
            showReorderRejectedToast()
        }
    }

    /// Das explizite "Verschieben nach..."-Menu - die von der Abnahme
    /// verlangte ZUGAENGLICHE Alternative zum Drag-Gesture, erreichbar per
    /// Tap statt Long-Press/Drag (hilft z.B. bei Switch Control/Voice
    /// Control, nicht nur VoiceOver).
    private func moveDraftDay(_ id: DraftDayID, toIndex newIndex: Int) {
        guard var currentDraft = draft else { return }
        if currentDraft.moveDay(id, toIndex: newIndex) {
            draft = currentDraft
            explanationKey = nil
        } else {
            showReorderRejectedToast()
        }
    }

    private func showReorderRejectedToast() {
        showFooterToast(
            String(localized: "planBuilder.result.reorderRejected.toast", bundle: .module),
            systemImage: "pin.slash.fill"
        )
    }

    private func showFooterToast(_ message: String, systemImage: String) {
        let token = UUID()
        footerToastToken = token
        withAnimation {
            footerToastMessage = message
            footerToastSystemImage = systemImage
        }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard footerToastToken == token else { return }
            withAnimation { footerToastMessage = nil }
        }
    }

    /// Zeigt bis zu 3 gezielte Alternativen fuer GENAU DIESEN Tag
    /// (`PlanGenerator.targetedAlternatives`) ueber den `.confirmationDialog`
    /// in `resultStepView`. `.noAlternativesAvailable` (Cardio-Tag oder zu
    /// keiner Auswahl zuordenbar) bekommt den SICHTBAREN Konflikt-Toast
    /// statt eines stillen No-Ops (Abnahme B05).
    private func presentAlternatives(for day: DraftDay) {
        let spec = day.spec(sequenceIndex: 1)
        switch PlanGenerator.targetedAlternatives(for: spec, input: currentInput, count: 3) {
        case .alternatives(let alternatives):
            currentAlternativeOptions = alternatives
            alternativesDialogDayID = day.id
        case .noAlternativesAvailable:
            showFooterToast(
                String(localized: "planBuilder.result.noAlternatives.toast", bundle: .module),
                systemImage: "exclamationmark.triangle.fill"
            )
        }
    }

    /// Ersetzt NUR den Inhalt von `dayID` (`PlanDraft.replaceContent`,
    /// verweigert bereits selbst bei `isContentFixed`) - alle anderen Tage
    /// bleiben unangetastet (Abnahme B04).
    ///
    /// Phase 5: `loadLevelByDayID`s Eintrag fuer diesen Tag bleibt
    /// STEHEN. Frueher wurde er entfernt - `PlanAdoptionReadiness` meldet dann
    /// `.missingLoadLevel`, "Plan uebernehmen" war gesperrt und die einzige
    /// Wiederherstellung ("Neuen Vorschlag") verwarf die gerade gewaehlte
    /// Alternative: eine Tages-Alternative liess sich nie uebernehmen (derselbe
    /// Fehler wie bei `applyExerciseAlternative`, dort schon behoben). Die
    /// Alternative stammt aus demselben Split-Platz (`targetedAlternatives`
    /// filtert danach) und hat dieselbe Volumenvorgabe - die bisherige
    /// Einstufung ist dadurch nur geringfuegig ungenau; die woechentliche
    /// Neueinstufung folgt mit "Woche anders verteilen".
    private func applyAlternative(_ alternative: DaySpec, to dayID: DraftDayID) {
        guard var currentDraft = draft else { return }
        guard currentDraft.replaceContent(of: dayID, with: alternative) else { return }
        draft = currentDraft
        // Audit C9: die Begruendung des Generators ("verteilt harte und leichte Einheiten ...")
        // beschreibt die generierte Woche - nach einer manuellen Aenderung stimmt sie nicht mehr
        // (`PlanDraftResultAdapter.makeResult` verlangt das ausdruecklich).
        explanationKey = nil
    }

    /// UI-Ticket ("Plan Bauen Schritt 3: Übungsalternativen"): Cardio- und
    /// jeder Zeitformat-Tag (AMRAP/EMOM/Auf Zeit) bleibt wie bei
    /// `ExerciseSubstitutionEngine.isEligibleForSubstitution` global
    /// ausgeschlossen - der Dialog zeigt dafuer denselben verstaendlichen
    /// "keine Alternative"-Hinweis wie ein Tag ohne echte Alternative
    /// (`presentAlternatives` oben), statt eines stillen No-Ops.
    private func presentExerciseAlternatives(
        for exercise: ExerciseSpec, dayID: DraftDayID, exerciseID: DraftExerciseID, dayFormat: WorkoutTimeFormat?
    ) {
        let day = draft?.days.first { $0.id == dayID }
        // Audit C5: ein inhaltsfixierter Tag verweigert den Austausch (`PlanDraft.replaceExercise`) -
        // der Dialog ruft das nicht erst auf, um dann beim Antippen lautlos nichts zu tun.
        if day?.isContentFixed == true {
            showFooterToast(
                String(localized: "planBuilder.result.exerciseAlternatives.contentFixed.toast", bundle: .module),
                systemImage: "pin.fill"
            )
            return
        }
        let candidates: [ExerciseTemplateSpec] = dayFormat == nil
            ? ExerciseAlternativeFinder.alternatives(
                for: exercise.name, equipmentPool: equipmentPreferences, maxExperience: experience,
                profile: planningEquipmentProfile,
                // Phase 5: dieselbe Baseline-Einstufung wie der Generator (`currentInput`),
                // sonst waere die manuelle Auswahl laxer als der automatische Vorschlag.
                baselineBands: currentInput.baselineBands,
                // Audit C6: nie eine Uebung anbieten, die der Tag schon traegt.
                alongside: day?.exercises.map(\.spec) ?? []
            )
            : []
        guard !candidates.isEmpty else {
            showFooterToast(
                String(localized: "planBuilder.result.noExerciseAlternatives.toast", bundle: .module),
                systemImage: "exclamationmark.triangle.fill"
            )
            return
        }
        currentExerciseAlternativeOptions = candidates
        exerciseAlternativeTarget = ExerciseAlternativeTarget(dayID: dayID, exerciseID: exerciseID)
    }

    /// Ersetzt NUR die eine betroffene Uebung (`PlanDraft.replaceExercise`,
    /// verweigert bereits selbst bei `isContentFixed`) - alle anderen
    /// Uebungen, ihre Reihenfolge und die Tagesstruktur bleiben unangetastet.
    /// `ExerciseAlternativeFinder.adjustedSpec` entscheidet, ob Saetze/Wdh./
    /// Pause der Original-Uebung fuer die Ersatz-Uebung noch passen.
    ///
    /// Bugfix (Device-Bugreport "Übungsalternative wird nicht übernommen"):
    /// anders als `applyAlternative` oben entfernt dies den Tag NICHT aus
    /// `loadLevelByDayID`. `PlanDraftResultAdapter.makeResult` (siehe dort)
    /// verlangt fuer JEDEN Tag einen Eintrag und wirft sonst
    /// `missingLoadLevel` - `currentResult` faengt das ueber `try?` zu `nil`
    /// ab, OHNE jede sichtbare Fehlermeldung, UND der "Plan uebernehmen"-
    /// Knopf bleibt dabei aktiviert (`isDisabled` prueft nicht `currentResult`).
    /// Ergebnis: `adoptPlan()`s `guard let result = currentResult else {
    /// return }` greift lautlos - ein Tap auf "Plan uebernehmen" tut dann
    /// buchstaeblich nichts mehr, fuer die GESAMTE restliche Sitzung in
    /// diesem Schritt-3-Entwurf. Eine einzelne ausgetauschte Uebung aendert
    /// die Gesamt-Haerte eines Tages (anders als `replaceContent`s kompletter
    /// Tagesaustausch) nur geringfuegig - die bestehende Einstufung fuer
    /// diesen einen Tag beizubehalten ist eine kleine, aber UNGEFAEHRLICHE
    /// Ungenauigkeit, verglichen mit dem kompletten Ausfall der Uebernahme.
    private func applyExerciseAlternative(_ alternative: ExerciseTemplateSpec, to target: ExerciseAlternativeTarget) {
        guard var currentDraft = draft, let dayIndex = currentDraft.index(of: target.dayID) else { return }
        guard let original = currentDraft.days[dayIndex].exercises.first(where: { $0.id == target.exerciseID })?.spec else { return }
        let adjusted = ExerciseAlternativeFinder.adjustedSpec(
            replacing: original, with: alternative,
            alongside: currentDraft.days[dayIndex].exercises.map(\.spec), experience: experience
        )
        guard currentDraft.replaceExercise(dayID: target.dayID, exerciseID: target.exerciseID, with: adjusted) else { return }
        draft = currentDraft
        explanationKey = nil
    }

    /// P3.3-Restaufgabe #205 ("Woche anders verteilen"): ruft denselben
    /// Generator mit DEMSELBEN Input erneut auf (`shuffle: true` - identisch
    /// zum etablierten Bugfix-Parameter, der schon fuer Einzeltag-
    /// Alternativen den Uebungs-Pool neu mischt, siehe
    /// `PlanGenerator.generate`-Doku) und delegiert die eigentliche,
    /// fixierungs-sichere Anwendung an `PlanDraft.redistributeUnfixedDays` -
    /// KEINE zweite Planungsengine, nur ein zweiter Aufruf derselben. Jeder
    /// content-fixierte Tag bleibt dabei unangetastet; `isPositionFixed`
    /// ist fuer diese reine Inhaltsersetzung irrelevant (kein Tag wechselt
    /// seinen Index). Ein Fehlschlag (z.B. alle Tage content-fixiert) zeigt
    /// denselben sichtbaren Konflikt-Toast wie eine abgelehnte Verschiebung
    /// oder eine nicht verfuegbare Einzel-Alternative, statt eines stillen
    /// No-Ops.
    private func redistributeWeek() {
        guard var currentDraft = draft else { return }
        // Reihenfolge VOR der Mutation einfrieren - `redistributeUnfixedDays`
        // konsumiert den `newDaySpecs`-Pool in genau dieser Array-Reihenfolge
        // (siehe dortige Doku), damit `loadLevelByDayID` unten korrekt paart.
        let affectedIDsInOrder = currentDraft.days.filter { !$0.isContentFixed }.map(\.id)
        let generated = PlanGenerator.generate(from: currentInput, shuffle: true)
        guard !generated.days.isEmpty else {
            showWeekGenerationUnavailableToast()
            return
        }
        let sortedBySequence = generated.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        let specs = sortedBySequence.map(\.spec)
        // Audit C8: je fixiertem Tag entfaellt ein generierter Tag desselben Typs - die Ladestufen
        // muessen ueber dieselbe Auswahl gepaart werden, nicht ueber die Position im Pool.
        guard let poolIndices = currentDraft.redistributionPoolIndices(forNewDayTypes: specs.map(\.type)),
              currentDraft.redistributeUnfixedDays(using: specs) else {
            showWeekGenerationUnavailableToast()
            return
        }
        for (id, poolIndex) in zip(affectedIDsInOrder, poolIndices) {
            loadLevelByDayID[id] = sortedBySequence[poolIndex].loadLevel
        }
        // Mit fixierten Tagen ist die haerte-basierte Verteilung des Generators nicht mehr
        // vollstaendig - die Begruendung "verteilt harte und leichte Einheiten" waere dann falsch.
        if currentDraft.days.contains(where: \.isContentFixed) { explanationKey = nil }
        draft = currentDraft
    }

    /// Gemeinsamer Konflikt-Toast fuer #205 ("Woche anders verteilen", z.B.
    /// alle Tage content-fixiert) UND #206 ("Vorschlag neu erstellen", z.B.
    /// der Generator liefert fuer `currentInput` ueberraschend keine Tage
    /// mehr) - beide sind der gleiche fachliche Fall ("kein neuer Vorschlag
    /// moeglich"), verdienen deshalb keine zwei fast identischen Strings.
    private func showWeekGenerationUnavailableToast() {
        showFooterToast(
            String(localized: "planBuilder.result.redistribute.unavailable.toast", bundle: .module),
            systemImage: "exclamationmark.triangle.fill"
        )
    }

    /// P3.3-Restaufgabe #206 ("Vorschlag neu erstellen"): anders als #205
    /// ersetzt dies die GESAMTE Woche inkl. fixierter/manuell geaenderter
    /// Tage - deshalb erst `draft.hasAnyFixation` pruefen und bei `true`
    /// eine AUSDRUECKLICHE Bestaetigung einholen (`showingFreshProposalConfirm`,
    /// Vorgabe dieser Runde: "keine stillen Resets"). Ohne jede Fixierung
    /// gibt es nichts zu verlieren - dann direkt `performFreshProposal()`.
    private func requestFreshProposal() {
        guard let draft else { return }
        if draft.hasAnyFixation {
            showingFreshProposalConfirm = true
        } else {
            performFreshProposal()
        }
    }

    /// Fuehrt den in `requestFreshProposal()` (ggf. nach Bestaetigung)
    /// entschiedenen kompletten Neu-Vorschlag aus - identischer Aufbau wie
    /// `generatePreviewIfNeeded()` (frisches `PlanDraft(generated:)`, neue
    /// `loadLevelByDayID`-Zuordnung, neuer `explanationKey`), nur mit
    /// `shuffle: true` statt des deterministischen Erst-Aufrufs, damit ein
    /// wiederholter Tap tatsaechlich einen ANDEREN Vorschlag liefert statt
    /// immer wieder denselben. `lastGeneratedInput` bleibt unveraendert -
    /// die Trainingsart-/Equipment-Auswahl selbst hat sich nicht geaendert,
    /// nur der daraus gezogene Vorschlag.
    private func performFreshProposal() {
        let input = currentInput
        let generated = PlanGenerator.generate(from: input, shuffle: true)
        guard !generated.days.isEmpty else {
            showWeekGenerationUnavailableToast()
            return
        }
        let sortedBySequence = generated.days.sorted { $0.spec.sequenceIndex < $1.spec.sequenceIndex }
        let newDraft = PlanDraft(generated: sortedBySequence.map(\.spec))
        draft = newDraft
        loadLevelByDayID = Dictionary(
            uniqueKeysWithValues: zip(newDraft.days, sortedBySequence).map { ($0.id, $1.loadLevel) }
        )
        explanationKey = generated.explanationKey
    }

    private func toggleContentFixed(for id: DraftDayID) {
        guard var currentDraft = draft, let idx = currentDraft.index(of: id) else { return }
        currentDraft.setContentFixed(!currentDraft.days[idx].isContentFixed, for: id)
        draft = currentDraft
    }

    private func togglePositionFixed(for id: DraftDayID) {
        guard var currentDraft = draft, let idx = currentDraft.index(of: id) else { return }
        currentDraft.setPositionFixed(!currentDraft.days[idx].isPositionFixed, for: id)
        draft = currentDraft
    }

    private func resultDayRow(_ day: DraftDay, loadLevel: PlanLoadLevel?) -> some View {
        // `sequenceIndex` ist fuer die reine Anzeige irrelevant (weder
        // `displayName` noch `scopeLine` lesen ihn) - die tatsaechliche
        // Position liefert `draft.resolvedDaySpecs` erst bei der Uebergabe
        // (`currentResult`).
        let spec = day.spec(sequenceIndex: 1)
        let currentIndex = draft?.index(of: day.id) ?? 0
        let totalDays = draft?.days.count ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            resultDayHeaderRow(spec: spec, day: day, loadLevel: loadLevel, currentIndex: currentIndex, totalDays: totalDays)
            // UI-Ticket ("Plan Bauen Schritt 3: Template-Layout und
            // Übungsalternativen"): Typografie/Abstaende/Trennlinie jetzt
            // IDENTISCH zu `ProgramTemplatePickerView.dayCard`s Uebungszeile
            // (`.body.weight(.medium)`/`Color.primary` Name,
            // `.caption`/`Color.Deltiq.textSecondary` Detail, 14/10pt
            // Padding, `Color.Deltiq.divider` zwischen den Zeilen) statt
            // einer eigens erfundenen Darstellung - gleiche
            // `detailLine`-Aufloesung wie dort, keine zweite Logik. Iteriert
            // `day.exercises` (statt `spec.exercises`), um die stabile
            // `DraftExerciseID` fuer den Alternativen-Tausch zu behalten.
            if !day.exercises.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(day.exercises.enumerated()), id: \.element.id) { index, draftExercise in
                        VStack(alignment: .leading, spacing: 0) {
                            Button {
                                presentExerciseAlternatives(
                                    for: draftExercise.spec, dayID: day.id, exerciseID: draftExercise.id,
                                    dayFormat: spec.timeFormat
                                )
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(localizedExerciseName(draftExercise.spec.name))
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(Color.primary)
                                        Text(detailLine(for: draftExercise.spec, dayFormat: spec.timeFormat))
                                            .font(.caption)
                                            .foregroundStyle(Color.Deltiq.textSecondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color.Deltiq.textTertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(
                                String(
                                    format: String(localized: "planBuilder.result.chooseExerciseAlternative", bundle: .module),
                                    localizedExerciseName(draftExercise.spec.name)
                                )
                            ))
                            if index < day.exercises.count - 1 {
                                Rectangle()
                                    .fill(Color.Deltiq.divider)
                                    .frame(height: 1)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        // Audit-Fund Modul 21: war .combine - buendelte Kopfzeile, "..."-Menu
        // UND jeden einzelnen "Alternative waehlen"-Uebungs-Button zu einem
        // einzigen, nicht mehr individuell aktivierbaren Element. .contain
        // gruppiert ohne die Kinder zu verschlucken; die zusammenfassende
        // Ansage sitzt jetzt direkt auf dem statischen Kopfzeilen-Teil oben.
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func resultDayHeaderRow(spec: DaySpec, day: DraftDay, loadLevel: PlanLoadLevel?, currentIndex: Int, totalDays: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    // `displayName` statt `.name` - loest den seit
                    // DEL-247 gesetzten `localizationKey` auf, damit die
                    // Wizard-Vorschau selbst schon in EN/TR korrekt anzeigt
                    // statt erst nach dem Adopt (wo `TrainingDay.displayName`
                    // das ohnehin schon tat).
                    Text(spec.displayName)
                        .font(.body.weight(.semibold))
                    // P3.2 Fixierungs-UI: sichtbare Badges fuer sehende
                    // Nutzer, zusaetzlich zur Ansage in `accessibilityLabel`
                    // unten - ein fixierter Tag soll nicht erst ueber das
                    // Menu entdeckt werden muessen.
                    if day.isPositionFixed {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.deltiqOrange)
                    }
                    if day.isContentFixed {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(scopeLine(for: spec))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Audit-Fund Modul 21: die zusammenfassende Ansage gehoert nur
            // auf diesen statischen Kopfzeilen-Teil - stand sie frueher auf
            // dem ganzen resultDayRow-Block (inkl. "..."-Menu und
            // Uebungsliste), verschluckte .combine dort auch deren eigene,
            // per Tap aktivierbare Accessibility-Elemente.
            .accessibilityElement(children: .combine)
            .accessibilityLabel(resultDayRowAccessibilityLabel(spec: spec, day: day, loadLevel: loadLevel))
            Spacer()
            if let loadLevel {
                Text(loadLevel.localizedName)
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(loadLevelColor(loadLevel).opacity(0.16))
                    .foregroundStyle(loadLevelColor(loadLevel))
                    .clipShape(Capsule())
            } else {
                Text("planBuilder.result.loadLevel.unrated", bundle: .module)
                    .font(.caption2.weight(.bold))
                    .tracking(0.6)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.16))
                    .foregroundStyle(.secondary)
                    .clipShape(Capsule())
            }
            // Explizites, per Tap erreichbares Menu - die von der
            // Abnahme (B01) verlangte ZUGAENGLICHE Alternative zum Drag-
            // Gesture (nicht nur die implizite VoiceOver-Reorder-Aktion, die
            // `.onMove` bereits automatisch liefert), plus die Fixierungs-UI.
            Menu {
                if totalDays > 1 {
                    Menu {
                        ForEach(0..<totalDays, id: \.self) { targetIndex in
                            if targetIndex != currentIndex {
                                Button {
                                    moveDraftDay(day.id, toIndex: targetIndex)
                                } label: {
                                    Text(String(format: String(localized: "planBuilder.result.moveTo.position", bundle: .module), targetIndex + 1))
                                }
                            }
                        }
                    } label: {
                        Label {
                            Text("planBuilder.result.moveTo", bundle: .module)
                        } icon: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                    }
                }
                Button {
                    togglePositionFixed(for: day.id)
                } label: {
                    Label {
                        Text(day.isPositionFixed ? "planBuilder.result.fixPosition.unlock" : "planBuilder.result.fixPosition.lock", bundle: .module)
                    } icon: {
                        Image(systemName: day.isPositionFixed ? "pin.slash" : "pin")
                    }
                }
                Button {
                    toggleContentFixed(for: day.id)
                } label: {
                    Label {
                        Text(day.isContentFixed ? "planBuilder.result.fixContent.unlock" : "planBuilder.result.fixContent.lock", bundle: .module)
                    } icon: {
                        Image(systemName: day.isContentFixed ? "lock.open" : "lock")
                    }
                }
                // Ersetzt den frueheren globalen "Neu rechnen"-Button -
                // gezielt NUR fuer diesen einen Tag, respektiert
                // `isContentFixed` (PlanDraft.replaceContent verweigert dort
                // ohnehin, aber ein deaktivierter Menueeintrag zeigt das
                // schon VOR dem Tap statt erst danach).
                Button {
                    presentAlternatives(for: day)
                } label: {
                    Label {
                        Text("planBuilder.result.alternatives", bundle: .module)
                    } icon: {
                        Image(systemName: "arrow.2.squarepath")
                    }
                }
                .disabled(day.isContentFixed)
                Button {
                    showingExerciseLibrary = true
                } label: {
                    Label {
                        Text("planBuilder.exerciseLibrary.action", bundle: .module)
                    } icon: {
                        Image(systemName: "books.vertical")
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
                    .font(.system(size: 18))
                    .padding(.leading, 4)
            }
            .accessibilityLabel(Text("planBuilder.result.dayActions", bundle: .module))
        }
    }

    /// Fasst Name/Umfang/Belastung/Fixierungsstatus in EINER Ansage zusammen
    /// (statt vier Einzel-Elementen, die VoiceOver-Nutzer per Swipe
    /// nacheinander abhoeren muessten) - die Fixierungs-Icons oben sind rein
    /// visuell (`Image(systemName:)` ohne eigenes Label), ihr Zustand muss
    /// deshalb hier explizit in Worten stehen.
    private func resultDayRowAccessibilityLabel(spec: DaySpec, day: DraftDay, loadLevel: PlanLoadLevel?) -> String {
        var parts = [spec.displayName, scopeLine(for: spec)]
        if let loadLevel {
            // Apple-CI-Fund: `PlanLoadLevel.localizedName` liefert
            // `LocalizedStringResource`, nicht `String` - auf Linux (dieser
            // Datei-Toolchain) klaffte das klaffenlos zu `[String]`
            // zusammen, Xcode (Apple-CI) lehnte es zu Recht ab. Gleiches
            // Muster wie ueberall sonst im Code (`String(localized: env.
            // localizedName)`, z.B. `PlanEditorView.swift:439`).
            parts.append(String(localized: loadLevel.localizedName))
        }
        if day.isPositionFixed {
            parts.append(String(localized: "planBuilder.result.fixed.position.badge", bundle: .module))
        }
        if day.isContentFixed {
            parts.append(String(localized: "planBuilder.result.fixed.content.badge", bundle: .module))
        }
        // Schritt-3-Vorschau: die sichtbare Uebungsliste braucht dasselbe
        // Pendant fuer VoiceOver, sonst bekommen sehende und blinde Nutzer
        // unterschiedliche Informationstiefe fuer dieselbe Zeile.
        parts.append(contentsOf: spec.exercises.map(\.name).map(localizedExerciseName))
        return parts.joined(separator: ", ")
    }

    private func loadLevelColor(_ level: PlanLoadLevel) -> Color {
        switch level {
        case .easy:   return .green
        case .medium: return Color.deltiqOrange
        // README 2.21: System-`.orange` (#FF9500) lag fast auf `deltiqOrange`
        // (#FF9F0A) - vier Stufen, aber nur drei unterscheidbare Farben.
        // Eigener, deutlich dunklerer Brand-Ton statt System-Orange.
        case .hard:   return Color(red: 0.80, green: 0.35, blue: 0.05)
        case .tough:  return .red
        }
    }

    private func scopeLine(for spec: DaySpec) -> String {
        if let timeFormat = spec.timeFormat {
            let capText = spec.timeCapMinutes.map { String(format: String(localized: "planBuilder.wizard.minutesValue", bundle: .module), $0) } ?? ""
            return [timedFormatDisplayName(timeFormat), capText].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if spec.exercises.count == 1, let exercise = spec.exercises.first, exercise.isCardio {
            if let duration = exercise.targetDurationMinutes {
                let durationText = String(format: String(localized: "planBuilder.wizard.minutesValue", bundle: .module), duration)
                // Gleiche Pace-Ergaenzung wie
                // `CardioFeasibilityDayRow.subtitle` - diese Zeile ist die
                // "fuellere" Geschwister-Darstellung derselben
                // Easy/Tempo-Tage, siehe dortige Doku.
                return durationText
            }
            if let distance = exercise.targetDistanceKm {
                // README 2.21: "%.1f km" ohne Locale ("0.4 km" statt "0,4 km"
                // auf Deutsch) - gleiche Bug-Familie wie der RIR-Punkt aus
                // 2.18, fuenfte Fundstelle. `formattedOneDecimal` (locale-
                // aware) plus reiner Einheiten-String statt `String(format:)`.
                return "\(distance.formattedOneDecimal) km"
            }
        }
        return pluralizedCount("planBuilder.wizard.exerciseCount", count: spec.exercises.count)
    }

    private var weeklyTotalTimeLabel: String {
        let totalMinutes = currentInput.selections.reduce(0) { $0 + $1.daysPerWeek * $1.sessionDurationMinutes }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return String(format: "%lld:%02lld", hours, minutes)
    }

    // MARK: - Navigation

    @ViewBuilder
    private var navigationBar: some View {
        HStack {
            if step != .types {
                Button {
                    goToPreviousStep()
                } label: {
                    Text("common.back", bundle: .module)
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            // P3.4-Nachbesserung: "Trainingsplan uebernehmen"/"retryResolve"
            // sitzt jetzt als Haken im Header (`headerActions`) statt hier
            // unten — identisches Prinzip wie der Checkmark-Save in
            // `PlanEditorView`/`BodyDataEditorView`, kein zweiter,
            // redundanter Commit-Button auf demselben Screen. Auf dem
            // Ergebnis-Schritt bleibt rechts deshalb bewusst leer, nur
            // "Zurueck" links bleibt erreichbar.
            if step != .result {
                Button {
                    goToNextStep()
                } label: {
                    Label {
                        Text("planBuilder.nav.next", bundle: .module)
                    } icon: {
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    (step == .types && (isPreSeededFlow ? selectedKinds.isEmpty : !canAdvanceFromGoalStep))
                        || (step == .equipment && !hasCompleteWeekdayChoice)
                )
            }
        }
    }

    private func goToNextStep() {
        guard let next = BuilderStep(rawValue: step.rawValue + 1) else { return }
        if next == .result { generatePreviewIfNeeded() }
        step = next
    }

    private func goToPreviousStep() {
        guard let prev = BuilderStep(rawValue: step.rawValue - 1) else { return }
        step = prev
    }

    private func adoptPlan() {
        // Der bereits in
        // Schritt 3 angezeigte Entwurf wird durchgereicht statt neu zu
        // rechnen (und damit wieder deterministisch, ohne Shuffle) - sonst
        // wuerde ein zuvor per "Neu rechnen" gefundener, dem User
        // zusagender Plan beim Uebernehmen durch die urspruengliche
        // Variante ersetzt. `currentResult` rekonstruiert dafuer IMMER aus
        // `draft` (P2.4 Punkt 8) - das `guard` hier ist die gemeinsame
        // Absicherung fuer BEIDE Pfade unten.
        let readiness = adoptionReadiness
        guard let result = readiness.result else {
            if case .missingLoadLevel = readiness {
                adoptErrorKind = .missingLoadLevel
                adoptSaveErrorMessage = String(localized: "planBuilder.result.missingLoadLevel.message", bundle: .module)
            } else {
                adoptErrorKind = .nothingToCreate
                adoptSaveErrorMessage = String(localized: "planBuilder.result.empty.message", bundle: .module)
            }
            return
        }

        guard !isAdopting else { return }
        isAdopting = true

        // P3.1 (Doc01 §6: "Profilentscheidung und Plananpassung sind
        // getrennt"): eine im Ziel-Schritt getroffene Ausdauerform-/
        // Laufcoach-Entscheidung gilt unabhaengig vom Erfolg der
        // Plan-Erstellung als vom Nutzer bestaetigt - im `onGenerated`-Pfad
        // (kein lokaler `profile`-Zugriff, siehe Typ-Doku) meldet diese View
        // die Entscheidung stattdessen an den Aufrufer zurueck.
        if !isPreSeededFlow, let goal = selectedTrainingGoal, goal == .endurance || goal == .hybrid {
            onEnduranceModalityChosen?(selectedEnduranceModality)
        }

        // Nachbesserung (zweite Korrekturrunde, Punkt C) + dritte Korrekturrunde (Punkt 4):
        // `dismiss()` laeuft nur noch bei `.success`. `onGenerated` meldet jetzt einen
        // TYPISIERTEN `PlanBuilderHandoffOutcome` zurueck, nicht nur einen fertigen Text - diese
        // View leitet ihre eigene, bereits lokalisierte Nachricht selbst daraus ab. Bei
        // `.committedButUnresolved` bleibt das Sheet (mit dem bearbeiteten Entwurf) offen UND
        // der Haupt-Button zeigt ab jetzt "Erneut versuchen" statt "Plan uebernehmen" (siehe
        // `navigationBar`) - die eigentliche Duplikat-Sicherheit liegt beim Aufrufer (der dafuer
        // eine eigene `PlanCreationOperation` haelt, siehe `CardioFeasibilityCardModel`-Aufrufer).
        if let onGenerated {
            switch onGenerated(currentInput, result) {
            case .success:
                isAdopting = false
                dismiss()
            case .failedBeforeCommit:
                isAdopting = false
                adoptErrorKind = .saveFailed
                adoptSaveErrorMessage = String(localized: "planBuilder.error.saveFailed.message", bundle: .module)
            case .committedButUnresolved:
                isAdopting = false
                adoptErrorKind = .createdButUnresolved
                externalHandoffIsCommittedButUnresolved = true
                adoptSaveErrorMessage = String(localized: "planBuilder.error.createdButUnresolved.message", bundle: .module)
            }
            return
        }

        // Audit-Korrektur (Review nach P2.1): kein Profil → expliziter
        // Fehlerzustand statt einer erfundenen `.gym`-Annahme. Dieser Zweig
        // ist nur im eigenstaendigen Modus (`onGenerated == nil`) erreichbar —
        // der Onboarding-Callback-Pfad oben ist bereits vorher zurueckgekehrt
        // und braucht kein Profil.
        guard let profile = profiles.first else {
            missingProfileErrorMessage = String(localized: "planBuilder.error.noProfile.message", bundle: .module)
            isAdopting = false
            return
        }

        // `creationOperation.attempt(...)`
        // ersetzt das vorherige direkte `do/catch` um `createPlan` - sobald einmal
        // `.committedButUnresolved` aufgetreten ist, ruft diese Instanz `create()` NIE WIEDER
        // auf (siehe `PlanCreationOperation`-Typ-Doku). Ein erneuter Tap auf denselben Button
        // (jetzt als "Erneut versuchen" beschriftet, siehe `navigationBar`) loest dann
        // ausschliesslich ueber `resolveCreatedPlan` auf - niemals ein zweiter Plan.
        switch creationOperation.attempt(in: modelContext, create: {
            // `selectedTrainingGoal` ist nur im zielorientierten
            // Einstieg (P3.1) non-nil — im `isPreSeededFlow`-Handoff-Pfad
            // (z.B. CardioFeasibilityCard "Plan anpassen") bleibt es `nil`
            // und `createPlan` verhaelt sich exakt wie vorher (kein
            // erfundenes Ziel, siehe dortige Doku).
            try PlanGeneratorInstantiator.createPlan(
                from: currentInput, result: result,
                for: profile, generationSource: .planBuilder, in: modelContext,
                generatorGoal: selectedTrainingGoal
            )
        }) {
        case .success(let plan):
            dismiss()
            // Gleiches 0.3s-Defer-Muster wie `ProgramTemplatePickerView.instantiate`
            // - gibt der Sheet-Dismiss-Animation Zeit, bevor der Navigations-Stack
            // mutiert (sonst race zwischen dismiss + navigationDestination).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                navigation.workoutPath.append(plan)
            }
        case .nothingToCreate:
            isAdopting = false
        case .committedButUnresolved:
            // Der Plan WURDE bereits
            // gespeichert - "Es wurde nichts geaendert" (der generische Text) waere hier
            // falsch - eigener Titel + eigene Nachricht, Button-Beschriftung aendert sich.
            adoptErrorKind = .createdButUnresolved
            adoptSaveErrorMessage = String(localized: "planBuilder.error.createdButUnresolved.message", bundle: .module)
            isAdopting = false
        case .failedBeforeCommit:
            adoptErrorKind = .saveFailed
            adoptSaveErrorMessage = String(localized: "planBuilder.error.saveFailed.message", bundle: .module)
            isAdopting = false
        }
    }

    /// Gleiches manuelles .one/.other-Muster wie `PlansListView.pluralizedCount`.
    private func pluralizedCount(_ baseKey: String, count: Int) -> String {
        let suffix = count == 1 ? "one" : "other"
        let key = String.LocalizationValue(stringLiteral: "\(baseKey).\(suffix)")
        let raw = String(localized: key, bundle: .module)
        return raw.replacingOccurrences(of: "%lld", with: "\(count)")
    }
}

/// Minimaler Ersatz fuer `ContentUnavailableView` (iOS 17+, aber ohne
/// SF-Symbol-Icon-Parameter-Komplexitaet) - README 2.20 Randfall, wenn der
/// Generator fuer eine Auswahl NICHTS in der Bibliothek findet (z.B.
/// Ausruestung/Schwierigkeit-Kombination ohne jeden Treffer).
@available(iOS 17.0, macOS 14.0, *)
private struct ContentUnavailableViewCompat: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
    }
}
#endif
