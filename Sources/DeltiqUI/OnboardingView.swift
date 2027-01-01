#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth
import DeltiqActivities
import UniformTypeIdentifiers

/// First-launch profile setup (5–6 Schritte je nach Ziel):
///   1. **Persönliche Daten** — Sex / Geburtsdatum / Größe / Gewicht (Pflicht)
///      / Zielgewicht; optionaler HealthKit-Pre-Fill und Backup-Import.
///   2. **Trainingsort + Ausstattung** — Gym / Home-Gym / kein Equipment.
///   3. **Coaching-Stil** — Ziel + Coaching-Ton.
///   4. **Ausdauerform** — nur bei Ausdauer-/Hybrid-Ziel.
///   5. **Trainingshistorie** — Erfahrungslevel, Pausen-Dauer.
///   6. **Präferenzen + Startplan** — Planauswahl (Template / Generator / Skip).
///
/// Am Ende:
///   - `UserBodyProfile` wird inserted
///   - Initial `BodyMeasurement` mit dem aktuellen Gewicht (+ derived metrics)
///   - Reminder-Präferenzen werden in `UserDefaults` geschrieben (beim ersten
///     Mal beide aus, einschaltbar in den Einstellungen); Notification-Permission
///     wird nur angefragt, wenn eine an ist
///   - Wenn ein Plan gewählt: `ProgramInstantiator` materialisiert ihn als
///     aktiven `TrainingPlan`
///
/// `RootView`'s @Query auf UserBodyProfile löst beim Insert den Wechsel zu
/// MainTabView aus — keine explizite Navigation nach Onboarding-Finish nötig.
@available(iOS 17.0, macOS 14.0, *)
public struct OnboardingView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(HealthKitController.self) private var healthKit
    @Environment(PRNotificationCenter.self) private var prNotifications
    /// UX-Fix "Umbrueche und Badge-Saettigung": steuert, ob Plan-Zeilen bei
    /// grosser Schrift (Accessibility-Groessen) auf ein vertikales,
    /// fuehrend ausgerichtetes Layout umschalten statt Icon und Text in
    /// einer engen HStack zu quetschen.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum Step: Int, CaseIterable {
        case personalInfo
        case coachingStyle
        // P4.1 (Doc01 "gemeinsames Onboarding mit Hybrid-Ausdauerwahl und
        // optionalem Laufcoach"): NUR gezeigt wenn `trainingGoal` (direkt
        // oberhalb auf `.coachingStyle` gewaehlt) `.hybrid`/`.endurance`
        // ist - `goToNextStep`/`goToPreviousStep` ueberspringen ihn sonst.
        case enduranceModality
        case trainingHistory
        case equipmentPreferences
        case preferencesAndPlan
    }

    private var needsEnduranceModalityStep: Bool {
        trainingGoal == .hybrid || trainingGoal == .endurance
    }

    @State private var step: Step = .personalInfo

    @State private var profileSex: BodyFormulaProfile = .male
    @State private var birthDate: Date = Self.defaultBirthDate
    @State private var heightCm: Double?

    /// Optionaler Vorname. Default leer; bleibt leer wenn der
    /// User das Feld skippt — `finishOnboarding` normalisiert dann auf nil
    /// damit das Modell keine empty-string-Sentinels mit sich rumschleppt.
    @State private var firstName: String = ""
    @State private var currentWeightKg: Double?
    @State private var goalWeightKg: Double?
    @State private var environment: EnvironmentType = .gym

    @State private var healthKitFetchInProgress: Bool = false
    @State private var healthKitDataLoaded: Bool = false
    /// Der Abruf brachte nichts: dann darf "verweigert" stehen (OB-03).
    @State private var healthKitSnapshotWasEmpty: Bool = false

    /// Flag fuer den HealthKit-DOB-Auto-Fill-Pfad. Frueher haben wir
    /// `birthDate == Self.defaultBirthDate` als Gate benutzt, das aber durch
    /// die Date()-Komponente in defaultBirthDate jedes Mal neue Millisekunden
    /// produziert und damit nie wahr ist. Deswegen wurde HK's DOB nie ueber-
    /// nommen, obwohl die snapshot.dateOfBirth-Daten korrekt waren.
    @State private var birthDateWasEdited: Bool = false

    @State private var trainingGoal: TrainingGoal = .hybrid
    @State private var coachingTone: CoachingTone = .analytical
    @State private var trainingFocus: TrainingFocus = .balanced

    /// Wochenziel jetzt schon im Onboarding wählbar —
    /// der Kalender-Streak zählt ab Tag 1 gegen dieses Ziel. Default 3 =
    /// realistischer Median; der ProfileEditor kann es später ändern.
    ///
    /// Fix "doppeltes Onboarding": dient zusätzlich als `preferredDays` für
    /// `PlanMatchmaker` — eine zweite "wie oft willst du trainieren"-Frage
    /// nur für die Plan-Auswahl wäre exakt die Redundanz, die dieser Fix
    /// beseitigt.
    @State private var weeklyGoal: Int = 3

    // Fix "doppeltes Onboarding": Trainingshistorie-Schritt. Ersetzt die
    // bisherige, separate ExperienceLevel-Selbsteinschätzung im Quiz —
    // `ExperienceTrack` wird aus Verhalten/Pausenlänge hergeleitet statt
    // erfragt zu werden (siehe `ExperienceTrackResolver`).
    @State private var trainingHistoryAnswer: TrainingHistoryAnswer?
    @State private var pauseLength: PauseLength = .sixToTwelveWeeks
    @State private var priorExperienceDuration: PriorExperienceDuration = .underOneYear

    // Start-Check-Epic: optionaler "Wo stehst du heute?"-Check. `nil` =
    // weder getestet noch selbst eingeschaetzt noch bewusst uebersprungen —
    // `finishOnboarding()` schreibt nur bei einem Nicht-nil-Ergebnis in
    // `UserBodyProfile.baselineAssessment`, sonst bleibt es dort ebenfalls
    // `nil` (identisch zum Bestandsnutzer-Zustand, siehe Epic: "Alte Nutzer:
    // keine Baseline = unknown").
    @State private var baselineAssessmentResult: BaselineAssessment?
    /// Gesetzt = Start-Check offen. Der Modus reist als Sheet-Item mit, damit schon der erste Tipp ihn liest (OB-14).
    @State private var baselineCheckEntry: BaselineCheckFlowView.EntryMode?

    // Smart-Onboarding-Epic Phase 3 (PLAN_EQUIPMENT_MATCHING_AUDIT.md):
    // dreiwertige Equipment-Erfassung. Bewusst OHNE Environment-Prefill —
    // "Ort ist nicht Ausstattung" (Audit 5.1): "Gym"/"Home-Gym" duerfen nie
    // automatisch Equipment als vorhanden markieren. Kein Profil existiert
    // hier noch, daher lokaler State statt direkt `UserBodyProfile` —
    // `finishOnboarding()` uebertraegt beides auf das neu angelegte Profil.
    @State private var equipmentProfile: UserEquipmentProfile = UserEquipmentProfile()
    @State private var equipmentDrafts = LocationDrafts<(equipment: UserEquipmentProfile, confirmed: Bool)>()
    @State private var equipmentProfileConfirmedComplete: Bool = false
    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §1): steuert das optionale "Ausstattung anpassen"-Sheet im Gym-Pfad —
    /// dort gibt es KEINEN Pflichtschritt, der Editor ist nur bei Bedarf
    /// erreichbar.
    @State private var showingGymEquipmentSheet: Bool = false

    /// Rueckwaerts-Kompatibilitaets-Bruecke zur aelteren `Equipment`-Menge
    /// (DEL-170, weiterhin von `PlanMatchmaker`/`ProgramInstantiator`/
    /// `BaselineCheckFlowView` konsumiert). Liefert `[]` ("nicht gepflegt",
    /// bestehendes Verhalten) solange der Nutzer die Erfassung NICHT
    /// bestaetigt hat — sonst wuerde eine unvollstaendige Zwischenauswahl
    /// (z.B. "erst 2 von 10 Kategorien angetippt") den bestehenden
    /// Equipment-Hartfilter verfrueht scharf schalten, obwohl der Nutzer die
    /// Erfassung noch gar nicht abgeschlossen hat (Audit-Vorgabe: "kein
    /// pauschales 'Equipment passend' aus den neuen Angaben ableiten,
    /// solange Katalog-Erfassung und Planpruefung unvollstaendig sind").
    private var derivedLegacyEquipment: Set<Equipment> {
        equipmentProfileConfirmedComplete ? equipmentProfile.legacyEquipmentPreferences : []
    }

    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §1/§4): EINE Berechnung des effektiven Planungskontexts — Vorschau
    /// (`previewingTemplate`-Sheet) UND `finishOnboarding()` verwenden
    /// exakt diesen, nie das rohe `equipmentProfile` direkt, sobald der Ort
    /// Gym ist und keine individuelle Erfassung abgeschlossen wurde.
    private var equipmentPlanningContext: EquipmentPlanningContext {
        EquipmentPlanningResolver.resolve(
            environment: environment, individualProfile: individualEquipmentProfile,
            confirmedComplete: equipmentProfileConfirmedComplete
        )
    }

    /// Im Gym gibt es im Onboarding keine verpflichtende Erfassung: solange sie nicht ueber das optionale Sheet
    /// abgeschlossen ist, gilt die Standardannahme. Was aus einem ohne "Fertig" geschlossenen Sheet stehen blieb, ist
    /// KEIN Ausschluss fuer das Gym - der Resolver gibt ausdruecklich als nicht vorhanden gemeldete Geraete Vorrang vor
    /// der Annahme.
    private var individualEquipmentProfile: UserEquipmentProfile {
        environment == .gym && !equipmentProfileConfirmedComplete ? UserEquipmentProfile() : equipmentProfile
    }

    @State private var enableWaterReminder: Bool = false
    @State private var enableMeasurementReminder: Bool = false
    @State private var selectedTemplate: ProgramTemplate?

    /// Smart-Onboarding-Epic Phase 5.4 (PLAN_SUBSTITUTION_ENGINE.md Abschnitt
    /// 4): die exakte, in der Vorschau gezeigte Auswahl (Basis/Variante,
    /// ggf. mit Substitutionen) — `finishOnboarding()` instanziiert GENAU
    /// das hier, nie eine neu abgeleitete Variante. Ausnahme: ein spaeterer
    /// Start-Check verwirft sie (`applyStartCheck`).
    @State private var resolvedPlanSelection: ResolvedPlanSelection?

    /// Tap auf einen Template-Row oeffnet eine Detail-Vorschau in
    /// einem Sheet. Erst der "Diesen Plan waehlen"-Button im Detail finalisiert
    /// die Auswahl (`selectedTemplate = ...` + Onboarding-Finish).
    @State private var previewingTemplate: ProgramTemplate?

    // Dritte Alternative
    // neben Template-Liste und Quiz. `PlanBuilderView(onGenerated:)`
    // liefert Input + Ergebnis nur zurueck, statt selbst zu instanziieren
    // (siehe dortige Typ-Doku) - `finishOnboarding()` baut den Plan dann
    // ZUSAMMEN mit dem UserBodyProfile, exakt wie beim Template-Pfad.
    // `selectedTemplate` und dieses Paar schliessen sich gegenseitig aus
    // (siehe `clearCustomPlan()`/`clearSelectedTemplate()`).
    @State private var planBuilderEntry: PlanBuilderEntry?
    @State private var customPlanInput: PlanGeneratorInput?
    @State private var customPlanResult: PlanGenerator.Result?
    /// Dasselbe Paar, wie der Baukasten es geliefert hat: jeder Start-Check rechnet von hier aus neu (OB-16).
    @State private var builtCustomPlan: (input: PlanGeneratorInput, result: PlanGenerator.Result)?
    @State private var customPlanEnduranceModality: EnduranceModality?
    @State private var enduranceModality: EnduranceModality?

    /// P0 Onboarding-Planempfehlung: bewusstes "Ohne Plan starten". "Fertig" uebernimmt dann KEINE Empfehlung (weder
    /// Vorlage noch eigenen Plan); jede spaetere Auswahl (Vorlage, Builder) hebt es wieder auf.
    @State private var planSkipped: Bool = false
    /// Die uebrigen Vorlagen sind eingeklappt; zugeklappt nennt der Titel die gewaehlte Vorlage.
    @State private var showingOtherPlans: Bool = false
    /// Womit der Builder oeffnet: beim Ziel-Schritt oder direkt im Ergebnis (der empfohlene eigene Plan zum
    /// Ansehen/Anpassen). Ein Sheet-Item statt zweier Flags, damit schon der erste Tipp richtig oeffnet (OB-14).
    private enum PlanBuilderEntry: Identifiable {
        case fromStart
        case atResult

        var id: Self { self }
    }
    /// Evidenzbasierte Trainingsplanung (`WeeklyLoadPolicy`): freie Tage sind keine harten Einheiten. Hat der Nutzer mehr
    /// Tage gewaehlt, als die Empfehlung harte Einheiten vorsieht, erklaert die Karte das und er bestaetigt: Empfehlung oder
    /// (falls erlaubt) die Hoechstzahl. `nil` = noch nicht entschieden - "Fertig" bleibt dann gesperrt.
    @State private var frequencyChoice: FrequencyChoice?
    private enum FrequencyChoice { case recommended, maximum }

    @State private var dayPickerTemplate: ProgramTemplate?

    /// Vom User gewaehlte Wochentage (Apple-Calendar-Index, Mo-first).
    /// Leeres Array = Caller hat noch keine Auswahl getroffen — Instantiator
    /// fallback'd auf seine Defaults (siehe `ProgramInstantiator.defaultWeekdays`).
    @State private var selectedWeekdays: [Int] = []

    // Backup-Import direkt aus dem Onboarding. Bestehende Deltiq-
    // Nutzer (neues Gerät / Neuinstallation) sollen ihr ZIP einspielen
    // können, ohne das komplette Onboarding manuell durchzuklicken. Nach
    // erfolgreichem Import (mit Profil) wechselt RootView automatisch zur
    // MainTabView, weil die @Query<UserBodyProfile> dann nicht mehr leer ist.
    @State private var showingBackupImporter = false
    @State private var backupImportError: String?
    @State private var backupImportRunning = false

    /// Settings-Epic Phase 4 (docs/SETTINGS_UX_AUDIT.md, Befund REM-02):
    /// uebernimmt bereits gespeicherte Praeferenzen, statt sie zu
    /// ueberschreiben. Bei einem ERZWUNGENEN Re-Onboarding (z.B. nach "App
    /// zuruecksetzen", das diese Keys bewusst NICHT loescht) schriebe
    /// `finishOnboarding()` weiter unten sonst einen Vorgabewert darueber —
    /// genau der Bruch, den die Reset-Zusage ausschliesst. Bei einem GENUINEN
    /// Erst-Onboarding ist nichts an (Review OB-02).
    public init() {
        let existingReminderPreferences = ReminderPreferences.loadForOnboarding()
        _enableWaterReminder = State(initialValue: existingReminderPreferences.waterEnabled)
        _enableMeasurementReminder = State(initialValue: existingReminderPreferences.measurementEnabled)
        if let draft = OnboardingDraft.load() {
            restore(draft)
        }
    }

    /// Antworten eines abgebrochenen Onboardings (OB-18).
    private mutating func restore(_ draft: OnboardingDraft) {
        // Ohne die Angaben des ersten Schritts beginnt es wieder dort.
        let firstStepAnswered = draft.birthDate != nil && draft.heightCm != nil && draft.currentWeightKg != nil
        _step = State(initialValue: firstStepAnswered ? Step(rawValue: draft.step) ?? .personalInfo : .personalInfo)
        _profileSex = State(initialValue: draft.profileSex)
        if let birthDate = draft.birthDate {
            _birthDate = State(initialValue: birthDate)
            _birthDateWasEdited = State(initialValue: true)
        }
        _heightCm = State(initialValue: draft.heightCm)
        _firstName = State(initialValue: draft.firstName)
        _currentWeightKg = State(initialValue: draft.currentWeightKg)
        _goalWeightKg = State(initialValue: draft.goalWeightKg)
        _environment = State(initialValue: draft.environment)
        _trainingGoal = State(initialValue: draft.trainingGoal)
        _coachingTone = State(initialValue: draft.coachingTone)
        _trainingFocus = State(initialValue: draft.trainingFocus)
        _weeklyGoal = State(initialValue: draft.weeklyGoal)
        _enduranceModality = State(initialValue: draft.enduranceModality)
        _trainingHistoryAnswer = State(initialValue: draft.trainingHistoryAnswer)
        _pauseLength = State(initialValue: draft.pauseLength)
        _priorExperienceDuration = State(initialValue: draft.priorExperienceDuration)
        _baselineAssessmentResult = State(initialValue: draft.baselineAssessment)
        _equipmentProfile = State(initialValue: draft.equipmentProfile)
        _equipmentProfileConfirmedComplete = State(initialValue: draft.equipmentConfirmed)
        _planSkipped = State(initialValue: draft.planSkipped)
    }

    private var currentDraft: OnboardingDraft {
        OnboardingDraft(
            step: step.rawValue, profileSex: profileSex, birthDate: birthDateWasEdited ? birthDate : nil,
            heightCm: heightCm, firstName: firstName, currentWeightKg: currentWeightKg, goalWeightKg: goalWeightKg,
            environment: environment, trainingGoal: trainingGoal, coachingTone: coachingTone,
            trainingFocus: trainingFocus, weeklyGoal: weeklyGoal, enduranceModality: enduranceModality,
            trainingHistoryAnswer: trainingHistoryAnswer, pauseLength: pauseLength,
            priorExperienceDuration: priorExperienceDuration, baselineAssessment: baselineAssessmentResult,
            equipmentProfile: equipmentProfile, equipmentConfirmed: equipmentProfileConfirmedComplete,
            planSkipped: planSkipped
        )
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                progressIndicator
                    .padding(.horizontal)
                    .padding(.vertical, 12)

                Divider()

                Group {
                    switch step {
                    case .personalInfo:         personalInfoStep
                    case .coachingStyle:        coachingStyleStep
                    case .enduranceModality:    enduranceModalityStep
                    case .trainingHistory:      trainingHistoryStep
                    case .equipmentPreferences: equipmentPreferencesStep
                    case .preferencesAndPlan:   preferencesAndPlanStep
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.25), value: step)

                Divider()

                if profileSaveFailed {
                    Text("day.editor.save.failed", bundle: .module)
                        .font(.footnote)
                        .foregroundStyle(Color.Deltiq.error)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding([.horizontal, .top])
                }

                stepNavigationBar
                    .padding(.horizontal)
                    .padding(.vertical, 12)
            }
            .navigationTitle(Text("onboarding.title", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.large)
            #endif
            .keyboardDismissToolbar()
            // Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_
            // ONBOARDING.md §1, Abschnitt 4): jeder Ort hat eigene Angaben
            // (`LocationDrafts`) - Home-Gym startet ohne Kreuze statt mit der
            // Studio-Vorbelegung, beim Zurueckwechseln steht der alte Stand
            // samt Bestaetigung wieder da. Eine Bestaetigung gilt nie fuer
            // einen anderen Ort.
            .onChange(of: environment) { oldValue, newValue in
                let next = equipmentDrafts.switchLocation(
                    from: oldValue, to: newValue,
                    current: (equipmentProfile, equipmentProfileConfirmedComplete),
                    start: (UserEquipmentProfile(), false)
                )
                equipmentProfile = next.equipment
                equipmentProfileConfirmedComplete = next.confirmed
            }
            // Eine andere Tagezahl oder ein anderer Verlauf ist eine neue Abweichung - die Bestaetigung gilt nicht weiter.
            .onChange(of: weeklyGoal) { _, _ in
                frequencyChoice = nil
            }
            .onChange(of: resolvedExperienceTrack) { _, _ in
                frequencyChoice = nil
            }
            .sheet(item: $previewingTemplate) { template in
                NavigationStack {
                    TemplatePreviewView(
                        template: template,
                        adoptButtonTitle: String(localized: "onboarding.plan.adoptButton", bundle: .module),
                        userEquipmentProfile: equipmentPlanningContext.effectiveProfile,
                        goal: trainingGoal,
                        experienceTrack: resolvedExperienceTrack,
                        firstWeekIntensity: onboardingFirstWeekIntensity,
                        isEquipmentAssumption: equipmentPlanningContext.isAssumption,
                        baselineBands: baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) },
                        trainingFocus: trainingFocus
                    ) { selection in
                        // Adopt finalisiert die Plan-Wahl noch nicht
                        // direkt — stattdessen oeffnet sich der DayPicker,
                        // damit der User die Trainings-Wochentage festlegt.
                        selectedTemplate = template
                        resolvedPlanSelection = selection
                        planSkipped = false
                        previewingTemplate = nil
                        dayPickerTemplate = template
                        clearCustomPlan()
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button {
                                previewingTemplate = nil
                            } label: {
                                DeltiqCloseLabel()
                            }
                        }
                    }
                }
            }
            // DayPickerSheet — nach Plan-Wahl muss der User exakt
            // `template.daysPerWeek` Wochentage ankreuzen. Submit ruft direkt
            // `finishOnboarding()` mit den gewaehlten Weekdays auf.
            .sheet(item: $dayPickerTemplate) { template in
                DayPickerSheet(
                    requiredDayCount: template.daysPerWeek,
                    planName: template.displayName,
                    initialSelection: ProgramInstantiator.defaultWeekdays(for: template.daysPerWeek),
                    onConfirm: { weekdays in
                        selectedWeekdays = weekdays
                        dayPickerTemplate = nil
                        finishOnboarding()
                    },
                    onCancel: {
                        dayPickerTemplate = nil
                    }
                )
            }
            // Dritte
            // Alternative zu Template-Liste/Quiz. `onGenerated` liefert
            // Input+Result nur zurueck (siehe Typ-Doku in PlanBuilderView) —
            // finishOnboarding() instanziiert den Plan zusammen mit dem
            // UserBodyProfile, kein DayPicker noetig (Step 2 des Builders
            // deckt Wochentage/Equipment bereits ab).
            // `heightCm`/`currentWeightKg` sind an dieser Stelle immer
            // gesetzt, da der Builder nur vom letzten Schritt
            // (`.preferencesAndPlan`) aus erreichbar ist, dessen Vorschritt
            // (`.personalInfo`) `canAdvance` bereits erzwungen hat.
            .sheet(item: $planBuilderEntry) { entry in
                // `onGenerated` liefert
                // `PlanBuilderHandoffOutcome` zurueck (siehe PlanBuilderView-Typ-Doku). Reines
                // `@State`-Zwischenspeichern kann strukturell nicht fehlschlagen - immer `.success`.
                //
                // P0-Audit (neue Spezifikation, Dok02 §1 "kein eigener
                // Onboarding-Generator, keine doppelte Abfrage"): `selections`
                // bleibt leer (Onboarding fragt keine Trainingsarten/Tage/
                // Dauer ab - das bleibt Schritt 1 des Builders vorbehalten),
                // aber `equipmentPreferences` wird aus den bereits erfassten
                // Onboarding-Antworten vorbefuellt, damit Schritt 2 des
                // eingebetteten Builders die Ausstattung nicht ein zweites
                // Mal von Null abfragt.
                //
                // Geraete-Abnahme (A01, docs/DELTIQ_DEVICE_ACCEPTANCE.md):
                // dieselbe Vorbefuellung fehlte bisher fuer `trainingGoal`
                // (Coaching-Step) und `weeklyGoal` ("wie oft pro Woche") -
                // der Builder fragte Ziel UND Tage nochmal komplett von Null
                // ab, obwohl beide Antworten hier bereits vorliegen.
                // Phase 4: Vorbelegung aus dem EFFEKTIVEN Planungskontext
                // (`builderEquipmentPreferences`), nicht aus `derivedLegacyEquipment` -
                // das ist bis zur Bestaetigung leer und machte aus dem Builder fuer
                // einen unbestaetigten Gym-Nutzer einen Koerpergewichtsplan.
                PlanBuilderView(initialInput: PlanGeneratorInput(
                    selections: [],
                    equipmentPreferences: equipmentPlanningContext.builderEquipmentPreferences,
                    usesFixedWeekdays: false
                ), preseededEnduranceModality: enduranceModality,
                preseededGoal: trainingGoal,
                preseededDaysPerWeek: weeklyGoal,
                preseededBaselineBands: baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) },
                preseededBaselineSafetyStatus: baselineAssessmentResult?.safetyStatus,
                preseededExperience: (resolvedExperienceTrack ?? .experienced).asExperienceLevel.asDifficultyLevel,
                preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile,
                preseededExperienceTrack: resolvedExperienceTrack,
                preseededFirstWeekIntensity: onboardingFirstWeekIntensity,
                preseededUseMaximumTrainingDays: frequencyChoice == .maximum,
                startAtResult: entry == .atResult,
                onGenerated: { input, result in
                    builtCustomPlan = (input, result)
                    customPlanInput = input
                    customPlanResult = result
                    planSkipped = false
                    clearSelectedTemplate()
                    return .success
                }, onEnduranceModalityChosen: { modality in
                    customPlanEnduranceModality = modality
                })
            }
            // Start-Check-Epic: Sheet fuer den optionalen "Wo stehst du
            // heute?"-Check. `onFinish(nil)` (Abbruch/Sheet weggewischt)
            // laesst ein vorhandenes `baselineAssessmentResult` bewusst
            // unangetastet statt es zu loeschen.
            .sheet(item: $baselineCheckEntry) { entryMode in
                BaselineCheckFlowView(
                    entryMode: entryMode,
                    goal: trainingGoal,
                    // Audit B6: effektiver Planungskontext statt der bis zur Bestaetigung leeren
                    // Legacy-Projektion - sonst fragte der Pull-Pfad ein Gym nach der Klimmzugstange.
                    equipmentPreferences: equipmentPlanningContext.builderEquipmentPreferences
                ) { result in
                    if let result {
                        applyStartCheck(result)
                    }
                }
            }
        }
        .onChange(of: profileSex) { trainingFocus = TrainingFocus.suggested(for: profileSex) }
        .onChange(of: currentDraft) { _, draft in draft.save() }
    }

    // MARK: - Progress indicator

    /// `.enduranceModality` zaehlt nur mit, wenn er fuer das aktuelle
    /// Ziel ueberhaupt erreichbar ist (siehe `goToNextStep`/`goToPreviousStep`)
    /// - sonst zeigte der Balken ein Segment fuer einen Schritt, den der
    /// User nie betreten wird.
    private var visibleSteps: [Step] {
        Step.allCases.filter { $0 != .enduranceModality || needsEnduranceModalityStep }
    }

    private var progressIndicator: some View {
        HStack(spacing: 8) {
            ForEach(visibleSteps, id: \.self) { s in
                Capsule()
                    .fill(s.rawValue <= step.rawValue ? Color.deltiqOrange : Color.secondary.opacity(0.2))
                    .frame(height: 4)
            }
        }
    }

    @ViewBuilder
    private var backupImportEntry: some View {
        VStack(spacing: 10) {
            Divider()
            Text("onboarding.import.prompt", bundle: .module)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            if backupImportRunning {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("onboarding.import.running", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    showingBackupImporter = true
                } label: {
                    Label {
                        Text("onboarding.import.button", bundle: .module)
                    } icon: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .font(.callout.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(Color.deltiqOrangeText)
            }

            if let backupImportError {
                Text(backupImportError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
        #if os(iOS)
        .fileImporter(
            isPresented: $showingBackupImporter,
            allowedContentTypes: [UTType.zip],
            allowsMultipleSelection: false
        ) { result in
            handleBackupImport(result)
        }
        #endif
    }

    /// Liest das gewählte ZIP, kopiert es Security-Scope-sicher in
    /// Caches und ruft den DataImportService im Append-Modus. Während des
    /// Onboardings ist die DB leer → alle Datensätze kommen frisch rein,
    /// kein Replace nötig. Nach erfolgreichem Profil-Import swappt RootView.
    private func handleBackupImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            backupImportError = error.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let didStart = url.startAccessingSecurityScopedResource()
            defer { if didStart { url.stopAccessingSecurityScopedResource() } }
            do {
                let zipData = try Data(contentsOf: url)
                backupImportError = nil
                backupImportRunning = true
                let ctx = modelContext
                Task {
                    do {
                        // Library muss vor dem Import geseedet sein, damit
                        // FK-/Snapshot-Lookups greifen — RootView seedet beim
                        // Launch, hier defensiv nochmal anstoßen.
                        LibrarySeeder.seedIfNeeded(in: ctx)
                        // Der
                        // Service ist jetzt `async` — Entpacken/Parsen laeuft
                        // off-Main, die SwiftData-Schreibphase bleibt
                        // `@MainActor`.
                        let importResult = try await DataImportService.performImport(
                            zipData: zipData,
                            context: ctx,
                            strategy: .appendOnly
                        )
                        // Nachgetragene Laeufe aus einer Sicherung vor dem Dauer-Fix
                        // (1-2 Min statt der eingetragenen Laufzeit) nachziehen.
                        SessionDurationRepair.repairAfterImport(in: ctx)
                        // Kein expliziter Navigations-Schritt nötig:
                        // RootView.@Query<UserBodyProfile> ist nach dem
                        // Profil-Insert nicht mehr leer → MainTabView.
                        await MainActor.run { backupImportRunning = false }

                        // Die importierten Erinnerungs-Schalter (settings.csv)
                        // wirksam machen: wie am Ende des normalen Onboardings
                        // erst die Berechtigung klaeren, dann planen. Auf einem
                        // frisch installierten Geraet existieren die geplanten
                        // Benachrichtigungen des alten nicht mehr. Nur wenn das
                        // Backup ein Profil mitgebracht hat - sonst bleibt der
                        // Nutzer im Onboarding, und `finishOnboarding` plant
                        // nach seiner eigenen Auswahl (ein Berechtigungsdialog
                        // mitten in Schritt 1 waere dort fehl am Platz).
                        guard (importResult.imported["profile.csv"] ?? 0) > 0 else { return }
                        OnboardingDraft.clear()
                        let reminders = ReminderPreferences.settleForOnboarding()
                        if reminders.waterEnabled || reminders.measurementEnabled {
                            await prNotifications.requestAuthorization()
                        }
                        await ReminderPreferencesApplier.applyStoredSchedules()
                    } catch {
                        await MainActor.run {
                            backupImportRunning = false
                            backupImportError = error.localizedImportMessage
                        }
                    }
                }
            } catch {
                backupImportError = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var healthKitActionRow: some View {
        switch healthKit.authorizationStatus {
        case .sharingAuthorized:
            VStack(alignment: .leading, spacing: 12) {
                Label {
                    Text("onboarding.health.connected", bundle: .module)
                } icon: {
                    Image(systemName: "heart.fill")
                }
                    .font(.headline)
                    .foregroundStyle(.pink)

                if healthKitDataLoaded {
                    healthKitPulledNote
                } else {
                    healthKitPullButton
                }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pink.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 12))

        case .notDetermined:
            Button {
                Task {
                    await healthKit.requestAuthorization()
                    await pullHealthKitSnapshot()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "heart.fill")
                    Text("onboarding.health.title", bundle: .module)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.deltiqProminent)
            .controlSize(.large)

        case .sharingDenied:
            // Der Status meldet nur, ob das Gewicht geschrieben werden darf; lesen kann trotzdem erlaubt sein
            // (Review OB-03). "Verweigert" steht deshalb erst da, wenn auch nichts ankam.
            if healthKitSnapshotWasEmpty {
                Label {
                    Text("onboarding.health.denied", bundle: .module)
                } icon: {
                    Image(systemName: "heart.slash")
                }
                    .font(.callout)
                    .foregroundStyle(Color.deltiqOrangeText)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else if healthKitDataLoaded {
                healthKitPulledNote
            } else {
                healthKitPullButton
            }

        case .unavailable:
            EmptyView()
        }
    }

    private var healthKitPulledNote: some View {
        Text("onboarding.health.pulled", bundle: .module)
            .font(.callout)
            .foregroundStyle(.secondary)
    }

    private var healthKitPullButton: some View {
        Button {
            Task { await pullHealthKitSnapshot() }
        } label: {
            if healthKitFetchInProgress {
                HStack { ProgressView(); Text("onboarding.health.loading", bundle: .module) }
            } else {
                Label {
                    Text("onboarding.health.pull", bundle: .module)
                } icon: {
                    Image(systemName: "arrow.down.circle")
                }
            }
        }
        .buttonStyle(.deltiqProminent)
        .disabled(healthKitFetchInProgress)
    }

    // MARK: - Step 2: Persönliche Daten

    @ViewBuilder
    private var personalInfoStep: some View {
        Form {
            if healthKit.isAvailable {
                Section {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.pink)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 24)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    healthKitActionRow
                } header: {
                    Text("onboarding.health.title", bundle: .module)
                }
            }

            // Vorname-Section ZUERST. Bewusst eigene Section + ganz
            // oben — der Name macht das Onboarding persoenlicher, signal-
            // isiert dem User "wir sehen dich als Person, nicht als Datenset".
            // Optional: User kann das Feld leer lassen, Dashboard faellt
            // dann auf generische Tageszeit-Begruessung zurueck.
            Section {
                TextField(
                    text: $firstName,
                    prompt: Text("onboarding.field.firstNamePlaceholder", bundle: .module)
                ) {
                    Text("onboarding.field.firstName", bundle: .module)
                }
                .textContentType(.givenName)
                #if os(iOS)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.words)
                #endif
            } header: {
                Text("onboarding.section.name", bundle: .module)
            } footer: {
                Text("onboarding.field.firstNameFooter", bundle: .module)
                    .font(.footnote)
            }

            Section {
                Picker(selection: $profileSex) {
                    ForEach([BodyFormulaProfile.male, .female], id: \.self) { sex in
                        Text(sex.localizedName).tag(sex)
                    }
                } label: {
                    Text("onboarding.field.sex", bundle: .module)
                }
                .pickerStyle(.segmented)

                DatePicker(
                    selection: $birthDate,
                    in: Self.minBirthDate ... BodyCalculations.latestBirthDate(),
                    displayedComponents: .date
                ) {
                    Text("onboarding.field.birthdate", bundle: .module)
                }
                .onChange(of: birthDate) { _, _ in
                    // Markiert das DOB als user-edited, damit ein spaeterer
                    // HealthKit-Pull NICHT mehr ueberschreibt.
                    birthDateWasEdited = true
                }
            } header: {
                Text("onboarding.section.profile", bundle: .module)
            } footer: {
                // Solange "Weiter" deshalb gesperrt ist, steht hier der Grund (OB-11).
                if !birthDateWasEdited || !BodyCalculations.meetsMinimumAge(birthDate: birthDate) {
                    Text(String(format: String(localized: "onboarding.birthdate.required", bundle: .module),
                                BodyCalculations.minimumAgeYears))
                        .font(.footnote)
                }
            }

            Section {
                decimalField(String(localized: "onboarding.field.heightCm", bundle: .module), value: $heightCm)
                decimalField(String(localized: "onboarding.field.weightCurrentKg", bundle: .module), value: $currentWeightKg, roundsToWeightPrecision: true)
            } header: {
                Text("onboarding.section.body", bundle: .module)
            } footer: {
                if let weight = currentWeightKg, weight <= 0 {
                    Text("onboarding.body.weightZero", bundle: .module)
                        .foregroundStyle(.red)
                } else if let weight = currentWeightKg, !Self.weightRange.contains(weight) {
                    Text(WeightUnit.kg.weightRangeHint)
                        .foregroundStyle(.red)
                } else if let height = heightCm, !Self.heightRange.contains(height) {
                    Text(heightRangeHint)
                        .foregroundStyle(.red)
                } else if currentWeightKg == nil {
                    Text("onboarding.body.weightRequired", bundle: .module)
                        .font(.footnote)
                } else if heightCm == nil {
                    Text(heightRangeHint)
                        .font(.footnote)
                } else {
                    Text("onboarding.body.weightInitial", bundle: .module)
                        .font(.footnote)
                }
            }

            Section {
                decimalField(String(localized: "onboarding.field.goalWeightKg", bundle: .module), value: $goalWeightKg, roundsToWeightPrecision: true)
            } header: {
                Text("onboarding.section.goals", bundle: .module)
            } footer: {
                if let goal = goalWeightKg, !Self.weightRange.contains(goal) {
                    Text(WeightUnit.kg.weightRangeHint)
                        .foregroundStyle(.red)
                }
            }

            Section {
                if backupImportRunning {
                    Label {
                        Text("onboarding.import.running", bundle: .module)
                    } icon: { ProgressView() }
                    .foregroundStyle(.secondary)
                } else {
                    Button {
                        showingBackupImporter = true
                    } label: {
                        Label {
                            Text("onboarding.import.button", bundle: .module)
                        } icon: {
                            Image(systemName: "square.and.arrow.down")
                        }
                    }
                    .tint(Color.deltiqOrangeText)
                }
                if let err = backupImportError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("onboarding.import.prompt", bundle: .module)
            }
            #if os(iOS)
            .fileImporter(
                isPresented: $showingBackupImporter,
                allowedContentTypes: [UTType.zip],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImport(result)
            }
            #endif
        }
    }

    // MARK: - Step 3: Coaching-Stil

    /// Kombinierter Coaching-Style-Step: TrainingGoal oben, CoachingTone
    /// unten. Beide nutzen die selbe SelectableCard-Komponente (siehe
    /// `coachingCard(...)`). DeltiqOrange-Akzent + Checkmark-Icon auf der
    /// selektierten Karte. Bottom-CTA "Weiter" wird via stepNavigationBar
    /// (Universal-Footer) gerendert — wir schieben hier nichts extra ein.
    @ViewBuilder
    private var coachingStyleStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("onboarding.goal.title", bundle: .module)
                            .font(.title2.weight(.bold))
                        Text("onboarding.goal.subtitle", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        strengthGoalCard
                        ForEach([TrainingGoal.hybrid, .weightLoss, .functional], id: \.self) { goal in
                            coachingCard(
                                title: String(localized: goal.localizedName),
                                description: String(localized: goal.localizedBlurb),
                                iconName: goal.symbol,
                                isSelected: trainingGoal == goal
                            ) {
                                trainingGoal = goal
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("onboarding.tone.title", bundle: .module)
                            .font(.title2.weight(.bold))
                        Text("onboarding.tone.subtitle", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(CoachingTone.allCases, id: \.self) { tone in
                            coachingCard(
                                title: String(localized: tone.localizedName),
                                description: String(localized: tone.localizedBlurb),
                                iconName: tone.symbol,
                                isSelected: coachingTone == tone
                            ) {
                                coachingTone = tone
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("onboarding.weeklyGoal.title", bundle: .module)
                            .font(.title2.weight(.bold))
                        Text("onboarding.weeklyGoal.subtitle", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Stepper(value: $weeklyGoal, in: 1...7) {
                        HStack {
                            Label {
                                Text("profile.weeklyGoal.label", bundle: .module)
                            } icon: {
                                Image(systemName: "flame")
                                    .foregroundStyle(Color.deltiqOrangeText)
                            }
                            Spacer()
                            Text("\(weeklyGoal)×")
                                .font(.body.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.clear, Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
                .frame(height: 56)
                .allowsHitTesting(false)
        }
    }

    // MARK: - P4.1: Ausdauerform + Laufcoach (nur bei Hybrid/Ausdauer-Ziel)

    /// P4.1 (Doc01 "gemeinsames Onboarding mit Hybrid-Ausdauerwahl und
    /// optionalem Laufcoach"): fragt die Ausdauerform direkt nach der
    /// Ziel-Auswahl (`coachingStyleStep`) ab - UNABHAENGIG davon, ob der
    /// User anschliessend ein Template oder den Builder waehlt. Gleiche
    /// Zeilen-Komponente (`coachingCard`) wie die Ziel-/Tone-Auswahl
    /// oberhalb, fuer visuelle Konsistenz innerhalb des Onboardings - KEIN
    /// Duplikat von `PlanBuilderView.enduranceModalitySubflow` (andere
    /// Zeilen-Optik dort), aber dieselben xcstrings-Schluessel fuer die
    /// Laufcoach-Unterfrage (eine Frage, ein Wortlaut, zwei Bildschirme).
    @ViewBuilder
    private var enduranceModalityStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("onboarding.enduranceModality.title", bundle: .module)
                            .font(.title2.weight(.bold))
                        Text("onboarding.enduranceModality.subtitle", bundle: .module)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        ForEach(EnduranceModality.allCases, id: \.self) { modality in
                            coachingCard(
                                title: String(localized: modality.localizedName),
                                description: String(localized: modality.localizedBlurb),
                                iconName: modality.symbol,
                                isSelected: enduranceModality == modality
                            ) {
                                enduranceModality = modality
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    // MARK: - Trainingshistorie (Fix "doppeltes Onboarding")

    /// Ersetzt die fruehere separate ExperienceLevel-Selbsteinschaetzung im
    /// entfernten Quiz: statt "wie erfahren bist du" (Technik-Selbstauskunft)
    /// fragt dieser Schritt nach Verhalten/Pausenlaenge — genau die Achse,
    /// die `ExperienceTrackResolver` in `ExperienceTrack` (starter/returner/
    /// experienced) uebersetzt. Diese Antwort speist sowohl den Coaching-
    /// Track (`UserBodyProfile.experienceTrack`) als auch, ueber
    /// `asExperienceLevel`, den Plan-Matching-Score — keine zweite, separate
    /// Erfahrungs-Frage mehr noetig.
    @ViewBuilder
    private var trainingHistoryStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("onboarding.history.title", bundle: .module)
                        .font(.title2.weight(.bold))
                    Text("onboarding.history.subtitle", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                VStack(spacing: 10) {
                    ForEach(TrainingHistoryAnswer.allCases, id: \.self) { answer in
                        coachingCard(
                            title: String(localized: answer.localizedName),
                            description: String(localized: answer.localizedBlurb),
                            iconName: answer.symbol,
                            isSelected: trainingHistoryAnswer == answer
                        ) {
                            trainingHistoryAnswer = answer
                        }
                    }
                }

                // Folgefrage A: nur bei "lange Pause" — kalibriert spaeter
                // die Wiedereinstiegs-Rampe (nicht Teil dieser Phase).
                if trainingHistoryAnswer == .longBreakAfterTraining {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("onboarding.history.pauseLength.title", bundle: .module)
                            .font(.headline)
                        Picker(selection: $pauseLength) {
                            ForEach(PauseLength.allCases, id: \.self) { length in
                                Text(length.localizedName).tag(length)
                            }
                        } label: {
                            EmptyView()
                        }
                        .pickerStyle(.segmented)
                    }
                }

                // Folgefrage B: nur bei "unregelmaessig" — unterscheidet
                // "noch keine 3 Monate am Stueck geschafft" (eher Starter)
                // von "jahrelange Erfahrung, nur gerade unregelmaessig".
                if trainingHistoryAnswer == .trainingIrregularly {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("onboarding.history.priorExperience.title", bundle: .module)
                            .font(.headline)
                        Picker(selection: $priorExperienceDuration) {
                            ForEach(PriorExperienceDuration.allCases, id: \.self) { duration in
                                Text(duration.localizedName).tag(duration)
                            }
                        } label: {
                            EmptyView()
                        }
                        .pickerStyle(.segmented)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    /// Hergeleiteter Coaching-Track aus der Trainingshistorie-Antwort. `nil`
    /// nur, solange der User die Hauptfrage noch nicht beantwortet hat
    /// (`canAdvance` blockt den Schritt dafuer) — ab dem Plan-Schritt also
    /// praktisch immer gesetzt.
    private var resolvedExperienceTrack: ExperienceTrack? {
        guard let trainingHistoryAnswer else { return nil }
        return ExperienceTrackResolver.track(for: trainingHistoryAnswer, priorExperience: priorExperienceDuration)
    }

    /// #318 Punkt 9: "Wie anstrengend darf die erste Woche sein?" aus dem Start-Check - `nil`, solange der Check nicht
    /// gemacht wurde. `.veryEasy` dosiert den Plan, der aus diesem Onboarding entsteht, wie einen Wiedereinsteiger-Plan
    /// (`ReturnerDosing.applies`); nur hier und nie aus dem Profil, weil der Wunsch zu GENAU diesem Plan gehoert.
    private var onboardingFirstWeekIntensity: FirstWeekIntensity? {
        baselineAssessmentResult?.desiredFirstWeekIntensity
    }

    // MARK: - Step 4: Equipment-Erfassung (Smart-Onboarding-Epic Phase 3/6)

    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §1): der Inhalt dieses Schritts haengt jetzt vom gewaehlten
    /// Trainingsort ab — Gym bekommt KEINEN Pflichtschritt mehr (nur einen
    /// Hinweis + optionales Sheet), Home-Gym den vollen Editor, Kein
    /// Equipment eine kurze Frage. "Ort ist nicht Ausstattung" bleibt in
    /// allen drei Faellen gueltig: kein Pfad leitet aus dem Ort allein eine
    /// BESTAETIGTE Verfuegbarkeit her.
    @ViewBuilder
    private var equipmentPreferencesStep: some View {
        switch environment {
        case .gym:         gymEquipmentStep
        case .homeGym:      homeGymEquipmentStep
        case .noEquipment: noEquipmentQuickStep
        }
    }

    private var environmentPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            environmentPickerRow
            // Nicht bindend: Hybrid-Plaene laufen auf jedem Ort, und er laesst sich in den Einstellungen aendern.
            VStack(alignment: .leading, spacing: 4) {
                Text("onboarding.environment.footnote1", bundle: .module)
                if needsEnduranceModalityStep {
                    Text("onboarding.environment.footnote2", bundle: .module)
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Ab den Bedienungshilfe-Schriftgroessen steht das Menue unter der Bezeichnung (wie bei `templateRow`), sonst
    /// wird die Zeile gekappt.
    @ViewBuilder
    private var environmentPickerRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                environmentPickerLabel
                environmentPickerMenu
            }
        } else {
            HStack(spacing: 12) {
                environmentPickerLabel
                Spacer(minLength: 12)
                environmentPickerMenu
            }
        }
    }

    private var environmentPickerLabel: some View {
        Text("onboarding.field.environment", bundle: .module)
            .font(.body.weight(.semibold))
            .accessibilityHidden(true)
    }

    private var environmentPickerMenu: some View {
        Picker(selection: $environment) {
            ForEach(EnvironmentType.allCases, id: \.self) { env in
                Text(env.localizedName).tag(env)
            }
        } label: {
            Text("onboarding.field.environment", bundle: .module)
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    /// Kein Pflichtschritt: Hinweis auf die Standard-Gym-Planungsannahme
    /// (`EquipmentPlanningResolver`, PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §2/§4) + optionales Sheet mit dem vollen Editor. NIE "Equipment
    /// bestätigt" zeigen, solange `equipmentProfileConfirmedComplete ==
    /// false` — das waere eine vom Ort hergeleitete, nicht vom User
    /// bestaetigte Aussage.
    @ViewBuilder
    private var gymEquipmentStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                environmentPickerCard

                VStack(alignment: .leading, spacing: 6) {
                    Text("onboarding.equipment.gym.title", bundle: .module)
                        .font(.title2.weight(.bold))
                    Text("onboarding.equipment.gym.subtitle", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if equipmentProfileConfirmedComplete {
                    gymEquipmentConfirmedCard
                } else {
                    Button {
                        equipmentProfile = equipmentProfile.seededForGymEditor()
                        showingGymEquipmentSheet = true
                    } label: {
                        Label {
                            Text("onboarding.equipment.gym.adjustButton", bundle: .module)
                        } icon: {
                            Image(systemName: "slider.horizontal.3")
                        }
                    }
                    .buttonStyle(.bordered)
                }

                Text("onboarding.equipment.gym.footer", bundle: .module)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding()
        }
        .sheet(isPresented: $showingGymEquipmentSheet) {
            gymEquipmentSheet
        }
    }

    /// Nach einer abgeschlossenen individuellen Erfassung (via Sheet) —
    /// identischer Stil zur bestehenden `baselineCapturedSummary` (Start-
    /// Check-Epic), damit "erfasst/bestaetigt"-Karten app-weit gleich aussehen.
    private var gymEquipmentConfirmedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("onboarding.equipment.gym.confirmedTitle", bundle: .module)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .font(.headline)
            .foregroundStyle(.green)

            Button {
                showingGymEquipmentSheet = true
            } label: {
                Text("onboarding.equipment.gym.editButton", bundle: .module)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var gymEquipmentSheet: some View {
        NavigationStack {
            ScrollView {
                EquipmentProfileEditor(equipmentProfile: $equipmentProfile)
                    .padding()
            }
            .navigationTitle(String(localized: "onboarding.equipment.gym.sheetTitle", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        showingGymEquipmentSheet = false
                    } label: {
                        DeltiqCloseLabel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.done", bundle: .module)) {
                        confirmEquipmentStepIfNeeded()
                        showingGymEquipmentSheet = false
                    }
                }
            }
        }
    }

    /// Unveraendertes Phase-3-Verhalten: voller Editor, "Später
    /// einrichten"-Link laesst alles `.unknown`. Die "vollstaendige
    /// Bestaetigung" (nicht ausgewaehlte Items werden zu `.unavailable`)
    /// passiert NICHT hier, sondern wenn der User unten auf "Weiter" tippt
    /// (`handlePrimaryAction`).
    @ViewBuilder
    private var homeGymEquipmentStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                environmentPickerCard

                VStack(alignment: .leading, spacing: 6) {
                    Text("onboarding.equipment.title", bundle: .module)
                        .font(.title2.weight(.bold))
                    Text("onboarding.equipment.subtitle", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                EquipmentProfileEditor(equipmentProfile: $equipmentProfile)

                Text("onboarding.equipment.footer", bundle: .module)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)

                laterLinkButton
            }
            .padding()
        }
    }

    /// Smart-Onboarding-Epic Phase 6 §1: kurze Frage statt des vollen
    /// Editors — "Nein, nur Körpergewicht" bleibt Teil der Dateneingabe
    /// (`NoEquipmentQuickEquipmentPicker`), "Später entscheiden" bleibt eine
    /// Navigations-Entscheidung dieses Schritts (identisches Prinzip wie
    /// beim Home-Gym-Editor).
    @ViewBuilder
    private var noEquipmentQuickStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                environmentPickerCard

                VStack(alignment: .leading, spacing: 6) {
                    Text("onboarding.equipment.noEquipment.title", bundle: .module)
                        .font(.title2.weight(.bold))
                    Text("onboarding.equipment.noEquipment.subtitle", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                NoEquipmentQuickEquipmentPicker(equipmentProfile: $equipmentProfile)

                Text("onboarding.equipment.footer", bundle: .module)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)

                laterLinkButton
            }
            .padding()
        }
    }

    /// "Später einrichten"/"Später entscheiden" — identisch fuer Home-Gym
    /// und Kein-Equipment, ruft `goToNextStep()` bewusst DIREKT auf (siehe
    /// `confirmEquipmentStepIfNeeded` Dokumentation), damit die Erfassung
    /// wirklich `.unknown` bleibt statt stillschweigend bestaetigt zu werden.
    private var laterLinkButton: some View {
        Button {
            goToNextStep()
        } label: {
            Text("onboarding.equipment.laterLink", bundle: .module)
                .font(.callout.weight(.medium))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    /// Die "vollstaendige Bestaetigung" fuer
    /// den regulaeren "Weiter"-Pfad (siehe `handlePrimaryAction`) — alles,
    /// was der Nutzer nicht aktiv ausgewaehlt hat, wird jetzt explizit
    /// `.unavailable`. Der separate "Später einrichten"-Link im Step oben
    /// ruft das bewusst NICHT auf (`goToNextStep()` direkt), damit dort
    /// wirklich alles `.unknown` bleibt.
    private func confirmEquipmentStepIfNeeded() {
        equipmentProfile.confirmRemainingAsUnavailable()
        equipmentProfileConfirmedComplete = true
    }


    // MARK: - Start-Check (Optionaler "Wo stehst du heute?"-Check)

    /// Platzierung laut Epic: nach Trainingshistorie/Equipment, vor
    /// Zeitbudget/Plan-Ergebnis. Starter/Wiedereinsteiger sehen den vollen,
    /// gleichwertigen 3-Wege-Einstieg ("Kurz testen" / "Selbst einschaetzen" /
    /// "Spaeter entscheiden" — UX-Fix "Einladung statt Pruefung", keiner der
    /// drei Wege optisch hervorgehoben), Erfahrene nur einen kompakten
    /// optionalen Link OHNE gefuehrten
    /// Test-Track (Epic: Erfahrene bekommen keinen Test-Track vorgesetzt) —
    /// der Link oeffnet `BaselineCheckFlowView` direkt mit
    /// `entryMode: .selfAssessment`, derselben Weiche wie der "Selbst
    /// einschaetzen"-Pfad der Starter/Wiedereinsteiger. Nie ein Gate:
    /// `canAdvance` ist fuer diesen Schritt immer `true`.
    @ViewBuilder
    private var baselineCheckStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("baseline.step.title", bundle: .module)
                        .font(.title2.weight(.bold))
                    Text(isFullBaselineTrack ? "baseline.step.subtitle" : "baseline.step.subtitle.compact", bundle: .module)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if let baselineAssessmentResult {
                    baselineCapturedSummary(baselineAssessmentResult)
                } else if isFullBaselineTrack {
                    VStack(spacing: 10) {
                        baselineChoiceRow(
                            icon: "figure.strengthtraining.traditional",
                            title: String(localized: "baseline.step.cta.test", bundle: .module),
                            subtitle: String(localized: "baseline.step.cta.test.subtitle", bundle: .module)
                        ) {
                            baselineCheckEntry = .guidedTest
                        }
                        baselineChoiceRow(
                            icon: "hand.point.up.left",
                            title: String(localized: "baseline.step.cta.selfAssess", bundle: .module),
                            subtitle: String(localized: "baseline.step.cta.selfAssess.subtitle", bundle: .module)
                        ) {
                            baselineCheckEntry = .selfAssessment
                        }
                        baselineChoiceRow(
                            icon: "arrow.right.circle",
                            title: String(localized: "baseline.step.cta.later", bundle: .module),
                            subtitle: String(localized: "baseline.step.cta.later.subtitle", bundle: .module)
                        ) {
                            goToNextStep()
                        }
                    }
                } else {
                    Button {
                        baselineCheckEntry = .selfAssessment
                    } label: {
                        Label {
                            Text("baseline.step.cta.compactLink", bundle: .module)
                        } icon: {
                            Image(systemName: "slider.horizontal.3")
                        }
                    }
                    .buttonStyle(.bordered)
                }

                Text("baseline.step.disclaimer", bundle: .module)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    /// Starter/Wiedereinsteiger bekommen den vollen gefuehrten Test-Track
    /// angeboten; Erfahrene nur den kompakten Link (Epic-Vorgabe). Ohne
    /// Antwort auf dem Trainingshistorie-Schritt (sollte durch `canAdvance`
    /// dort praktisch nie vorkommen) faellt dies konservativ auf den vollen
    /// Track zurueck statt Erfahrenen-Verhalten zu unterstellen.
    private var isFullBaselineTrack: Bool {
        resolvedExperienceTrack != .experienced
    }

    @ViewBuilder
    private func baselineCapturedSummary(_ result: BaselineAssessment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("baseline.step.done.title", bundle: .module)
            } icon: {
                Image(systemName: "checkmark.circle.fill")
            }
            .font(.headline)
            .foregroundStyle(.green)

            Button {
                // Wie der Link auf der Plan-Seite: die Selbsteinschaetzung.
                baselineCheckEntry = .selfAssessment
            } label: {
                Text("baseline.step.done.redo", bundle: .module)
            }
            .buttonStyle(.bordered)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Einmalige Action-Zeile im selben visuellen Stil wie `coachingCard`,
    /// aber ohne persistente Selektion — jeder Tap oeffnet direkt das Sheet
    /// bzw. springt weiter, es gibt keinen "ausgewaehlten" Zustand.
    /// UX-Fix "Einladung statt Pruefung": alle drei Einstiegswege sind
    /// gleichwertig (kein `prominent`-Flag mehr, das einen Weg optisch als
    /// Pflicht ueber die Alternativen stellen wuerde) — siehe
    /// `docs/BASELINE_CHECK_UX.md` §1.
    private func baselineChoiceRow(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon)
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var strengthGoalCard: some View {
        let isSelected = trainingGoal == .hypertrophy || trainingGoal == .strength
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if !isSelected { trainingGoal = .hypertrophy }
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "figure.strengthtraining.traditional")
                        .font(.title2)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isSelected ? Color.deltiqOrangeText : .secondary)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("planBuilder.goal.strengthHypertrophy.title", bundle: .module)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        if !isSelected {
                            Text("planBuilder.goal.strengthHypertrophy.blurb", bundle: .module)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.deltiqOrangeText)
                            .font(.title3)
                    }
                }
                .padding(14)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            if isSelected {
                Divider().padding(.horizontal, 14)
                Picker(String(localized: "planBuilder.goal.strengthFocus.label", bundle: .module), selection: Binding(
                    get: { trainingGoal == .strength ? TrainingGoal.strength : .hypertrophy },
                    set: { trainingGoal = $0 }
                )) {
                    Text("planBuilder.goal.strengthFocus.hypertrophy", bundle: .module).tag(TrainingGoal.hypertrophy)
                    Text("planBuilder.goal.strengthFocus.strength", bundle: .module).tag(TrainingGoal.strength)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(isSelected ? 0.10 : 0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isSelected ? Color.deltiqOrange : Color.secondary.opacity(0.25), lineWidth: isSelected ? 1.5 : 1))
    }

    private func coachingCard(
        title: String,
        description: String? = nil,
        iconName: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: iconName)
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isSelected ? Color.deltiqOrangeText : .secondary)
                    .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    if let description {
                        Text(description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.deltiqOrangeText)
                        .font(.title3)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.secondary.opacity(isSelected ? 0.10 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.deltiqOrange : Color.secondary.opacity(0.25),
                            lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Step 4: Präferenzen + Plan

    @ViewBuilder
    private var preferencesAndPlanStep: some View {
        Form {
            if let deviation = planRequest.frequencyDeviation, customPlanInput == nil, !planSkipped {
                frequencySection(deviation)
            }

            if let top = rankedTemplates.first {
                Section {
                    recommendedPlanCard(top)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                } header: {
                    Text("onboarding.plan.recommended", bundle: .module)
                } footer: {
                    Text("onboarding.plan.recommendedFootnote", bundle: .module)
                        .font(.footnote)
                }
            }

            switch planRecommendation {
            case .template:
                EmptyView()
            case .generated(let generated):
                generatedPlanSection(generated)
            case .conflict(let conflict):
                planConflictSection(conflict)
            }

            let otherTemplates = Array(rankedTemplates.dropFirst())
            if !otherTemplates.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showingOtherPlans) {
                        ForEach(otherTemplates) { template in
                            Button {
                                previewingTemplate = template
                            } label: {
                                templateRow(template)
                            }
                            .buttonStyle(.plain)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("onboarding.plan.alternatives", bundle: .module)
                            // Zugeklappt bleibt die Auswahl sichtbar, sonst verschwaende ihr Haken hinter dem Eintrag.
                            if !showingOtherPlans, let chosen = otherTemplates.first(where: { $0.id == selectedTemplate?.id }) {
                                Text(chosen.displayName)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            // Dritte
            // Alternative - oeffnet denselben 3-Schritte-Wizard wie der
            // Plus-Button in PlansListView (siehe PlanBuilderView.onGenerated-
            // Doku). Eigene Section statt Teil von "Empfohlen" oben, weil
            // "bauen" bewusst kein Vorschlag ist, sondern der Gegenentwurf dazu.
            Section {
                Button {
                    planBuilderEntry = .fromStart
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars")
                            .font(.title2)
                            .foregroundStyle(Color.deltiqOnOrange)
                            .frame(width: 44, height: 44)
                            .background(Color.deltiqOrange.gradient)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("onboarding.plan.builderCard.title", bundle: .module)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("onboarding.plan.builderCard.subtitle", bundle: .module)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if customPlanInput != nil {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.title3)
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .buttonStyle(.plain)
            } header: {
                Text("onboarding.plan.builderSection", bundle: .module)
            } footer: {
                Text("onboarding.plan.builderCard.footnote", bundle: .module)
                    .font(.footnote)
            }

            // Auch nach einem Ergebnis bleibt der Check erreichbar, etwa nach einer falsch getippten Antwort (OB-16).
            Section {
                if let baselineAssessmentResult {
                    baselineCapturedSummary(baselineAssessmentResult)
                } else {
                    Button {
                        baselineCheckEntry = .selfAssessment
                    } label: {
                        Label {
                            Text("baseline.step.cta.compactLink", bundle: .module)
                        } icon: {
                            Image(systemName: "slider.horizontal.3")
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            // P0 Onboarding-Planempfehlung: bewusstes Ueberspringen. Ohne diese Zeile uebernimmt "Fertig" IMMER die
            // Empfehlung (Vorlage oder eigener Plan) - es gaebe keinen Weg mehr, das Onboarding ohne Plan abzuschliessen.
            Section {
                Button {
                    planSkipped.toggle()
                    if planSkipped {
                        clearSelectedTemplate()
                        clearCustomPlan()
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("onboarding.plan.skip.title", bundle: .module)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("onboarding.plan.skip.subtitle", bundle: .module)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: planSkipped ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(planSkipped ? Color.green : Color.secondary)
                            .font(.title3)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(planSkipped ? [.isSelected] : [])
            }

        }
    }

    /// P0 Onboarding-Planempfehlung: Karte fuer den aus den Antworten erzeugten Plan (keine passende Vorlage). Die
    /// Wochenstruktur, die Dosierung und die Hinweise stehen direkt auf der Karte (dieselbe Analyse und dieselben
    /// Dosierungssaetze wie im Plan-Builder); "Ansehen & anpassen" oeffnet den Builder direkt im Ergebnis - derselbe
    /// Plan, frei aenderbar -, "Fertig" uebernimmt ihn unveraendert.
    @ViewBuilder
    private func generatedPlanSection(_ generated: GeneratedPlanRecommendation) -> some View {
        let days = generated.result.days.map(\.spec)
        let isChosen = customPlanInput == nil && !planSkipped
        let dosingKeys = DosingExplanation.keys(for: generated.input, days: days)
        let notices = PlanCoverageNotice.notices(for: generated.result, input: generated.input)
        Section {
            Button {
                planBuilderEntry = .atResult
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars")
                            .font(.title2)
                            .foregroundStyle(Color.deltiqOnOrange)
                            .frame(width: 48, height: 48)
                            .background(Color.deltiqOrange.gradient)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("onboarding.plan.generated.title", bundle: .module)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("onboarding.plan.generated.subtitle", bundle: .module)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        if isChosen {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.title3)
                        }
                    }
                    reasonLine(String(
                        format: String(localized: "onboarding.plan.reason.days", bundle: .module), generated.trainingDayCount
                    ))
                    if generated.recoveryDayCount > 0 {
                        reasonLine(String(
                            format: String(localized: "onboarding.plan.generated.recovery", bundle: .module),
                            generated.recoveryDayCount
                        ))
                    }
                    if !notices.isEmpty {
                        PlanCoverageNoticeView(notices: notices)
                    }
                    firstWeekPreview(days: days)
                    ForEach(dosingKeys, id: \.self) { key in
                        Text(String(localized: String.LocalizationValue(key), bundle: .module))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Label {
                        Text("onboarding.plan.generated.review", bundle: .module)
                    } icon: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.deltiqOrangeText)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.deltiqOrange.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(Color.deltiqOrange.opacity(0.3), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } header: {
            Text("onboarding.plan.recommended", bundle: .module)
        } footer: {
            Text("onboarding.plan.generated.footnote", bundle: .module)
                .font(.footnote)
        }
    }

    /// P0 Onboarding-Planempfehlung: auch der Generator liefert keinen Plan - der Nutzer sieht den Grund und waehlt
    /// den Weg (mehr Tage, anderes Ziel, eigener Plan im Builder oder bewusst ohne Plan). "Fertig" bleibt bis dahin
    /// gesperrt (`hasUnresolvedPlanConflict`), statt still ohne Plan zu enden.
    @ViewBuilder
    private func planConflictSection(_ conflict: OnboardingPlanConflict) -> some View {
        Section {
            switch conflict {
            case .tooFewDays(let tooFew):
                Text(String(
                    format: String(localized: "onboarding.plan.conflict.tooFewDays", bundle: .module),
                    tooFew.requiredDays, tooFew.availableDays
                ))
                .font(.callout)
                Button {
                    weeklyGoal = tooFew.requiredDays
                } label: {
                    Text(String(
                        format: String(localized: "onboarding.plan.conflict.raiseDays", bundle: .module), tooFew.requiredDays
                    ))
                }
                Button {
                    discardPlanSelection()
                    step = .coachingStyle
                } label: {
                    Text("onboarding.plan.conflict.changeGoal", bundle: .module)
                }
            case .noExercises:
                Text("onboarding.plan.conflict.noExercises", bundle: .module)
                    .font(.callout)
                Button {
                    planBuilderEntry = .fromStart
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars.inverse")
                            .font(.title2)
                            .foregroundStyle(Color.deltiqOnOrange)
                            .frame(width: 44, height: 44)
                            .background(Color.deltiqOrange.gradient)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("onboarding.plan.noMatch.action", bundle: .module)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("onboarding.plan.noMatch.actionSubtitle", bundle: .module)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("onboarding.plan.noMatch.header", bundle: .module)
        } footer: {
            if case .noExercises = conflict {
                Text("onboarding.plan.noMatch.footer", bundle: .module)
                    .font(.footnote)
            }
        }
    }

    /// P0 Onboarding-Planempfehlung: es gibt weder eine Vorlage noch einen erzeugbaren Plan (Konflikt), und der Nutzer
    /// hat weder bewusst uebersprungen noch einen Plan gebaut - "Fertig" waere ein stilles Ende ohne Plan.
    private var hasUnresolvedPlanConflict: Bool {
        guard !planSkipped, customPlanInput == nil, selectedTemplate == nil else { return false }
        if case .conflict = planRecommendation { return true }
        return false
    }

    /// Weniger harte Tage als gewaehlte Tage, und der Nutzer hat das weder bestaetigt noch den Plan selbst gebaut bzw.
    /// bewusst uebersprungen: "Fertig" waere eine stille Abweichung vom Wunsch (`frequencySection`).
    private var hasUnconfirmedFrequency: Bool {
        guard !planSkipped, customPlanInput == nil else { return false }
        return planRequest.frequencyDeviation != nil && frequencyChoice == nil
    }

    /// Evidenzbasierte Trainingsplanung: die Abweichung von den gewaehlten Tagen wird erklaert (vorsichtige Produktregel,
    /// keine wissenschaftliche Obergrenze) und bestaetigt - Empfehlung oder, falls erlaubt, die Hoechstzahl harter Tage.
    @ViewBuilder
    private func frequencySection(_ deviation: WeeklyLoadPolicy.Deviation) -> some View {
        Section {
            if deviation.canRaise {
                Text(String(
                    format: String(localized: "onboarding.plan.frequency.explain", bundle: .module),
                    deviation.availableDays, deviation.recommendedTrainingDays
                ))
                .font(.callout)
            } else {
                Text(String(
                    format: String(localized: "onboarding.plan.frequency.explainExperienced", bundle: .module),
                    deviation.availableDays, deviation.recommendedTrainingDays
                ))
                .font(.callout)
            }
            frequencyOption(
                title: String(
                    format: String(localized: "onboarding.plan.frequency.option.recommended", bundle: .module),
                    deviation.recommendedTrainingDays
                ),
                isSelected: frequencyChoice == .recommended
            ) { frequencyChoice = .recommended }
            if deviation.canRaise {
                frequencyOption(
                    title: String(
                        format: String(localized: "onboarding.plan.frequency.option.maximum", bundle: .module),
                        deviation.maximumChoice
                    ),
                    isSelected: frequencyChoice == .maximum
                ) { frequencyChoice = .maximum }
            }
        } header: {
            Text("onboarding.plan.frequency.header", bundle: .module)
        } footer: {
            if frequencyChoice == nil {
                Text("onboarding.plan.frequency.confirm.hint", bundle: .module)
                    .font(.footnote)
            }
        }
    }

    private func frequencyOption(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.green : Color.secondary)
                    .font(.title3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var planMatchAnswers: QuizAnswers {
        planRequest.quizAnswers
    }

    /// P0 Onboarding-Planempfehlung: ALLE Antworten, die in die Planempfehlung eingehen - EINE Eingabe fuer das
    /// Vorlagen-Ranking, den aus den Antworten erzeugten Plan und die Testmatrix (`OnboardingPlanRequest`, Core).
    /// Smart-Onboarding-Epic Phase 4 / Review PR #309 Runde 5: der EFFEKTIVE Planungskontext geht mit
    /// (`equipmentPlanningContext`, inkl. der Gym-Annahme) - ein unvollstaendig erfasstes Profil liefert dadurch
    /// korrekt `.unknown` statt eines verfruehten Ausschlusses oder eines stillen "passt schon", und Matching, Vorschau
    /// und Uebernahme sehen dasselbe Profil.
    private var planRequest: OnboardingPlanRequest {
        OnboardingPlanRequest(
            goal: trainingGoal, track: resolvedExperienceTrack, days: weeklyGoal, environment: environment,
            equipmentContext: equipmentPlanningContext, confirmedLegacyEquipment: derivedLegacyEquipment,
            enduranceModality: enduranceModality,
            baselineBands: baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) },
            baselineSafetyStatus: baselineAssessmentResult?.safetyStatus,
            firstWeekIntensity: onboardingFirstWeekIntensity,
            useMaximumTrainingDays: frequencyChoice == .maximum,
            trainingFocus: trainingFocus
        )
    }

    /// P0 Onboarding-Planempfehlung: der produktive Empfehlungsweg - Vorlage, sonst eigener Plan, sonst Konflikt.
    private var planRecommendation: OnboardingPlanRecommendation {
        OnboardingPlanRecommender.recommend(planRequest)
    }

    /// Komplettes Matcher-Ergebnis samt Fallback-Kennzeichnung (UX-Fix
    /// "Empfehlung wirkt immer gleich" Punkt 5) fuer die aktuellen
    /// Onboarding-Antworten. `experienceTrack` filtert zusaetzlich reine
    /// Expertenplaene fuer Starter/Wiedereinsteiger komplett raus (siehe
    /// `PlanMatchmaker`). Dieselbe Rangliste, auf der `planRecommendation` aufbaut.
    private var rankedPlanResult: PlanMatchmaker.RankedPlanResult {
        OnboardingPlanRecommender.rankedTemplates(for: planRequest)
    }

    private var rankedTemplates: [ProgramTemplate] {
        rankedPlanResult.templates
    }

    /// Phase 4: "Fertig" uebernimmt diese Top-Empfehlung auch OHNE Vorschau (siehe
    /// `templateToAdopt`). Hat der Plan fuer dieses Equipment/diese Baseline Einschraenkungen (unbestaetigtes
    /// Equipment, durch die Baseline entfernte Uebungen, nicht trainierte Muskelgruppen/Grundmuster), sagt die
    /// Karte das selbst - die Details stehen in der Vorschau. Dieselbe Analyse wie die Testmatrix
    /// (`PlanQualityAnalyzer`), auf derselben Auswahl wie Vorschau und Speichern.
    @ViewBuilder
    private func coverageHint(for template: ProgramTemplate) -> some View {
        let profile = equipmentPlanningContext.effectiveProfile
        let bands = baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) } ?? .conservative
        let resolved = PlanSelectionResolver.resolve(
            template: template, profile: profile,
            context: SubstitutionContext(goal: trainingGoal, experienceTrack: resolvedExperienceTrack),
            focus: trainingFocus
        ).withBaselineSubstitution(bands: bands)
            .withReturnerDosing(for: resolvedExperienceTrack, firstWeekIntensity: onboardingFirstWeekIntensity, bands: bands)
        let report = PlanQualityAnalyzer.analyze(
            resolved: resolved, requestedDays: template.daysPerWeek, profile: profile, bands: bands,
            goal: trainingGoal
        )
        if !report.limitations.isEmpty {
            Label(String(localized: "onboarding.plan.coverageNotice.hint", bundle: .module), systemImage: "info.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.blue)
        }
    }

    /// Grosse Hero-Karte fuer den Top-Match: Name/Tagline + 2-3 einzelne
    /// Checkmark-Begruendungszeilen (UX-Fix "Umbrueche und Badge-Saettigung":
    /// vorher EINE kommagetrennte Zeile — jetzt klar lesbare Einzelzeilen
    /// statt eines langen Fliesstexts), tippbar wie jede andere Plan-Zeile.
    @ViewBuilder
    private func recommendedPlanCard(_ template: ProgramTemplate) -> some View {
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: planMatchAnswers)
        Button {
            previewingTemplate = template
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: template.iconSystemName)
                        .font(.title2)
                        .foregroundStyle(Color.deltiqOnOrange)
                        .frame(width: 48, height: 48)
                        .background(Color.deltiqOrange.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.displayName)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Text(template.displayTagline)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if selectedTemplate?.id == template.id {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.title3)
                    }
                }
                recommendationReasonLines(reasons, template: template)
                coverageHint(for: template)
                firstWeekPreview(template)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.deltiqOrange.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.deltiqOrange.opacity(0.3), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// P4.2 (Doc01 "kompakte 'Deine erste Trainingswoche'-Vorschau direkt nach
    /// den Onboarding-Fragen"): `preferencesAndPlanStep` IST bereits der
    /// Schritt direkt nach allen Fragen — bisher zeigte die empfohlene Karte
    /// aber nur Name/Tagline/Begruendung; die tatsaechliche Wochenstruktur sah
    /// der User erst nach einem zusaetzlichen Tap in `TemplatePreviewView`
    /// (volle Tag-fuer-Tag-Uebungsliste, bewusst NICHT "kompakt"). Diese
    /// Zeile zeigt ALLE Trainingstage auf einen Blick, OHNE Uebungen — nur
    /// Tag-Nummer + Tagtyp (`DaySpec.displayName`, bereits lokalisiert). Nutzt
    /// `template.previewDays` (Basis-Variante) statt der equipment-aufgeloesten
    /// `ResolvedPlanSelection`: eine Substitution ersetzt ausschliesslich
    /// Uebungen INNERHALB eines Tages, nie dessen Typ/Reihenfolge — fuer eine
    /// reine Tagtyp-Vorschau macht das keinen Unterschied, spart hier aber den
    /// vollen Substitutions-Resolve nur fuers Teaser-Rendering. Nur die Namen
    /// entschaerfter Lauftage aendert der Start-Check. `LazyVGrid`
    /// statt horizontalem `ScrollView`, damit keine verschachtelte
    /// Scroll-Geste innerhalb des tappbaren Karten-`Button` entsteht.
    @ViewBuilder
    private func firstWeekPreview(_ template: ProgramTemplate) -> some View {
        firstWeekPreview(days: template.previewDays(
            for: baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) }))
    }

    /// P0 Onboarding-Planempfehlung: dieselbe Tagesraster-Zeile fuer jede Tagesliste - Vorlage ODER erzeugter Plan.
    @ViewBuilder
    private func firstWeekPreview(days: [DaySpec]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("onboarding.plan.firstWeek.title", bundle: .module)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.Deltiq.textSecondary)
                .padding(.top, 6)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(days, id: \.sequenceIndex) { day in
                    VStack(spacing: 2) {
                        Text("\(day.sequenceIndex)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.deltiqOnOrange)
                            .frame(width: 18, height: 18)
                            .background(Color.deltiqOrange)
                            .clipShape(Circle())
                        Text(day.displayName)
                            .font(.caption2)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Color.Deltiq.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Bis zu 3 einzelne Checkmark-Zeilen aus den tatsaechlichen Treffern —
    /// nie pauschal, nie eine Zeile wenn nichts zutrifft. Reihenfolge
    /// Ziel/Tage/Level folgt dem Spec-Beispiel ("Passt zu deinem Ziel: ...",
    /// "3 Trainingstage pro Woche", "Geeignet fuer deinen Wiedereinstieg").
    @ViewBuilder
    private func recommendationReasonLines(_ reasons: PlanMatchReasons, template: ProgramTemplate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if reasons.goalMatch {
                reasonLine(String(localized: "onboarding.plan.reason.goal", bundle: .module))
            }
            if reasons.daysMatch {
                reasonLine(String(format: String(localized: "onboarding.plan.reason.days", bundle: .module), template.daysPerWeek))
            }
            if reasons.levelMatch {
                reasonLine(String(localized: "onboarding.plan.reason.level", bundle: .module))
            }
        }
    }

    private func reasonLine(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Color.deltiqOrangeText)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Alternative-Zeile (UX-Fix "Umbrueche und Badge-Saettigung"): 48x48-
    /// Icon, Titel/Tagline je max. 2 Zeilen, eine kompakte Metadatenzeile
    /// ("3 Tage · Einsteiger") und hoechstens EIN Highlight-Badge statt der
    /// fruehen festen Vier-Chip-HStack. Bei grosser Schrift (Accessibility-
    /// Groessen) schaltet die Zeile auf ein vertikales, fuehrend
    /// ausgerichtetes Layout um, damit Icon und zweizeiliger Text nicht in
    /// eine zu schmale HStack gequetscht werden.
    @ViewBuilder
    private func templateRow(_ template: ProgramTemplate) -> some View {
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: planMatchAnswers)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    templateRowIcon(template)
                    Spacer(minLength: 0)
                    templateRowCheckmark(template)
                }
                templateRowTextBlock(template, reasons: reasons)
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                templateRowIcon(template)
                templateRowTextBlock(template, reasons: reasons)
                Spacer(minLength: 0)
                templateRowCheckmark(template)
            }
        }
    }

    private func templateRowIcon(_ template: ProgramTemplate) -> some View {
        Image(systemName: template.iconSystemName)
            .font(.title3)
            .foregroundStyle(Color.deltiqOnOrange)
            .frame(width: 48, height: 48)
            .background(Color.deltiqOrange.gradient)
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private func templateRowCheckmark(_ template: ProgramTemplate) -> some View {
        if selectedTemplate?.id == template.id {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.title3)
        }
    }

    @ViewBuilder
    private func templateRowTextBlock(_ template: ProgramTemplate, reasons: PlanMatchReasons) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(template.displayName)
                .font(.body.weight(.semibold))
                .lineLimit(2)
            Text(template.displayTagline)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Text(templateMetadataLine(template))
                .font(.caption)
                .foregroundStyle(.tertiary)
            if let reason = highlightReason(for: reasons) {
                matchBadge(highlightBadgeText(reason))
            }
        }
    }

    /// "3 Tage · Einsteiger" — Trainingstage + der niedrigste (am wenigsten
    /// voraussetzungsreiche) Erfahrungs-Tag des Templates, damit die Zeile
    /// ehrlich die am leichtesten erreichbare Einstiegshuerde zeigt statt
    /// pauschal den hoechsten Tag.
    private func templateMetadataLine(_ template: ProgramTemplate) -> String {
        let level: ExperienceLevel = template.targetExperience.contains(.beginner) ? .beginner
            : template.targetExperience.contains(.intermediate) ? .intermediate
            : .advanced
        let fmt = String(localized: "onboarding.plan.metadataLine", bundle: .module)
        return String(format: fmt, template.daysPerWeek, String(localized: level.localizedName))
    }

    private enum PlanHighlightReason {
        case goal, level, equipment, days
    }

    /// Die EINE staerkste zutreffende Begruendung, Prioritaet Ziel > Level >
    /// Equipment > Tage (Epic-Vorgabe) — `nil` wenn nichts zutrifft, dann
    /// zeigt die Zeile gar kein Badge.
    private func highlightReason(for reasons: PlanMatchReasons) -> PlanHighlightReason? {
        if reasons.goalMatch { return .goal }
        if reasons.levelMatch { return .level }
        if reasons.equipmentMatch { return .equipment }
        if reasons.daysMatch { return .days }
        return nil
    }

    private func highlightBadgeText(_ reason: PlanHighlightReason) -> Text {
        switch reason {
        case .goal:      Text("onboarding.plan.goalMatch", bundle: .module)
        case .level:     Text("onboarding.plan.levelMatch", bundle: .module)
        case .equipment: Text("onboarding.plan.equipmentMatch", bundle: .module)
        case .days:      Text("onboarding.plan.daysMatch", bundle: .module)
        }
    }

    private func matchBadge(_ text: Text) -> some View {
        text
            .font(.caption.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.deltiqOrange.opacity(0.15))
            .foregroundStyle(Color.deltiqOrangeText)
            .clipShape(Capsule())
    }

    // Template-Pfad und
    // Custom-Plan-Pfad schliessen sich gegenseitig aus - jede Bestaetigung
    // des einen Pfads verwirft den bereits begonnenen anderen Pfad.
    private func clearCustomPlan() {
        builtCustomPlan = nil
        customPlanInput = nil
        customPlanResult = nil
        customPlanEnduranceModality = nil
    }

    /// Die Auswahl aus der Vorschau gehoert zur Vorlage: bliebe sie stehen, instanziierte "Fertig" die
    /// Top-Empfehlung mit ihr.
    private func clearSelectedTemplate() {
        selectedTemplate = nil
        resolvedPlanSelection = nil
    }

    // MARK: - Navigation buttons

    @ViewBuilder
    private var stepNavigationBar: some View {
        HStack {
            if step != .personalInfo {
                Button {
                    goToPreviousStep()
                } label: {
                    Text("common.back", bundle: .module)
                }
                .buttonStyle(.bordered)
            }

            Spacer()

            Button {
                handlePrimaryAction()
            } label: {
                Label(primaryActionTitle, systemImage: primaryActionIcon)
            }
            .buttonStyle(.deltiqProminent)
            // Waehrend eine Sicherung eingelesen wird, geht es nicht weiter: sie bringt ihr eigenes Profil mit (OB-15).
            .disabled(!canAdvance || isFinishingOnboarding || backupImportRunning)
        }
    }

    private var primaryActionTitle: String {
        step == .preferencesAndPlan
            ? String(localized: "onboarding.nav.finish", bundle: .module)
            : String(localized: "onboarding.nav.next", bundle: .module)
    }

    private var primaryActionIcon: String {
        step == .preferencesAndPlan ? "checkmark.circle.fill" : "arrow.right"
    }

    private var canAdvance: Bool {
        switch step {
        case .personalInfo:
            return validatePersonalInfo()
        case .coachingStyle:
            // Tone + Goal haben Defaults und Cards sind tap-stateful, also
            // nie wirklich "ungeloest" — immer weiter.
            return true
        case .enduranceModality:
            // P4.1 (Doc02 §2 "keine stille Default-Auswahl"): die
            // Ausdauerform selbst hat KEINEN Default und blockiert -
            // identische Regel wie `PlanBuilderView.canAdvanceFromGoalStep`.
            // Die Laufcoach-Unterfrage hat dagegen einen gueltigen Default
            // ("ohne Coach") und blockiert bewusst NICHT zusaetzlich.
            return enduranceModality != nil
        case .trainingHistory:
            // Anders als Goal/Tone hat die Hauptfrage bewusst KEINEN
            // stillen Default — ohne eine Antwort gibt es kein sinnvolles
            // ExperienceTrack. Die beiden Folgefragen haben Defaults und
            // blockieren nicht zusaetzlich.
            return trainingHistoryAnswer != nil
        case .equipmentPreferences:
            // Phase 3: nie ein Gate — "Später einrichten" ist eine
            // gleichwertig gueltige Antwort, keine Luecke.
            return true
        case .preferencesAndPlan:
            // Plan + Reminder sind beide optional — fertig ist erlaubt, ausser ein Konflikt ohne jeden Plan ist noch
            // ungeloest (P0 Onboarding-Planempfehlung): dann waehlt der Nutzer bewusst einen Weg (mehr Tage, anderes
            // Ziel, eigener Plan, "Ohne Plan starten"), statt still ohne Plan zu enden.
            return !hasUnresolvedPlanConflict && !hasUnconfirmedFrequency
        }
    }

    private func handlePrimaryAction() {
        switch step {
        case .equipmentPreferences:
            // Im Gym-Pfad gibt es keinen
            // Pflichtschritt — "Weiter" ohne das optionale Sheet darf NICHT
            // automatisch `equipmentProfileConfirmedComplete = true` setzen
            // (das waere eine vom Ort hergeleitete, nicht vom User
            // bestaetigte Aussage). Die Bestaetigung passiert dort
            // ausschliesslich ueber das Sheet selbst (`gymEquipmentSheet`).
            if environment != .gym {
                confirmEquipmentStepIfNeeded()
            }
            goToNextStep()
        case .personalInfo, .coachingStyle, .enduranceModality, .trainingHistory:
            goToNextStep()
        case .preferencesAndPlan:
            finishOnboarding()
        }
    }

    /// `.enduranceModality` wird uebersprungen, wenn
    /// `needsEnduranceModalityStep` falsch ist (reiner Kraft-/Allgemeine-
    /// Fitness-Fall) - in BEIDE Richtungen, damit "Zurueck" von
    /// `.trainingHistory` aus nicht auf einem fuer das aktuelle Ziel
    /// irrelevanten Schritt landet.
    private func goToNextStep() {
        guard var next = Step(rawValue: step.rawValue + 1) else { return }
        if next == .enduranceModality, !needsEnduranceModalityStep {
            guard let skipped = Step(rawValue: next.rawValue + 1) else { return }
            next = skipped
        }
        step = next
    }

    private func goToPreviousStep() {
        guard var prev = Step(rawValue: step.rawValue - 1) else { return }
        if prev == .enduranceModality, !needsEnduranceModalityStep {
            guard let skipped = Step(rawValue: prev.rawValue - 1) else { return }
            prev = skipped
        }
        // Audit B1: Ziel, Tage, Ausstattung oder Check koennen sich auf dem Rueckweg aendern - eine
        // vorher gewaehlte Vorlage/Builder-Auswahl passt dann nicht mehr und wuerde bei "Fertig"
        // trotzdem uebernommen (statt der neuen Empfehlung).
        if step == .preferencesAndPlan { discardPlanSelection() }
        step = prev
    }

    private func discardPlanSelection() {
        clearSelectedTemplate()
        clearCustomPlan()
        resolvedPlanSelection = nil
        selectedWeekdays = []
        planSkipped = false
    }

    /// Der Start-Check-Link liegt unten auf der Plan-Seite, der Check kann also NACH der Planwahl kommen. Die Wahl
    /// bleibt, aber was ohne Check berechnet wurde, folgt jetzt dem Check: die gewaehlte Vorlage loest
    /// `finishOnboarding()` neu auf (`ResolvedPlanSelection.isStale` sieht nur das Equipment), ein Baukasten-Plan wird
    /// hier neu gerechnet, wenn der Check an ihm etwas aendert. Verloere er dabei Tage oder Uebungen eines Tags ganz,
    /// faellt er weg und es gilt wieder die Empfehlung. Gerechnet wird immer von `builtCustomPlan` aus, damit ein
    /// wiederholter Check den vorigen zuruecknimmt und ein weggefallener Plan wiederkommen kann.
    private func applyStartCheck(_ result: BaselineAssessment) {
        baselineAssessmentResult = result
        resolvedPlanSelection = nil
        guard let built = builtCustomPlan else { return }
        let checked = PlanGenerator.applyingStartCheck(result, to: built.result, input: built.input)
        customPlanInput = checked?.input
        customPlanResult = checked?.result
    }

    // MARK: - Validation

    private func validatePersonalInfo() -> Bool {
        // Kein still uebernommenes Vorgabe-Datum (OB-11).
        guard birthDateWasEdited, BodyCalculations.meetsMinimumAge(birthDate: birthDate) else { return false }
        guard let heightCm, Self.heightRange.contains(heightCm) else { return false }
        guard let currentWeightKg, Self.weightRange.contains(currentWeightKg) else { return false }
        if let goalWeightKg, !Self.weightRange.contains(goalWeightKg) { return false }
        return true
    }

    // MARK: - HealthKit pre-fill

    private func pullHealthKitSnapshot() async {
        healthKitFetchInProgress = true
        defer { healthKitFetchInProgress = false }

        let snapshot = await healthKit.loadOnboardingSnapshot()

        // Apply snapshot — only fill fields the user hasn't already touched.
        // We're still on step 1, fields haven't been visible yet, so they're
        // all empty defaults at this point. Defensive overwrite-only-if-empty
        // keeps the code safe if this is called multiple times.
        if let dob = snapshot.dateOfBirth, !birthDateWasEdited {
            birthDate = dob
            birthDateWasEdited = true
        }
        switch snapshot.sex {
        case .male:    profileSex = .male
        case .female:  profileSex = .female
        case .other, .notSet: break
        }
        trainingFocus = TrainingFocus.suggested(for: profileSex)
        if heightCm == nil, let hc = snapshot.heightCm { heightCm = hc }
        if currentWeightKg == nil, let wk = snapshot.weightKg { currentWeightKg = wk }

        healthKitDataLoaded = true
        healthKitSnapshotWasEmpty = !snapshot.hasApplicableProfileFields && snapshot.weightKg == nil
    }

    // MARK: - Finish + save

    @State private var isFinishingOnboarding = false
    /// "Fertig" konnte nicht speichern; der Hinweis steht ueber der Navigationsleiste (OB-08).
    @State private var profileSaveFailed = false

    /// Welcher Plan bei „Fertig" übernommen wird. Eine explizite Auswahl
    /// gewinnt immer — über die Vorschau+„Diesen Plan wählen" (`explicit`)
    /// oder den Builder (`hasCustomPlan`). Nur wenn beides fehlt, wird die
    /// bereits als große Karte gezeigte Top-Empfehlung (`recommended`)
    /// übernommen, statt „Fertig" stillschweigend ohne jeden Plan
    /// abzuschließen. `nil` (keine Empfehlung verfügbar, z. B. leerer
    /// `PlanMatchmaker`-Fallback) bleibt der bestehende „Fertig ohne Plan"-
    /// Fall.
    static func templateToAdopt(
        explicit: ProgramTemplate?, hasCustomPlan: Bool, recommended: ProgramTemplate?
    ) -> ProgramTemplate? {
        explicit ?? (hasCustomPlan ? nil : recommended)
    }

    private func finishOnboarding() {
        guard let heightCm, let currentWeightKg else { return }
        // Nachbesserung (P2.3, Abnahme "keine Duplikate bei mehrfacher
        // Bestaetigung"): `finishOnboarding()` ist synchron (Profil +
        // Messung + optionaler Plan, alles ohne `await`) und hat ZWEI
        // Ausloeser — den Haupt-Button (`handlePrimaryAction`, dort zusaetzlich
        // ueber `.disabled` gesperrt) UND `DayPickerSheet.onConfirm`. Der
        // Schutz sitzt deshalb HIER, nicht nur an einem der beiden Buttons,
        // damit wirklich jede doppelte Ausloesung abgefangen wird, egal
        // welcher Pfad sie ausloest. Nicht waehrend eine Sicherung eingelesen wird (OB-15).
        guard !isFinishingOnboarding, !backupImportRunning else { return }
        isFinishingOnboarding = true
        profileSaveFailed = false
        let age = Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 0

        // Vorname trimmen + auf nil normalisieren wenn leer.
        // Verhindert dass " " oder "" als sentinel im Model landet —
        // Dashboard-Greeting unterscheidet sauber nil vs. non-nil.
        let trimmedName = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        let nameForProfile: String? = trimmedName.isEmpty ? nil : trimmedName

        let profile = UserBodyProfile(
            birthDate: birthDate,
            heightCm: heightCm,
            profile: profileSex,
            firstName: nameForProfile,
            goalWeightKg: goalWeightKg,
            environment: environment,
            coachingTone: coachingTone,
            trainingGoal: trainingGoal,
            // DEL-170b, ab Phase 3 aus `derivedLegacyEquipment` hergeleitet:
            // `[]` solange nicht bestaetigt (Backward-Compat-Pfad), sonst aus
            // dem neuen, reicheren Modell projiziert.
            equipmentPreferences: derivedLegacyEquipment
        )
        // Das reichere Modell wird UNABHAENGIG
        // vom Bestaetigungsstatus gespeichert — auch eine unvollstaendige
        // Teil-Auswahl ("später einrichten" nach 2 von 10 Kategorien) geht
        // nicht verloren, nur die aeltere `equipmentPreferences`-Spalte oben
        // bleibt bis zur Bestaetigung bewusst leer.
        profile.equipmentProfile = individualEquipmentProfile
        profile.trainingFocus = trainingFocus
        profile.equipmentProfileConfirmedComplete = equipmentProfileConfirmedComplete
        profile.trainingFocus = trainingFocus
        profile.weeklyWorkoutGoal = weeklyGoal
        if let track = resolvedExperienceTrack {
            profile.experienceTrack = track
        }
        // #318 Punkt 5: die Pausenlaenge steuert die Stufe der ersten Rueckfrage am Trainingsstart, solange es keine
        // Historie gibt (`AbsenceDeload.assessDeclaredPause`). Keine lange Pause = eine fruehere Antwort verfaellt.
        AbsenceDeload.declarePause(trainingHistoryAnswer == .longBreakAfterTraining ? pauseLength : nil)
        // Start-Check-Epic: nur bei echtem Ergebnis schreiben (Test,
        // Selbsteinschaetzung ODER bewusst "uebersprungen" mit Sicherheits-
        // Flag) — bei "Spaeter machen" bleibt `baselineAssessmentResult`
        // `nil` und damit `profile.baselineAssessment` ebenfalls `nil`,
        // identisch zum Bestandsnutzer-Zustand ohne Check.
        if let baselineAssessmentResult {
            profile.baselineAssessment = baselineAssessmentResult
        }
        modelContext.insert(profile)

        // Ausdauerform-/Laufcoach-Antwort unabhaengig vom gewaehlten
        // Plan-Pfad (Template ODER Builder) anwenden - vorher geschah das
        // nur im Builder-Zweig (siehe Git-History), ein Template-waehlender
        // Hybrid-/Ausdauer-User bekam nie etwas gespeichert. `customPlanEnduranceModality`
        // gewinnt, FALLS der Builder fuer den tatsaechlich gebauten Plan
        // eine eigene Wahl getroffen hat (siehe dortige Feld-Doku) - sonst
        // gilt die fruehere Antwort aus `.enduranceModality` (P4.1-Schritt).
        // `nil`/kein Effekt, wenn das aktuelle Ziel gar keine Ausdauerform
        // braucht (reiner Kraft-/Allgemeine-Fitness-Fall).

        // 2) Initial BodyMeasurement — keeps the "first weight" visible in the
        //    Trend-Chart right after onboarding, instead of an empty dashboard
        //    until the user adds another measurement manually.
        //
        // Settings-Epic Phase 2 (docs/SETTINGS_UX_AUDIT.md, Befund PE-FFM):
        // Onboarding erfasst nie Umfaenge, daher `makeWeightOnly` statt
        // `makeDerived` — sonst erbt jede Tag-1-Messung einen erfundenen
        // KFA/FFM/FFMI-Wert aus dem BMI-Naeherungsfallback. FFMI/Lean-Mass
        // zeigen bis zur ersten echten Umfang-Messung bewusst "–" statt
        // eines Schaetzwerts.
        let measurement = BodyMeasurement.makeWeightOnly(
            ageYears: age,
            weightKg: currentWeightKg,
            heightCm: heightCm,
            profile: profileSex
        )
        modelContext.insert(measurement)

        // Bisher wurde NUR innerhalb der beiden
        // Plan-Zweige unten gespeichert - ohne explizite Auswahl, ohne
        // Custom-Plan UND einer (seltenen, aber moeglichen) leeren
        // Empfehlungsliste lief `finishOnboarding()` durch, ohne Profil +
        // Messung je zu speichern, trotz des Kommentars direkt darunter,
        // der genau das garantiert glaubte. Ein Kaltstart direkt danach
        // haette den User komplett zurueck auf Schritt 1 geworfen, ohne
        // jede Erinnerung an seine Antworten - der am haeufigsten
        // durchlaufene Screen der App. Scheitert das Speichern, ist hier Schluss:
        // ein Plan auf einem nicht persistierten Profil waere ohnehin sinnlos.
        // P0 Onboarding-Planempfehlung: hat der Nutzer nichts ausdruecklich gewaehlt, uebernimmt "Fertig" die
        // Empfehlung - eine Vorlage ODER, wenn der Katalog keine passende hat, den aus den Antworten erzeugten Plan
        // (dasselbe Input/Result-Paar, das die Karte zeigt, wie ein Builder-Ergebnis 1:1 uebernommen). Ein bewusstes
        // "Ohne Plan starten" (`planSkipped`) uebernimmt nichts. Die lokalen Namen ueberdecken die gleichnamigen
        // Eigenschaften, damit beide Zweige unten unveraendert auf Builder-Plan bzw. Vorlage schauen.
        let generatedRecommendation: GeneratedPlanRecommendation?
        if !planSkipped, case .generated(let generated) = planRecommendation {
            generatedRecommendation = generated
        } else {
            generatedRecommendation = nil
        }
        let customPlanInput = self.customPlanInput ?? generatedRecommendation?.input
        let customPlanResult = self.customPlanResult ?? generatedRecommendation?.result
        let recommendedTemplate = planSkipped ? nil : rankedTemplates.first

        do {
            try modelContext.save()
        } catch {
            // Nichts davon darf im Kontext bleiben, sonst legt der naechste Tipp Profil und Messung doppelt an
            // (Review OB-08). Kein Plan, keine Erinnerungen: der Nutzer bleibt hier und kann "Fertig" erneut tippen.
            modelContext.delete(measurement)
            modelContext.delete(profile)
            profileSaveFailed = true
            isFinishingOnboarding = false
            return
        }
        OnboardingDraft.clear()

        // 3) Plan-Template (optional). ProgramInstantiator deaktiviert
        //    automatisch andere Pläne — bei einem frischen Profil eh leer.
        // `selectedWeekdays` kommt aus dem DayPickerSheet. Wenn der
        //    User direkt "Fertig" ohne Plan drueckt, ist die Liste leer und
        //    der Instantiator nutzt seine Defaults (defaultWeekdays(for:)).
        if let template = Self.templateToAdopt(
            explicit: selectedTemplate, hasCustomPlan: customPlanInput != nil, recommended: recommendedTemplate
        ) {
            // Smart-Onboarding-Epic Phase 5.4 (PLAN_SUBSTITUTION_ENGINE.md
            // Abschnitt 4): "Before saving, recheck against the current
            // equipment snapshot and reject stale/incompatible selection."
            // Zwischen Vorschau und hier liegt nur der DayPickerSheet (keine
            // Equipment-Aenderung moeglich) — die Pruefung ist defensiv,
            // nie beobachtet als erreichbarer Fall. Bei Veraltung (oder
            // fehlender Vorschau-Auswahl) wird still frisch aufgeloest statt
            // eine moeglicherweise falsche, veraltete Auswahl zu instanziieren.
            // Phase 6 (PLAN_LOCATION_EQUIPMENT_ONBOARDING.md §1/§4): Vergleich
            // UND eine eventuelle Neuaufloesung laufen gegen denselben
            // effektiven Planungskontext wie die gerade geschlossene Vorschau
            // — sonst wuerde eine reine Gym-Annahme hier faelschlich als
            // "veraltet" gelten (das rohe `equipmentProfile` enthaelt die
            // Annahme nicht, nur `equipmentPlanningContext.effectiveProfile`).
            let currentEffectiveProfile = equipmentPlanningContext.effectiveProfile
            // Baseline already applied to resolvedPlanSelection by
            // TemplatePreviewView. For stale re-resolve, apply it here too.
            // Pass baselineBands: nil to ProgramInstantiator to avoid double-substitution.
            let bands = baselineAssessmentResult.map { BaselineAssessmentEvaluator.evaluate($0) }
            let freshSelection: ResolvedPlanSelection
            if let resolvedPlanSelection, !resolvedPlanSelection.isStale(comparedTo: currentEffectiveProfile) {
                freshSelection = resolvedPlanSelection  // already baseline-adjusted
            } else {
                freshSelection = PlanSelectionResolver.resolve(
                    template: template, profile: currentEffectiveProfile,
                    context: SubstitutionContext(goal: trainingGoal, experienceTrack: resolvedExperienceTrack),
                    focus: trainingFocus
                ).withBaselineSubstitution(bands: bands ?? .conservative)
                    .withReturnerDosing(for: resolvedExperienceTrack, firstWeekIntensity: onboardingFirstWeekIntensity, bands: bands)
            }
            // instantiate() hing bisher komplett am
            // impliziten Autosave - anders als der customPlanInput-Zweig
            // unten (der ueber `createPlan` schon explizit speichert und
            // wirft). Gleiche Fehlerbehandlung wie dort: kein Alert HIER
            // (Profil-Insert kann RootView bereits zur MainTabView
            // umgeschaltet haben), aber auch kein stilles Verschwinden -
            // `OnboardingPlanCreationNotice.markFailed()` informiert im
            // sichtbaren Folgekontext (DashboardView).
            // Audit B3: die Vorschau sperrt "Diesen Plan waehlen" bei einem kritischen Konflikt
            // (leerer Trainingstag), das direkte "Fertig" uebernahm die Top-Empfehlung trotzdem.
            // Kein Plan mit leerem Tag: stattdessen derselbe sichtbare Hinweis wie bei einem
            // Speicherfehler.
            if freshSelection.hasCriticalConflict {
                OnboardingPlanCreationNotice.markFailed()
            } else {
                let plan = ProgramInstantiator.instantiate(
                    template,
                    in: modelContext,
                    selectedWeekdays: selectedWeekdays.isEmpty ? nil : selectedWeekdays,
                    resolvedSelection: freshSelection,
                    baselineBands: nil  // baseline already applied to freshSelection
                )
                do {
                    try modelContext.save()
                } catch {
                    modelContext.delete(plan) // cascade: Tage + Uebungen gehen mit
                    OnboardingPlanCreationNotice.markFailed()
                }
            }
        } else if let customPlanInput, let customPlanResult {
            // Der im Builder-
            // Sheet vorberechnete Result wird 1:1 uebernommen (nicht neu
            // gerechnet) — sonst wiche der instanziierte Plan von der im
            // Wizard zuletzt gezeigten Vorschau ab (siehe PlanGeneratorInstantiatorTests).
            // `createPlan` wirft jetzt bei einem
            // fehlgeschlagenen Speichervorgang. Profil + Messung (Schritt 1/2
            // oben) sind zu diesem Zeitpunkt bereits inserted und MUESSEN
            // den Onboarding-Abschluss unabhängig vom optionalen Plan
            // erreichen (`RootView`s Query auf `UserBodyProfile` haengt
            // ausschliesslich daran) - ein Plan ist an dieser Stelle schon
            // immer optional (siehe `if let`/`else if let` oben: ohne
            // Template/Builder-Ergebnis passiert hier ohnehin nichts). Ein
            // Speicherfehler wird deshalb bewusst NICHT blockierend
            // behandelt: der Nutzer landet mit Profil, aber ohne initialen
            // Plan, in der App - identisch zum bereits unterstuetzten "Fertig
            // ohne Plan"-Fall - und kann einen Plan jederzeit ueber
            // `PlansListView`s "+" nachholen.
            //
            // "Onboarding nicht mit
            // leerem catch abschliessen" - kein Alert HIER (siehe Begruendung
            // unten, unveraendert), aber auch kein stilles Verschwinden mehr.
            // `OnboardingPlanCreationNotice.markFailed()` ist reines
            // `UserDefaults`, unabhaengig von dieser View/ihrem Lebenszyklus -
            // `DashboardView` liest ihn beim naechsten Erscheinen aus und
            // erklaert die Situation im sichtbaren Folgekontext (statt
            // "konsistent abbrechen/erneut versuchen" - das wuerde bedeuten,
            // den bereits abgeschlossenen Profil-Insert wieder zu verwerfen,
            // nur weil der NACHGELAGERTE, optionale Plan-Schritt scheiterte).
            do {
                try PlanGeneratorInstantiator.createPlan(
                    from: customPlanInput, result: customPlanResult,
                    for: profile, generationSource: .planBuilder, in: modelContext,
                    generatorGoal: customPlanInput.trainingGoal
                )
            } catch {
                // Bewusst kein Alert HIER: der Profil-Insert oben hat
                // `RootView` moeglicherweise schon zur MainTabView
                // umschalten lassen, ein neuer Alert-State auf dieser View
                // koennte nie mehr sichtbar werden.
                OnboardingPlanCreationNotice.markFailed()
            }
        }

        UserDefaults.standard.set(enableWaterReminder, forKey: ReminderPreferences.waterEnabledKey)
        UserDefaults.standard.set(enableMeasurementReminder, forKey: ReminderPreferences.measurementEnabledKey)

        // Vor dem Task lesen: @State-Werte nicht aus der Task-Closure heraus anfassen.
        let asksForNotifications = enableWaterReminder || enableMeasurementReminder
        Task {
            if asksForNotifications {
                await prNotifications.requestAuthorization()
            }
            // Die Schalter wurden nur gespeichert, geplant wurde
            // nichts — Erinnerungen kamen erst, wenn der Nutzer in den
            // Einstellungen einen Schalter aus- und wieder anmachte. Erst
            // NACH der Berechtigungsabfrage planen (ohne Erlaubnis ist der
            // Scheduler ein No-Op). Immer abgleichen, auch wenn beide Schalter
            // aus sind: Nach "App zuruecksetzen" bleiben Einstellungen UND
            // geplante Benachrichtigungen im System stehen, die dann hier
            // abgeraeumt werden muessen.
            await ReminderPreferencesApplier.applyStoredSchedules()
        }

        // RootView's @Query auf [UserBodyProfile] beobachtet die Insert
        // und swappt automatisch auf MainTabView — kein Navigation-Push nötig.
    }

    // MARK: - Helpers + constants

    /// Fix "70,050003"-Bug: `roundsToWeightPrecision` ist NUR fuer die
    /// Gewichtsfelder `true` (Hoehe bleibt unveraendert). Rundet den
    /// geschriebenen Wert sofort auf 2 Nachkommastellen statt nur kosmetisch
    /// anzuzeigen, und zeigt nie unnoetige Nachkommastellen.
    @ViewBuilder
    private func decimalField(_ label: String, value: Binding<Double?>, roundsToWeightPrecision: Bool = false) -> some View {
        let displayValue: Binding<Double?> = roundsToWeightPrecision
            ? Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0?.rounded(toDecimals: 2) })
            : value
        let style: FloatingPointFormatStyle<Double> = roundsToWeightPrecision
            ? .number.precision(.fractionLength(0...2))
            : .number
        TextField(value: displayValue, format: style, prompt: Text(label)) {
            Text(label)
        }
        .decimalKeyboard()
    }

    private static let heightRange: ClosedRange<Double> = 100...250
    private var heightRangeHint: String {
        String(format: String(localized: "onboarding.body.heightRange", bundle: .module),
               Int(Self.heightRange.lowerBound), Int(Self.heightRange.upperBound))
    }
    private static let weightRange = BodyCalculations.plausibleWeightKg

    /// Default to "30 years ago today" — sensibler Mid-point für unbekannten User.
    private static var defaultBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -30, to: Date()) ?? Date()
    }

    private static var minBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -125, to: Date()) ?? Date.distantPast
    }
}

// MARK: - Previews

#if DEBUG
@available(iOS 17.0, macOS 14.0, *)
#Preview("Onboarding (leer)") {
    OnboardingView()
        .modelContainer(PreviewSeed.emptyContainer)
        .environment(HealthKitController())
        .environment(PRNotificationCenter())
}
#endif
#endif
