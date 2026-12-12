#if canImport(SwiftUI) && canImport(SwiftData) && canImport(UIKit)
import SwiftUI
import SwiftData
import DeltiqCore
import DeltiqData
import DeltiqHealth
import DeltiqActivities
import UniformTypeIdentifiers

/// First-launch profile setup as a three-step wizard:
///   1. **Apple Health verbinden** — optional Pre-Fill von Alter / Geschlecht /
///      Größe / Gewicht aus dem HK-Profil. User kann komplett überspringen.
///   2. **Persönliche Daten** — Sex / Geburtsdatum / Größe / aktuelles Gewicht
///      (Pflicht) / Zielgewicht. Werte sind vorbefüllt aus
///      Schritt 1, soweit HealthKit was lieferte.
///   3. **Präferenzen + Startplan** — Toggle für Wasser- und Mess-Reminder
///      (opt-in für Local Notifications) und Auswahl eines Trainingsplan-
///      Templates (optional, "Später" möglich).
///
/// Am Ende:
///   - `UserBodyProfile` wird inserted
///   - Initial `BodyMeasurement` mit dem aktuellen Gewicht (+ derived metrics)
///   - Reminder-Präferenzen in `@AppStorage`; Notification-Permission wird
///     angefragt, wenn mindestens ein Toggle aktiv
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
        case healthConnect
        case personalInfo
        case coachingStyle
        // P4.1 (Doc01 "gemeinsames Onboarding mit Hybrid-Ausdauerwahl und
        // optionalem Laufcoach"): NUR gezeigt wenn `trainingGoal` (direkt
        // oberhalb auf `.coachingStyle` gewaehlt) `.hybrid`/`.endurance`
        // ist - `goToNextStep`/`goToPreviousStep` ueberspringen ihn sonst.
        case enduranceModality
        case trainingHistory
        case equipmentPreferences
        case baselineCheck
        case preferencesAndPlan
    }

    private var needsEnduranceModalityStep: Bool {
        trainingGoal == .hybrid || trainingGoal == .endurance
    }

    @State private var step: Step = .healthConnect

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

    /// Flag fuer den HealthKit-DOB-Auto-Fill-Pfad. Frueher haben wir
    /// `birthDate == Self.defaultBirthDate` als Gate benutzt, das aber durch
    /// die Date()-Komponente in defaultBirthDate jedes Mal neue Millisekunden
    /// produziert und damit nie wahr ist. Deswegen wurde HK's DOB nie ueber-
    /// nommen, obwohl die snapshot.dateOfBirth-Daten korrekt waren.
    @State private var birthDateWasEdited: Bool = false

    @State private var trainingGoal: TrainingGoal = .hybrid
    @State private var coachingTone: CoachingTone = .analytical
    @State private var trainingFocus: TrainingFocus = .upperBody
    @State private var focusTouched = false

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
    @State private var showingBaselineCheck: Bool = false
    @State private var baselineEntryMode: BaselineCheckFlowView.EntryMode = .guidedTest

    // Smart-Onboarding-Epic Phase 3 (PLAN_EQUIPMENT_MATCHING_AUDIT.md):
    // dreiwertige Equipment-Erfassung. Bewusst OHNE Environment-Prefill —
    // "Ort ist nicht Ausstattung" (Audit 5.1): "Gym"/"Home-Gym" duerfen nie
    // automatisch Equipment als vorhanden markieren. Kein Profil existiert
    // hier noch, daher lokaler State statt direkt `UserBodyProfile` —
    // `finishOnboarding()` uebertraegt beides auf das neu angelegte Profil.
    @State private var equipmentProfile: UserEquipmentProfile = UserEquipmentProfile()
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
    /// abgeschlossen ist, gilt die Standardannahme. Angaben, die noch von einem frueheren Home-Gym-/Ohne-Equipment-Entwurf
    /// stammen ("Zurueck" und Ort wechseln, `equipmentProfile` bleibt bewusst vorbelegt), sind KEINE Ausschluesse fuer
    /// dieses Gym - der Resolver gibt ausdruecklich als nicht vorhanden gemeldete Geraete Vorrang vor der Annahme.
    private var individualEquipmentProfile: UserEquipmentProfile {
        environment == .gym && !equipmentProfileConfirmedComplete ? UserEquipmentProfile() : equipmentProfile
    }

>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
    @State private var enableWaterReminder: Bool = true
    @State private var enableMeasurementReminder: Bool = true
    @State private var selectedTemplate: ProgramTemplate?

    /// Smart-Onboarding-Epic Phase 5.4 (PLAN_SUBSTITUTION_ENGINE.md Abschnitt
    /// 4): die exakte, in der Vorschau gezeigte Auswahl (Basis/Variante,
    /// ggf. mit Substitutionen) — `finishOnboarding()` instanziiert GENAU
    /// das hier, nie eine neu abgeleitete Variante.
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
    @State private var showingPlanBuilder: Bool = false
    @State private var customPlanInput: PlanGeneratorInput?
    @State private var customPlanResult: PlanGenerator.Result?
    @State private var customPlanEnduranceModality: EnduranceModality?
    @State private var enduranceModality: EnduranceModality?

    /// P0 Onboarding-Planempfehlung: bewusstes "Ohne Plan starten". "Fertig" uebernimmt dann KEINE Empfehlung (weder
    /// Vorlage noch eigenen Plan); jede spaetere Auswahl (Vorlage, Builder) hebt es wieder auf.
    @State private var planSkipped: Bool = false
<<<<<<< HEAD
=======
    /// Die uebrigen Vorlagen sind eingeklappt; zugeklappt nennt der Titel die gewaehlte Vorlage.
    @State private var showingOtherPlans: Bool = false
    /// Der Builder startet direkt im Ergebnis (der empfohlene eigene Plan zum Ansehen/Anpassen) statt im Ziel-Schritt.
    @State private var builderStartsAtResult: Bool = false
    /// Evidenzbasierte Trainingsplanung (`WeeklyLoadPolicy`): freie Tage sind keine harten Einheiten. Hat der Nutzer mehr
    /// Tage gewaehlt, als die Empfehlung harte Einheiten vorsieht, erklaert die Karte das und er bestaetigt: Empfehlung oder
    /// (falls erlaubt) die Hoechstzahl. `nil` = noch nicht entschieden - "Fertig" bleibt dann gesperrt.
    @State private var frequencyChoice: FrequencyChoice?
    private enum FrequencyChoice { case recommended, maximum }

>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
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
    /// seedet die Reminder-Toggles aus bereits gespeicherten Praeferenzen
    /// statt sie hart auf `true` zu setzen. Bei einem GENUINEN Erst-
    /// Onboarding liefert `ReminderPreferences.load()` exakt dieselben
    /// Vorgabewerte (keine Keys vorhanden) — unveraendertes Verhalten. Bei
    /// einem ERZWUNGENEN Re-Onboarding (z.B. nach "App zuruecksetzen", das
    /// diese Keys bewusst NICHT loescht) wuerde `finishOnboarding()` weiter
    /// unten sonst die erhaltene Praeferenz mit dem hartkodierten
    /// Vorgabewert ueberschreiben, sobald der User die Toggles hier
    /// unveraendert laesst — genau der Bruch, den die Reset-Zusage
    /// ausschliesst.
    public init() {
        let existingReminderPreferences = ReminderPreferences.load()
        _enableWaterReminder = State(initialValue: existingReminderPreferences.waterEnabled)
        _enableMeasurementReminder = State(initialValue: existingReminderPreferences.measurementEnabled)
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
                    case .healthConnect:        healthConnectStep
                    case .personalInfo:         personalInfoStep
                    case .coachingStyle:        coachingStyleStep
                    case .enduranceModality:    enduranceModalityStep
                    case .trainingHistory:      trainingHistoryStep
                    case .equipmentPreferences: equipmentPreferencesStep
                    case .baselineCheck:        baselineCheckStep
                    case .preferencesAndPlan:   preferencesAndPlanStep
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.easeInOut(duration: 0.25), value: step)

                Divider()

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
            // ONBOARDING.md §1, Abschnitt 4): bei einem Ortswechsel bleibt
            // `equipmentProfile` selbst unangetastet ("nicht automatisch
            // loeschen oder ueberschreiben" — bisherige Angaben bleiben
            // vorausgefuellt), aber eine bereits abgeschlossene Bestaetigung
            // gilt NICHT automatisch fuer den neuen Ort weiter ("klaeren, ob
            // diese auch am neuen Ort gelten") — der jeweilige Equipment-
            // Schritt (Gym-Hinweis/Home-Gym-Editor/Kein-Equipment-Kurzfrage)
            // verlangt dadurch eine frische Bestaetigung fuer den neuen Ort.
            .onChange(of: environment) { _, _ in
                equipmentProfileConfirmedComplete = false
            }
            // Eine andere Tagezahl oder ein anderer Verlauf ist eine neue Abweichung - die Bestaetigung gilt nicht weiter.
            .onChange(of: weeklyGoal) { _, _ in
                frequencyChoice = nil
            }
            .onChange(of: resolvedExperienceTrack) { _, _ in
                frequencyChoice = nil
            }
<<<<<<< HEAD
            // DEL-056: Plan-Detail-Sheet. Wird auf Step 3 geoeffnet, wenn der
            // User einen Template-Row antippt. Adopt-Button finalisiert die
            // Auswahl und triggert direkt das Onboarding-Finish — sonst
            // muesste der User noch ein zweites Mal auf "Fertig" tippen.
=======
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
                                Text("common.close", bundle: .module)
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
            .sheet(isPresented: $showingPlanBuilder) {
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
                preseededExperience: (resolvedExperienceTrack ?? .experienced).asExperienceLevel.asDifficultyLevel,
                preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile,
                preseededExperienceTrack: resolvedExperienceTrack,
                preseededFirstWeekIntensity: onboardingFirstWeekIntensity,
                preseededUseMaximumTrainingDays: frequencyChoice == .maximum,
>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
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

<<<<<<< HEAD
            // P0 Onboarding-Planempfehlung: findet der Katalog KEINE passende Vorlage, entsteht der Plan hier aus den
            // Antworten (Core: `OnboardingPlanRecommender`) - frueher stand an dieser Stelle nur ein Builder-Knopf, und
            // 38 von 70 Kombinationen aus Ziel x Tage x Einsteiger/Wiedereinsteiger endeten ohne jeden Plan.
            // Nur wenn auch der Generator nichts liefern kann, bleibt ein sichtbarer Konflikt mit Loesungswegen.
=======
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
                    builderStartsAtResult = false
                    showingPlanBuilder = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.accentColor.gradient)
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
>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
    private var planMatchAnswers: QuizAnswers {
        planRequest.quizAnswers
    }

    /// P0 Onboarding-Planempfehlung: ALLE Antworten, die in die Planempfehlung eingehen - EINE Eingabe fuer das
    /// Vorlagen-Ranking, den aus den Antworten erzeugten Plan und die Testmatrix (`OnboardingPlanRequest`, Core).
<<<<<<< HEAD
    /// Smart-Onboarding-Epic Phase 4 / Review PR #309 Runde 5 (Issue #308): der EFFEKTIVE Planungskontext geht mit
=======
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
                        .foregroundStyle(.white)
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
    /// `template.days` (Basis-Variante) statt der equipment-aufgeloesten
    /// `ResolvedPlanSelection`: eine Substitution ersetzt ausschliesslich
    /// Uebungen INNERHALB eines Tages, nie dessen Typ/Reihenfolge — fuer eine
    /// reine Tagtyp-Vorschau macht das keinen Unterschied, spart hier aber den
    /// vollen Substitutions-Resolve nur fuers Teaser-Rendering. `LazyVGrid`
    /// statt horizontalem `ScrollView`, damit keine verschachtelte
    /// Scroll-Geste innerhalb des tappbaren Karten-`Button` entsteht.
    @ViewBuilder
    private func firstWeekPreview(_ template: ProgramTemplate) -> some View {
        firstWeekPreview(days: template.days)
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
                            .foregroundStyle(.white)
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
        .foregroundStyle(Color.deltiqOrange)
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
            .foregroundStyle(.white)
            .frame(width: 48, height: 48)
            .background(Color.accentColor.gradient)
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
            .foregroundStyle(Color.deltiqOrange)
            .clipShape(Capsule())
    }

    // Template-Pfad und
    // Custom-Plan-Pfad schliessen sich gegenseitig aus - jede Bestaetigung
    // des einen Pfads verwirft den bereits begonnenen anderen Pfad.
    private func clearCustomPlan() {
        customPlanInput = nil
        customPlanResult = nil
        customPlanEnduranceModality = nil
    }

    private func clearSelectedTemplate() {
        selectedTemplate = nil
    }

    // MARK: - Navigation buttons

    @ViewBuilder
    private var stepNavigationBar: some View {
        HStack {
            if step != .healthConnect {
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
            .buttonStyle(.borderedProminent)
            .disabled(!canAdvance || isFinishingOnboarding)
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
        case .healthConnect:
            // HealthKit ist optional — immer weiter erlaubt.
            return true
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
        case .baselineCheck:
            // Start-Check-Epic: "nie ein Gate" — Test, Selbsteinschaetzung
            // und "Spaeter" sind alle gleichwertig gueltige Abschluesse.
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
        case .healthConnect, .personalInfo, .coachingStyle, .enduranceModality, .trainingHistory, .baselineCheck:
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

    // MARK: - Validation

    private func validatePersonalInfo() -> Bool {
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
        }
        switch snapshot.sex {
        case .male:    profileSex = .male
        case .female:  profileSex = .female
        case .other, .notSet: break
        }
        if heightCm == nil, let hc = snapshot.heightCm { heightCm = hc }
        if currentWeightKg == nil, let wk = snapshot.weightKg { currentWeightKg = wk }

        healthKitDataLoaded = true
    }

    // MARK: - Finish + save

    @State private var isFinishingOnboarding = false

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
        // welcher Pfad sie ausloest.
        guard !isFinishingOnboarding else { return }
        isFinishingOnboarding = true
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
<<<<<<< HEAD
=======
        profile.trainingFocus = trainingFocus
>>>>>>> d5aad92ed4c634cd2c833c7743eaa190963192cf
        profile.equipmentProfileConfirmedComplete = equipmentProfileConfirmedComplete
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
        // durchlaufene Screen der App. `profileDidSave` gated die
        // optionalen Plan-Zweige: ein Plan auf einem nicht persistierten
        // Profil zu erzeugen waere ohnehin sinnlos.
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

        let profileDidSave: Bool
        do {
            try modelContext.save()
            profileDidSave = true
        } catch {
            profileDidSave = false
            // Audit B7: ein beabsichtigter Plan entfaellt hier still (beide Zweige unten haengen
            // an `profileDidSave`) - der Nutzer bekommt denselben Dashboard-Hinweis wie bei einem
            // Plan-Speicherfehler.
            if selectedTemplate != nil || customPlanInput != nil || recommendedTemplate != nil {
                OnboardingPlanCreationNotice.markFailed()
            }
        }

        // 3) Plan-Template (optional). ProgramInstantiator deaktiviert
        //    automatisch andere Pläne — bei einem frischen Profil eh leer.
        // `selectedWeekdays` kommt aus dem DayPickerSheet. Wenn der
        //    User direkt "Fertig" ohne Plan drueckt, ist die Liste leer und
        //    der Instantiator nutzt seine Defaults (defaultWeekdays(for:)).
        if profileDidSave, let template = Self.templateToAdopt(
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
        } else if profileDidSave, let customPlanInput, let customPlanResult {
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
    private static let weightRange: ClosedRange<Double> = 20...400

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
