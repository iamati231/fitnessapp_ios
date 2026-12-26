import Foundation

/// Smart-Onboarding-Epic Phase 2 (PLAN_EQUIPMENT_MATCHING_AUDIT.md):
/// einzelner, eigenstaendig verfuegbarer Ausruestungsgegenstand des
/// NUTZERS. Getrennt von `Equipment` (`DomainEnums.swift`) — jenes bleibt
/// die grobe Pro-Uebung-Klassifikation, die bereits ueberall referenziert
/// wird (`ExerciseTemplateSpec.equipment`, 229 Katalog-Eintraege, CSV-
/// Export `exercise.equipment`). `Equipment` kennt weder Zubehoer (Bank/
/// Rack/Klimmzugstange) noch Stueckzahl (Audit Abschnitt 3/5.3) — dieses
/// Enum schliesst genau diese Luecke, OHNE `Equipment` selbst anzufassen.
///
/// Gleiche Fallnamen wie bei `Equipment` (z.B. `.barbell`) sind bewusst:
/// beide meinen dasselbe physische Ding, nur aus zwei verschiedenen
/// Blickwinkeln (Uebungs-Klassifikation vs. Nutzer-Inventar) — der
/// Compiler haelt beide Typen trotzdem strikt auseinander.
///
/// Kein `.bodyweight`-Fall: Koerpergewicht hat keine Verfuegbarkeits-Frage.
public enum EquipmentItem: String, Codable, Sendable, CaseIterable, Hashable {
    // Gewichte
    case dumbbell
    case kettlebell
    case barbell
    case resistanceBand
    // Zubehoer / Stationen
    case pullUpBar
    /// Smart-Onboarding-Epic Phase 4 (PLAN_EQUIPMENT_MATCHING_AUDIT.md
    /// Abschnitt 13): eine Uebung, die nur eine FLACHE Bank braucht, nutzt in
    /// `ExerciseLibraryData` immer `.any([.item(.flatBench), .item(.adjustableBench)])`,
    /// nie `.item(.flatBench)` allein — eine verstellbare Bank kann flach
    /// genutzt werden, deckt eine Flachbank-Anforderung also mit ab. Umgekehrt
    /// gilt das NICHT: eine reine Flachbank kann nicht inclinen/declinen, eine
    /// Schraegbank-Uebung verlangt deshalb ausschliesslich `.adjustableBench`.
    case flatBench
    case adjustableBench
    case rack
    case cableStation
    case machineStation
    /// Eine Smith Machine ist eine spezifische,
    /// gefuehrte Langhantel-Station — nicht durch eine beliebige
    /// `.machineStation` abgedeckt (ein Gym mit Beinpresse/Kabelzug/Rudermaschine
    /// hat deswegen noch lange keine Smith Machine). Betrifft alle Uebungen,
    /// die im Namen explizit "Smith Machine"/"(Smith)" tragen.
    case smithMachine
    /// Eine Glute-Ham-Raise-Bank/-Maschine (GHD) fixiert
    /// die Fuesse fuer eine kontrollierte Kniebeuge-/Huefstreckung — ebenfalls
    /// nicht durch eine beliebige `.machineStation` abgedeckt (vorher als
    /// Proxy genutzt, siehe `ExerciseLibraryData`s "Glute-Ham Raise (Bodyweight)").
    case gluteHamRaiseMachine
    /// Phase 2 (PR #307-Nachfolge, Issue #308): schliesst 4 der 17 in
    /// PLAN_EQUIPMENT_MATCHING_AUDIT.md Abschnitt 13.1 dokumentierten
    /// Annotations-Luecken — ausschliesslich fuer Uebungen, die bereits
    /// heute im Katalog existieren (`ExerciseLibraryData`), nicht fuer dort
    /// ebenfalls genannte, aber noch gar nicht angelegte Uebungen (Box
    /// Jump/Squat, Sandbag Carry, Sled Push/Pull, Meadows Row) — fuer die
    /// bruechte es erfundene DEL-098-Faktoren ohne reale Kalibrierung.
    case landmine
    case trapBar
    case battleRopes
    case medicineBall
    /// Unabhaengiges Review PR #309: Kabelzug-Uebungen wie
    /// "Standing Cable Leg Curl" brauchen diese Fussschlaufe zusaetzlich
    /// zur `.cableStation` — eine Kabelstation hat nicht automatisch jedes
    /// Zubehoer (Review woertlich: "keine implizite Annahme, dass jeder
    /// Kabelzug saemtliches Zubehoer besitzt").
    case ankleStrap
    /// Unabhaengiges Review PR #309: manche Band-Uebungen im
    /// Stehen ("Standing Band Chest Press") brauchen einen festen
    /// Befestigungspunkt (Tuerhalter o.ae.) — ein Band allein reicht nicht,
    /// genau wie nicht jedes Band automatisch einen Ankerpunkt mitbringt.
    case anchorPoint

    /// Items, bei denen die Stueckzahl matching-relevant ist (Audit
    /// Beispiel: "eine gegenueber zwei Kettlebells"). Zubehoer/Stationen
    /// sind binaer vorhanden/nicht — eine Anzahl ergibt dort fuer kein
    /// aktuelles Anforderungs-Beispiel einen Unterschied.
    public var supportsCount: Bool {
        switch self {
        case .dumbbell, .kettlebell: return true
        case .barbell, .resistanceBand, .pullUpBar, .flatBench, .adjustableBench, .rack, .cableStation, .machineStation,
             .smithMachine, .gluteHamRaiseMachine, .landmine, .trapBar, .battleRopes, .medicineBall, .ankleStrap, .anchorPoint:
            return false
        }
    }
}

/// Dreiwertige Verfuegbarkeit — ersetzt die bisherige binaere
/// "im Set enthalten oder nicht" (`UserBodyProfile.equipmentPreferences`,
/// DEL-170) fuer die NEUEN `EquipmentItem`s. `.unknown` ist der Default
/// und bedeutet ausdruecklich NICHT "nicht vorhanden" — Audit Abschnitt
/// 5.3: "falsche Sicherheit aus unvollstaendigen Angaben" vermeiden.
public enum EquipmentAvailability: String, Codable, Sendable, Hashable {
    case available
    case unavailable
    case unknown
}

/// Reine, SwiftData-freie Sicht auf die Ausruestung eines Nutzers — von
/// `UserBodyProfile` (DeltiqData) befuellt/gelesen. Macht die
/// Voraussetzungs-Pruefung unten in Core testbar, ohne einen ModelContext
/// zu brauchen.
///
/// Ein Item OHNE Eintrag in `availability` ist `.unknown` (siehe
/// `availability(for:)`) — das deckt sowohl ein brandneues Item als auch
/// ein komplett unberuehrtes Bestandsprofil identisch und korrekt ab
/// ("eine leere alte Auswahl bleibt unbekannt").
///
/// Absichtlich KEINE `environment`-basierte Default-Herleitung hier oder
/// in einer kuenftigen Phase (Audit Abschnitt 5.1: "Ort ist nicht
/// Ausstattung" — "Gym"/"Home-Gym" duerfen niemals automatisch Zubehoer
/// als sicher vorhanden markieren).
/// `Codable`/`Hashable` seit Unabhaengiges Review PR #309 ("Generator
/// ignoriert EquipmentRequirements", Issue #308) — `PlanGeneratorInput.
/// equipmentProfile` persistiert dieses Profil als Teil von
/// `TrainingPlan.generatorInputRaw` (JSON-Snapshot fuer "neu rechnen") UND
/// `PlanGeneratorInput` selbst ist `Hashable`, analog zu `BaselineBands` im
/// selben Typ. `UserBodyProfile.equipmentProfile` (DeltiqData) bleibt
/// unveraendert eine COMPUTED property ueber eigene SwiftData-Felder — diese
/// Konformitaet betrifft nur den reinen Core-Wert-Typ hier, keine neue
/// SwiftData-Spalte.
public struct UserEquipmentProfile: Sendable, Equatable, Codable, Hashable {
    public var availability: [EquipmentItem: EquipmentAvailability]
    /// Nur fuer Items mit `supportsCount == true` befuellt. Ein fehlender
    /// Eintrag bedeutet "Anzahl nicht erfasst", NICHT "0" — ein Item kann
    /// `.available` sein, ohne dass die genaue Stueckzahl bekannt ist.
    public var counts: [EquipmentItem: Int]

    public init(
        availability: [EquipmentItem: EquipmentAvailability] = [:],
        counts: [EquipmentItem: Int] = [:]
    ) {
        self.availability = availability
        self.counts = counts
    }

    public func availability(for item: EquipmentItem) -> EquipmentAvailability {
        availability[item] ?? .unknown
    }

    /// Nichts angekreuzt: kein Eintrag oder nur "Weiß ich nicht".
    public var statesNothing: Bool {
        availability.values.allSatisfy { $0 == .unknown }
    }

    /// Ob Speichern diese Liste als vollstaendig bestaetigen darf. Im Home-Gym ist eine Liste ohne jede Aussage (nur
    /// "Weiß ich noch nicht", oder an- und wieder abgewaehlt) keine Erfassung: als bestaetigt zaehlten alle uebrigen
    /// Geraete als nicht vorhanden. Im Gym und ohne Equipment darf auch eine leere Liste bestaetigt werden.
    public func canBeConfirmed(at environment: EnvironmentType) -> Bool {
        environment != .homeGym || !statesNothing
    }

    public func count(for item: EquipmentItem) -> Int? {
        counts[item]
    }

    /// Unabhaengiges Review PR #309 Runde 3: Annaeherung an
    /// `EquipmentPlanningSource.confirmed` (siehe dort), aber rein aus den
    /// Werten selbst abgeleitet — dieser Werttyp traegt keinen eigenen
    /// "wurde bestaetigt"-Prozess-Marker (den haelt bewusst separat
    /// `UserBodyProfile.equipmentProfileConfirmedComplete`). `true` nach
    /// jedem `confirmRemainingAsUnavailable()`-Aufruf ohne anschliessende
    /// manuelle "weiss ich nicht"-Angabe.
    /// shortcut: ein Profil mit mindestens einer bewussten "weiss ich
    /// nicht"-Angabe (siehe `confirmRemainingAsUnavailable`-Doku) zaehlt
    /// hier als nicht-vollstaendig-entschieden, obwohl es Phase-6-seitig
    /// trotzdem `confirmed` sein kann — betrifft keinen der aktuell
    /// vorgeschriebenen Testfaelle; falls das kuenftig relevant wird, den
    /// echten `confirmedComplete`-Status statt dieser Annaeherung bis zu
    /// `PlanGeneratorInstantiator.build` durchreichen.
    public var isFullyDecided: Bool {
        EquipmentItem.allCases.allSatisfy { availability(for: $0) != .unknown }
    }

    /// Die "vollstaendige Bestaetigung".
    /// Vor diesem Aufruf bleibt ein nicht ausgewaehltes Item `.unknown`
    /// (siehe Typ-Dokumentation oben) — genau das verlangt die Vorgabe
    /// ("ungewaehlte Geraete vor der vollstaendigen Bestaetigung nicht als
    /// fehlend interpretieren"). Danach ist jedes NIE ANGEFASSTE Item
    /// explizit entschieden: alles ohne eigenen Dictionary-Eintrag wird jetzt
    /// zu `.unavailable`. Idempotent — ein zweiter Aufruf (z.B. nach einem
    /// spaeteren App-Update mit neuen `EquipmentItem`-Faellen) aendert nur
    /// die inzwischen neu hinzugekommenen, noch unbekannten Items.
    ///
    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// Pflicht-Test 6): ein Item, das EXPLIZIT auf `.unknown` gesetzt wurde
    /// (z.B. "Weiß ich noch nicht" bei Bank/Klimmzugstange —
    /// `EquipmentProfileEditor`), ist bewusst von einem nie angefassten Item
    /// (kein Dictionary-Eintrag) unterschieden: NUR Letzteres wird hier zu
    /// `.unavailable`. Eine bewusste "weiß ich nicht"-Aussage bleibt auch
    /// nach der vollstaendigen Bestaetigung `.unknown` — "bewusst unbekannte
    /// Angaben nicht ueberschreiben" (Vorgabe woertlich).
    public mutating func confirmRemainingAsUnavailable() {
        for item in EquipmentItem.allCases where availability[item] == nil {
            availability[item] = .unavailable
        }
    }

    /// Projiziert diese reichhaltigeren Phase-2/3-Daten auf das aeltere,
    /// grobe `Equipment`-Set — ausschliesslich fuer Rueckwaerts-
    /// Kompatibilitaet mit Call-Sites, die noch nicht auf
    /// `UserEquipmentProfile` umgestellt sind (`PlanMatchmaker`,
    /// `ProgramInstantiator`, `EquipmentVariant`). Zaehlt NUR echte
    /// `.available`-Eintraege — niemals `.unknown`, sonst waere das genau
    /// die "falsche Sicherheit aus unvollstaendigen Angaben", die beide
    /// Phasen vermeiden sollen. `.bodyweight` ist immer enthalten (jeder
    /// hat einen Koerper, unabhaengig von jeder Auswahl hier).
    ///
    /// Zubehoer/Stationen ohne Entsprechung im alten Modell (Bank, Rack,
    /// Klimmzugstange) tragen bewusst nichts bei — das grobe `Equipment`
    /// kennt sie schlicht nicht (Audit Abschnitt 3).
    public var legacyEquipmentPreferences: Set<Equipment> {
        var result: Set<Equipment> = [.bodyweight]
        if availability(for: .dumbbell) == .available { result.insert(.dumbbell) }
        if availability(for: .kettlebell) == .available { result.insert(.kettlebell) }
        if availability(for: .barbell) == .available { result.insert(.barbell) }
        if availability(for: .resistanceBand) == .available { result.insert(.band) }
        if availability(for: .cableStation) == .available { result.insert(.cable) }
        if availability(for: .machineStation) == .available { result.insert(.machine) }
        return result
    }
}

/// Voraussetzung fuer eine konkrete Uebungs-Variante: ein Baum aus UND/
/// ODER-Knoten ueber `EquipmentItem`s, optional mit Mindest-Stueckzahl.
///
/// Audit Abschnitt 4, Worked Examples:
/// - Goblet Squat: `.any([.item(.kettlebell), .item(.dumbbell)])`
/// - Incline DB Press: `.all([.item(.dumbbell, minimumCount: 2), .item(.adjustableBench)])`
/// - Pull-ups: `.item(.pullUpBar)` (keine erfundene "sichere Aufhaengung")
/// - Double KB Push Press: `.item(.kettlebell, minimumCount: 2)`
public indirect enum ExerciseRequirement: Sendable, Hashable {
    case item(EquipmentItem, minimumCount: Int = 1)
    case all([ExerciseRequirement])
    case any([ExerciseRequirement])
}

extension ExerciseRequirement {
    /// True when no physical equipment item is required — exercise is bodyweight-only.
    /// Used by the baseline substitute pass 2 filter to avoid suggesting exercises
    /// that need a pull-up bar or similar item when only bodyweight is available.
    public var requiresNoPhysicalItem: Bool {
        switch self {
        case .item: return false
        case .all(let reqs): return reqs.allSatisfy(\.requiresNoPhysicalItem)
        case .any(let reqs): return reqs.isEmpty || reqs.contains(where: \.requiresNoPhysicalItem)
        }
    }

    /// Alle `EquipmentItem`s, die irgendwo in diesem Anforderungsbaum
    /// vorkommen (UND wie ODER) — unabhaengig von einem konkreten Profil.
    /// Review PR #309: Grundlage fuer `PlanMatchmaker.
    /// referencedItems(in:)`/`hasRealEquipmentBeyond`, die ein Template auf die
    /// Items seiner eigenen Uebungen projizieren, statt eine globale,
    /// katalogweite Liste herzuleiten.
    public var referencedItems: Set<EquipmentItem> {
        switch self {
        case let .item(item, _): return [item]
        case .all(let reqs), .any(let reqs):
            return reqs.reduce(into: Set<EquipmentItem>()) { $0.formUnion($1.referencedItems) }
        }
    }
}

/// Grund, warum ein einzelnes `EquipmentItem` eine Anforderung (noch)
/// nicht definitiv erfuellt — Baustein fuer die "konkreten Gruende", die
/// die dreistufige Pruefung liefern soll.
public struct UnmetReason: Sendable, Equatable {
    public let item: EquipmentItem
    public let requiredCount: Int
    public let availability: EquipmentAvailability
    public let knownCount: Int?
}

/// Ergebnis der dreistufigen Pruefung einer `ExerciseRequirement` gegen
/// ein `UserEquipmentProfile`. Niemals nur zweiwertig: "nicht erfuellbar"
/// und "koennte erfuellbar sein, aber unklar" sind bewusst unterschieden —
/// Audit Abschnitt 5.3/4: nie falsche Sicherheit aus unvollstaendigen
/// Daten vortaeuschen.
public enum RequirementStatus: Sendable, Equatable {
    case satisfied
    case unmet(reasons: [UnmetReason])
    case unknown(reasons: [UnmetReason])

    public var isSatisfied: Bool {
        if case .satisfied = self { return true }
        return false
    }
}

public extension ExerciseRequirement {

    /// Dreiwertige Auswertung (verfuegbar / nicht verfuegbar / unbekannt)
    /// mit konkreten Gruenden je betroffenem Item. Dreiwertige Logik
    /// (Kleene/Łukasiewicz) fuer UND/ODER:
    /// - UND: EIN definitiv unerfuelltes Kind macht das Ganze definitiv
    ///   unerfuellt, unabhaengig von unbekannten Geschwister-Knoten. Ohne
    ///   definitiv Unerfuelltes, aber mindestens ein unbekanntes Kind ->
    ///   das Ganze ist unbekannt. Nur wenn ALLE Kinder erfuellt sind ->
    ///   erfuellt.
    /// - ODER: EIN erfuelltes Kind macht das Ganze erfuellt. Sind ALLE
    ///   Kinder definitiv unerfuellt -> das Ganze ist definitiv unerfuellt.
    ///   Sonst (kein erfuelltes, aber mindestens ein unbekanntes Kind) ->
    ///   das Ganze ist unbekannt (die unbekannte Alternative koennte noch
    ///   erfuellt sein).
    func evaluate(against profile: UserEquipmentProfile) -> RequirementStatus {
        switch self {
        case let .item(item, minimumCount):
            let availability = profile.availability(for: item)
            switch availability {
            case .unavailable:
                return .unmet(reasons: [UnmetReason(
                    item: item, requiredCount: minimumCount,
                    availability: .unavailable, knownCount: profile.count(for: item)
                )])
            case .unknown:
                return .unknown(reasons: [UnmetReason(
                    item: item, requiredCount: minimumCount,
                    availability: .unknown, knownCount: profile.count(for: item)
                )])
            case .available:
                guard item.supportsCount, minimumCount > 1 else { return .satisfied }
                guard let knownCount = profile.count(for: item) else {
                    // Vorhanden, aber Stueckzahl nie erfasst -> koennte
                    // reichen oder nicht, also unbekannt statt optimistisch
                    // "erfuellt".
                    return .unknown(reasons: [UnmetReason(
                        item: item, requiredCount: minimumCount,
                        availability: .available, knownCount: nil
                    )])
                }
                if knownCount >= minimumCount { return .satisfied }
                return .unmet(reasons: [UnmetReason(
                    item: item, requiredCount: minimumCount,
                    availability: .available, knownCount: knownCount
                )])
            }

        case let .all(children):
            guard !children.isEmpty else { return .satisfied }
            var unknownReasons: [UnmetReason] = []
            for child in children {
                switch child.evaluate(against: profile) {
                case .satisfied:
                    continue
                case let .unmet(reasons):
                    return .unmet(reasons: reasons)
                case let .unknown(reasons):
                    unknownReasons.append(contentsOf: reasons)
                }
            }
            return unknownReasons.isEmpty ? .satisfied : .unknown(reasons: unknownReasons)

        case let .any(children):
            guard !children.isEmpty else {
                return .unmet(reasons: [])
            }
            var unmetReasons: [UnmetReason] = []
            var unknownReasons: [UnmetReason] = []
            for child in children {
                switch child.evaluate(against: profile) {
                case .satisfied:
                    return .satisfied
                case let .unmet(reasons):
                    unmetReasons.append(contentsOf: reasons)
                case let .unknown(reasons):
                    unknownReasons.append(contentsOf: reasons)
                }
            }
            // Mindestens eine Alternative ist noch unklar (statt definitiv
            // ausgeschlossen) -> das Ganze bleibt unbekannt, nicht unerfuellt.
            // Gruende beider Art werden gemeldet: "bereits ausgeschlossen"
            // UND "noch zu klaeren" sind beide fuer eine konkrete Erklaerung
            // relevant, keine der beiden Informationen wird stillschweigend
            // verworfen.
            return unknownReasons.isEmpty
                ? .unmet(reasons: unmetReasons)
                : .unknown(reasons: unknownReasons + unmetReasons)
        }
    }
}
