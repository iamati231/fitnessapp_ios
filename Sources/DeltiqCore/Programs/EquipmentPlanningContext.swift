import Foundation

/// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md):
/// "Ort ist nicht Ausstattung" (Phase 3) bleibt gültig — ein gewählter
/// Trainingsort darf nie automatisch eine Equipment-BESTÄTIGUNG erzeugen.
/// Für Gym-User ohne individuelle Einrichtung erlaubt die Vorgabe trotzdem
/// eine reine PLANUNGSANNAHME (ein übliches Studio), die für Matching/
/// Vorschau wie ein Profil wirkt, aber niemals als bestätigt dargestellt
/// oder gespeichert wird. `source` trägt genau diese Unterscheidung NEBEN
/// dem unveränderten, weiterhin dreiwertigen `UserEquipmentProfile` — bewusst
/// kein viertes `EquipmentAvailability`-Fall (siehe Audit-Doc §1: ein
/// pervasiv genutzter, teils persistierter Typ anzufassen wäre für eine an
/// einer einzigen Stelle entstehende Annahme unverhältnismäßig).
public enum EquipmentPlanningSource: String, Sendable, Equatable {
    /// Erfassung abgeschlossen (`UserEquipmentProfile.confirmRemainingAsUnavailable`
    /// ist gelaufen) — jedes Item ist explizit entschieden.
    case confirmed
    /// Gym gewählt, (noch) nicht individuell eingerichtet — `effectiveProfile`
    /// ist die Standard-Gym-Annahme, überlagert von ausdrücklichen Ausschlüssen
    /// des Nutzers (`.unavailable`). NIE als "bestätigt" darstellen.
    case gymAssumption
    /// Home-Gym/Kein Equipment, Erfassung läuft noch, oder "später
    /// entscheiden" — `effectiveProfile` ist unverändert das real (teilweise)
    /// erfasste Profil, identisch zum Verhalten vor Phase 6.
    case unconfirmed
}

/// Der fuer Matching/Vorschau/Instanziierung tatsaechlich zu verwendende
/// Equipment-Kontext. Ersetzt NICHT `UserEquipmentProfile` als Datenquelle
/// (keine zweite Equipment-Datenquelle) — `effectiveProfile` wird bei jedem
/// Aufruf aus den bereits persistierten Feldern (`environment`,
/// `equipmentProfile`, `equipmentProfileConfirmedComplete`) frisch berechnet.
public struct EquipmentPlanningContext: Sendable, Equatable {
    public let effectiveProfile: UserEquipmentProfile
    public let source: EquipmentPlanningSource

    public init(effectiveProfile: UserEquipmentProfile, source: EquipmentPlanningSource) {
        self.effectiveProfile = effectiveProfile
        self.source = source
    }

    /// `true` ausschließlich für die Gym-Planungsannahme — steuert, ob die UI
    /// "Für ein übliches Fitnessstudio geplant" statt "Equipment passend" /
    /// "Equipment angepasst" / "Equipment fehlt" zeigen muss (Vorgabe: nie
    /// "Equipment bestätigt" / "Alle Geräte vorhanden" für eine Annahme).
    public var isAssumption: Bool { source == .gymAssumption }

    /// Phase 4: grobe `Equipment`-Kategorien, mit denen der Plan-Builder
    /// im Onboarding vorbelegt wird. Abgeleitet aus dem EFFEKTIVEN Profil (inkl.
    /// Gym-Planungsannahme) - nicht aus der rohen, bis zur Bestaetigung leeren
    /// Legacy-Projektion: ein Gym-Nutzer ohne individuelle Einrichtung bekam sonst
    /// vom Builder einen reinen Koerpergewichtsplan, waehrend Matching und Vorschau
    /// fuer ihn ein vollstaendiges Studio annahmen (Persona "Gym, Abnehmen, 2 Tage").
    public var builderEquipmentPreferences: Set<Equipment> {
        effectiveProfile.legacyEquipmentPreferences
    }

    /// Das Profil fuer den Abgleich bestehender Plaene. Ein Home-Gym, in dem noch nichts angekreuzt ist, heisst
    /// "nicht erfasst", nicht "nichts vorhanden": `nil`, sonst schriebe Neuberechnen die Plaene auf Koerpergewicht um.
    /// Bei "Kein Equipment" sagt ein leeres Profil genau das.
    public func statedProfile(at environment: EnvironmentType) -> UserEquipmentProfile? {
        environment == .homeGym && source == .unconfirmed && effectiveProfile.availability.isEmpty ? nil : effectiveProfile
    }
}

/// Angaben je Trainingsort, solange eine Erfassung offen ist. Was fuer einen Ort angekreuzt oder vorbelegt ist,
/// gilt nicht fuer einen anderen - sonst startete das Home-Gym mit der kompletten Studio-Auswahl. Beim
/// Zurueckwechseln stehen die Angaben des Ortes wieder da.
public struct LocationDrafts<Draft> {
    private var drafts: [EnvironmentType: Draft] = [:]

    public init() {}

    /// Merkt `current` fuer `old` und liefert den gemerkten Stand von `new`, sonst `start`.
    public mutating func switchLocation(from old: EnvironmentType, to new: EnvironmentType, current: Draft, start: Draft) -> Draft {
        drafts[old] = current
        return drafts[new] ?? start
    }
}

public enum EquipmentPlanningResolver {
    /// `individualProfile`/`confirmedComplete` sind exakt die Werte, die
    /// Onboarding und `UserBodyProfile` ohnehin schon führen — keine neuen
    /// Eingaben, nur eine neue Zusammenführung.
    public static func resolve(
        environment: EnvironmentType,
        individualProfile: UserEquipmentProfile,
        confirmedComplete: Bool
    ) -> EquipmentPlanningContext {
        // Eine abgeschlossene Erfassung gewinnt immer — auch im Gym, sobald
        // der User "Ausstattung anpassen" durchlaufen und bestätigt hat, gibt
        // es keine Lücke mehr, die eine Annahme füllen müsste (Vorgabe:
        // "individuell bestätigte Angaben haben Vorrang").
        if confirmedComplete {
            return EquipmentPlanningContext(effectiveProfile: individualProfile, source: .confirmed)
        }
        if environment == .gym {
            // P0 Evidenzbasierte Planung (vereinfachtes Gym-Onboarding): "Individuell ausgeschlossene Geraete haben
            // immer Vorrang". Die Standardannahme ersetzt nie eine ausdrueckliche Angabe des Nutzers - ein Geraet, das
            // er als nicht vorhanden gemeldet hat (z.B. beim Ersetzen einer Uebung: "dieses Geraet nicht mehr
            // einplanen"), bleibt auch OHNE abgeschlossene Erfassung ausgeschlossen. Nur `.unavailable` ueberlagert:
            // `.unknown` und `.available` aendern die Annahme nicht, und sie bleibt eine Annahme (`.gymAssumption`).
            // Der Aufrufer reicht fuer ein Gym nur Angaben durch, die zu diesem Gym gehoeren (Onboarding: siehe
            // `OnboardingView.individualEquipmentProfile`).
            // Die Annahme ist `gymAssumption` (ohne Kettlebell/Widerstandsband), nicht das volle `gymFull`.
            // Ein gespeichertes `.available` fuer diese Zusatzgeraete (u.a. aus der frueheren Editor-Vorbelegung) aendert
            // sie weiterhin nicht - erst eine bestaetigte Ausstattung (oben) oder die ausdrueckliche Auswahl im
            // Plan-Assistenten (`UserEquipmentProfile.admitting(categories:)`) nimmt sie auf.
            var assumed = UserEquipmentProfile.gymAssumption
            for item in EquipmentItem.allCases where individualProfile.availability(for: item) == .unavailable {
                assumed.availability[item] = .unavailable
            }
            return EquipmentPlanningContext(effectiveProfile: assumed, source: .gymAssumption)
        }
        return EquipmentPlanningContext(effectiveProfile: individualProfile, source: .unconfirmed)
    }
}

public extension UserEquipmentProfile {
    /// Items, die DEL-Gym-Auto NICHT automatisch bestaetigt — Phase 2
    /// hat sie dem `EquipmentItem`-Enum NACH der urspruenglichen
    /// "Alle 10"-Entscheidung hinzugefuegt (Landmine/Trap-Bar/Battle Ropes/
    /// Medizinball), und `gymFull` iterierte seitdem blind ueber
    /// `EquipmentItem.allCases` mit. Unabhaengiges Review PR #309 Runde 2:
    /// das widersprach Issue #308 ("unbekannte Ausstattung nicht als
    /// bestaetigt behandeln") — diese vier sind echte Spezialgeraete, kein
    /// Teil eines "ueblichen" Studios (vgl. `gymDefault`s Begruendung unten),
    /// und bleiben deshalb bewusst `.unknown`, bis der Nutzer sie explizit
    /// ueber "Ausstattung anpassen" bestaetigt.
    internal static let gymFullExcludedSpecialtyItems: Set<EquipmentItem> = [
        .landmine, .trapBar, .battleRopes, .medicineBall,
        // Unabhaengiges Review PR #309: dieselbe Vorsicht wie
        // oben — ein Kabelzug/eine Rack-Saeule ist ueblich, eine passende
        // Fussschlaufe bzw. ein fester Band-Ankerpunkt an genau diesem
        // Geraet ist es nicht zwingend.
        .ankleStrap, .anchorPoint,
        // Dieselbe Vorsicht erneut — eine Smith
        // Machine ist in vielen, aber nicht jedem "ueblichen" Studio
        // vorhanden; eine Glute-Ham-Raise-Maschine/-Bank ist deutlich
        // seltener und darf erst recht nicht fuer jedes Gym vorausgesetzt
        // werden (Vorgabe woertlich: "insbesondere die GHD-Maschine").
        .smithMachine, .gluteHamRaiseMachine
    ]

    /// Zusatzgeraete, die die unbelegte Gym-Annahme NICHT voraussetzt - nicht jedes Studio hat Kettlebells
    /// oder Widerstandsbaender, und nicht jede Person will damit trainieren. Sie bleiben vollstaendig im Katalog und
    /// zaehlen, sobald der Nutzer sie ausdruecklich waehlt (bestaetigte Ausstattung oder Auswahl im Plan-Assistenten;
    /// siehe `admitting(categories:)`). `category` ist die zugehoerige Trainingsmittel-Kategorie (Vorauswahl des
    /// Plan-Assistenten, `Equipment.defaultWizardSelection`).
    /// Bewusst NICHT Teil von `gymFullExcludedSpecialtyItems`: diese Menge steuert das Ersatz-Ranking
    /// (`ExerciseAlternativeFinder.rankScore`), das sich dadurch nicht aendern soll.
    internal static let gymAssumptionExcludedAccessories: [(category: Equipment, item: EquipmentItem)] = [
        (.kettlebell, .kettlebell), (.band, .resistanceBand)
    ]

    /// Alle `EquipmentItem`-Faelle AUSSER `gymFullExcludedSpecialtyItems` auf `.available` - das vollstaendige Studio
    /// MIT Zubehoer (Kettlebell, Widerstandsband). Kein `.unknown`, kein `confirmRemainingAsUnavailable` fuer die
    /// uebrigen Items noetig. P1 Planwahl: NICHT die Annahme fuer ein Gym ohne eigene Angaben - die ist `gymAssumption`.
    public static var gymFull: UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        for item in EquipmentItem.allCases where !gymFullExcludedSpecialtyItems.contains(item) {
            profile.availability[item] = .available
            if item.supportsCount { profile.counts[item] = 2 }
        }
        return profile
    }

    /// Die Standardannahme fuer ein Gym ohne eigene Angaben (nie als bestaetigt gespeichert) und die
    /// Vorbelegung des Ausstattungs-Editors: `gymFull` ohne die Zusatzgeraete (`gymAssumptionExcludedAccessories`:
    /// Kettlebell, Widerstandsband). Sie bleiben `.unknown`, bis der Nutzer sie ausdruecklich waehlt.
    public static var gymAssumption: UserEquipmentProfile {
        var profile = gymFull
        for (_, item) in gymAssumptionExcludedAccessories {
            profile.availability[item] = nil
            profile.counts[item] = nil
        }
        return profile
    }

    /// Ausdruecklich gewaehlte Kategorien (Plan-Assistent) heben ein noch UNBEKANNTES Zusatzgeraet der
    /// Gym-Annahme auf verfuegbar. `.unavailable` gewinnt immer; alles andere bleibt unveraendert. Nur der Plan-
    /// Assistent ruft das auf - Generator und Ersetzen-Suche nehmen das Profil, wie es ist (sonst wuerde eine nur
    /// aus der Trainingsart abgeleitete Kategorie ein unbekanntes Geraet anheben).
    public func admitting(categories: Set<Equipment>) -> UserEquipmentProfile {
        var result = self
        for (category, item) in Self.gymAssumptionExcludedAccessories
        where categories.contains(category) && availability(for: item) == .unknown {
            result.availability[item] = .available
            if item.supportsCount { result.counts[item] = 2 }
        }
        return result
    }

    /// Audit B4: Startwert fuer "Ausstattung anpassen" im Gym-Pfad des Onboardings. Ein noch
    /// unberuehrtes Profil startet mit der ueblichen Studio-Ausstattung (wie der Einstellungs-Editor);
    /// ein leerer Editor machte aus einem unveraenderten "Fertig" ein Profil ohne jedes Geraet
    /// (`confirmRemainingAsUnavailable`) und damit einen Koerpergewichtsplan fuer ein Gym.
    /// Bereits Angetipptes (auch eine nicht bestaetigte Teilauswahl) bleibt unveraendert.
    func seededForGymEditor() -> UserEquipmentProfile {
        availability.isEmpty ? .gymAssumption : self
    }

    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §4): zentral definierte, explizit dokumentierte Annahme für ein
    /// ÜBLICHES kommerzielles Fitnessstudio — keine Spezialgeräte, keine
    /// Ringe/Schlingentrainer, keine ungewöhnlichen Aufbauten. Kettlebell und
    /// Widerstandsband bleiben bewusst `.unknown`, nicht `.available`: beide
    /// sind nicht universell genug für eine unbelegte Annahme (siehe Audit-
    /// Doc-Tabelle für die vollständige Begründung je Item).
    static var gymDefault: UserEquipmentProfile {
        var profile = UserEquipmentProfile()
        let assumedAvailable: [EquipmentItem] = [
            .dumbbell, .barbell, .adjustableBench, .rack, .cableStation, .machineStation, .pullUpBar
        ]
        for item in assumedAvailable {
            profile.availability[item] = .available
        }
        // .flatBench, .kettlebell, .resistanceBand bleiben .unknown (Default).
        return profile
    }
}
