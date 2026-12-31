import Foundation

/// README 2.20: "Trainingsart" fuer den Plan-Generator ("Plan bauen"). Kein
/// Feld in der Uebungsbibliothek - eine reine Wizard-Vokabel, die der
/// Generator auf Filterkriterien abbildet: die Kraft-Kinds mappen 1:1
/// auf `Equipment`-Faelle, die zwei Cardio-Kinds haben keine Entsprechung
/// in der Library (siehe `PlanGenerator.cardioCandidates`, das ueber
/// `isCardio` + Lauf-Zonen-Namen statt Equipment filtert).
public enum TrainingTypeKind: String, Codable, Sendable, CaseIterable {
    case barbell
    case dumbbell
    case kettlebell
    case machine
    case cable
    case band
    case bodyweight
    case running
    case cycling

    public var isCardio: Bool {
        self == .running || self == .cycling
    }

    /// `nil` fuer die beiden Cardio-Kinds - dort filtert der Generator
    /// stattdessen ueber `isCardio` + Namens-Zugehoerigkeit.
    public var equipmentFilter: Equipment? {
        switch self {
        case .barbell:    return .barbell
        case .dumbbell:   return .dumbbell
        case .kettlebell: return .kettlebell
        case .machine:    return .machine
        case .cable:      return .cable
        case .band:       return .band
        case .bodyweight: return .bodyweight
        case .running, .cycling: return nil
        }
    }

    /// Lokalisierungs-KEY fuer die Schritt-1-Auswahlzeile (nicht aufgeloester
    /// Text - `DeltiqCore` hat kein `Bundle.module`, siehe
    /// `PlanGenerator`-Datei-Kommentar). Die Wizard-UI in DeltiqUI loest
    /// das via `String(localized: String.LocalizationValue(kind.titleKey), bundle: .module)`
    /// auf. Getrennt von `PlanGenerator`s internen, hartcodiert-deutschen
    /// Tages-Titel-Woertern (`germanTypeLabel`) - dort geht es um bereits
    /// erzeugte Plan-Inhalte (System-Name-Konvention), hier um die
    /// UI-Auswahlliste selbst (soll wie jede andere Auswahlliste EN/TR
    /// zeigen).
    public var titleKey: String {
        switch self {
        case .barbell:    return "planBuilder.type.barbell"
        case .dumbbell:   return "planBuilder.type.dumbbell"
        case .kettlebell: return "planBuilder.type.kettlebell"
        case .machine:    return "planBuilder.type.machine"
        case .cable:      return "planBuilder.type.cable"
        case .band:       return "planBuilder.type.band"
        case .bodyweight: return "planBuilder.type.bodyweight"
        case .running:    return "planBuilder.type.running"
        case .cycling:    return "planBuilder.type.cycling"
        }
    }
}

/// README 2.20: eine Trainingsart-Auswahl aus Schritt 1 des Assistenten -
/// "3 Tage Kettlebell, 45 Min., Geuebt".
public struct PlanGeneratorTypeSelection: Codable, Sendable, Hashable {
    public let kind: TrainingTypeKind
    public let daysPerWeek: Int
    public let sessionDurationMinutes: Int
    public let experience: DifficultyLevel

    /// README 2.35: nur fuer `.running`/`.cycling` abgefragt (Schritt 1 blendet
    /// den Picker fuer die vier Kraft-Arten aus) - `nil` heisst "Saetze & Wdh."
    /// (heutiges Verhalten, unveraendert). `Optional` mit Default `nil` decodiert
    /// bei fehlendem JSON-Key automatisch zu `nil`, also bleiben bereits
    /// gespeicherte `generatorInputRaw`-Snapshots (vor diesem Feld) fuer "neu
    /// rechnen" ohne Migration lesbar.
    public let timeFormat: WorkoutTimeFormat?

    /// Device-Bugreport ("Plan wird nach Geraeteart statt Trainingstagen
    /// aufgeteilt"): mehrere gewaehlte Kraft-Gerätearten (z. B. Kurzhantel +
    /// Kettlebell) sollen EINEN gemeinsamen Uebungspool fuer alle Tage dieser
    /// Selection bilden, statt dass jede Geraeteart ihre eigenen exklusiven
    /// Tage bekommt. `nil`/leer heisst: nur `kind.equipmentFilter` gilt
    /// (unveraendertes Verhalten bei genau einer Geraeteart). Wie
    /// `timeFormat` oben decodiert ein fehlender Key in bereits gespeicherten
    /// `generatorInputRaw`-Snapshots automatisch zu `nil` - "Neu rechnen"
    /// bleibt fuer alte Plaene ohne Migration lesbar.
    public let equipmentPool: Set<Equipment>?

    public init(
        kind: TrainingTypeKind,
        daysPerWeek: Int,
        sessionDurationMinutes: Int,
        experience: DifficultyLevel,
        timeFormat: WorkoutTimeFormat? = nil,
        equipmentPool: Set<Equipment>? = nil
    ) {
        self.kind = kind
        self.daysPerWeek = daysPerWeek
        self.sessionDurationMinutes = sessionDurationMinutes
        self.experience = experience
        self.timeFormat = timeFormat
        self.equipmentPool = equipmentPool
    }
}

extension PlanGeneratorTypeSelection {
    /// Review GE1-12: gespeicherte Staende kommen auch aus Sicherungen. Eine negative Tageszahl bricht
    /// `0..<daysPerWeek` ab, eine riesige laesst Speicher und Rechnung volllaufen.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try values.decode(TrainingTypeKind.self, forKey: .kind),
            daysPerWeek: min(max(try values.decode(Int.self, forKey: .daysPerWeek), 0), 7),
            sessionDurationMinutes: min(max(try values.decode(Int.self, forKey: .sessionDurationMinutes), 0), 600),
            experience: try values.decode(DifficultyLevel.self, forKey: .experience),
            timeFormat: try values.decodeIfPresent(WorkoutTimeFormat.self, forKey: .timeFormat),
            equipmentPool: try values.decodeIfPresent(Set<Equipment>.self, forKey: .equipmentPool)
        )
    }
}

/// README 2.20: gesammelte Antworten aus Schritt 1+2 des "Plan bauen"-
/// Assistenten. Wird als JSON auf `TrainingPlan.generatorInputRaw`
/// gespeichert, damit "neu rechnen" spaeter weiss, wonach gerechnet wurde -
/// gleiches Prinzip wie die `*Snapshot`-Felder auf `WorkoutSession`/
/// `ExerciseLog` (JSON statt Struct-Relationship, weil SwiftData keine
/// Codable-Structs direkt als Attribut speichert).
public struct PlanGeneratorInput: Codable, Sendable, Hashable {
    public let selections: [PlanGeneratorTypeSelection]
    public let equipmentPreferences: Set<Equipment>
    public private(set) var usesFixedWeekdays: Bool
    /// Nur relevant wenn `usesFixedWeekdays == true`. Apple-Calendar-Schema
    /// (1 = Sonntag ... 7 = Samstag), gleiche Konvention wie
    /// `ProgramInstantiator.instantiate(selectedWeekdays:)`.
    public private(set) var fixedWeekdays: [Int]
    /// Trainingsziel fuer score-basierte Uebungsauswahl in
    /// `PlanGenerator.strengthCandidates` — `nil` (Bestandsplaene vor diesem
    /// Feld) waehlt den balancierten `.functional`-Pfad. Fehlender JSON-Key
    /// decodiert automatisch zu `nil`, "Neu rechnen" bleibt ohne Migration.
    public let trainingGoal: TrainingGoal?

    /// Evaluated baseline bands from the onboarding assessment. `nil`
    /// means no test was taken (existing plans, skipped assessment). Missing JSON
    /// key decodes to `nil` automatically — backward compatible.
    public let baselineBands: BaselineBands?

    /// Antwort auf die Sicherheitsfrage des Start-Checks, aus dem die Baender stammen: die Baender allein sagen nicht,
    /// ob "sehr niedrig" von Beschwerden kommt. Bei `.flagged` fuellt der Generator keine Grunduebungen auf.
    /// `nil` (nie gefragt, kein Check, Bestandsplaene, fehlender JSON-Key) = wie bisher.
    public let baselineSafetyStatus: SafetyStatus?

    /// Unabhaengiges Review PR #309 ("Generator ignoriert EquipmentRequirements",
    /// Issue #308): das aufgeloeste, feinkoernige Nutzerprofil (dasselbe, das
    /// `PlanMatchmaker`/`PlanSelectionResolver` fuer den Katalog-Pfad schon immer
    /// verwenden) — `PlanGenerator.strengthCandidates` prueft damit zusaetzlich
    /// zur groben `Equipment`-Kategorie auch `ExerciseTemplateSpec.
    /// equipmentRequirement` (Landmine/Trap-Bar/Battle Ropes/Medizinball etc.),
    /// bevor eine Uebung ausgewaehlt wird. `nil` (Bestandsplaene vor diesem Feld,
    /// fehlender JSON-Key) behaelt das bisherige Verhalten exakt bei — nur die
    /// grobe Kategorie zaehlt, keine zusaetzliche Pruefung (siehe
    /// `PlanGenerator.strengthCandidates`-Filter).
    public private(set) var equipmentProfile: UserEquipmentProfile?

    /// Phase 3 Teil 2 (Issue #310, "Erfahrung und Wiedereinstieg"): der aus dem
    /// Onboarding hergeleitete `ExperienceTrack` (Starter/Wiedereinsteiger/
    /// Erfahren). `PlanGenerator` dosiert damit das Kraftvolumen - ein
    /// Wiedereinsteiger bekommt einen Satz weniger und mehr RIR-Puffer als ein
    /// Anfaenger derselben Schwierigkeitsstufe. `nil` (Bestandsplaene, fehlender
    /// JSON-Key) behaelt das bisherige Verhalten exakt bei.
    public let experienceTrack: ExperienceTrack?

    /// Schwerpunkt-Phase B: gespeichert, ohne Wirkung auf Auswahl (Phase C). `nil` = kein Fokus.
    public let trainingFocus: TrainingFocus?

    /// #318 Punkt 9: "Wie anstrengend darf die erste Woche sein?" aus dem Start-Check. `.veryEasy` dosiert wie bei
    /// einem Wiedereinsteiger (`ReturnerDosing`: ein Satz weniger, ein RIR mehr) - einmal, nie zusaetzlich zum
    /// Wiedereinsteiger-Track. Wird nur vom Onboarding gesetzt (der Wunsch gehoert zu dem Plan, der dort entsteht);
    /// `nil` (alle anderen Wege, Bestandsplaene, fehlender JSON-Key) laesst das Verhalten exakt wie bisher.
    public let firstWeekIntensity: FirstWeekIntensity?

    /// P0 Onboarding-Planempfehlung (`WeeklyLoadPolicy`): so viele der verfuegbaren Tage sind "Aktive Erholung" statt
    /// harter Trainingstage - `selections` tragen nur die harten Tage. Muss im gespeicherten Input stehen, damit
    /// "Neu rechnen" dieselbe Woche wiederherstellt. `nil` (alle Bestandsplaene, fehlender JSON-Key, die allermeisten
    /// Eingaben) = keine Erholungstage, Verhalten exakt wie bisher.
    public let activeRecoveryDays: Int?

    /// `activeRecoveryDays`, auf eine Woche begrenzt (Review GE1-12).
    public var recoveryDayCount: Int { min(max(activeRecoveryDays ?? 0, 0), 7) }

    public init(
        selections: [PlanGeneratorTypeSelection],
        equipmentPreferences: Set<Equipment>,
        usesFixedWeekdays: Bool,
        fixedWeekdays: [Int] = [],
        trainingGoal: TrainingGoal? = nil,
        baselineBands: BaselineBands? = nil,
        baselineSafetyStatus: SafetyStatus? = nil,
        equipmentProfile: UserEquipmentProfile? = nil,
        experienceTrack: ExperienceTrack? = nil,
        firstWeekIntensity: FirstWeekIntensity? = nil,
        activeRecoveryDays: Int? = nil,
        trainingFocus: TrainingFocus? = nil
    ) {
        self.selections = selections
        self.equipmentPreferences = equipmentPreferences
        self.usesFixedWeekdays = usesFixedWeekdays
        self.fixedWeekdays = fixedWeekdays
        self.trainingGoal = trainingGoal
        self.baselineBands = baselineBands
        self.baselineSafetyStatus = baselineSafetyStatus
        self.equipmentProfile = equipmentProfile
        self.experienceTrack = experienceTrack
        self.firstWeekIntensity = firstWeekIntensity
        self.activeRecoveryDays = activeRecoveryDays
        self.trainingFocus = trainingFocus
    }

    /// `true`, wenn beide Eingaben denselben Wochenvorschlag ergeben. Die festen Wochentage zaehlen dafuer nicht:
    /// `PlanGenerator` liest sie nicht, sie werden erst beim Anlegen des Plans vergeben (Review PL1-05).
    public func generatesSameWeek(as other: PlanGeneratorInput) -> Bool {
        var own = self
        own.usesFixedWeekdays = other.usesFixedWeekdays
        own.fixedWeekdays = other.fixedWeekdays
        return own == other
    }

    public func withBaselineBands(_ bands: BaselineBands?) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: selections,
            equipmentPreferences: equipmentPreferences,
            usesFixedWeekdays: usesFixedWeekdays,
            fixedWeekdays: fixedWeekdays,
            trainingGoal: trainingGoal,
            baselineBands: bands,
            baselineSafetyStatus: baselineSafetyStatus,
            equipmentProfile: equipmentProfile,
            experienceTrack: experienceTrack,
            firstWeekIntensity: firstWeekIntensity,
            activeRecoveryDays: activeRecoveryDays,
            trainingFocus: trainingFocus
        )
    }

    /// Kopie, die NUR das Equipment-Profil festhaelt, gegen das der Plan gerade gebaut wurde
    /// (`PlanGeneratorInstantiator.build`). Anders als `withEquipmentProfile` leitet sie weder Trainingsart noch
    /// `equipmentPreferences` neu ab. Bewusst eine Kopie von `self` statt eines Neuaufbaus: der liess schon einmal
    /// ein spaeter ergaenztes Feld weg (`trainingFocus`), und "Neu rechnen" rechnete ausgewogen.
    public func stampingEquipmentProfile(_ profile: UserEquipmentProfile) -> PlanGeneratorInput {
        var copy = self
        copy.equipmentProfile = profile
        return copy
    }

    /// Phase-2-Spezifikation, Punkt 10: Kopie mit einem frisch
    /// aufgeloesten Equipment-Profil ueberschrieben — genutzt von
    /// `PlanGeneratorInstantiator.recalculate`, damit "neu rechnen" seither
    /// geaendertes Equipment beruecksichtigt statt das bei der urspruenglichen
    /// Erzeugung eingefrorene Profil zu wiederholen.
    ///
    /// Unabhaengiges Review PR #309 ("Equipment-Wechsel bei Recalculate", Issue
    /// #308): das neue Profil allein zu uebernehmen reicht NICHT — jede
    /// Kraft-Selection trug bisher weiter ihr `kind`/`equipmentPool` von der
    /// URSPRUENGLICHEN Erzeugung (z.B. `.dumbbell`), und `PlanGenerator.
    /// strengthCandidates` filtert ZUERST grob nach genau diesem alten `kind`,
    /// bevor das neue Profil ueberhaupt zum Zug kommt — ein Wechsel z.B. von
    /// Kurzhantel zu Widerstandsbaendern liess den Kandidaten-Pool fuer diese
    /// Selection dadurch leer laufen, ganz gleich wie vollstaendig das neue
    /// Profil war; die betroffenen Tage wurden von `recalculate` anschliessend
    /// stillschweigend uebersprungen (siehe dortige `skippedDueToUnresolvable-
    /// EquipmentCount`-Zaehlung). Leitet deshalb `kind`/`equipmentPool` jeder
    /// NICHT-Cardio-Selection aus dem neuen Profil neu ab — dieselbe
    /// Prioritaets-Logik wie bei der Erst-Erzeugung (`GoalDrivenPlanSelection-
    /// Builder.preferredStrengthKind(s)`), NICHT `makeSelections` (das wuerde
    /// Tagesanzahl/Dauer/Erfahrung pro Selection neu verteilen statt sie zu
    /// erhalten). Trainingsziel/Baseline/feste Wochentage (auf `input` selbst)
    /// sowie Tagesanzahl/Dauer/Erfahrung und Ausdauerdisziplin (pro Selection
    /// unveraendert durchgereicht bzw. durch den Cardio-Ausschluss direkt
    /// erhalten) bleiben dadurch exakt die unveraenderte historische
    /// Aufzeichnung. Aktualisiert zusaetzlich das oberste `equipmentPreferences`
    /// (vorher ebenfalls stehengelassen, obwohl `PlanGenerator.generate` es
    /// selbst nicht liest — andere/kuenftige Konsumenten duerfen sich trotzdem
    /// auf den aktuellen Stand verlassen koennen).
    ///
    /// Review GE2-08: eine bewusst gewaehlte Art bleibt, solange das neue Profil alles dafuer hat. Neu abgeleitet wird
    /// nur, wenn sie nicht mehr geht oder der Plan der obersten Art des alten Profils gefolgt ist - dann wirkt auch
    /// eine Erweiterung.
    public func withEquipmentProfile(_ profile: UserEquipmentProfile) -> PlanGeneratorInput {
        let preferences = profile.legacyEquipmentPreferences
        let storedTopKind = equipmentProfile.map {
            GoalDrivenPlanSelectionBuilder.preferredStrengthKind(from: $0.legacyEquipmentPreferences)
        }
        let strengthKinds = GoalDrivenPlanSelectionBuilder.preferredStrengthKinds(from: preferences)
        let newKind = GoalDrivenPlanSelectionBuilder.preferredStrengthKind(from: preferences)
        let newPool: Set<Equipment>? = strengthKinds.count > 1 ? Set(strengthKinds.compactMap(\.equipmentFilter)) : nil

        let reDerivedSelections = selections.map { selection -> PlanGeneratorTypeSelection in
            guard !selection.kind.isCardio else { return selection }
            let used = selection.equipmentPool ?? Set([selection.kind.equipmentFilter].compactMap { $0 })
            if used.isSubset(of: preferences), selection.kind != storedTopKind, selection.kind != newKind {
                return selection
            }
            return PlanGeneratorTypeSelection(
                kind: newKind,
                daysPerWeek: selection.daysPerWeek,
                sessionDurationMinutes: selection.sessionDurationMinutes,
                experience: selection.experience,
                timeFormat: selection.timeFormat,
                equipmentPool: newPool
            )
        }

        return PlanGeneratorInput(
            selections: reDerivedSelections,
            equipmentPreferences: preferences,
            usesFixedWeekdays: usesFixedWeekdays,
            fixedWeekdays: fixedWeekdays,
            trainingGoal: trainingGoal,
            baselineBands: baselineBands,
            baselineSafetyStatus: baselineSafetyStatus,
            equipmentProfile: profile,
            experienceTrack: experienceTrack,
            firstWeekIntensity: firstWeekIntensity,
            activeRecoveryDays: activeRecoveryDays,
            trainingFocus: trainingFocus
        )
    }

    /// Audit A4: Kopie mit dem AKTUELLEN Baseline-/Erfahrungsstand des Nutzers. `nil` heisst "keine neue
    /// Aussage" und laesst den gespeicherten Wert stehen (nie ein Zuruecksetzen) - ohne diese Auffrischung
    /// ignorierte "Neu rechnen" einen seit der Erzeugung neu gemachten Start-Check und einen geaenderten
    /// Track dauerhaft. Die Antwort auf die Sicherheitsfrage gehoert zu den Baendern: kommen neue, gilt ihre, auch `nil`.
    public func refreshing(
        baselineBands newBands: BaselineBands?, baselineSafetyStatus newStatus: SafetyStatus? = nil,
        experienceTrack newTrack: ExperienceTrack?
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: selections,
            equipmentPreferences: equipmentPreferences,
            usesFixedWeekdays: usesFixedWeekdays,
            fixedWeekdays: fixedWeekdays,
            trainingGoal: trainingGoal,
            baselineBands: newBands ?? baselineBands,
            baselineSafetyStatus: newBands == nil ? baselineSafetyStatus : newStatus,
            equipmentProfile: equipmentProfile,
            experienceTrack: newTrack ?? experienceTrack,
            firstWeekIntensity: firstWeekIntensity,
            activeRecoveryDays: activeRecoveryDays,
            trainingFocus: trainingFocus
        )
    }

    /// Kopie mit den Werten, die der Plan-Builder selbst aus einem Start-Check uebernimmt - fuer einen Check, der
    /// erst nach dem Bauen kommt (`PlanGenerator.applyingStartCheck`). Anders als `refreshing` ersetzt sie alle immer.
    public func withStartCheck(
        bands: BaselineBands, safetyStatus: SafetyStatus?, firstWeekIntensity newIntensity: FirstWeekIntensity
    ) -> PlanGeneratorInput {
        PlanGeneratorInput(
            selections: selections,
            equipmentPreferences: equipmentPreferences,
            usesFixedWeekdays: usesFixedWeekdays,
            fixedWeekdays: fixedWeekdays,
            trainingGoal: trainingGoal,
            baselineBands: bands,
            baselineSafetyStatus: safetyStatus,
            equipmentProfile: equipmentProfile,
            experienceTrack: experienceTrack,
            firstWeekIntensity: newIntensity,
            activeRecoveryDays: activeRecoveryDays,
            trainingFocus: trainingFocus
        )
    }

    /// Audit B5: "Feste Wochentage" ist erst dann eine vollstaendige Antwort, wenn genau so viele Tage
    /// gewaehlt sind, wie der Plan Trainingstage hat. Sonst verwirft `ProgramInstantiator` die gesamte
    /// Auswahl still und nimmt Standardtage.
    public static func hasCompleteWeekdayChoice(usesFixedWeekdays: Bool, chosenCount: Int, dayCount: Int) -> Bool {
        !usesFixedWeekdays || chosenCount == dayCount
    }

    /// Alle Tage der Woche: harte Tage der `selections` plus `activeRecoveryDays`.
    public var totalDaysPerWeek: Int {
        selections.reduce(0) { $0 + $1.daysPerWeek } + (activeRecoveryDays ?? 0)
    }
}

/// Handoff "Lauf-Coaching - Machbarkeits-Check": Herkunft eines `TrainingPlan`.
/// Zweck ist rein die Wiedererkennung "existiert fuer dieses Ziel schon ein
/// angenommener Coach-Plan" auf Dashboard/Plan-Tab/Profil - die eigentliche
/// Unterdrueckung laeuft aber ueber den Fingerprint auf
/// `UserBodyProfile.cardioFeasibilityDismissedFingerprint`
/// (`CardioFeasibilityCalculator.suppressionFingerprint`), nicht ueber eine
/// Suche nach diesem Fall hier - siehe Kommentar dort.
public enum GenerationSource: String, Codable, Sendable, CaseIterable {
    case manual
    case planBuilder
    case cardioCoach
}
