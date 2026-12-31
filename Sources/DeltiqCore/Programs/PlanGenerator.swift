import Foundation

/// README 2.20 "Plan bauen": rechnet aus mehreren Trainingsarten eine
/// Wochen-Struktur, statt sie aus einer festen `ProgramTemplate` zu
/// schneiden. Lebt bewusst in Core (kein SwiftData) - gleiches Prinzip wie
/// `PlanMatchmaker`: reine, ueberall testbare Logik, die erst am Ende
/// `[DaySpec]` ausgibt und von `ProgramInstantiator` materialisiert wird.
///
/// **Bewusste v1-Vereinfachung:** die Belastungs-Schaetzung orientiert sich
/// an denselben DEL-098-Faktoren, die `DayAnalyzer` fuer fertige Tage
/// verwendet, ist aber eine eigene, einfachere Rechnung - `DayAnalyzer`
/// selbst arbeitet auf persistierten `Exercise`-Objekten (SwiftData) und
/// laesst sich nicht ohne Weiteres auf noch nicht existierende Kandidaten-
/// Tage anwenden. Ziel hier ist "hart vs. leicht grob richtig einordnen",
/// nicht numerische Parität mit `DayAnalyzer`.
///
/// **`ExerciseSpec.name`-Werte sind bewusst die exakten Library-Strings**
/// ("Easy Run", "Intervals", ...), keine eigenen Erfindungen - nur so
/// findet `ProgramInstantiator`s namensbasierter Library-Abgleich die
/// bereits getunten DEL-098-Faktoren wieder (sonst landen generische
/// Isolations-Defaults im Plan, siehe `ProgramInstantiator.swift`).
///
/// **Keine Lokalisierung in diesem Typ:** `DeltiqCore` deklariert in
/// `Package.swift` keine `resources:` - es gibt hier gar kein
/// `Bundle.module`, jeder `String(localized:bundle: .module)`-Aufruf waere
/// ein Compile-Fehler. `Candidate.name`/`DaySpec.name` bleiben deshalb
/// hartcodierte deutsche Strings - exakt die gleiche Konvention wie jede
/// `DaySpec(name: "Push A", ...)` in `ProgramTemplates.swift`, und weiterhin
/// der Fallback falls ein Key mal nicht aufloest.
///
/// Zusaetzlich traegt jede `DaySpec` einen ZUSAMMENGESETZTEN
/// `localizationKey` im Format `"key1[·key2[&key3]][#rawSuffix]"` -
/// `DaySpec+DisplayName`/`TrainingDay+DisplayName` in DeltiqUI loesen
/// das auf (Details dort) und geben generierten Tagen damit dieselbe
/// live-sprachumschaltende Anzeige wie Template-Tagen (`plan.day.*`).
/// Wiederverwendet bewusst bereits existierende Keys (`planBuilder.type.*`,
/// `day_type.*`, `muscle.core`) statt neuer Duplikate - nur die drei
/// Lauf-Zonen-Titel (`RunZone.localizationKey`) sind echte neue Keys, weil
/// dafuer noch nichts existierte. Die einzige weitere echte Lokalisierung
/// bleibt `Result.explanationKey` - eine KEY-STRING, die DeltiqUI (wo
/// `.module` existiert) aufloest. Fuer Schritt-1 der Wizard-UI
/// (Trainingsart-AUSWAHL) siehe `TrainingTypeKind.titleKey` in
/// `PlanGeneratorInput.swift`.
public enum PlanGenerator {

    public struct Result: Sendable {
        /// Ein platzierter Tag samt seiner Belastungs-Einordnung fuer die
        /// Step-3-Kapsel. `loadLevel` ist bewusst RELATIV zu dieser einen
        /// generierten Woche (siehe `loadLevels(for:)`) - Kraft- und Cardio-
        /// Haerte sind unterschiedlich skaliert (Kraft summiert ueber alle
        /// Uebungen eines Tages, Cardio ueber die Zonen-Basiswerte) und waeren
        /// als universeller Absolutwert nicht sinnvoll vergleichbar. Das
        /// passt zum README-2.20-Wortlaut: "die Belastung wird verteilt und
        /// die Verteilung erklaert" - es geht um die Position in DIESER
        /// Woche, nicht um einen App-weiten Massstab.
        public struct GeneratedDay: Sendable {
            public let spec: DaySpec
            public let loadLevel: PlanLoadLevel
            /// Primaere Muskelgruppe dieses Tages — stabil durch
            /// spreadByHardness, da nur die Array-Position wechselt.
            /// `nil` fuer Cardio- und EMOM-Tage.
            public let focusMuscle: MuscleGroup?
            /// Kennung der Einheit unabhaengig von ihrer Wochenstelle: Auswahl und Tag darin, bei Aktiver Erholung
            /// negativ. Bleibt gleich, wenn sich nur Werte aendern - daran erkennt `RecalculationAssignment` sie wieder.
            public let unitID: Int

            public init(spec: DaySpec, loadLevel: PlanLoadLevel, focusMuscle: MuscleGroup? = nil, unitID: Int = 0) {
                self.spec = spec
                self.loadLevel = loadLevel
                self.focusMuscle = focusMuscle
                self.unitID = unitID
            }
        }
        public let days: [GeneratedDay]
        /// Lokalisierungs-KEY (nicht aufgeloester Text!) fuer den einen Satz,
        /// der die nicht-triviale Umordnungs-Entscheidung erklaert - `nil`
        /// wenn die Reihenfolge trivial ist (z.B. nur eine Trainingsart
        /// gewaehlt). Core kann den Key nicht selbst aufloesen (kein
        /// `Bundle.module` hier) - der Aufrufer (Wizard-UI in DeltiqUI)
        /// macht `String(localized: String.LocalizationValue(key), bundle: .module)`.
        public let explanationKey: String?

        public init(days: [GeneratedDay], explanationKey: String? = nil) {
            self.days = days
            self.explanationKey = explanationKey
        }
    }

    /// Ein noch nicht platzierter, aber inhaltlich fertiger Tag samt
    /// geschaetzter Belastung fuer die Reihenfolge-Regel.
    private struct Candidate {
        /// Siehe `Result.GeneratedDay.unitID`.
        var unitID = 0
        var name: String
        var localizationKey: String?
        var exercises: [ExerciseSpec]
        let timeFormat: WorkoutTimeFormat?
        let timeCapMinutes: Int?
        var hardness: Double
        /// Primaeere Muskelgruppe des Tages (= pickedMuscles.first aus
        /// strengthCandidates). Bleibt durch spreadByHardness erhalten,
        /// sodass Tests und UI den Tagesfokus stabil lesen koennen.
        /// `nil` fuer Cardio- und EMOM-Kandidaten ohne Muskelfokus.
        let focusMuscle: MuscleGroup?
        /// Kraft-Kandidaten setzen hier den tatsaechlichen Split-Tag
        /// (`.push`/`.pull`/.../`.fullBody`), Cardio/EMOM bleiben bei den
        /// bisher sinngemaess passenden Werten (`.cardio`/`.fullBody`).
        let dayType: DayType
        /// Cardio-Kandidaten setzen dieses Feld analog zum
        /// bereits auf `ExerciseSpec`-Ebene befuellten `enduranceSportKind`
        /// (siehe `cardioCandidates`/`timedCardioCandidates`), damit es bis
        /// zur generierten `DaySpec` durchgereicht wird. `nil` fuer Kraft-
        /// und EMOM-Kandidaten.
        let enduranceSportKind: TrainingTypeKind?
        /// Nur fuer die Reihenfolge, wenn sie nach einer anderen Haerte als `hardness` gehen soll (`GentleCardio`).
        var spreadHardness: Double? = nil
        /// Tempo- oder Intervalllauf nach Plan (auch wenn `GentleCardio` ihn zum ruhigen Lauf macht).
        var isHardRun = false
    }

    /// `shuffle`: Bugfix (Nutzer-Feedback) - `generate(from:)` war komplett
    /// deterministisch, "Neu rechnen" im Wizard (Schritt 3) rief dieselbe
    /// Funktion mit demselben `input` erneut auf und produzierte daher
    /// IMMER exakt dasselbe Ergebnis, obwohl der User eine Alternative
    /// erwartet. `shuffle: true` mischt den nach Muskelgruppe gruppierten
    /// Uebungs-Pool in `strengthCandidates`/`kettlebellEmomCandidate`
    /// (siehe dort) VOR der Auswahl, sodass verschiedene Uebungen aus der
    /// Bibliothek gezogen werden - Tagesanzahl, Cardio-Zonen-Zyklus und die
    /// "keine zwei harten Cardio-Tage direkt hintereinander"-Regel bleiben
    /// unveraendert (Cardio hat pro Zone ohnehin nur eine feste Uebung,
    /// dort gibt es nichts zu mischen). Default `false` haelt jeden
    /// bestehenden Aufrufer (u.a. `PlanGeneratorInstantiator.recalculate`,
    /// alle bisherigen Tests) exakt beim alten, deterministischen Verhalten.
    public static func generate(from input: PlanGeneratorInput, shuffle: Bool = false) -> Result {
        var candidates: [Candidate] = []
        for (selectionIndex, selection) in input.selections.enumerated() {
            let first = candidates.count
            defer {
                for index in first..<candidates.count { candidates[index].unitID = selectionIndex * 100 + index - first }
            }
            if selection.kind.isCardio {
                candidates.append(contentsOf: cardioCandidates(for: selection, baselineBands: input.baselineBands))
            } else {
                candidates.append(contentsOf: strengthCandidates(
                    for: selection, goal: input.trainingGoal ?? .functional, baselineBands: input.baselineBands,
                    safetyStatus: input.baselineSafetyStatus, equipmentProfile: input.equipmentProfile,
                    experienceTrack: input.experienceTrack,
                    firstWeekIntensity: input.firstWeekIntensity, shuffle: shuffle,
                    focus: input.trainingFocus ?? .balanced
                ))
            }
        }

        guard !candidates.isEmpty else {
            return Result(days: [], explanationKey: nil)
        }

        // Dieselbe EINE Entscheidung wie bei der Dosierung (`ReturnerDosing.applies`): wer eine sanfte erste Woche wuenscht,
        // bekommt wie ein Wiedereinsteiger die niedrigere Obergrenze - sonst unterschieden sich beide Plaene.
        let ceilingTrack: ExperienceTrack? =
            ReturnerDosing.applies(track: input.experienceTrack, firstWeekIntensity: input.firstWeekIntensity) ? .returner : input.experienceTrack
        // Verteilt wird auch mit Schwerpunkt, sonst stuenden erst alle Krafttage, dann alle Laeufe (Review GE1-05).
        let ordered = renumberedInWeekOrder(capWeeklyVolume(
            separateHardRuns(spreadByHardness(candidates)),
            ceiling: WeeklyLoadPolicy.weeklyEffectiveSetCeiling(track: ceilingTrack)
        ))
        // Die Badges rechnen wie die Reihenfolge ohne Check: sonst rueckt neben entschaerften Laeufen ein unveraenderter
        // Krafttag auf.
        let levels = loadLevels(for: ordered.map { $0.spreadHardness ?? $0.hardness })
        // P0 Onboarding-Planempfehlung: `activeRecoveryDays` Erholungstage zwischen den harten Tagen (siehe
        // `WeeklyLoadPolicy`). Ohne sie ist `layout` die Identitaet - Reihenfolge und `sequenceIndex` wie bisher.
        let recoveryDays = input.recoveryDayCount
        let slots = ActiveRecoveryDay.layout(trainingDays: ordered.count, recoveryDays: recoveryDays)
        let days = slots.enumerated().map { position, slot -> Result.GeneratedDay in
            switch slot {
            case .training(let index):
                let candidate = ordered[index]
                return Result.GeneratedDay(
                    spec: DaySpec(
                        name: candidate.name,
                        localizationKey: candidate.localizationKey,
                        type: candidate.dayType,
                        sequenceIndex: position + 1,
                        exercises: candidate.exercises,
                        timeFormat: candidate.timeFormat,
                        timeCapMinutes: candidate.timeCapMinutes,
                        enduranceSportKind: candidate.enduranceSportKind
                    ),
                    // Ein entschaerfter Ausdauertag ist nie mehr als "Locker", auch neben noch leichteren Tagen.
                    loadLevel: GentleCardio.applies(input.baselineBands)
                        && candidate.dayType == .cardio && candidate.timeFormat == nil ? .easy : levels[index],
                    focusMuscle: candidate.focusMuscle,
                    unitID: candidate.unitID
                )
            case .recovery:
                // Die Stellen der Erholung haengen nur an den Anzahlen; ihr Inhalt nur an den gemeldeten Beschwerden.
                return Result.GeneratedDay(
                    spec: ActiveRecoveryDay.spec(
                        sequenceIndex: position + 1, variant: slots[..<position].filter { $0 == .recovery }.count,
                        complaints: input.baselineSafetyStatus == .flagged),
                    loadLevel: .easy, unitID: -(position + 1))
            }
        }

        // Die Erholungstage sind die auffaelligste Besonderheit der Woche - ihre Begruendung geht der
        // Verteilungs-Erklaerung vor.
        let explanationKey: String?
        if recoveryDays > 0 {
            explanationKey = ActiveRecoveryDay.explanationKey
        } else if input.selections.count > 1 && ordered.count > 2 {
            explanationKey = "planBuilder.result.explanation.spread"
        } else {
            explanationKey = nil
        }

        return Result(days: days, explanationKey: explanationKey)
    }

    /// P0 Evidenzbasierte Planung: mehr Tage duerfen nicht automatisch mehr Wochensaetze je Muskel heissen. Liegt ein
    /// Muskel ueber der Obergrenze (`WeeklyLoadPolicy.weeklyEffectiveSetCeiling`), nimmt diese Funktion schrittweise je
    /// einen Satz weg - dort, wo er die meisten Ueberschuss-Saetze zugleich abbaut (Grundubungen vor Isolation: ein Satz
    /// Rudern entlastet Ruecken, Bizeps und hintere Schulter), nie unter zwei Saetze je Uebung und ohne eine Uebung zu
    /// entfernen (die Wochen-Abdeckung bleibt unveraendert). Reihenfolge, Uebungen und Wiederholungen bleiben, nur die Satzzahl
    /// sinkt. Zeitformat-Tage und Cardio zaehlen nicht (wie `PlanMuscleVolume`).
    private static func capWeeklyVolume(_ candidates: [Candidate], ceiling: Double) -> [Candidate] {
        let minimumSets = 2
        struct Slot { let day: Int; let index: Int; let primary: MuscleGroup; let secondary: [MuscleGroup] }
        var result = candidates
        var slots: [Slot] = []
        for (day, candidate) in result.enumerated() where candidate.timeFormat == nil {
            for (index, exercise) in candidate.exercises.enumerated() {
                guard let stimulus = PlanMuscleVolume.stimulus(of: exercise) else { continue }
                slots.append(Slot(day: day, index: index, primary: stimulus.primary, secondary: stimulus.secondary))
            }
        }
        func weight(_ slot: Slot, _ muscle: MuscleGroup) -> Double {
            slot.primary == muscle ? 1 : (slot.secondary.contains(muscle) ? 0.5 : 0)
        }
        func sets(_ slot: Slot) -> Int { result[slot.day].exercises[slot.index].sets }
        func excess() -> [MuscleGroup: Double] {
            var effective: [MuscleGroup: Double] = [:]
            for slot in slots {
                for muscle in [slot.primary] + slot.secondary { effective[muscle, default: 0] += weight(slot, muscle) * Double(sets(slot)) }
            }
            return effective.compactMapValues { $0 > ceiling ? $0 - ceiling : nil }
        }
        // Jeder Schritt nimmt genau einen Satz weg - die Schleife endet spaetestens, wenn alle Uebungen auf dem Minimum sind.
        for _ in 0..<(slots.reduce(0) { $0 + sets($1) }) {
            let over = excess()
            guard !over.isEmpty else { break }
            let best = slots.enumerated().filter { sets($0.element) > minimumSets }.map { offset, slot -> (offset: Int, gain: Double) in
                (offset, MuscleGroup.allCases.reduce(0.0) { $0 + (over[$1] != nil ? weight(slot, $1) : 0) })
            }.filter { $0.gain > 0 }.max { lhs, rhs in
                // Mehr Entlastung gewinnt; bei Gleichstand die Uebung mit mehr Saetzen, dann die spaetere im Plan (Zubehoer
                // statt Hauptuebung) - ohne Zufall, damit "Neu rechnen" und Tests reproduzierbar bleiben.
                if lhs.gain != rhs.gain { return lhs.gain < rhs.gain }
                let (l, r) = (slots[lhs.offset], slots[rhs.offset])
                if sets(l) != sets(r) { return sets(l) < sets(r) }
                return (l.day, l.index) < (r.day, r.index)
            }
            guard let chosen = best else { break }
            let slot = slots[chosen.offset]
            result[slot.day].exercises[slot.index] = result[slot.day].exercises[slot.index].withSets(sets(slot) - 1)
        }
        return result
    }

    /// P3.3 (Audit "Gezielte Alternativen statt globalem Shuffle"): bis zu
    /// `count` unterschiedliche, komplette Alternativ-Inhalte fuer GENAU
    /// EINEN Tag - ersetzt den bisherigen "Neu rechnen"-Button
    /// (`generate(shuffle: true)`), der die GESAMTE Woche neu wuerfelte und
    /// damit jede manuelle Fixierung/Aenderung an ANDEREN Tagen unsichtbar
    /// mit wegspuelte (Abnahme B04 "keine stillen Verluste bei manuellen
    /// Aenderungen + Neuberechnung"). Diese Funktion ruehrt ausschliesslich
    /// `day` an - der Aufrufer (`PlanDraft.replaceContent`) ersetzt gezielt
    /// NUR diesen einen Tag, alle anderen bleiben unveraendert.
    public enum AlternativeGenerationResult: Sendable, Equatable {
        case alternatives([DaySpec])
        /// Dieser Tag ist Cardio (`cardioCandidates` liefert pro Zone eine
        /// feste Abfolge - es gibt nichts zu variieren) ODER passt zu
        /// keiner der `input.selections` mehr (z.B. weil sich Schritt 1/2
        /// seither geaendert haben). Ein eigener Fall statt einer leeren
        /// `[DaySpec]`-Liste, damit der Aufrufer einen SICHTBAREN Konflikt
        /// zeigen kann statt einer stillen "zufaellig keine Alternativen"-
        /// Deutung (Abnahme B05 "sichtbarer Konflikt statt abgeschnittener
        /// Einheiten").
        case noAlternativesAvailable
    }

    public static func targetedAlternatives(
        for day: DaySpec,
        input: PlanGeneratorInput,
        count: Int = 3
    ) -> AlternativeGenerationResult {
        guard !day.exercises.isEmpty, !day.exercises.contains(where: \.isCardio) else {
            return .noAlternativesAvailable
        }
        // Ein Erholungstag ist bewusst fest - eine "Alternative" aus dem Kraft-Pool machte ihn zum harten Tag.
        guard !ActiveRecoveryDay.isRecoveryDay(day) else { return .noAlternativesAvailable }
        guard let selection = matchingSelection(for: day, in: input.selections) else {
            return .noAlternativesAvailable
        }

        var seenExerciseSets: Set<Set<String>> = [Set(day.exercises.map(\.name))]
        var alternatives: [DaySpec] = []
        var attempts = 0
        let maxAttempts = count * 8
        // Dieselbe Ceiling wie `generate(from:)` (siehe dort) - verhindert
        // zumindest, dass EINE Alternative fuer sich genommen schon die ganze
        // Wochen-Obergrenze einer Muskelgruppe aufbraucht. Diese Funktion
        // sieht laut eigenem Doc-Kommentar oben bewusst nur den einen Tag,
        // nicht die restliche (unveraenderte) Woche - eine ueber mehrere Tage
        // verteilte Pruefung wie in `generate` ist hier architektonisch nicht
        // moeglich, aber das Fehlen jeder Pruefung liess eine Alternative
        // unbegrenzt viele Saetze vorschlagen.
        let ceilingTrack: ExperienceTrack? =
            ReturnerDosing.applies(track: input.experienceTrack, firstWeekIntensity: input.firstWeekIntensity)
                ? .returner : input.experienceTrack
        let ceiling = WeeklyLoadPolicy.weeklyEffectiveSetCeiling(track: ceilingTrack)

        while alternatives.count < count, attempts < maxAttempts {
            attempts += 1
            let candidates = strengthCandidates(
                for: selection, goal: input.trainingGoal ?? .functional, baselineBands: input.baselineBands,
                safetyStatus: input.baselineSafetyStatus, equipmentProfile: input.equipmentProfile,
                experienceTrack: input.experienceTrack,
                firstWeekIntensity: input.firstWeekIntensity, shuffle: true,
                focus: input.trainingFocus ?? .balanced
            )
            // Phase 5: `candidates` enthaelt die Kandidaten der GANZEN
            // Woche. Ohne diesen Filter konnte die Alternative fuer einen
            // Push-Tag der Inhalt eines Beintags sein - `type: day.type` (unten)
            // haette den Tag trotzdem weiter "Push" genannt. Gleicher Platz in
            // der Woche = gleicher Split-Typ UND gleiche Tagesform (Kraft vs.
            // Zeitformat-Finisher); gibt es keinen, bleibt es beim alten Pool.
            let sameSlot = candidates.filter {
                $0.dayType == day.type && ($0.timeFormat == nil) == (day.timeFormat == nil)
            }
            guard let picked = (sameSlot.isEmpty ? candidates : sameSlot).randomElement() else { break }
            let pickedNames = Set(picked.exercises.map(\.name))
            guard !pickedNames.isEmpty, !seenExerciseSets.contains(pickedNames) else { continue }
            seenExerciseSets.insert(pickedNames)
            let capped = capWeeklyVolume([picked], ceiling: ceiling)[0]
            alternatives.append(DaySpec(
                name: capped.name,
                localizationKey: capped.localizationKey,
                type: day.type,
                sequenceIndex: day.sequenceIndex,
                exercises: capped.exercises,
                timeFormat: capped.timeFormat,
                timeCapMinutes: capped.timeCapMinutes
            ))
        }

        return alternatives.isEmpty ? .noAlternativesAvailable : .alternatives(alternatives)
    }

    /// Rekonstruiert, aus welcher `PlanGeneratorTypeSelection` ein bereits
    /// generierter Tag stammt - ueber Equipment-Pool-Zugehoerigkeit statt
    /// einer gespeicherten Referenz (es gibt bislang keine; `DaySpec`
    /// traegt keine Herkunfts-ID, siehe Datei-Kommentar). Nutzt denselben
    /// `strengthEquipmentPool` wie `strengthCandidates` - bei mehreren
    /// gewaehlten Gerätearten (`equipmentPool`) ist dieser Pool nicht mehr
    /// zwangslaeufig disjunkt zu anderen Selections, aber fuer die
    /// `.strength`-Ziele (Hypertrophie/Kraft/Funktional/Gewichtsverlust)
    /// gibt es ohnehin nur noch GENAU EINE Kraft-Selection pro Woche (siehe
    /// `GoalDrivenPlanSelectionBuilder.makeSelections`), die Rekonstruktion
    /// bleibt also eindeutig.
    private static func matchingSelection(
        for day: DaySpec,
        in selections: [PlanGeneratorTypeSelection]
    ) -> PlanGeneratorTypeSelection? {
        let dayExerciseNames = Set(day.exercises.map(\.name))
        guard !dayExerciseNames.isEmpty else { return nil }
        for selection in selections {
            let equipmentSet = strengthEquipmentPool(for: selection)
            guard !equipmentSet.isEmpty else { continue }
            let poolNames = Set(
                ExerciseLibraryData.all
                    .filter { equipmentSet.contains($0.equipment) && !$0.isCardio }
                    .map(\.name)
            )
            if dayExerciseNames.isSubset(of: poolNames) {
                return selection
            }
        }
        return nil
    }

    // MARK: - Strength candidates

    /// Device-Bugreport ("Plan wird nach Geraeteart statt Trainingstagen
    /// aufgeteilt"): `selection.equipmentPool` (mehrere gewaehlte
    /// Gerätearten) hat Vorrang vor `kind.equipmentFilter` (genau eine) -
    /// siehe `PlanGeneratorTypeSelection`-Doc. Leer nur fuer die beiden
    /// Cardio-Kinds, die diesen Pfad nie erreichen.
    private static func strengthEquipmentPool(for selection: PlanGeneratorTypeSelection) -> Set<Equipment> {
        if let pool = selection.equipmentPool, !pool.isEmpty { return pool }
        if let single = selection.kind.equipmentFilter { return [single] }
        return []
    }

    /// Grunduebungen, die auch Anfaengern und "sehr niedrig" angeboten werden - nur als Lueckenfueller, wenn eine
    /// Auswahl aus genau diesem Geraet sonst eine Muskelgruppe oder ein Grundmuster verliert. Der Katalog hat keine
    /// Anfaengeruebung mit der Langhantel fuer Brust, Ruecken und Beine und keine mit der Kettlebell fuer Brust,
    /// Ruecken und Gesaess. Bewusste Lockerung von Issue #51 R3 (Nutzerentscheidung), dafuer mit einer Wiederholung
    /// mehr Reserve. Der Swing, die einzige Kettlebell-Hueftbeuge, gehoert auf Nutzerwunsch nicht dazu. Wurden im
    /// Start-Check Beschwerden gemeldet, gibt es die Lockerung nicht (Nutzerentscheidung).
    static let barbellBasicNames: Set<String> = [
        "Back Squat", "Bench Press", "Standing Overhead Press", "Barbell Bent-Over Row", "Romanian Deadlift"
    ]
    static let kettlebellBasicNames: Set<String> = ["Kettlebell Single-Arm Row", "Kettlebell One Arm Floor Press"]

    /// Der Uebungspool einer Kraft-Selection: regulaer gefiltert plus Lueckenfueller.
    /// `internal`: `PlanQualityAnalyzer` bewertet gegen genau diesen Pool.
    static func strengthPool(
        for selection: PlanGeneratorTypeSelection, baselineBands: BaselineBands?,
        safetyStatus: SafetyStatus? = nil, equipmentProfile: UserEquipmentProfile?
    ) -> [ExerciseTemplateSpec] {
        let regular = gatedStrengthPool(for: selection, baselineBands: baselineBands, equipmentProfile: equipmentProfile)
        return regular + basicGapFillers(
            for: selection, regular: regular, safetyStatus: safetyStatus, equipmentProfile: equipmentProfile)
    }

    /// Die Grunduebungen des Geraets, die dem regulaeren Pool fehlen. Nur wenn allein die Langhantel oder allein die
    /// Kettlebell gewaehlt ist (mit weiterem Geraet bleibt die Schutzregel), und ein leerer Pool bleibt leer (siehe
    /// `applyingStartCheck`). Ausstattung und Deaktivierung gelten wie sonst auch.
    private static func basicGapFillers(
        for selection: PlanGeneratorTypeSelection, regular: [ExerciseTemplateSpec],
        safetyStatus: SafetyStatus?, equipmentProfile: UserEquipmentProfile?
    ) -> [ExerciseTemplateSpec] {
        let basics: Set<String>
        switch strengthEquipmentPool(for: selection) {
        case [.barbell]: basics = barbellBasicNames
        case [.kettlebell]: basics = kettlebellBasicNames
        default: return []
        }
        guard safetyStatus != .flagged, !regular.isEmpty else { return [] }
        let muscles = Set(regular.map(\.primaryMuscle))
        let patterns = Set(regular.map(\.planPattern))
        return ExerciseLibraryData.all.filter {
            basics.contains($0.name)
                && (!muscles.contains($0.primaryMuscle) || !patterns.contains($0.planPattern))
                && ExerciseEligibilityGate.isEligible(
                    $0, equipmentProfile: equipmentProfile, allowedDifficulties: difficultiesAtOrBelow(.intermediate))
        }
    }

    /// Equipment-Kategorie, Schwierigkeit, Deaktivierung und `equipmentRequirement` laufen ueber das
    /// gemeinsame Gate (PR-#316-Review Punkt 3, Issue #314 - GIF-Bedingungen
    /// vorerst wirkungslos, siehe `ExerciseEligibilityGate.isStrictGateActive`),
    /// danach das Baseline-Band.
    ///
    /// Phase 3 Teil 2: Dehnungen sind nie Arbeitssaetze (vorher
    /// konnte z.B. "Hamstring Stretch" als "Beinbeuger-Abdeckung" von
    /// Koerpergewicht-Nutzern gewaehlt werden), und Konditionierungsdrills
    /// (Burpees, Hampelmann ...) bleiben nur fuer Muskelgruppen im Pool, die
    /// sonst GAR keine Krafttrainings-Uebung haben (z.B. Kurzhantel-Core).
    private static func gatedStrengthPool(
        for selection: PlanGeneratorTypeSelection, baselineBands: BaselineBands?,
        equipmentProfile: UserEquipmentProfile?
    ) -> [ExerciseTemplateSpec] {
        let equipmentSet = strengthEquipmentPool(for: selection)
        guard !equipmentSet.isEmpty else { return [] }
        let allowedDifficulties = difficultiesAtOrBelow(selection.experience)
        let equipmentPool = ExerciseLibraryData.all.filter {
            equipmentSet.contains($0.equipment) && !$0.isCardio
                && ExerciseEligibilityGate.isEligible($0, equipmentProfile: equipmentProfile, allowedDifficulties: allowedDifficulties)
        }
        let banded: [ExerciseTemplateSpec]
        if let bands = baselineBands {
            banded = equipmentPool.filter { spec in
                guard let minBand = spec.effectiveBaselineMinBand else { return true }
                return bands.band(for: spec.primaryMuscle).meetsMinimum(minBand)
            }
        } else {
            banded = equipmentPool
        }
        let withoutStretches = banded.filter { $0.planPattern != .stretch }
        let musclesWithStrengthWork = Set(
            withoutStretches.filter { $0.planPattern != .conditioning }.map(\.primaryMuscle)
        )
        return withoutStretches.filter {
            $0.planPattern != .conditioning || !musclesWithStrengthWork.contains($0.primaryMuscle)
        }
    }

    private static func strengthCandidates(
        for selection: PlanGeneratorTypeSelection, goal: TrainingGoal, baselineBands: BaselineBands?,
        safetyStatus: SafetyStatus?, equipmentProfile: UserEquipmentProfile?, experienceTrack: ExperienceTrack?,
        firstWeekIntensity: FirstWeekIntensity?, shuffle: Bool,
        focus: TrainingFocus = .balanced
    ) -> [Candidate] {
        let equipmentSet = strengthEquipmentPool(for: selection)
        guard !equipmentSet.isEmpty else { return [] }
        let regular = gatedStrengthPool(for: selection, baselineBands: baselineBands, equipmentProfile: equipmentProfile)
        let fillers = basicGapFillers(
            for: selection, regular: regular, safetyStatus: safetyStatus, equipmentProfile: equipmentProfile)
        let pool = regular + fillers
        guard !pool.isEmpty else { return [] }

        let byMuscle = groupedByMuscle(pool, shuffle: shuffle)
        let muscleOrder = MuscleGroup.allCases
        let (sets, repsMin, repsMax, restSeconds, targetRir) = strengthVolume(
            for: selection.experience, goal: goal, track: experienceTrack, firstWeekIntensity: firstWeekIntensity
        )
        let exerciseCountByDuration = max(3, min(7, selection.sessionDurationMinutes / 7))
        // Typische Wiederholungsuebung als Referenz fuer die Obergrenze; die tatsaechlichen Kosten
        // (Haltezeiten, hohe Wiederholungszahlen) prueft der Budget-Waechter in der Auswahl unten.
        let fullCost = PlanTimeEstimate.strengthSeconds(
            sets: sets, restSeconds: restSeconds, repsMin: repsMin, repsMax: repsMax, isTimeBased: false
        )
        let exerciseCountByBudget = max(1, min(7, (selection.sessionDurationMinutes * 60) / fullCost))
        let exerciseCount = min(exerciseCountByDuration, exerciseCountByBudget)
        let isShortPlan = selection.daysPerWeek <= 2 && exerciseCount <= 3
        let budgetSeconds = selection.sessionDurationMinutes * 60
        let additionCost: (ExerciseTemplateSpec) -> Int = {
            additionSeconds(
                of: $0, sets: sets, experience: selection.experience, repsMin: repsMin, repsMax: repsMax,
                restSeconds: restSeconds
            )
        }
        let kindLabel = germanTypeLabel(selection.kind)
        let kindKey = selection.kind.titleKey
        // Mehrere Gerätearten kombiniert: der Tages-Titel soll den
        // Trainingssplit beschreiben ("Push & Pull"), nicht pauschal eine
        // einzelne Geräteart nennen, die den Tag gar nicht exklusiv traegt.
        let isMixedEquipment = equipmentSet.count > 1

        // Sanfter Einstieg ueber den ganzen Plan: eine Entscheidung fuer EMOM und Baseline-Dosierung.
        let dosesWholePlan = ReturnerDosing.applies(track: experienceTrack, firstWeekIntensity: firstWeekIntensity)
        var result: [Candidate] = []
        // F4: Soft-Wochenpenalty — Uebungen, die an Tag N gewaehlt wurden,
        // werden an Tag N+1 niedriger gerankt (nicht verboten).
        var weeklyNames: Set<String> = []
        for dayIndex in 0..<selection.daysPerWeek {
            // README 2.20: letzter Tag einer >=3-taegigen Kettlebell-Auswahl
            // wird zum EMOM-Finisher - passt zum bereits gebauten CrossFit/
            // Kettlebell-Vorlagen-Stil (README 2.9) statt jede Trainingsart
            // gleich zu behandeln.
            if selection.kind == .kettlebell, selection.daysPerWeek >= 3, dayIndex == selection.daysPerWeek - 1 {
                // Ohne Lueckenfueller: im EMOM greift keine Dosierung. Unter drei Uebungen lohnt sich keine Rotation,
                // dann wird es ein gewoehnlicher Tag (Review GE1-09).
                let rotation = emomRotation(
                    pool: regular, muscleOrder: muscleOrder, goal: goal, experience: selection.experience,
                    weeklyNames: weeklyNames, shuffle: shuffle)
                if rotation.count >= 3 {
                    let isGentle = selection.experience == .beginner || dosesWholePlan
                    result.append(kettlebellEmomCandidate(
                        rotation: rotation, kindLabel: kindLabel, kindKey: kindKey,
                        isMixedEquipment: isMixedEquipment,
                        sessionDurationMinutes: selection.sessionDurationMinutes,
                        experience: selection.experience, isGentle: isGentle, bands: baselineBands
                    ))
                    continue
                }
            }

            let dayType = splitDayType(daysPerWeek: selection.daysPerWeek, dayIndex: dayIndex)
            // 1-3 Tage bleiben exakt bei der alten Ganzkoerper-Rotation
            // (Cursor=dayIndex ueber die feste `muscleOrder`) - ab 4 Tagen
            // bekommt jeder Tag eine bevorzugte Besuchsreihenfolge (Push/Pull/
            // Legs/Upper/Lower), die fehlende Gruppen anschliessend genau wie
            // bisher als Fallback mitnimmt (siehe `muscleVisitOrder`).
            let dayMuscleOrder = selection.daysPerWeek < 4 ? muscleOrder : muscleVisitOrder(for: dayType)
            var selectedSpecs: [ExerciseTemplateSpec] = []
            var pickedMuscles: [MuscleGroup] = []
            var hardness = 0.0
            var cnsLoadToday = 0.0
            var secondsToday = 0
            let isSplitDay = selection.daysPerWeek >= 4
            func pick(from order: [MuscleGroup], target: Int, capped: Bool = true) {
                var cursor = 0
                var gc = 0
                let maxPicks = byMuscle.values.map(\.count).max() ?? 1
                while selectedSpecs.count < target, gc < order.count * maxPicks {
                    defer { gc += 1 }
                    let muscle = order[cursor % order.count]
                    cursor += 1
                    guard let group = byMuscle[muscle], !group.isEmpty else { continue }
                    if capped, isSplitDay, let limit = splitDayLimit(muscle),
                       pickedMuscles.filter({ $0 == muscle }).count >= limit { continue }
                    // Review PR #317: nur Uebungen, die nach echter Rechnung (Haltezeiten, hohe Wdh.) noch ins
                    // Budget passen - die erste Uebung eines Tages bleibt immer erlaubt (Mindestinhalt).
                    let available = group.filter { c in
                        !selectedSpecs.contains(where: { $0.name == c.name })
                            && (selectedSpecs.isEmpty || secondsToday + additionCost(c) <= budgetSeconds)
                    }
                    guard !available.isEmpty else { continue }
                    // Split-Tag: je Muskel hoechstens zweimal dasselbe Bewegungsmuster (nicht dreimal Klimmzug).
                    let fresh = isSplitDay ? available.filter { c in
                        selectedSpecs.filter { $0.primaryMuscle == muscle && $0.planPattern == c.planPattern }.count < 2
                    } : []
                    // Kurze Plaene: Mehrgelenksuebungen zuerst (Kniebeuge statt Beinstrecker, Review GE1-07).
                    let compounds = isShortPlan ? available.filter { $0.planPattern.isMultiJoint } : []
                    let choices = !compounds.isEmpty ? compounds : fresh.isEmpty ? available : fresh
                    let spec = shuffle
                        ? choices.randomElement()!
                        : choices.max(by: {
                            exerciseScore($0, goal: goal, experience: selection.experience,
                                          cnsLoadToday: cnsLoadToday, weeklyNames: weeklyNames)
                            < exerciseScore($1, goal: goal, experience: selection.experience,
                                             cnsLoadToday: cnsLoadToday, weeklyNames: weeklyNames)
                        })!
                    selectedSpecs.append(spec)
                    pickedMuscles.append(muscle)
                    cnsLoadToday += spec.cnsDemandFactor
                    secondsToday += additionCost(spec)
                    hardness += strengthHardness(spec, sets: sets, experience: selection.experience)
                }
            }
            // 1-3 Tage: Rotation ueber alle Muskeln. Ab 4 Tagen ist jeder Tag ein Split-Tag (Review GE1-01): erst
            // seine Muskeln, auch mehrfach, die uebrigen nur, wenn die nichts mehr hergeben.
            let startAt = selection.daysPerWeek < 4 ? dayIndex % dayMuscleOrder.count : 0
            let slots = isShortPlan ? shortPlanSlots(dayIndex: dayIndex) : []
            let slotOrder = slots.flatMap { $0 }
            let rotated = isShortPlan
                ? slotOrder + muscleOrder.filter { !slotOrder.contains($0) }
                : Array(dayMuscleOrder.dropFirst(startAt)) + Array(dayMuscleOrder.prefix(startAt))
            let splitOrder = selection.daysPerWeek < 4 ? [] : fillOrder(for: dayType)
            func fill(skipping skipped: [MuscleGroup] = []) {
                // Die Split-Muskeln duerfen sich wiederholen, auch wenn der Schwerpunkt sie schon hatte.
                pick(from: splitOrder, target: exerciseCount)
                let rest = rotated.filter { !skipped.contains($0) }
                pick(from: rest, target: exerciseCount)
                // Gibt das Geraet sonst nichts her, darf ein kleiner Muskel doch oefter.
                pick(from: rest, target: exerciseCount, capped: false)
            }
            if focus == .balanced {
                // Kurze Plaene: je Platz genau eine Uebung; gibt ein Platz nichts her, fuellt `fill` auf.
                for slot in slots where selectedSpecs.count < exerciseCount {
                    pick(from: slot, target: selectedSpecs.count + 1)
                }
                fill()
            } else {
                let region = focus.region!
                // All muscles in the focus region: focus muscles first, then remaining region muscles.
                let focusMuscleOrder: [MuscleGroup] = focus.focusMuscles
                    + muscleOrder.filter { MuscleRegion($0) == region && !focus.focusMuscles.contains($0) }
                let rawQ = FocusQuota.focusSlots(exerciseCount: exerciseCount, dayType: dayType,
                                                  daysPerWeek: selection.daysPerWeek, focus: focus)
                // Cap to muscles with actual exercises: prevents cursor wrap from double-picking same muscle
                let availableFocusMuscleCount = focusMuscleOrder.filter { !(byMuscle[$0]?.isEmpty ?? true) }.count
                let q = min(rawQ, availableFocusMuscleCount)
                if q == 0 {
                    fill()
                } else {
                    pick(from: focusMuscleOrder, target: q)
                    fill(skipping: pickedMuscles)
                }
            }
            // F5: physiologisch sinnvolle Reihenfolge — Fokus zuerst,
            // dann absteigend nach Erholungsanforderung, Ermuedungs-Puffer.
            let exercises = sortForSession(selectedSpecs, goal: goal, dayPrimaryMuscle: pickedMuscles.first).map {
                prescription($0, sets: sets, experience: selection.experience, repsMin: repsMin, repsMax: repsMax,
                             restSeconds: restSeconds, targetRir: targetRir)
            }
            weeklyNames.formUnion(exercises.map(\.name))

            let focusLabel = muscleFocusLabel(pickedMuscles, dayIndex: dayIndex)
            let focusKey = muscleFocusKey(pickedMuscles, dayIndex: dayIndex)
            result.append(Candidate(
                name: isMixedEquipment ? focusLabel : "\(kindLabel) · \(focusLabel)",
                localizationKey: isMixedEquipment ? focusKey : "\(kindKey)·\(focusKey)",
                exercises: exercises,
                timeFormat: nil,
                timeCapMinutes: nil,
                hardness: hardness,
                focusMuscle: pickedMuscles.first,
                dayType: dayType,
                enduranceSportKind: nil
            ))
        }
        let namesBeforeCoverage = result.map { $0.exercises.map(\.name) }
        // Fixpunkt statt einem Durchlauf: eine Reparatur kann erst eine Ersetzungs-
        // moeglichkeit fuer eine zuvor uebersprungene Luecke schaffen (z.B. ein neues
        // Duplikat macht eine Uebung entbehrlich). Jede Aenderung deckt mindestens
        // eine Muskelgruppe/ein Grundmuster mehr ab und nimmt nie eines weg - das
        // terminiert, und das Ergebnis haengt nicht von der Pruefreihenfolge ab
        // (`PlanQualityAnalyzer` bewertet genau diesen Endzustand).
        var namesBeforePass: [[String]]
        repeat {
            namesBeforePass = result.map { $0.exercises.map(\.name) }
            result = ensureWeeklyMuscleCoverage(
                result, pool: pool, goal: goal, experience: selection.experience,
                sessionDurationMinutes: selection.sessionDurationMinutes,
                sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, targetRir: targetRir
            )
            result = ensureWeeklyPatternCoverage(
                result, pool: pool, goal: goal, experience: selection.experience,
                sessionDurationMinutes: selection.sessionDurationMinutes,
                repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, targetRir: targetRir
            )
        } while result.map({ $0.exercises.map(\.name) }) != namesBeforePass
        resortChangedDays(&result, namesBeforeCoverage: namesBeforeCoverage, goal: goal)
        if selection.daysPerWeek < 4 {
            relabelBroadDays(&result, kindLabel: kindLabel, kindKey: kindKey, isMixedEquipment: isMixedEquipment)
        }
        disambiguateDuplicateNames(&result)
        // #318 Punkt 11: ZULETZT dosiert. Auswahl und Abdeckung bleiben von der Dosierung unabhaengig ("derselbe Plan,
        // nur vorsichtiger" - wie bei Vorlagen, deren Uebungen die Dosierung auch nie aendert); Einstiegspunkt fuer
        // `generate`, `targetedAlternatives` und damit Vorschau, Speichern, Neu rechnen und Alternativen. Wer schon
        // im ganzen Plan dosiert wird (`strengthVolume`), bekommt die Regel nie ein zweites Mal.
        if !dosesWholePlan {
            // Lueckenfueller auch ohne "sehr niedrig" vorsichtig: eine Wiederholung mehr Reserve. Die Saetze bleiben,
            // sonst bekaemen die Grunduebungen weniger Volumen als die Curls daneben. Nie doppelt.
            let gapFillers = Set(fillers.map(\.name))
            for index in result.indices where result[index].timeFormat == nil {
                result[index].exercises = result[index].exercises.map {
                    let dosed = ReturnerDosing.applyingBaseline(to: $0, bands: baselineBands)
                    guard dosed == $0, gapFillers.contains($0.name), $0.role == .workingSet else { return dosed }
                    return $0.withTargetRir(ReturnerDosing.reserve($0.targetRir))
                }
            }
        }
        return result
    }

    /// Review GE1-07: bei 1-2 Tagen und hoechstens drei Uebungen reichte die feste Rotation (Brust, Ruecken,
    /// Schultern, ...) nicht bis zu den Beinen. Dann je ein Platz fuer Beine, Druecken und Ziehen; der zweite Tag zieht
    /// vor dem Druecken, damit auch zwei Uebungen je Tag in der Woche alles abdecken.
    private static func shortPlanSlots(dayIndex: Int) -> [[MuscleGroup]] {
        let push: [MuscleGroup] = [.chest, .shoulders, .triceps]
        let pull: [MuscleGroup] = [.back, .biceps]
        return dayIndex % 2 == 0
            ? [[.quads, .glutes, .hamstrings], push, pull]
            : [[.hamstrings, .glutes, .quads], pull, [.shoulders, .chest, .triceps]]
    }

    /// Phase 3 Teil 2 (D7): ein Ganzkoerpertag bei 1-3 Trainingstagen hiess nach
    /// den ersten zwei Muskel-Kategorien "Push & Pull", obwohl er (nach Abdeckung)
    /// auch Beine/Core enthaelt. Ab drei verschiedenen Kategorien im ENDGUELTIGEN
    /// Inhalt ehrlich "Ganzkoerper N". Splits (>= 4 Tage) behalten ihren Fokus-Titel.
    private static func relabelBroadDays(
        _ candidates: inout [Candidate], kindLabel: String, kindKey: String, isMixedEquipment: Bool
    ) {
        for index in candidates.indices where candidates[index].timeFormat == nil {
            var distinct: [MuscleCategory] = []
            for exercise in candidates[index].exercises {
                guard let muscle = ExerciseLibraryData.byName[exercise.name]?.primaryMuscle else { continue }
                let category = MuscleCategory(muscle)
                if !distinct.contains(category) { distinct.append(category) }
            }
            guard distinct.count >= 3 else { continue }
            let label = "\(fullBodyGermanLabel) \(index + 1)"
            let key = "day_type.full_body#\(index + 1)"
            candidates[index].name = isMixedEquipment ? label : "\(kindLabel) · \(label)"
            candidates[index].localizationKey = isMixedEquipment ? key : "\(kindKey)·\(key)"
        }
    }

    /// Phase 3 Teil 2 (D3): zeitbasierte Uebungen (Plank, Seitstuetz, L-Sit,
    /// Farmer's Walk ...) tragen ihre Dauer in den `reps`-Feldern als SEKUNDEN
    /// (`ExerciseLog`: `durationSeconds ?? (isTimeBased ? reps : 0)`,
    /// `ExerciseAlternativeFinder` konvertiert ebenso). Der Generator vergab
    /// vorher den Wiederholungsbereich des Ziels (z.B. "Plank 10-12"), also
    /// 10-12 SEKUNDEN Halten. Jetzt erfahrungsabhaengige Haltezeiten.
    static func prescription(
        _ spec: ExerciseTemplateSpec, sets: Int, experience: DifficultyLevel,
        repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float
    ) -> ExerciseSpec {
        let hold = spec.isTimeBased ? holdSeconds(for: experience) : nil
        return ExerciseSpec(name: spec.name, sets: sets, repsMin: hold?.min ?? repsMin, repsMax: hold?.max ?? repsMax,
                            restSeconds: restSeconds, targetRir: targetRir)
    }

    /// Auch vom `ExerciseAlternativeFinder` genutzt (Einheitenwechsel Wdh. -> Halten), damit eine
    /// getauschte Haltezeit dieselbe erfahrungsabhaengige Vorgabe bekommt wie eine generierte.
    static func holdSeconds(for experience: DifficultyLevel) -> (min: Int, max: Int) {
        switch experience {
        case .beginner:     return (20, 30)
        case .intermediate: return (30, 45)
        case .advanced:     return (40, 60)
        }
    }

    /// Nach Ersetzen/Ergaenzen die physiologische Reihenfolge (`sortForSession`)
    /// fuer genau die Tage neu herstellen, deren Uebungsliste sich geaendert hat -
    /// vorher landete eine Ergaenzung stur am Tagesende, auch vor/hinter Core.
    /// Sets/Reps/Pausen bleiben pro Uebung (ueber den Namen) erhalten.
    private static func resortChangedDays(
        _ candidates: inout [Candidate], namesBeforeCoverage: [[String]], goal: TrainingGoal
    ) {
        for index in candidates.indices where candidates[index].timeFormat == nil {
            guard candidates[index].exercises.map(\.name) != namesBeforeCoverage[index] else { continue }
            let byName = Dictionary(candidates[index].exercises.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            let specs = candidates[index].exercises.compactMap { ExerciseLibraryData.byName[$0.name] }
            let sorted = sortForSession(specs, goal: goal, dayPrimaryMuscle: candidates[index].focusMuscle)
            candidates[index].exercises = sorted.compactMap { byName[$0.name] }
        }
    }

    /// Ab 4 Tagen/Woche bekommt jeder Tag einen erkennbaren Split-Typ statt der
    /// flachen Ganzkoerper-Rotation. 1-3 Tage bleiben `.fullBody` (siehe Aufrufer
    /// in `strengthCandidates`, der dafuer das alte Cursor-Verhalten beibehaelt).
    /// Der letzte von 7 Tagen ist bewusst wieder `.fullBody` statt eines
    /// dritten Push/Pull/Legs-Durchlaufs - ein reiner 7. Wiederholungstag haette
    /// keinen zusaetzlichen Erholungstag mehr vor sich.
    private static func splitDayType(daysPerWeek: Int, dayIndex: Int) -> DayType {
        switch daysPerWeek {
        case ..<4: return .fullBody
        case 4: return dayIndex % 2 == 0 ? .upper : .lower
        case 5:
            switch dayIndex % 5 {
            case 0: return .push
            case 1: return .pull
            case 2: return .legs
            case 3: return .upper
            default: return .lower
            }
        case 6:
            switch dayIndex % 3 {
            case 0: return .push
            case 1: return .pull
            default: return .legs
            }
        default:
            if dayIndex == daysPerWeek - 1 { return .fullBody }
            switch dayIndex % 3 {
            case 0: return .push
            case 1: return .pull
            default: return .legs
            }
        }
    }

    /// Bevorzugte Muskelgruppen fuer einen Split-Tag, in Prioritaets-
    /// Reihenfolge - KEIN harter Filter: `muscleVisitOrder` haengt alle
    /// restlichen `MuscleGroup`s unveraendert als Fallback an, damit ein
    /// schmaler Equipment-Pool (z.B. nur Kettlebell) nie einen leeren
    /// "Push-Tag" erzwingt (dieselben Sicherheitsnetze wie zuvor: leere
    /// Gruppen werden uebersprungen, `ensureWeeklyMuscleCoverage` gleicht
    /// strukturell fehlende Gruppen am Wochenende aus).
    private static func priorityMuscles(for dayType: DayType) -> [MuscleGroup] {
        switch dayType {
        case .push:  return [.chest, .shoulders, .triceps]
        case .pull:  return [.back, .biceps]
        case .legs, .lower: return [.quads, .hamstrings, .glutes, .calves]
        case .upper: return [.chest, .back, .shoulders, .biceps, .triceps]
        default:     return []
        }
    }

    /// Reihenfolge zum Auffuellen eines Split-Tags. Zug: Ruecken doppelt, sonst gaebe es so viele Curls wie Ruderzuege.
    private static func fillOrder(for dayType: DayType) -> [MuscleGroup] {
        dayType == .pull ? [.back, .biceps, .back] : priorityMuscles(for: dayType)
    }

    /// Hoechstens so viele Uebungen eines kleinen Muskels an einem Split-Tag.
    private static func splitDayLimit(_ muscle: MuscleGroup) -> Int? {
        switch muscle {
        case .calves: return 1
        case .biceps, .triceps: return 2
        default: return nil
        }
    }

    /// Tage aus `targets`, deren Split den Muskel trainiert (Review GE1-01). Trainiert ihn keiner (Rumpf,
    /// Ganzkoerpertage), zaehlen alle.
    private static func splitDays(for muscle: MuscleGroup, in candidates: [Candidate], among targets: [Int]) -> [Int] {
        let fitting = targets.filter { priorityMuscles(for: candidates[$0].dayType).contains(muscle) }
        return fitting.isEmpty ? targets : fitting
    }

    private static func muscleVisitOrder(for dayType: DayType) -> [MuscleGroup] {
        let priority = priorityMuscles(for: dayType)
        guard !priority.isEmpty else { return MuscleGroup.allCases }
        return priority + MuscleGroup.allCases.filter { !priority.contains($0) }
    }

    /// Issue #51 Punkt 1: der Pro-Tag-Rundlauf oben startet seinen
    /// Muskel-Cursor bei `dayIndex` und waehlt genau `exerciseCount` (3-7)
    /// von `MuscleGroup.allCases.count` (10) Gruppen — bei 1-2 Trainingstagen
    /// und/oder kurzen Sessions deckt das die GANZE Woche ueber strukturell
    /// nicht alle Gruppen ab (z.B. Beinbeuger/Gesaess/Core fehlen komplett,
    /// wenn der Cursor nie bis dorthin kommt). Ergaenzt NACH der eigentlichen
    /// Auswahl pro fehlender GROSSER Gruppe (`majorMuscleGroups`) GENAU EINE
    /// zusaetzliche Uebung in den Tag mit den wenigsten Uebungen — der
    /// bestehende Titel/Fokus (aus `pickedMuscles`) bleibt unveraendert, nur
    /// die Uebungsliste waechst.
    ///
    /// Bewusst NUR die grossen Gruppen (chest/back/shoulders/quads/
    /// hamstrings/glutes/core), NICHT `MuscleGroup.allCases` komplett: Arme
    /// (Bizeps/Trizeps) und Waden sind klassische Isolations-/Beilaufarbeit,
    /// die ohnehin als Sekundaer-Mover bei Rudern/Druecken/Kniebeugen
    /// mittrainiert wird — Abdeckung ALLER 10 Gruppen haette eine 15-Minuten-
    /// Kurzsession mit einem schlanken Pool (z.B. Kurzhantel: 9 von 10
    /// Gruppen erreichbar) auf 9 statt 3 Uebungen aufgeblaeht und damit genau
    /// die vom Epic ebenfalls geforderte "praktikable Trainingsdauer"
    /// verletzt (siehe Issue #51 Anforderung 1, "1 Tag").
    /// Respektiert `pool` (bereits equipment-/schwierigkeits-/baseline-
    /// gefiltert) — ist fuer eine Gruppe dort nichts Zugaengliches uebrig,
    /// wird sie uebersprungen statt eine unzugaengliche Uebung zu erzwingen
    /// (dieselbe Konvention wie ueberall sonst in dieser Datei). EMOM-Tage
    /// (fixe, zeitgetaktete Uebungszahl) sind nie Ziel der Ergaenzung.
    // War `Set<MuscleGroup>` - Swifts Hasher nutzt einen
    // zufaelligen Prozess-Seed, Set-Iterationsreihenfolge ist deshalb NICHT
    // ueber zwei Prozesslaeufe hinweg garantiert gleich. Das widersprach dem
    // deterministischen `shuffle: false`-Vertrag von `generate(from:)`, auf
    // den sich u.a. `PlanGeneratorInstantiator.recalculate` verlaesst.
    private static let majorMuscleGroups: [MuscleGroup] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes, .core]

    /// Review PR #317 (P1 "Zeitbudget"): was `spec` als `sets`-Satz-Uebung im Volumen dieser Selection
    /// kostet - EINE Rechnung mit `PlanQualityAnalyzer` und `PlanMatchmaker` (`PlanTimeEstimate`),
    /// inklusive Haltezeiten zeitbasierter Uebungen. `internal`: der Analyzer prueft damit, ob dem
    /// Generator eine Ergaenzung moeglich war.
    static func additionSeconds(
        of spec: ExerciseTemplateSpec, sets: Int, experience: DifficultyLevel,
        repsMin: Int, repsMax: Int, restSeconds: Int
    ) -> Int {
        PlanTimeEstimate.strengthSeconds(of: prescription(
            spec, sets: sets, experience: experience, repsMin: repsMin, repsMax: repsMax,
            restSeconds: restSeconds, targetRir: 0
        ))
    }

    /// Ranking der Ergaenzungs-Kandidaten fuer eine fehlende Muskelgruppe: beste zuerst, bei Gleichstand
    /// die Poolreihenfolge (wie das fruehere `max(by:)`, das den ERSTEN Hoechstwert lieferte).
    private static func rankedForCoverage(
        _ candidates: [ExerciseTemplateSpec], goal: TrainingGoal, experience: DifficultyLevel, isShortSession: Bool
    ) -> [ExerciseTemplateSpec] {
        // Mehrgelenksuebungen bevorzugt: eine Kniebeuge/Rumaenisches
        // Kreuzheben deckt mehr ab als ein Beinstrecker/Beincurl.
        func score(_ spec: ExerciseTemplateSpec) -> Double {
            goalFit(spec, goal) - mediaPenalty(for: spec) + selectionBias(for: spec, experience: experience)
                + (isShortSession && spec.isSystemCompound ? 0.15 : 0.0)
                + (spec.planPattern.isMultiJoint ? 0.10 : 0.0)
        }
        return candidates.enumerated()
            .sorted { lhs, rhs in
                let l = score(lhs.element), r = score(rhs.element)
                return l != r ? l > r : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private static func ensureWeeklyMuscleCoverage(
        _ candidates: [Candidate],
        pool: [ExerciseTemplateSpec],
        goal: TrainingGoal,
        experience: DifficultyLevel,
        sessionDurationMinutes: Int,
        sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float
    ) -> [Candidate] {
        var result = candidates
        let targets = result.indices.filter { result[$0].timeFormat == nil }
        guard !targets.isEmpty else { return result }

        var usedNames = Set(result.flatMap { $0.exercises.map(\.name) })
        // Review PR #317: dieselbe Abdeckungslogik wie `PlanQualityAnalyzer` (`PlanMuscleCoverage`) -
        // nur DIREKTE Kraftlast zaehlt, Sekundaermuskeln nie als volles Volumen. Konditionierungsdrills
        // stehen nur fuer Muskeln im Pool, die sonst GAR keine Kraftuebung haben (`strengthPool`): sie
        // sind dort das Beste, was der Pool hergibt, und werden nicht ein zweites Mal ergaenzt.
        let usedTemplates = usedNames.compactMap { ExerciseLibraryData.byName[$0] }
        let coveredMuscles = PlanMuscleCoverage(templates: usedTemplates).direct
            .union(usedTemplates.filter { $0.planPattern == .conditioning }.map(\.primaryMuscle))
        let byMuscle = Dictionary(grouping: pool, by: \.primaryMuscle)

        let budget = sessionDurationMinutes * 60
        let isShortSession = sessionDurationMinutes <= 30
        let cost: (ExerciseTemplateSpec, Int) -> Int = {
            additionSeconds(
                of: $0, sets: $1, experience: experience, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds
            )
        }

        // Remaining seconds per target day (echte Summe, nicht Anzahl x Pauschale); may start negative
        // if base exercises already fill the slot.
        var dayBudget: [Int: Int] = Dictionary(uniqueKeysWithValues: targets.map { idx in
            (idx, budget - result[idx].exercises.reduce(0) { $0 + PlanTimeEstimate.strengthSeconds(of: $1) })
        })

        for muscle in majorMuscleGroups where !coveredMuscles.contains(muscle) {
            guard let available = byMuscle[muscle]?.filter({ !usedNames.contains($0.name) }), !available.isEmpty else { continue }
            let ranked = rankedForCoverage(available, goal: goal, experience: experience, isShortSession: isShortSession)

            // Befund 8: zuerst das SPARE Zeitbudget nutzen (nur Tage, die noch mindestens
            // einen 2-Satz-Zusatz fassen) - der beste Kandidat, der irgendwo hineinpasst. Reicht es
            // nirgends, wird eine entbehrliche Uebung ERSETZT statt das Budget zu sprengen.
            var placed = false
            // Erst die Tage, deren Split den Muskel trainiert, dann alle (Review GE1-01).
            for allowed in [splitDays(for: muscle, in: result, among: targets), targets] where !placed {
                for best in ranked {
                    let minCost = cost(best, 2)
                    guard let targetIndex = allowed
                        .filter({ (dayBudget[$0] ?? 0) >= minCost })
                        .min(by: { result[$0].exercises.count < result[$1].exercises.count }) else { continue }
                    let usedSets = (dayBudget[targetIndex] ?? 0) >= cost(best, sets) ? sets : 2
                    result[targetIndex].exercises.append(prescription(
                        best, sets: usedSets, experience: experience, repsMin: repsMin, repsMax: repsMax,
                        restSeconds: restSeconds, targetRir: targetRir
                    ))
                    result[targetIndex].hardness += strengthHardness(best, sets: usedSets, experience: experience)
                    usedNames.insert(best.name)
                    dayBudget[targetIndex] = (dayBudget[targetIndex] ?? 0) - cost(best, usedSets)
                    placed = true
                    break
                }
                if !placed, let victim = replaceableExercise(in: result, targets: targets, goal: goal, victimsOn: allowed) {
                    let old = result[victim.day].exercises[victim.index]
                    let oldCost = PlanTimeEstimate.strengthSeconds(of: old)
                    let remaining = dayBudget[victim.day] ?? 0
                    // Ersetzen darf den Tag nicht ueber das Budget heben (Haltezeit statt Wiederholungen
                    // kostet mehr): der beste Kandidat, dessen Kosten ins Restbudget passen.
                    if let replacement = ranked.first(where: { cost($0, old.sets) - oldCost <= max(remaining, 0) }) {
                        dayBudget[victim.day] = remaining - (cost(replacement, old.sets) - oldCost)
                        replaceExercise(
                            in: &result, at: victim, with: replacement, usedNames: &usedNames, experience: experience,
                            repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, targetRir: targetRir
                        )
                        placed = true
                    }
                }
            }
        }
        return result
    }

    /// Phase 3 Teil 2: die Uebung, die ersetzt werden darf,
    /// ohne eine grosse Muskelgruppe oder ein Grundmuster der Woche zu verlieren -
    /// ein Nicht-Major-Muskel (Arme/Waden) oder ein Muskel/Muster, das die Woche
    /// mehrfach enthaelt. Bevorzugt die "wertloseste" (Isolation, niedriger
    /// goalFit, kein Mehrgelenksmuster). Ersetzen laesst die Uebungsanzahl und
    /// Satzzahl unveraendert - kein Tag wird dadurch leer oder laenger.
    ///
    /// `keeping`: der Muskel des Ersatzes. Eine Uebung DIESES Muskels darf auch dann weichen, wenn sie
    /// seine einzige ist - der Ersatz belastet ihn weiterhin direkt (Schulter-Isolation -> Schulterdruecken
    /// gewinnt ein Muster, ohne eine Gruppe zu verlieren). Das Grundmuster bleibt geschuetzt.
    ///
    /// `internal` und namensbasiert (statt auf `Candidate`), damit die Regeln ohne Kandidatenzustand
    /// pruefbar bleiben; ob dem Generator im Endzustand noch eine Reparatur moeglich war, beantwortet
    /// `repairableGaps`.
    static func replaceablePosition(
        in dayNames: [[String]], goal: TrainingGoal, keeping muscle: MuscleGroup? = nil, victimDays: Set<Int>? = nil
    ) -> (day: Int, index: Int)? {
        var muscleCount: [MuscleGroup: Int] = [:]
        var patternCount: [PlanMovementPattern: Int] = [:]
        for names in dayNames {
            for name in names {
                guard let template = ExerciseLibraryData.byName[name] else { continue }
                muscleCount[template.primaryMuscle, default: 0] += 1
                patternCount[template.planPattern, default: 0] += 1
            }
        }
        var best: (day: Int, index: Int, value: Double)?
        for (day, names) in dayNames.enumerated() where victimDays?.contains(day) ?? true {
            for (index, name) in names.enumerated() {
                guard let template = ExerciseLibraryData.byName[name] else { continue }
                let pattern = template.planPattern
                let muscleIsExpendable = !majorMuscleGroups.contains(template.primaryMuscle)
                    || (muscleCount[template.primaryMuscle] ?? 0) >= 2 || template.primaryMuscle == muscle
                let patternIsExpendable = !pattern.isFundamental || (patternCount[pattern] ?? 0) >= 2
                guard muscleIsExpendable, patternIsExpendable else { continue }
                let value = goalFit(template, goal) + (template.isSystemCompound ? 0.30 : 0.0)
                    + (pattern.isMultiJoint ? 0.20 : 0.0)
                if best == nil || value < best!.value { best = (day, index, value) }
            }
        }
        return best.map { (day: $0.day, index: $0.index) }
    }

    /// `victimsOn`: nur dort darf eine Uebung weichen. Gezaehlt wird weiter die ganze Woche.
    private static func replaceableExercise(
        in days: [Candidate], targets: [Int], goal: TrainingGoal, keeping muscle: MuscleGroup? = nil,
        victimsOn: [Int]
    ) -> (day: Int, index: Int)? {
        replaceablePosition(
            in: targets.map { days[$0].exercises.map(\.name) }, goal: goal, keeping: muscle,
            victimDays: Set(targets.indices.filter { victimsOn.contains(targets[$0]) })
        )
        .map { (day: targets[$0.day], index: $0.index) }
    }

    /// Ersetzt die Uebung an `position` durch `replacement` und behaelt dabei die
    /// Satzzahl des Vorgaengers (ein 2-Satz-Zusatz bleibt 2 Saetze) - das
    /// Zeitbudget des Tages aendert sich dadurch nicht.
    private static func replaceExercise(
        in days: inout [Candidate], at position: (day: Int, index: Int), with replacement: ExerciseTemplateSpec,
        usedNames: inout Set<String>, experience: DifficultyLevel,
        repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float
    ) {
        let old = days[position.day].exercises[position.index]
        days[position.day].exercises[position.index] = prescription(
            replacement, sets: old.sets, experience: experience, repsMin: repsMin, repsMax: repsMax,
            restSeconds: restSeconds, targetRir: targetRir
        )
        if let oldTemplate = ExerciseLibraryData.byName[old.name] {
            days[position.day].hardness -= strengthHardness(oldTemplate, sets: old.sets, experience: experience)
        }
        days[position.day].hardness += strengthHardness(replacement, sets: old.sets, experience: experience)
        // Inter-Tag-Duplikat: weeklyNames ist nur Soft-Penalty, dieselbe Uebung kann in zwei Tagen
        // vorkommen. usedNames.remove nur wenn old.name danach wirklich nirgends mehr im Plan steht.
        if !days.contains(where: { $0.exercises.contains(where: { $0.name == old.name }) }) {
            usedNames.remove(old.name)
        }
        usedNames.insert(replacement.name)
    }

    /// Phase 3 Teil 2: "horizontales und vertikales Druecken und
    /// Ziehen, knie- und huefdominante Muster". Fehlt der Woche ein Grundmuster,
    /// das der Pool hergibt, wird eine Uebung durch eine Mehrgelenksuebung dieses
    /// Musters ERSETZT - nie ergaenzt (Anzahl und Zeitbudget bleiben unveraendert).
    /// Zuerst weicht eine entbehrliche Uebung beliebigen Muskels; gibt es keine
    /// (jede grosse Muskelgruppe und jedes Grundmuster steht nur einmal), tauscht
    /// der Generator innerhalb DESSELBEN Muskels (Schulter-Isolation ->
    /// Schulterdruecken, Beinstrecker -> Kniebeuge): die Gruppe bleibt direkt
    /// belastet, das Muster kommt dazu. Bleibt auch dann nichts uebrig (der Tag ist
    /// voll und jeder Muskel traegt sein Muster selbst), bleibt das Muster offen:
    /// Muskelabdeckung geht vor, der `PlanQualityAnalyzer` meldet es als
    /// Einschraenkung. Mindestens acht Wochenuebungen (sieben Muskelgruppen plus
    /// zweites Zugmuster) sind fuer beides gleichzeitig noetig.
    private static func ensureWeeklyPatternCoverage(
        _ candidates: [Candidate], pool: [ExerciseTemplateSpec], goal: TrainingGoal, experience: DifficultyLevel,
        sessionDurationMinutes: Int, repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float
    ) -> [Candidate] {
        var result = candidates
        let targets = result.indices.filter { result[$0].timeFormat == nil }
        // Wie `ensureWeeklyMuscleCoverage`: auch der EMOM-Finisher zaehlt als Abdeckung.
        var usedNames = Set(result.flatMap { $0.exercises.map(\.name) })
        let budget = sessionDurationMinutes * 60
        var dayBudget: [Int: Int] = Dictionary(uniqueKeysWithValues: targets.map { idx in
            (idx, budget - result[idx].exercises.reduce(0) { $0 + PlanTimeEstimate.strengthSeconds(of: $1) })
        })
        for pattern in PlanMovementPattern.fundamentals {
            let covered = Set(usedNames.compactMap { ExerciseLibraryData.byName[$0]?.planPattern })
            guard !covered.contains(pattern) else { continue }
            // Deterministisch: hoechster Score, bei Gleichstand der alphabetisch kleinere Name.
            let ranked = pool.filter { $0.planPattern == pattern && !usedNames.contains($0.name) }.sorted { lhs, rhs in
                let l = goalFit(lhs, goal) - mediaPenalty(for: lhs) + selectionBias(for: lhs, experience: experience)
                    + (lhs.isSystemCompound ? 0.20 : 0.0)
                let r = goalFit(rhs, goal) - mediaPenalty(for: rhs) + selectionBias(for: rhs, experience: experience)
                    + (rhs.isSystemCompound ? 0.20 : 0.0)
                return l != r ? l > r : lhs.name < rhs.name
            }
            guard !ranked.isEmpty else { continue }
            // Mehrkosten des Tauschs (Haltezeit statt Wiederholungen kostet mehr); er darf den Tag nicht
            // ueber das Budget heben - wie bei der Muskelabdeckung.
            func delta(_ spec: ExerciseTemplateSpec, at victim: (day: Int, index: Int)) -> Int {
                let old = result[victim.day].exercises[victim.index]
                return additionSeconds(
                    of: spec, sets: old.sets, experience: experience, repsMin: repsMin, repsMax: repsMax,
                    restSeconds: restSeconds
                ) - PlanTimeEstimate.strengthSeconds(of: old)
            }
            func fits(_ spec: ExerciseTemplateSpec, at victim: (day: Int, index: Int)) -> Bool {
                delta(spec, at: victim) <= max(dayBudget[victim.day] ?? 0, 0)
            }
            func findSwap(onSplitDays: Bool) -> (victim: (day: Int, index: Int), best: ExerciseTemplateSpec)? {
                for keepsMuscle in [false, true] {
                    for best in ranked {
                        let allowed = onSplitDays
                            ? splitDays(for: best.primaryMuscle, in: result, among: targets) : targets
                        if let victim = replaceableExercise(
                            in: result, targets: targets, goal: goal,
                            keeping: keepsMuscle ? best.primaryMuscle : nil, victimsOn: allowed
                        ), fits(best, at: victim) {
                            return (victim, best)
                        }
                    }
                }
                return nil
            }
            // Erst die Tage, deren Split den Muskel des Ersatzes trainiert (Review GE1-01), dann alle.
            guard let swap = findSwap(onSplitDays: true) ?? findSwap(onSplitDays: false) else { continue }
            dayBudget[swap.victim.day] = (dayBudget[swap.victim.day] ?? 0) - delta(swap.best, at: swap.victim)
            replaceExercise(
                in: &result, at: swap.victim, with: swap.best, usedNames: &usedNames, experience: experience,
                repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, targetRir: targetRir
            )
        }
        return result
    }

    /// Review PR #317: fragt den Generator SELBST, ob er im Endzustand noch eine Luecke schliessen koennte -
    /// dieselben Reparatur-Schritte (`ensureWeeklyMuscleCoverage`/`ensureWeeklyPatternCoverage`) auf den
    /// fertigen Tagen. `PlanQualityAnalyzer` macht daraus FAIL (der Generator haette es besser machen
    /// koennen) statt CONFLICT (Zeit/Katalog lassen es nicht zu) - ohne die Reparatur-Bedingungen
    /// (Restbudget, ersetzbare Uebung, Kandidat passt ins Budget) im Analyzer nachzubauen.
    ///
    /// #318 Punkt 11: die Baseline-Dosierung kuerzt Saetze erst NACH der Abdeckung (`strengthCandidates`). Die Probe
    /// rechnet mit der Zeit davor, mit der der Generator entschieden hat - sonst saehe sie die Ersparnis als freies
    /// Budget und meldete eine Luecke, die der Generator (bewusst) nicht mit der gewonnenen Zeit fuellt.
    /// shortcut: bei einem Volumen von 3 Saetzen (Anfaenger/Mittel) sieht ein Zusatz mit 2 Saetzen nach der Dosierung
    /// wie ein dosierter Basis-Satz aus und wird auf 3 hochgerechnet - die Probe sieht dann eher zu wenig als zu viel
    /// Zeit (im Zweifel CONFLICT statt FAIL). Bei Bedarf die Vor-Dosis-Saetze am Kandidaten mitfuehren.
    static func repairableGaps(
        days: [DaySpec], pool: [ExerciseTemplateSpec], goal: TrainingGoal,
        selection: PlanGeneratorTypeSelection, track: ExperienceTrack?, firstWeekIntensity: FirstWeekIntensity? = nil,
        baselineBands: BaselineBands? = nil
    ) -> (muscles: Set<MuscleGroup>, patterns: Set<PlanMovementPattern>) {
        let volume = strengthVolume(for: selection.experience, goal: goal, track: track, firstWeekIntensity: firstWeekIntensity)
        let dosedBands = ReturnerDosing.applies(track: track, firstWeekIntensity: firstWeekIntensity) ? nil : baselineBands
        func beforeBaselineDosing(_ day: DaySpec) -> [ExerciseSpec] {
            guard day.timeFormat == nil else { return day.exercises }
            return day.exercises.map {
                ReturnerDosing.baselineApplies(to: $0, bands: dosedBands) && $0.sets == ReturnerDosing.sets(volume.sets)
                    ? $0.withSets(volume.sets) : $0
            }
        }
        let candidates = days.map {
            Candidate(
                name: $0.name, localizationKey: $0.localizationKey, exercises: beforeBaselineDosing($0), timeFormat: $0.timeFormat,
                timeCapMinutes: $0.timeCapMinutes, hardness: 0, focusMuscle: nil, dayType: $0.type,
                enduranceSportKind: $0.enduranceSportKind
            )
        }
        var repaired = ensureWeeklyMuscleCoverage(
            candidates, pool: pool, goal: goal, experience: selection.experience,
            sessionDurationMinutes: selection.sessionDurationMinutes, sets: volume.sets, repsMin: volume.repsMin,
            repsMax: volume.repsMax, restSeconds: volume.restSeconds, targetRir: volume.targetRir
        )
        repaired = ensureWeeklyPatternCoverage(
            repaired, pool: pool, goal: goal, experience: selection.experience,
            sessionDurationMinutes: selection.sessionDurationMinutes, repsMin: volume.repsMin,
            repsMax: volume.repsMax, restSeconds: volume.restSeconds, targetRir: volume.targetRir
        )
        func templates(_ days: [Candidate]) -> [ExerciseTemplateSpec] {
            days.flatMap { $0.exercises.compactMap { ExerciseLibraryData.byName[$0.name] } }
        }
        let before = templates(candidates), after = templates(repaired)
        return (
            PlanMuscleCoverage(templates: after).direct.subtracting(PlanMuscleCoverage(templates: before).direct),
            Set(after.filter(PlanMuscleCoverage.isStrengthStimulus).map(\.planPattern))
                .subtracting(before.filter(PlanMuscleCoverage.isStrengthStimulus).map(\.planPattern))
        )
    }

    /// README 2.21: bei mehreren Tagen derselben Trainingsart kann
    /// `muscleFocusLabel` denselben Titel liefern, obwohl sich die Uebungen
    /// unterscheiden - mit dem Kettlebell-Pool z.B. an zwei Tagen je "Push &
    /// Pull" (`group[dayIndex % group.count]` waehlt andere Uebungen, aber
    /// dieselben ERSTEN ZWEI Muskel-Kategorien). Haengt bei einer Kollision
    /// den Tages-Buchstaben an, exakt wie `ProgramTemplates` es mit
    /// "Ganzkoerper A"/"Ganzkoerper B" tut.
    private static func disambiguateDuplicateNames(_ candidates: inout [Candidate]) {
        var totalCounts: [String: Int] = [:]
        for candidate in candidates {
            totalCounts[candidate.name, default: 0] += 1
        }
        var nextLetterIndex: [String: Int] = [:]
        for index in candidates.indices {
            let baseName = candidates[index].name
            guard totalCounts[baseName, default: 0] > 1 else { continue }
            let letterIndex = nextLetterIndex[baseName, default: 0]
            nextLetterIndex[baseName] = letterIndex + 1
            let suffix = disambiguationSuffix(for: letterIndex)
            candidates[index].name = "\(baseName) \(suffix)"
            // Derselbe rohe (nicht zu lokalisierende) Buchstaben-
            // Suffix wird ans `#`-Ende des Keys gehaengt - siehe
            // Datei-Kommentar fuer das Format. Kollidiert nie mit dem
            // "Ganzkoerper N"-Fallback-Suffix aus `muscleFocusKey`, weil
            // dessen Kandidaten durch die eindeutige Zahl bereits garantiert
            // nicht in `totalCounts` kollidieren.
            if let key = candidates[index].localizationKey {
                candidates[index].localizationKey = "\(key)#\(suffix)"
            }
        }
    }

    /// Die Suffixe ("Ganzkoerper 2", "Push & Pull B") entstehen je Auswahl VOR `spreadByHardness`; die Wochenreihenfolge
    /// steht erst in `generate` fest. Gleiche Titel zaehlen deshalb hier in Wochenreihenfolge neu (1, 2, ... bzw. A, B, ...).
    /// Name und Key bleiben gekoppelt - nur der rohe Suffix aendert sich.
    private static func renumberedInWeekOrder(_ candidates: [Candidate]) -> [Candidate] {
        struct Stem: Hashable { let name: String; let key: String; let isLetter: Bool }
        func stem(of candidate: Candidate) -> Stem? {
            guard let key = candidate.localizationKey, let hash = key.lastIndex(of: "#") else { return nil }
            let token = String(key[key.index(after: hash)...])
            let keyStem = String(key[..<hash])
            guard !token.isEmpty, candidate.name.hasSuffix(" " + token) else { return nil }
            let isLetter = token.count == 1 && token.allSatisfy { $0.isASCII && $0.isUppercase }
            let isFullBodyNumber = keyStem.hasSuffix("day_type.full_body") && token.allSatisfy { $0.isASCII && $0.isNumber }
            guard isLetter || isFullBodyNumber else { return nil }
            return Stem(name: String(candidate.name.dropLast(token.count + 1)), key: keyStem, isLetter: isLetter)
        }
        let stems = candidates.map(stem(of:))
        var totals: [Stem: Int] = [:]
        for case let stem? in stems { totals[stem, default: 0] += 1 }
        var result = candidates
        var seen: [Stem: Int] = [:]
        for (index, stem) in stems.enumerated() {
            guard let stem, totals[stem, default: 0] > 1 else { continue }
            let position = seen[stem, default: 0]
            seen[stem] = position + 1
            let token = stem.isLetter ? disambiguationSuffix(for: position) : String(position + 1)
            result[index].name = "\(stem.name) \(token)"
            result[index].localizationKey = "\(stem.key)#\(token)"
        }
        return result
    }

    /// A, B, C, ... Z, dann 27, 28, ... - kein Aufrufer erreicht heute mehr
    /// als 6 Duplikate desselben Namens (UI-Cap: max. 7 Tage/Woche insgesamt,
    /// siehe Audit-Notiz), aber `UInt8(65 + index)` wuerde ab Index 26
    /// entweder Muell-Zeichen liefern oder ueberlaufen und trapen - diese
    /// Grenze gehoert in die oeffentliche Core-API, nicht nur in die UI.
    private static func disambiguationSuffix(for index: Int) -> String {
        guard index < 26 else { return "\(index + 1)" }
        return String(UnicodeScalar(UInt8(65 + index)))
    }

    /// EMOM-Ganzkoerper-Finisher aus dem gleichen gefilterten Pool - vier
    /// Uebungen, je eine Minute. Deckel skaliert mit der vom User gewaehlten
    /// Session-Dauer (Bugfix, Audit - vorher fix 20 Minuten, ignorierte die
    /// Eingabe komplett), auf einen sinnvollen EMOM-Bereich geklemmt: unter
    /// 10 Minuten lohnt sich die Rotation kaum, ueber 30 waere ein
    /// "Finisher" kein Finisher mehr.
    private static func kettlebellEmomCandidate(
        rotation: [ExerciseTemplateSpec],
        kindLabel: String,
        kindKey: String,
        isMixedEquipment: Bool,
        sessionDurationMinutes: Int,
        experience: DifficultyLevel,
        isGentle: Bool,
        bands: BaselineBands?
    ) -> Candidate {
        // Review GE1-09: Einsteiger, Wiedereinsteiger und eine sanfte erste Woche bekommen eine kuerzere Runde und
        // weniger Wiederholungen je Minute, ein schwaches Bewegungsmuster ebenfalls weniger Wiederholungen.
        let effectiveMinutes = min(isGentle ? 16 : 30, max(10, sessionDurationMinutes))
        let rounds = max(1, effectiveMinutes / 4)
        var exercises: [ExerciseSpec] = []
        var hardness = 0.0
        for spec in rotation {
            let band = bands?.band(for: spec.primaryMuscle)
            let reps = isGentle || band == .veryLow || band == .low ? 8 : 12
            exercises.append(ExerciseSpec(name: spec.name, sets: 1, repsMin: reps, repsMax: reps))
            hardness += strengthHardness(spec, sets: rounds, experience: experience)
        }
        return Candidate(
            name: isMixedEquipment ? fullBodyGermanLabel : "\(kindLabel) · \(fullBodyGermanLabel)",
            localizationKey: isMixedEquipment ? "day_type.full_body" : "\(kindKey)·day_type.full_body",
            exercises: exercises,
            timeFormat: .emom,
            timeCapMinutes: effectiveMinutes,
            // README 2.18/DayAnalyzer-Konvention: EMOM wird gegenueber
            // reinen Kraft-Score-Punkten eine Stufe milder eingeordnet
            // (die Pause steckt in der Minute) - hier grob mit 0.85 nachgebildet.
            hardness: hardness * 0.85,
            focusMuscle: nil,
            dayType: .fullBody,
            enduranceSportKind: nil
        )
    }

    /// Review GE1-09: die bis zu vier Uebungen der EMOM-Runde - je Muskel die bestbewertete, Kettlebell zuerst, ohne
    /// Zeit-Uebungen ("12" sind Wiederholungen je Minute, eine Plank waere dort 12 Sekunden). Leer, wenn keine
    /// Kettlebell-Uebung uebrig ist.
    private static func emomRotation(
        pool: [ExerciseTemplateSpec], muscleOrder: [MuscleGroup], goal: TrainingGoal, experience: DifficultyLevel,
        weeklyNames: Set<String>, shuffle: Bool
    ) -> [ExerciseTemplateSpec] {
        let byMuscle = groupedByMuscle(pool.filter { !$0.isTimeBased }, shuffle: shuffle)
        var picked: [ExerciseTemplateSpec] = []
        for kettlebellOnly in [true, false] {
            for muscle in muscleOrder where picked.count < 4 && !picked.contains(where: { $0.primaryMuscle == muscle }) {
                let group = (byMuscle[muscle] ?? []).filter { !kettlebellOnly || $0.equipment == .kettlebell }
                // Mehrgelenkuebungen zuerst, sonst landet eine Yogahaltung in der Runde.
                let compounds = group.filter { $0.planPattern.isMultiJoint }
                let choices = compounds.isEmpty ? group : compounds
                let cnsLoad = picked.reduce(0.0) { $0 + $1.cnsDemandFactor }
                let best = shuffle
                    ? choices.first
                    : choices.max {
                        exerciseScore($0, goal: goal, experience: experience, cnsLoadToday: cnsLoad, weeklyNames: weeklyNames)
                            < exerciseScore($1, goal: goal, experience: experience, cnsLoadToday: cnsLoad, weeklyNames: weeklyNames)
                    }
                if let best { picked.append(best) }
            }
        }
        guard picked.contains(where: { $0.equipment == .kettlebell }) else { return [] }
        func position(_ spec: ExerciseTemplateSpec) -> Int { muscleOrder.firstIndex(of: spec.primaryMuscle) ?? 0 }
        return picked.sorted { position($0) < position($1) }
    }

    private static func strengthHardness(
        _ spec: ExerciseTemplateSpec,
        sets: Int,
        experience: DifficultyLevel
    ) -> Double {
        let intensity: Double
        switch experience {
        case .beginner:     intensity = 0.9
        case .intermediate: intensity = 1.0
        case .advanced:     intensity = 1.1
        }
        let perSet = spec.systemicFatigueFactor * 0.5 + spec.cnsDemandFactor * 0.3 + spec.axialLoadFactor * 0.2
        return Double(sets) * perSet * intensity * 10.0
    }

    /// Phase 3 (Issue #310, "Zielabhaengige Trainingsgestaltung" /
    /// "Trainingsvolumen, Intensitaet und Regeneration"): `goal` steuert
    /// Wiederholungsbereich, Ziel-RIR UND (Teil 2) die Satzpause zusaetzlich zur
    /// `experience`-Staffelung - Kraft mit laengeren Pausen (schwere
    /// Mehrgelenksuebungen brauchen Erholung), Fettabbau/Ausdauer mit kuerzeren
    /// (hoehere Dichte). `.functional`/`.hybrid` (= Default ohne Ziel) bleiben
    /// exakt beim Basiswert, damit Bestandsplaene und deren Zeitbudget-Rechnung
    /// unveraendert bleiben. Pausen gehen in `estimatedAddSeconds` ein: laengere
    /// Pausen = weniger Uebungen pro Zeitbudget, kuerzere = mehr Spielraum fuer
    /// die Muskel-Abdeckung.
    ///
    /// `track == .returner` (Wiedereinstieg nach Pause, `ExperienceTrack`): ein
    /// Satz weniger (mindestens 2) und +1 RIR Puffer - ergaenzt die
    /// Lastdosierung des `ComebackAdvisor`, ersetzt sie nicht. Dieselbe Dosis
    /// bekommt, wer im Start-Check eine sanfte erste Woche wuenscht
    /// (`firstWeekIntensity == .veryEasy`, #318 Punkt 9) - einmal, nie doppelt
    /// (`ReturnerDosing.applies`). Starter bleiben beim Anfaenger-Volumen
    /// (`asExperienceLevel` -> `.beginner`).
    /// `internal`: `additionSeconds` (und damit `PlanQualityAnalyzer`) rechnet mit genau diesem Volumen.
    static func strengthVolume(
        for experience: DifficultyLevel, goal: TrainingGoal, track: ExperienceTrack?,
        firstWeekIntensity: FirstWeekIntensity? = nil
    ) -> (sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float) {
        let base: (sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int)
        switch experience {
        case .beginner:     base = (3, 10, 12, 90)
        case .intermediate: base = (3, 8, 12, 90)
        case .advanced:     base = (4, 6, 10, 100)
        }
        let isReturner = ReturnerDosing.applies(track: track, firstWeekIntensity: firstWeekIntensity)
        let sets = isReturner ? ReturnerDosing.sets(base.sets) : base.sets
        func reserve(_ rir: Float) -> Float { isReturner ? ReturnerDosing.reserve(rir) : rir }
        switch goal {
        case .strength:
            return (sets, max(3, base.repsMin - 3), max(5, base.repsMax - 4), base.restSeconds + 30, reserve(1.0))
        case .hypertrophy, .functional, .hybrid:
            return (sets, base.repsMin, base.repsMax, base.restSeconds, reserve(2.0))
        case .weightLoss:
            return (sets, base.repsMin + 3, base.repsMax + 3, max(45, base.restSeconds - 30), reserve(3.0))
        case .endurance:
            return (sets, base.repsMin + 6, base.repsMax + 8, max(30, base.restSeconds - 45), reserve(3.5))
        }
    }

    // MARK: - Exercise scoring (F1–F4)

    static func exerciseScore(
        _ spec: ExerciseTemplateSpec,
        goal: TrainingGoal,
        experience: DifficultyLevel,
        cnsLoadToday: Double,
        weeklyNames: Set<String>
    ) -> Double {
        let gf = goalFit(spec, goal) * 0.35
        // F2: Equipment-Praeferenz/Behelfsuebung (`selectionBias`). P1 Planwahl: ersetzt den frueheren Vielfaltsbonus
        // (+0.15 je Geraeteart, die der Tag noch nicht nutzte) - er erzwang "eine Uebung pro Geraeteart" und hob
        // Behelfs- und Zusatzgeraete-Uebungen in Studio-Plaene, statt die am besten passende Uebung zu waehlen.
        let ev = selectionBias(for: spec, experience: experience)
        let threshold = technicalThreshold(experience)
        let tp = max(0, spec.technicalComplexityFactor - threshold) * 0.40
        // CNS-Ueberlastungs-Penalty: Compound-Stapelung bremsen
        let cnsOverload = max(0, cnsLoadToday + spec.cnsDemandFactor - 2.0) * 0.20
        let rp = weeklyNames.contains(spec.name) ? 0.10 : 0.0
        return 0.50 + gf + ev - tp - cnsOverload - rp - mediaPenalty(for: spec)
    }

    /// Issue #51 Punkt 3: Uebungen ohne auflösbares GIF (die UI zeigt dann
    /// nur einen Platzhalter) werden bei gleichwertigen Alternativen
    /// nachrangig gewaehlt. Bewusst kein harter Ausschluss — 93 von 299
    /// Katalog-Uebungen (ueberwiegend Dehn-/Mobility-Uebungen) haben aktuell
    /// kein Mapping; ein harter Filter koennte einzelne schmale Equipment-/
    /// Muskel-Pools komplett leeren und eine ganze Muskelgruppe NUR wegen
    /// eines fehlenden Mediums ausfallen lassen — schlimmer als der heute
    /// akzeptierte Platzhalter (siehe `ExerciseMediaProviderTests.
    /// testPikePushupStillHasNoGif` fuer einen bereits bewusst akzeptierten
    /// Fall). Dieser Malus ist klein genug, um bei echten Gleichstaenden zu
    /// entscheiden, aber nie groesser als ein einzelner F1/F3-Term.
    private static func mediaPenalty(for spec: ExerciseTemplateSpec) -> Double {
        ExerciseMediaProvider.gifFileName(forExerciseName: spec.name) == nil ? 0.08 : 0.0
    }

    /// Rangkorrektur neben `mediaPenalty` - EINE Stelle fuer alle Ranglisten der Auswahl
    /// (`exerciseScore`, Muskel- und Mustergaenzung), damit keine davon sie umgeht.
    ///  - Einsteiger: Maschine/Kabel vor Kurzhantel vor Langhantel (leicht erlernbar, gut kontrollierbar). Nur ein
    ///    Ranking bei sonst vergleichbarer Eignung - Ziel-Passung und Technik-Malus bleiben massgeblich, nie ein
    ///    Ausschluss: eine deutlich besser passende Langhantel-Uebung (oder eine ohne gleichwertige Alternative) gewinnt
    ///    weiter. Fortgeschrittene bekommen keine Praeferenz; die Stufe ist die vorhandene Erfahrungsstufe.
    ///  - Behelfsuebung (`isImprovised`): nur letzte Ausweichmoeglichkeit - sie gewinnt nur, wenn der Slot keine
    ///    regulaere Alternative hat. Kein Namens-Abgleich, nur das Katalog-Merkmal.
    /// Startwerte; werden ueber die Plan-Matrix kalibriert.
    static func selectionBias(for spec: ExerciseTemplateSpec, experience: DifficultyLevel) -> Double {
        var bias = spec.isImprovised ? -0.50 : 0.0
        guard experience == .beginner else { return bias }
        switch spec.equipment {
        case .machine, .cable: bias += 0.08
        case .dumbbell: bias += 0.04
        case .barbell, .bodyweight, .kettlebell, .band: break
        }
        return bias
    }

    /// Ziel-Passgenauigkeit [0..~1] je Trainingsziel.
    private static func goalFit(_ spec: ExerciseTemplateSpec, _ goal: TrainingGoal) -> Double {
        switch goal {
        case .strength:
            return spec.axialLoadFactor * 0.50 + spec.cnsDemandFactor * 0.30
                + (spec.isSystemCompound ? 0.20 : 0.0)
        case .hypertrophy:
            return spec.localMuscleDamageFactor * 0.55 + spec.systemicFatigueFactor * 0.30
                + (spec.isSystemCompound ? 0.10 : 0.0) + (1.0 - spec.axialLoadFactor) * 0.05
        case .functional, .hybrid:
            let avg = (spec.systemicFatigueFactor + spec.cnsDemandFactor + spec.localMuscleDamageFactor) / 3.0
            return avg * 0.85 + (spec.isSystemCompound ? 0.15 : 0.0)
        case .weightLoss:
            return spec.systemicFatigueFactor * 0.60 + spec.localMuscleDamageFactor * 0.40
        case .endurance:
            return spec.systemicFatigueFactor * 0.50 + spec.localMuscleDamageFactor * 0.50
        }
    }

    /// Ab welchem `technicalComplexityFactor` Anfaenger/Fortgeschrittene bestraft werden.
    private static func technicalThreshold(_ experience: DifficultyLevel) -> Double {
        switch experience {
        case .beginner:     return 0.50
        case .intermediate: return 0.70
        case .advanced:     return 1.00
        }
    }

    // MARK: - Session ordering (F5)

    /// Bringt die ausgewaehlten Uebungen eines Trainingstages in eine
    /// physiologisch sinnvolle Reihenfolge. Drei Stufen:
    ///  1. Fokus-Uebung: beste Uebung fuer die primaere Muskelgruppe des Tages
    ///     (aus `pickedMuscles.first` via muscleCursor=dayIndex). Kreuzheben
    ///     fuehrt auf Back-Tagen, Kniebeuge auf Quad-Tagen — weil es den
    ///     hoechsten goalFit innerhalb der Tages-Muskelgruppe hat, nicht weil
    ///     eine feste Prio-Liste es vorschreibt. Kein Exercise fuer primaere
    ///     Muskelgruppe: globaler Max als Fallback.
    ///  2. Rest absteigend nach `readinessRequirement` — CNS, Komplexitaet,
    ///     axiale Last und systemische Ermuedung gemeinsam bewertet. Exakter
    ///     Tie-Breaker per Name (transitiv, Library-Reihenfolge-unabhaengig).
    ///  3. `spreadExtremeExercises`: vollstaendiger Sweep — alle konsekutiven
    ///     Extrem-Axial-Paare werden getrennt, nicht nur das erste.
    private static func sortForSession(
        _ specs: [ExerciseTemplateSpec],
        goal: TrainingGoal,
        dayPrimaryMuscle: MuscleGroup?
    ) -> [ExerciseTemplateSpec] {
        guard specs.count > 1 else { return specs }

        let primaryPool = dayPrimaryMuscle.map { pm in specs.filter { $0.primaryMuscle == pm } } ?? []
        let focusPool = primaryPool.isEmpty ? specs : primaryPool
        guard let focus = focusPool.sorted(by: {
            let fa = goalFit($0, goal), fb = goalFit($1, goal)
            if fa != fb { return fa > fb }
            return $0.name < $1.name
        }).first else { return specs }

        var rest = specs.filter { $0.name != focus.name }
        // Exact comparison avoids the non-transitive ordering that abs(a-b)>0.04 can produce.
        rest.sort {
            let ra = readinessRequirement($0), rb = readinessRequirement($1)
            if ra > rb { return true }
            if ra < rb { return false }
            return $0.name < $1.name
        }

        return spreadExtremeExercises([focus] + rest)
    }

    /// Greedy-Sweep: kein Paar aufeinanderfolgender extremer Axial-/CNS-Uebungen.
    /// Deckt 3+ Extreme — nicht nur das erste Paar.
    private static func spreadExtremeExercises(_ specs: [ExerciseTemplateSpec]) -> [ExerciseTemplateSpec] {
        guard specs.count >= 2 else { return specs }
        var result = specs
        var i = 1
        while i < result.count {
            if isExtremeAxialLoad(result[i - 1]) && isExtremeAxialLoad(result[i]),
               let j = ((i + 1)..<result.count).first(where: { !isExtremeAxialLoad(result[$0]) }) {
                result.insert(result.remove(at: j), at: i)
            }
            i += 1
        }
        return result
    }

    /// Wie viel neuronale Frische benoetigt diese Uebung?
    /// Core und Isolation haben niedrigste Anforderung — kommen ans Trainingsende.
    private static func readinessRequirement(_ spec: ExerciseTemplateSpec) -> Double {
        if spec.primaryMuscle == .core { return 0.0 }
        if !spec.isSystemCompound && spec.cnsDemandFactor < 0.30 && spec.axialLoadFactor < 0.20 {
            return 0.10 + spec.cnsDemandFactor  // Isolation / Finisher
        }
        return spec.cnsDemandFactor           * 0.35
             + spec.technicalComplexityFactor * 0.30
             + spec.axialLoadFactor           * 0.20
             + spec.systemicFatigueFactor     * 0.15
    }

    /// Extreme Wirbelsaeulen- und CNS-Last: zwei solcher Uebungen direkt
    /// hintereinander gefaehrden die Technikqualitaet der zweiten.
    private static func isExtremeAxialLoad(_ spec: ExerciseTemplateSpec) -> Bool {
        spec.axialLoadFactor >= 0.90 && spec.cnsDemandFactor >= 0.80
    }

    /// Gemeinsamer Gruppierungs-Helfer fuer
    /// `strengthCandidates`/`kettlebellEmomCandidate` - mischt jede
    /// Muskelgruppen-Liste GENAU EINMAL (nicht bei jedem einzelnen Zugriff),
    /// bevor `dayIndex % group.count` daraus auswaehlt. Ein Mischen pro
    /// Zugriff wuerde die bestehende Garantie zerstoeren, dass
    /// aufeinanderfolgende Tage derselben Trainingsart verschiedene
    /// Uebungen bekommen (`dayIndex % group.count` waehlt sonst aus einem
    /// bei jedem Aufruf neu gemischten Array, zwei Tage koennten dann
    /// zufaellig dieselbe Uebung treffen).
    private static func groupedByMuscle(
        _ pool: [ExerciseTemplateSpec],
        shuffle: Bool
    ) -> [MuscleGroup: [ExerciseTemplateSpec]] {
        let grouped = Dictionary(grouping: pool, by: \.primaryMuscle)
        return shuffle ? grouped.mapValues { $0.shuffled() } : grouped
    }

    private static func difficultiesAtOrBelow(_ level: DifficultyLevel) -> Set<DifficultyLevel> {
        switch level {
        case .beginner:     return [.beginner]
        case .intermediate: return [.beginner, .intermediate]
        case .advanced:     return [.beginner, .intermediate, .advanced]
        }
    }

    /// Deutsches Anker-Wort fuer die Tages-Titel-Komposition - siehe
    /// Datei-Kommentar oben ("Keine Lokalisierung in diesem Typ"). Fuer die
    /// Wizard-Auswahl-Labels in Schritt 1 siehe stattdessen
    /// `TrainingTypeKind.titleKey` (`PlanGeneratorInput.swift`), das
    /// DeltiqUI aufloest. "Koerpergewicht" statt "Eigengewicht", damit
    /// generierte Tages-Titel exakt denselben Begriff wie der
    /// Equipment-Picker verwenden (`equipment.bodyweight`s DE-Wert).
    private static func germanTypeLabel(_ kind: TrainingTypeKind) -> String {
        switch kind {
        case .barbell:    return "Langhantel"
        case .dumbbell:   return "Kurzhantel"
        case .kettlebell: return "Kettlebell"
        case .machine:    return "Maschine"
        case .cable:      return "Kabelzug"
        case .band:       return "Widerstandsband"
        case .bodyweight: return "Körpergewicht"
        case .running:    return "Laufen"
        case .cycling:    return "Radfahren"
        }
    }

    /// Hartcodiertes "Ganzkörper" fuer die Tages-Titel-Komposition - exakt
    /// die gleiche Schreibweise wie jede `DaySpec(name: "Ganzkörper A", ...)`
    /// in `ProgramTemplates.swift`.
    private static let fullBodyGermanLabel = "Ganzkörper"

    /// Grobe, kurze Muskel-Kategorie fuer den Tages-Titel ("Kettlebell ·
    /// Beine & Core") - keine Praezisions-Klassifikation, nur Kosmetik.
    /// "Push"/"Pull"/"Core" sind im Deutschen dieser App bereits etablierte
    /// Gym-Fachbegriffe (siehe z.B. `DaySpec(name: "Push & Core", ...)` in
    /// `ProgramTemplates.swift` und den DE-Wert von `muscle.core`).
    ///
    /// `germanLabel`/`localizationKey` sitzen bewusst NEBENEINANDER
    /// in derselben Switch-Anweisung (statt in zwei getrennten Funktionen
    /// wie zuvor) - der Compiler erzwingt so Exhaustivitaet fuer BEIDE
    /// Repraesentationen gleichzeitig, sie koennen nicht mehr auseinander-
    /// laufen. `localizationKey`s wiederverwenden bewusst bereits
    /// existierende Keys (`day_type.push/.pull/.legs`, `muscle.core` - siehe
    /// `DomainEnums+Localization.swift` in DeltiqUI) statt neuer
    /// Duplikate, weil ihre DE-Werte exakt den hier hartcodierten Woertern
    /// entsprechen.
    private enum MuscleCategory: Equatable {
        case push, pull, legs, core

        init(_ muscle: MuscleGroup) {
            switch muscle {
            case .chest, .shoulders, .triceps: self = .push
            case .back, .biceps:               self = .pull
            case .quads, .hamstrings, .glutes, .calves,
                 .adductors, .abductors:    self = .legs
            case .core:                        self = .core
            }
        }

        var germanLabel: String {
            switch self {
            case .push: return "Push"
            case .pull: return "Pull"
            case .legs: return "Beine"
            case .core: return "Core"
            }
        }

        var localizationKey: String {
            switch self {
            case .push: return "day_type.push"
            case .pull: return "day_type.pull"
            case .legs: return "day_type.legs"
            case .core: return "muscle.core"
            }
        }
    }

    /// Erste zwei UNTERSCHIEDLICHEN Muskel-Kategorien aus den tatsaechlich
    /// gewaehlten Uebungen, in Auftrittsreihenfolge - gemeinsame Auswahl-
    /// Logik fuer `muscleFocusLabel`/`muscleFocusKey`, die nur
    /// noch unterschiedlich FORMATIEREN muessen, nicht mehr getrennt
    /// AUSWAEHLEN. Leer, wenn nichts Eindeutiges herauskommt (leerer Tag
    /// oder mehr als zwei Kategorien gleichmaessig vertreten) - beide
    /// Aufrufer behandeln das als "Ganzkoerper"-Fallback.
    private static func pickedFocusCategories(_ muscles: [MuscleGroup]) -> [MuscleCategory] {
        var seen: [MuscleCategory] = []
        for muscle in muscles {
            let category = MuscleCategory(muscle)
            if !seen.contains(category) { seen.append(category) }
            if seen.count == 2 { break }
        }
        return seen
    }

    private static func muscleFocusLabel(_ muscles: [MuscleGroup], dayIndex: Int) -> String {
        let categories = pickedFocusCategories(muscles)
        guard !categories.isEmpty else {
            return "\(fullBodyGermanLabel) \(dayIndex + 1)"
        }
        return categories.map(\.germanLabel).joined(separator: " & ")
    }

    /// Key-Pendant zu `muscleFocusLabel` - siehe Datei-Kommentar
    /// fuer das `key1&key2`-Format. Der "Ganzkoerper N"-Fallback kodiert
    /// die Zahl als rohes `#`-Suffix (nicht zu lokalisieren - Ziffern
    /// brauchen in DE/EN/TR keine Uebersetzung).
    private static func muscleFocusKey(_ muscles: [MuscleGroup], dayIndex: Int) -> String {
        let categories = pickedFocusCategories(muscles)
        guard !categories.isEmpty else {
            return "day_type.full_body#\(dayIndex + 1)"
        }
        return categories.map(\.localizationKey).joined(separator: "&")
    }

    // MARK: - Cardio candidates

    /// README 2.20: "der erste Baustein, der wirklich fehlt" - eine
    /// Typologie fuer Lauf-Einheiten. Bewusst nur intern in diesem
    /// Generator, keine neuen Felder auf `ExerciseSpec`/`Exercise`: eine
    /// Zone entscheidet lediglich Tages-Titel, welche existierende
    /// Library-Uebung ("Easy Run"/"Long Run"/"Intervals") gewaehlt wird,
    /// Ziel-Dauer und Haerte zum Erzeugungs-Zeitpunkt - sie muss danach
    /// nirgendwo mehr gelesen werden. "Long Run" steht fuer die Tempo-
    /// Zone ein: die Library hat keine eigene Tempo-Lauf-Uebung, aber
    /// "Long Run"s DEL-098-Faktoren (0.70/0.35 systemisch/CNS) liegen
    /// bereits sinnvoll zwischen "Easy Run" (0.50/0.25) und "Intervals"
    /// (0.75/0.55).
    private enum RunZone: Equatable {
        case easy, tempo, interval

        var exerciseName: String {
            switch self {
            case .easy:     return "Easy Run"
            case .tempo:    return "Tempo Run"
            case .interval: return "Intervals"
            }
        }

        /// Deutsches Anker-Wort fuer den Tages-Titel - README 2.20 benutzt
        /// selbst schon "ruhig / Tempo / Intervall" fuer die drei Zonen.
        var germanLabel: String {
            switch self {
            case .easy:     return "Ruhiger Lauf"
            case .tempo:    return "Tempolauf"
            case .interval: return "Intervals"
            }
        }

        /// Echte NEUE Keys (Namespace `planBuilder.day.*`) - anders
        /// als die Trainingsart-/Muskel-Fokus-Keys gibt es fuer diese drei
        /// Lauf-Zonen-Titel noch keine wiederverwendbare Entsprechung.
        /// Bewusst UNABHAENGIG von `exercise.name.intervals` etc., obwohl der
        /// DE-Wert fuer `.interval` zufaellig identisch ist - Tages-Titel und
        /// Uebungs-Name sind semantisch getrennte Konzepte (`.tempo` nutzt
        /// "Tempo Run" als Uebung und "Tempolauf" als Tages-Titel), die nicht
        /// ueber einen Key gekoppelt sein sollten.
        var localizationKey: String {
            switch self {
            case .easy:     return "planBuilder.day.runEasy"
            case .tempo:    return "planBuilder.day.runTempo"
            case .interval: return "planBuilder.day.runInterval"
            }
        }

        var baseHardness: Double {
            switch self {
            case .easy:     return 15
            case .tempo:    return 30
            case .interval: return 45
            }
        }
    }

    private static func cardioCandidates(
        for selection: PlanGeneratorTypeSelection, baselineBands: BaselineBands?
    ) -> [Candidate] {
        // README 2.35: Zeitformat-Wahl im Wizard gilt nur fuer Laufen/
        // Radfahren (die vier Kraft-Arten haben keinen Format-Picker in
        // Schritt 1, siehe PlanBuilderView) - baut hier komplett anders als
        // die Zonen-/Einzel-Cardio-Logik unten, deshalb ein frueher Abzweig.
        if let format = selection.timeFormat {
            return timedCardioCandidates(for: selection, format: format)
        }

        // Start-Check (`GentleCardio`): nur die ruhige Zone, und kuerzer.
        let gentle = GentleCardio.applies(baselineBands)
        let minutes = GentleCardio.minutes(for: selection, bands: baselineBands)
        let durationFactor = Double(minutes) / 30.0
        // Die Reihenfolge rechnet wie ohne Check (`spreadHardness`): sonst legte "Neu rechnen" eine andere Tagesart auf
        // denselben Platz, und ein stehengelassener, schon trainierter Krafttag stuende doppelt da.
        let plannedFactor = Double(selection.sessionDurationMinutes) / 30.0

        guard selection.kind == .running else {
            // Radfahren: das Dokument beschreibt die fehlende Typologie
            // explizit nur fuers Laufen - Radfahren bleibt bewusst eine
            // einzelne, gleichfoermige Cardio-Einheit ohne Zonen. Die
            // TITEL muessen trotzdem eindeutig sein (Bugfix, Audit) - sonst
            // stehen z.B. 3 identisch "Radfahren" benannte Tage
            // ununterscheidbar in der Plan-Uebersicht.
            let title = germanTypeLabel(.cycling)
            let titleKey = TrainingTypeKind.cycling.titleKey
            var result = (0..<selection.daysPerWeek).map { _ in
                Candidate(
                    name: title,
                    localizationKey: titleKey,
                    exercises: [ExerciseSpec(
                        name: "Outdoor Cycling",
                        sets: 1, repsMin: 0, repsMax: 0,
                        isCardio: true,
                        targetDurationMinutes: minutes,
                        enduranceSportKind: .cycling
                    )],
                    timeFormat: nil,
                    timeCapMinutes: nil,
                    hardness: 20 * durationFactor,
                    focusMuscle: nil,
                    dayType: .cardio,
                    enduranceSportKind: .cycling,
                    spreadHardness: 20 * plannedFactor
                )
            }
            disambiguateDuplicateNames(&result)
            return result
        }

        // README 2.18/2.20: Reihenfolge so gewaehlt, dass bei genau zwei
        // Tagen niemals zwei harte Einheiten (Tempo/Intervall) zusammen
        // herauskommen - "ruhig" deckt die Luecke.
        // Review GE1-02: Einsteiger laufen nur locker, der Tempoanteil ist begrenzt (Rest locker), und die Zahl der
        // Intervalle haengt an Dauer und Stufe.
        let cycle: [RunZone] = [.easy, .interval, .tempo]
        // Review GE1-04: hoechstens drei harte Laeufe je Woche - bei sechs oder sieben Lauftagen stuenden sonst zwingend
        // zwei hintereinander. Ab dem sechsten Lauf wird deshalb locker gelaufen.
        let planned = (0..<selection.daysPerWeek).map { index -> RunZone in
            selection.experience == .beginner || index >= 5 ? .easy : cycle[index % cycle.count]
        }
        let advanced = selection.experience == .advanced
        let tempoMinutes = min(minutes, advanced ? 30 : 20)
        let intervals = (minutes < 30 ? 4 : minutes < 60 ? 6 : 8) + (advanced ? 2 : 0)
        func continuousRun(_ zone: RunZone, minutes: Int) -> ExerciseSpec {
            ExerciseSpec(
                name: zone.exerciseName,
                sets: 1, repsMin: 0, repsMax: 0,
                isCardio: true,
                targetDurationMinutes: minutes,
                enduranceSportKind: .running,
                coachingRationale: gentle ? GentleCardio.rationale
                    : zone == .easy
                        ? "key:planBuilder.rationale.easy.generic"
                        : "key:planBuilder.rationale.tempo.generic"
            )
        }

        var result = (0..<selection.daysPerWeek).map { dayIndex in
            let zone = gentle ? .easy : planned[dayIndex]
            let title = zone.germanLabel
            var hardness = zone.baseHardness * durationFactor
            let exercises: [ExerciseSpec]
            switch zone {
            case .interval:
                exercises = [ExerciseSpec(
                    name: zone.exerciseName,
                    sets: intervals, repsMin: 1, repsMax: 1,
                    restSeconds: 90,
                    isCardio: true,
                    targetDistanceKm: 0.4,
                    enduranceSportKind: .running,
                    coachingRationale: "key:planBuilder.rationale.interval.generic"
                )]
            case .easy:
                exercises = [continuousRun(.easy, minutes: minutes)]
            case .tempo:
                // Erst locker einlaufen, dann der Tempoanteil.
                let easyMinutes = minutes - tempoMinutes
                exercises = (easyMinutes > 0 ? [continuousRun(.easy, minutes: easyMinutes)] : [])
                    + [continuousRun(.tempo, minutes: tempoMinutes)]
                hardness = durationFactor * (zone.baseHardness * Double(tempoMinutes)
                    + RunZone.easy.baseHardness * Double(easyMinutes)) / Double(max(minutes, 1))
            }
            return Candidate(
                name: title,
                localizationKey: zone.localizationKey,
                exercises: exercises,
                timeFormat: nil,
                timeCapMinutes: nil,
                hardness: hardness,
                focusMuscle: nil,
                dayType: .cardio,
                enduranceSportKind: .running,
                spreadHardness: planned[dayIndex].baseHardness * plannedFactor,
                isHardRun: planned[dayIndex] != .easy
            )
        }
        disambiguateDuplicateNames(&result)
        return result
    }

    /// README 2.35: Laufen/Radfahren mit gewaehltem Zeitformat (AMRAP/EMOM/
    /// Auf Zeit) bekommen eine einzelne, wiederholte Cardio-Uebung statt
    /// mehrerer Kraft-Uebungen pro Runde - "dieselbe Mechanik, nur mit einer
    /// Uebung" (README-Formulierung). Referenziert bewusst die eigenen
    /// "Run Interval"/"Cycling Interval"-Library-Eintraege statt "Easy Run"/
    /// "Outdoor Cycling" wiederzuverwenden: nur die neuen Eintraege sind
    /// `isTimeBased` (siehe `ExerciseLibraryData`), also zeigt
    /// `timedFormatTargetLabel` in DeltiqUI korrekt "N Sek." statt "N
    /// Wdh." - exakt derselbe Anzeige-Pfad, den Bodyweight-Holds (Plank im
    /// EMOM) schon heute benutzen, hier nur mit einer Lauf-/Rad-Bewegung.
    ///
    /// `sets` traegt die Rundenzahl nur bei `.forTime` (dort zaehlt der
    /// Player abgehakte Boxen, siehe `ForTimePlayerView.totalBoxes`) - AMRAP/
    /// EMOM zaehlen ihre Runden/Minuten selbst live, `sets: 1` matcht damit
    /// exakt das bestehende Cindy-Muster (dort tragen AMRAP-/EMOM-Uebungen
    /// ebenfalls immer `sets: 1`).
    private static func timedCardioCandidates(
        for selection: PlanGeneratorTypeSelection,
        format: WorkoutTimeFormat
    ) -> [Candidate] {
        let exerciseName = selection.kind == .running ? "Run Interval" : "Cycling Interval"
        // 40 Sek. Arbeit passt in jedes der drei Formate: laesst bei EMOM
        // Puffer bis zur vollen Minute, ist bei AMRAP ein uebliches
        // Intervall-Mass, und ergibt bei Auf Zeit (5 Runden) ein kurzes,
        // finisher-artiges Gesamtpensum - gleiche Groessenordnung wie
        // `kettlebellEmomCandidate`s Finisher-Charakter oben.
        let roundSeconds = 40
        let sets: Int
        let timeCapMinutes: Int?
        switch format {
        case .amrap, .emom:
            sets = 1
            timeCapMinutes = min(30, max(10, selection.sessionDurationMinutes))
        case .forTime, .circuit, .enduranceIntervals:
            // `.circuit`/`.enduranceIntervals` erreichen diese Funktion in
            // der Praxis nie - der Struktur-Picker fuer Laufen/Radfahren in
            // PlanBuilderView bietet bewusst nur AMRAP/EMOM/Auf-Zeit an (ein
            // rundenbasierter Zirkel mit Pause deckt sich fuer Cardio schon
            // mit dem bestehenden `RunZone.interval`-Muster, siehe
            // `cardioCandidates` oben; `.enduranceIntervals` [Paket 2] ist
            // eine eigene, noch ungebaute Struktur mit eigenen
            // `TrainingDay.endurance*`-Feldern statt diesem Generator-Pfad).
            // Faellt trotzdem auf dieselbe Behandlung wie Auf-Zeit zurueck
            // statt eines nicht-exhaustiven Crashs, falls der Typ je anders
            // erreicht wird.
            sets = 5
            timeCapMinutes = nil
        }

        var result = (0..<selection.daysPerWeek).map { _ in
            Candidate(
                name: germanTypeLabel(selection.kind),
                localizationKey: selection.kind.titleKey,
                exercises: [ExerciseSpec(
                    name: exerciseName,
                    sets: sets, repsMin: roundSeconds, repsMax: roundSeconds,
                    isCardio: true,
                    enduranceSportKind: selection.kind
                )],
                timeFormat: format,
                timeCapMinutes: timeCapMinutes,
                hardness: 30 * (Double(selection.sessionDurationMinutes) / 30.0),
                focusMuscle: nil,
                dayType: .cardio,
                enduranceSportKind: selection.kind
            )
        }
        disambiguateDuplicateNames(&result)
        return result
    }

    // MARK: - Ordering

    /// Sortiert absteigend nach Haerte, dann abwechselnd vom haertesten und
    /// leichtesten Ende genommen ("Zick-Zack-Merge") - verteilt die
    /// anstrengendsten Einheiten ueber die Woche, statt sie zu clustern.
    private static func spreadByHardness(_ candidates: [Candidate]) -> [Candidate] {
        let sorted = candidates.sorted { ($0.spreadHardness ?? $0.hardness) > ($1.spreadHardness ?? $1.hardness) }
        guard sorted.count > 2 else { return sorted }

        var result: [Candidate] = []
        var left = 0
        var right = sorted.count - 1
        var takeFromLeft = true
        while left <= right {
            if takeFromLeft {
                result.append(sorted[left])
                left += 1
            } else {
                result.append(sorted[right])
                right -= 1
            }
            takeFromLeft.toggle()
        }
        // Eine Split-Auswahl behaelt ihre Abfolge (Review GE1-08): nur nach Haerte gemischt stuenden zwei
        // Oberkoerper-Tage hintereinander. Andere Auswahlen mischen sich weiter dazwischen.
        let split: Set<DayType> = [.push, .pull, .legs, .upper, .lower]
        let splitSelections = Set(candidates.filter { split.contains($0.dayType) }.map { $0.unitID / 100 })
        var inOrder = candidates.filter { splitSelections.contains($0.unitID / 100) }.makeIterator()
        return result.map { splitSelections.contains($0.unitID / 100) ? inOrder.next() ?? $0 : $0 }
    }

    /// Review GE1-04: die Mischung nach Haerte kann zwei Tempo-/Intervalllaeufe hintereinander legen (bei sieben Tagen
    /// auch ueber die Wochengrenze). Dann tauschen nur die Ausdauertage untereinander die Plaetze; Krafttage bleiben, wo
    /// sie sind (Split-Abfolge, Review GE1-08).
    private static func separateHardRuns(_ candidates: [Candidate]) -> [Candidate] {
        let count = candidates.count
        func follows(_ slot: Int, _ taken: Set<Int>) -> Bool {
            taken.contains(slot - 1) || (count == 7 && slot == 6 && taken.contains(0))
        }
        let hard = candidates.indices.filter { candidates[$0].isHardRun }
        guard hard.enumerated().contains(where: { follows($0.element, Set(hard.prefix($0.offset))) }) else {
            return candidates
        }
        let runSlots = candidates.indices.filter { candidates[$0].dayType == .cardio }
        var taken: Set<Int> = []
        for slot in runSlots where taken.count < hard.count && !follows(slot, taken) { taken.insert(slot) }
        // Mehr harte als freie Plaetze (nur mit einer bearbeiteten Datei moeglich): der Rest bleibt irgendwo.
        for slot in runSlots where taken.count < hard.count { taken.insert(slot) }
        var hardRuns = hard.map { candidates[$0] }.makeIterator()
        var others = runSlots.filter { !candidates[$0].isHardRun }.map { candidates[$0] }.makeIterator()
        var result = candidates
        for slot in runSlots {
            guard let next = taken.contains(slot) ? hardRuns.next() : others.next() else { return candidates }
            result[slot] = next
        }
        return result
    }

    /// Bildet jede Haerte auf ihre Position innerhalb der Spannweite DIESES
    /// Ergebnisses ab (0...1) und rastert in vier Viertel. Ohne Spannweite
    /// (0 oder 1 Kandidat, oder alle exakt gleich haart) gibt es nichts zu
    /// verteilen - dann bekommt jeder Tag `.medium` als neutralen Default,
    /// statt eine willkuerliche Grenze zu erfinden.
    private static func loadLevels(for hardnessValues: [Double]) -> [PlanLoadLevel] {
        guard let low = hardnessValues.min(), let high = hardnessValues.max(), high > low else {
            return hardnessValues.map { _ in .medium }
        }
        return hardnessValues.map { value in
            switch (value - low) / (high - low) {
            case ..<0.25: return .easy
            case ..<0.5:  return .medium
            case ..<0.75: return .hard
            default:      return .tough
            }
        }
    }
}

/// README 2.20 Step 3: die vier Belastungs-Kapsel-Stufen ("locker / mittel /
/// schwer / hart"). Siehe `PlanGenerator.Result.GeneratedDay` fuer die
/// bewusst relative (nicht absolute) Berechnung.
public enum PlanLoadLevel: String, Codable, Sendable, CaseIterable {
    case easy, medium, hard, tough

    public var titleKey: String {
        switch self {
        case .easy:   return "planBuilder.load.easy"
        case .medium: return "planBuilder.load.medium"
        case .hard:   return "planBuilder.load.hard"
        case .tough:  return "planBuilder.load.tough"
        }
    }
}
