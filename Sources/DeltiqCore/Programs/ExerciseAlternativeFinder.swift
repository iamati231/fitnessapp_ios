import Foundation

/// UI-Ticket ("Plan Bauen Schritt 3: Template-Layout und Übungsalternativen"):
/// findet geeignete Ersatz-Uebungen fuer EINE Uebung in Schritt 3 des
/// Plan-Builders - gleiche Muskelgruppe, nur Gerätearten aus dem vom Nutzer
/// gewaehlten Pool, nicht schwieriger als die gewaehlte Erfahrungsstufe.
/// Reine, deterministische Abfrage auf der bestehenden `ExerciseLibraryData` -
/// erzeugt keinen neuen Plan-Inhalt, liefert nur Kandidaten zur Auswahl.
///
/// Bewusst GETRENNT von `ExerciseSubstitutionEngine` (Smart-Onboarding-Epic):
/// jene ersetzt automatisch, regelbasiert, genau EINE Uebung pro fehlende
/// Ausstattung (kuratierter Regelkatalog, kein Auswahl-Dialog). Hier geht es
/// um das Gegenteil - der Nutzer sieht MEHRERE passende Kandidaten und waehlt
/// selbst, unabhaengig davon, ob die Original-Uebung "fehlt" oder nicht.
public enum ExerciseAlternativeFinder {

    /// `limit`: kurze, auf einen Blick erfassbare Liste (gleiche
    /// Groessenordnung wie `PlanGenerator.targetedAlternatives`s
    /// `count: Int = 3`-Default fuer ganze Alternativ-Tage - hier
    /// grosszuegiger, weil jede Kandidaten-Uebung bereits einzeln gefiltert
    /// ist statt kompletter Tage).
    ///
    /// Liefert IMMER `[]` fuer eine Cardio-Uebung oder eine unbekannte
    /// Uebung (kein Katalog-Eintrag) - "Trainingsart" bleibt damit gewahrt
    /// (nie eine Kraft- gegen eine Cardio-Uebung tauschen, oder umgekehrt).
    ///
    /// Phase-2-Spezifikation, "Übungsalternativen ... vollständig
    /// auf das Equipment-Profil umstellen": vorher filterte diese Funktion
    /// (der manuelle "Übung ersetzen"-Dialog in `PlanBuilderView`)
    /// ausschliesslich nach der groben `Equipment`-Kategorie - ein Nutzer ohne
    /// bestaetigte Landmine/Trap-Bar/etc. konnte eine solche Uebung trotzdem
    /// manuell auswaehlen, obwohl der automatische Generator sie bereits
    /// korrekt ausschliesst (`PlanGenerator.strengthCandidates`). `profile:
    /// nil` (kein Profil bekannt, z.B. Bestandsplaene) behaelt das bisherige,
    /// rein kategoriebasierte Verhalten bei - dieselbe Konvention wie
    /// `findAccessibleAlternative` weiter unten.
    ///
    /// Phase 5 (Issue #312, "Übungsalternativen"): dieselben Pool-Regeln wie der
    /// automatische Generator (`PlanGenerator.strengthPool`) - vorher bot der
    /// manuelle Dialog fuer eine Kniebeuge u.a. eine "Quadrizeps-Dehnung" oder
    /// einen Konditionierungsdrill an, obwohl Phase 3 genau diese aus Kraftplaenen
    /// entfernt hat, und ignorierte die Baseline-Einstufung des Nutzers. Ist die
    /// ORIGINAL-Uebung selbst Konditionierung (Notnagel-Pool ohne echte
    /// Krafttraining-Uebung), bleiben ihre Konditionierungs-Geschwister erlaubt.
    /// `baselineBands: nil` (kein Baseline-Test gemacht) = keine Einschraenkung.
    ///
    /// Phase 5 (Audit C6): `siblings` = die Uebungen, die der Tag bereits traegt. Ein Kandidat,
    /// der schon im Tag steht, wird nie angeboten - vorher bot der Dialog fuer die zweite
    /// Brust-Uebung "Bankdruecken (KH)" an, obwohl der Tag es schon enthielt (der Generator
    /// verbietet Dubletten im Tag ebenfalls). `[]` = bisheriges Verhalten.
    public static func alternatives(
        for exerciseName: String,
        equipmentPool: Set<Equipment>,
        maxExperience: DifficultyLevel,
        profile: UserEquipmentProfile? = nil,
        baselineBands: BaselineBands? = nil,
        alongside siblings: [ExerciseSpec] = [],
        limit: Int = 8
    ) -> [ExerciseTemplateSpec] {
        guard let original = ExerciseLibraryData.byName[exerciseName], !original.isCardio else { return [] }
        let allowedDifficulties = difficultiesAtOrBelow(maxExperience)
        let originalIsConditioning = original.planPattern == .conditioning
        let namesInDay = Set(siblings.map(\.name))
        let eligible = ExerciseLibraryData.all.filter {
            $0.name != exerciseName
                && !namesInDay.contains($0.name)
                && $0.primaryMuscle == original.primaryMuscle
                && equipmentPool.contains($0.equipment)
                && !$0.isCardio
                && $0.planPattern != .stretch
                && ($0.planPattern != .conditioning || originalIsConditioning)
                && meetsBaseline($0, bands: baselineBands)
                && ExerciseEligibilityGate.isEligible($0, equipmentProfile: profile, allowedDifficulties: allowedDifficulties)
        }
        let scored: [(candidate: ExerciseTemplateSpec, score: Int)] = eligible.map { ($0, rankScore($0, replacing: original)) }
        let ranked = scored.sorted { lhs, rhs in
            lhs.score != rhs.score ? lhs.score > rhs.score : lhs.candidate.name < rhs.candidate.name
        }
        return ranked.prefix(limit).map { $0.candidate }
    }

    /// Wie gut ersetzt `candidate` die Uebung `original`? Hoeher = naeher am Original. Reihenfolge der Kriterien (Gewicht
    /// absteigend): gleiches Bewegungsmuster, gleiche Muster-Unterart (z.B. horizontales vs. vertikales Druecken), gleiche
    /// Gelenkigkeit (Grund- vs. Isolationsuebung = vergleichbare Wirkung), geteilte Sekundaermuskeln, gewoehnliches statt
    /// seltenem Geraet (Spezialgeraete wie Landmine/Smith/GHD werden nie VOR gleichwertigen gewoehnlichen angeboten),
    /// gleiche oder leichtere Schwierigkeit, vorhandenes GIF (der Generator wertet fehlende GIFs mit `mediaPenalty` ab).
    /// Die Gewichte sind absichtlich lexikografisch (jede Stufe groesser als die Summe aller darunter): ein hoeheres
    /// Kriterium wird nie von mehreren niedrigeren ueberstimmt.
    /// Die harten Filter (Muskel, Equipment-Profil, Erfahrung, Baseline, Deaktivierung) bleiben in `alternatives` -
    /// dieses Ranking ordnet nur, was schon zulaessig ist; Saetze und RIR uebernimmt `adjustedSpec` vom (ggf. schon
    /// wiedereinstiegs-dosierten) Original, ein Ersatz desselben Muskels ist also nie haerter dosiert als die Vorlage.
    static func rankScore(_ candidate: ExerciseTemplateSpec, replacing original: ExerciseTemplateSpec) -> Int {
        var score = 0
        if candidate.movementPattern == original.movementPattern { score += 1000 }
        if candidate.planPattern == original.planPattern { score += 500 }
        if candidate.planPattern.isMultiJoint == original.planPattern.isMultiJoint { score += 250 }
        func secondary(_ spec: ExerciseTemplateSpec) -> Set<MuscleGroup> {
            Set(ExerciseSecondaryMuscles.filtered(for: ExerciseMediaProvider.normalizedKey(for: spec.name), excluding: spec.primaryMuscle))
        }
        score += 5 * min(secondary(candidate).intersection(secondary(original)).count, 3)
        let isSpecialty = candidate.equipmentRequirement?.referencedItems
            .contains(where: UserEquipmentProfile.gymFullExcludedSpecialtyItems.contains) ?? false
        if !isSpecialty { score += 100 }
        func level(_ difficulty: DifficultyLevel) -> Int {
            switch difficulty {
            case .beginner: return 0
            case .intermediate: return 1
            case .advanced: return 2
            }
        }
        if level(candidate.difficultyLevel) == level(original.difficultyLevel) { score += 6 }
        else if level(candidate.difficultyLevel) < level(original.difficultyLevel) { score += 3 }
        if ExerciseMediaProvider.gifFileName(forExerciseName: candidate.name) != nil { score += 2 }
        return score
    }

    /// Dieselbe Pruefung wie `PlanGenerator.strengthPool` (Baseline-Filter).
    private static func meetsBaseline(_ spec: ExerciseTemplateSpec, bands: BaselineBands?) -> Bool {
        guard let bands, let minBand = spec.effectiveBaselineMinBand else { return true }
        return bands.band(for: spec.primaryMuscle).meetsMinimum(minBand)
    }

    /// Dasselbe Prinzip wie `PlanGenerator.difficultiesAtOrBelow` - bewusst
    /// separat gehalten statt dessen private Funktion freizugeben, damit
    /// diese reine Abfrage unabhaengig von der Generator-internen API bleibt
    /// (siehe Datei-Kommentar).
    private static func difficultiesAtOrBelow(_ level: DifficultyLevel) -> Set<DifficultyLevel> {
        switch level {
        case .beginner:     return [.beginner]
        case .intermediate: return [.beginner, .intermediate]
        case .advanced:     return [.beginner, .intermediate, .advanced]
        }
    }

    /// Issue #51 — Template-Adoption-Pfad: ersetzt eine durch `BaselineBands`
    /// gesperrte Uebung durch eine zugaengliche Alternative.
    /// Gibt `spec` unveraendert zurueck (non-nil) wenn die Uebung nicht in der
    /// Library steht, kein `baselineMinBand` gesetzt ist, oder das User-Band
    /// die Schranke erfuellt — d.h. kein Konflikt vorliegt.
    /// Gibt `nil` zurueck wenn die Uebung gesperrt IST und kein zugaenglicher
    /// Ersatz gefunden werden konnte — kontrollierter Konflikt, die Uebung
    /// wird vom Aufrufer uebersprungen (kein stilles Zurueckgeben einer
    /// nachweislich ungeeigneten Uebung).
    ///
    /// `taken`: Namen, die der Tag bereits traegt (Originale UND schon gewaehlte
    /// Ersatzuebungen) - ein Ersatz darf nie eine Dublette im selben Tag erzeugen.
    /// Ohne diesen Parameter lieferte `findAccessibleAlternative` ("erste passende
    /// Katalog-Uebung") fuer zwei gesperrte Uebungen derselben Muskelgruppe
    /// dieselbe Ersatzuebung (Issue #311, Onboarding-Matrix: upper_lower/veryLow,
    /// "Unterkoerper A (Kraft): Uebung doppelt"). Der Aufrufer reicht den Stand
    /// pro Tag weiter (`ResolvedPlanSelection.withBaselineSubstitution`,
    /// `ProgramInstantiator.instantiate`); `[]` = bisheriges Verhalten.
    public static func baselineSubstitute(
        _ spec: ExerciseSpec,
        bands: BaselineBands,
        equipmentPool: Set<Equipment>,
        profile: UserEquipmentProfile? = nil,
        avoiding taken: Set<String> = []
    ) -> ExerciseSpec? {
        guard let libSpec = ExerciseLibraryData.byName[spec.name],
              !libSpec.isCardio,
              let minBand = libSpec.effectiveBaselineMinBand,
              !bands.band(for: libSpec.primaryMuscle).meetsMinimum(minBand)
        else { return spec }
        // Issue #51 Punkt 2: die Schwierigkeits-Obergrenze fuer den Ersatz
        // richtet sich NICHT mehr nur nach `libSpec.difficultyLevel` (der
        // ORIGINAL-Uebung) — dieser wert sagt nichts ueber das tatsaechliche
        // Leistungsniveau DIESES Nutzers aus. Stattdessen der konservativere
        // (niedrigere) von zwei Deckeln: was das gemessene Baseline-Band fuer
        // diese Muskelgruppe zulaesst, UND was fuer die Original-Uebung schon
        // vorgesehen war (`intersection` zweier `difficultiesAtOrBelow`-Mengen
        // — nie laxer als die engere der beiden).
        let bandCap = maxDifficultyLevel(for: bands.band(for: libSpec.primaryMuscle))
        let allowedDifficulties = difficultiesAtOrBelow(bandCap)
            .intersection(difficultiesAtOrBelow(libSpec.difficultyLevel))
        // Pass 1: same muscle group, equipment in pool, baseline-accessible
        if let alt = findAccessibleAlternative(replacing: libSpec,
                                               excluding: spec.name,
                                               bands: bands,
                                               equipment: equipmentPool,
                                               allowedDifficulties: allowedDifficulties,
                                               profile: profile,
                                               taken: taken) {
            return adjustedSpec(replacing: spec, with: alt)
        }
        // Pass 2: strict bodyweight fallback — only exercises needing NO physical item
        if let alt = findAccessibleAlternative(replacing: libSpec,
                                               excluding: spec.name,
                                               bands: bands,
                                               equipment: [.bodyweight],
                                               strictBodyweight: true,
                                               allowedDifficulties: allowedDifficulties,
                                               profile: profile,
                                               taken: taken) {
            return adjustedSpec(replacing: spec, with: alt)
        }
        return nil
    }

    /// Issue #51 Punkt 2: konservative Zuordnung gemessenes Baseline-Band →
    /// hoechste zulaessige `DifficultyLevel` fuer eine Ersatz-Uebung.
    /// `.unknown` faellt auf denselben Wert wie `.low` — dieselbe Konvention
    /// wie `BaselineBand.meetsMinimum`.
    private static func maxDifficultyLevel(for band: BaselineBand) -> DifficultyLevel {
        switch band {
        case .veryLow, .low, .unknown: return .beginner
        case .moderate:                return .intermediate
        case .high:                    return .advanced
        }
    }

    /// Wie `planPattern`; `nil`, wo der Katalog keine Bewegung kennt:
    /// Aussenrotation und High Pull fuehrt er als Schulterdruecken, Rueckenuebungen
    /// ohne Zugmuster (Pullover, Scapula Push-Up) als Isolation. Bewusst nur hier:
    /// an der Einstufung haengt der Plan-Generator.
    private static func substitutionPattern(_ spec: ExerciseTemplateSpec) -> PlanMovementPattern? {
        let name = spec.name.lowercased()
        let isPullOrRotator = spec.primaryMuscle == .shoulders
            && (name.contains("rotation") || name.contains("high pull"))
        let isUnannotatedBack = spec.primaryMuscle == .back && spec.movementPattern == nil
        return isPullOrRotator || isUnannotatedBack ? nil : spec.planPattern
    }

    /// Der erste zugaengliche Ersatz in Katalog-Reihenfolge. Wechselt der die
    /// Bewegung (aus Schulterdruecken wurde Schulterheben, aus Bankdruecken ein
    /// Fliegender), gewinnt die passendste Uebung derselben Bewegung. Gibt es die
    /// nicht in leicht, bleibt es beim selben Muskel, statt die Uebung (und
    /// manchmal den ganzen Tag) zu streichen.
    private static func findAccessibleAlternative(
        replacing original: ExerciseTemplateSpec,
        excluding name: String,
        bands: BaselineBands,
        equipment: Set<Equipment>,
        strictBodyweight: Bool = false,
        allowedDifficulties: Set<DifficultyLevel>? = nil,
        profile: UserEquipmentProfile? = nil,
        taken: Set<String> = []
    ) -> ExerciseTemplateSpec? {
        let eligible = ExerciseLibraryData.all.filter {
            $0.name != name
                && !taken.contains($0.name)
                && $0.primaryMuscle == original.primaryMuscle
                && (original.movementPattern == nil || $0.movementPattern == original.movementPattern)
                && equipment.contains($0.equipment)
                && !$0.isCardio
                && ($0.effectiveBaselineMinBand == nil
                    || bands.band(for: $0.primaryMuscle).meetsMinimum($0.effectiveBaselineMinBand!))
                && (!strictBodyweight
                    // nil = noch nicht annotiert, NIE "keine Anforderung"
                    // (ExerciseTemplateSpec.swift equipmentRequirement-Doku)
                    || ($0.equipmentRequirement.map(\.requiresNoPhysicalItem) ?? false))
                && ExerciseEligibilityGate.isEligible($0, equipmentProfile: profile, allowedDifficulties: allowedDifficulties)
        }
        let pattern = substitutionPattern(original)
        let sameMovement = { (spec: ExerciseTemplateSpec) in
            pattern != nil && substitutionPattern(spec) == pattern
                // Ein Druecken ueber Kopf mit Koerpergewicht (Pike Push-up) laesst
                // sich nicht leichter machen als das, was es ersetzen soll.
                && !(spec.planPattern == .verticalPush && spec.equipment == .bodyweight)
        }
        guard let first = eligible.first, !sameMovement(first) else { return eligible.first }
        // Gleich nah am Original: wer mit Gewicht trainiert, bekommt Gewicht, nicht
        // Liegestuetze. `max` behaelt bei Gleichstand die Katalog-Reihenfolge.
        let closeness = { (spec: ExerciseTemplateSpec) in
            (rankScore(spec, replacing: original),
             original.equipment != .bodyweight && spec.equipment != .bodyweight ? 1 : 0)
        }
        return eligible.filter(sameMovement).max { closeness($0) < closeness($1) } ?? first
    }

    /// UI-Ticket Punkt 3: Saetze/Wdh./Pause der ORIGINAL-Uebung duerfen nicht
    /// blind uebernommen werden, wenn sie fuer die Ersatz-Uebung nicht passen.
    /// Saetze und Pause bleiben fuer jede Ersatz-Uebung gueltig (reine
    /// Volumen-/Erholungs-Vorgaben, unabhaengig vom Uebungstyp) - nur wenn
    /// `isTimeBased` zwischen Original und Ersatz WECHSELT (Wiederholungs-
    /// vs. Halte-Zeit-Uebung; `repsMin`/`repsMax` tragen bei zeitbasierten
    /// Uebungen Sekunden statt Wiederholungen, siehe
    /// `ExerciseSpec+DisplayName.swift`s `detailLine`-Kommentar), wird der
    /// Wiederholungs-/Sekunden-Bereich auf einen sinnvollen Default der
    /// Ziel-Uebung zurueckgesetzt statt die alte Zahl falsch umzudeuten.
    ///
    /// Phase 5 (Audit C7): der Default hing frueher an festen Zahlen (30 s bzw. 8-12 Wdh.) und
    /// ignorierte Ziel und Erfahrung - in einem Ausdauer-Plan (12-18 Wdh.) bekam ein getauschtes
    /// Crunches 8-12 Wdh., und eine Haltezeit lag unter der generierten (Plank 40-60 s). Jetzt:
    /// Haltezeit = die erfahrungsabhaengige Vorgabe des Generators (`experience`), Wiederholungen
    /// = der Bereich der uebrigen Kraft-Uebungen des Tages (`siblings`); ohne Hinweis die alten
    /// neutralen Defaults.
    public static func adjustedSpec(
        replacing original: ExerciseSpec,
        with target: ExerciseTemplateSpec,
        alongside siblings: [ExerciseSpec] = [],
        experience: DifficultyLevel? = nil
    ) -> ExerciseSpec {
        let originalIsTimeBased = original.isTimeBased
        let (repsMin, repsMax): (Int, Int)
        if target.isTimeBased == originalIsTimeBased {
            (repsMin, repsMax) = (original.repsMin, original.repsMax)
        } else if target.isTimeBased {
            let hold = experience.map { PlanGenerator.holdSeconds(for: $0) }
            (repsMin, repsMax) = hold.map { ($0.min, $0.max) } ?? (30, 30)
        } else {
            let sibling = siblings.first {
                $0.name != original.name && !$0.isTimeBased && !$0.isCardio && $0.role == .workingSet
            }
            (repsMin, repsMax) = sibling.map { ($0.repsMin, $0.repsMax) } ?? (8, 12)
        }
        return ExerciseSpec(
            name: target.name,
            sets: original.sets,
            repsMin: repsMin,
            repsMax: repsMax,
            restSeconds: original.restSeconds,
            targetRir: original.targetRir,
            isCardio: original.isCardio,
            role: original.role
        )
    }
}
