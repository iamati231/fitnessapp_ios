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
/// ("Easy Run", "Intervalle", ...), keine eigenen Erfindungen - nur so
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
/// DEL-247: zusaetzlich traegt jede `DaySpec` einen ZUSAMMENGESETZTEN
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

            /// P2.4: expliziter Public-Init. `focusMuscle` hat Default `nil`
            /// — bestehende externe Aufrufer (z.B. PlanBuilderView) kompilieren
            /// ohne Aenderung weiter.
            public init(spec: DaySpec, loadLevel: PlanLoadLevel, focusMuscle: MuscleGroup? = nil) {
                self.spec = spec
                self.loadLevel = loadLevel
                self.focusMuscle = focusMuscle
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

        /// P2.4: siehe `GeneratedDay.init` oben — derselbe Grund.
        public init(days: [GeneratedDay], explanationKey: String? = nil) {
            self.days = days
            self.explanationKey = explanationKey
        }
    }

    /// Ein noch nicht platzierter, aber inhaltlich fertiger Tag samt
    /// geschaetzter Belastung fuer die Reihenfolge-Regel.
    private struct Candidate {
        var name: String
        /// DEL-247: siehe Datei-Kommentar. `nil` bleibt moeglich, falls ein
        /// kuenftiger Candidate-Erzeuger mal keinen Key beitragen kann -
        /// `DaySpec.localizationKey` ist schon lange optional.
        var localizationKey: String?
        /// Issue #51 Punkt 1: `var` statt `let` — `ensureWeeklyMuscleCoverage`
        /// ergaenzt hier gezielt eine Uebung fuer eine Woche-weit fehlende
        /// Muskelgruppe, siehe dort.
        var exercises: [ExerciseSpec]
        let timeFormat: WorkoutTimeFormat?
        let timeCapMinutes: Int?
        var hardness: Double
        /// Primaeere Muskelgruppe des Tages (= pickedMuscles.first aus
        /// strengthCandidates). Bleibt durch spreadByHardness erhalten,
        /// sodass Tests und UI den Tagesfokus stabil lesen koennen.
        /// `nil` fuer Cardio- und EMOM-Kandidaten ohne Muskelfokus.
        let focusMuscle: MuscleGroup?
        /// Phase 3 (Issue #310, "Sinnvolle Wochenstruktur"): ersetzt das
        /// bisherige hartcodierte `type: .fullBody` in `generate(from:)` -
        /// Kraft-Kandidaten setzen hier den tatsaechlichen Split-Tag
        /// (`.push`/`.pull`/.../`.fullBody`), Cardio/EMOM bleiben bei den
        /// bisher sinngemaess passenden Werten (`.cardio`/`.fullBody`).
        let dayType: DayType
        /// Bugfix (Audit): Cardio-Kandidaten setzen dieses Feld analog zum
        /// bereits auf `ExerciseSpec`-Ebene befuellten `enduranceSportKind`
        /// (siehe `cardioCandidates`/`timedCardioCandidates`), damit es bis
        /// zur generierten `DaySpec` durchgereicht wird. `nil` fuer Kraft-
        /// und EMOM-Kandidaten.
        let enduranceSportKind: TrainingTypeKind?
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
        for selection in input.selections {
            if selection.kind.isCardio {
                candidates.append(contentsOf: cardioCandidates(for: selection))
            } else {
                candidates.append(contentsOf: strengthCandidates(
                    for: selection, goal: input.trainingGoal ?? .functional, baselineBands: input.baselineBands,
                    equipmentProfile: input.equipmentProfile, shuffle: shuffle
                ))
            }
        }

        guard !candidates.isEmpty else {
            return Result(days: [], explanationKey: nil)
        }

        let ordered = spreadByHardness(candidates)
        let levels = loadLevels(for: ordered.map(\.hardness))
        let days = ordered.enumerated().map { index, candidate in
            Result.GeneratedDay(
                spec: DaySpec(
                    name: candidate.name,
                    localizationKey: candidate.localizationKey,
                    type: candidate.dayType,
                    sequenceIndex: index + 1,
                    exercises: candidate.exercises,
                    timeFormat: candidate.timeFormat,
                    timeCapMinutes: candidate.timeCapMinutes,
                    enduranceSportKind: candidate.enduranceSportKind
                ),
                loadLevel: levels[index],
                focusMuscle: candidate.focusMuscle
            )
        }

        let explanationKey = input.selections.count > 1 && ordered.count > 2
            ? "planBuilder.result.explanation.spread"
            : nil

        return Result(days: days, explanationKey: explanationKey)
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
        /// Dieser Tag ist Cardio (`cardioCandidates` liefert pro Zone nur
        /// EINE feste Uebung - es gibt nichts zu variieren) ODER passt zu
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
        guard let selection = matchingSelection(for: day, in: input.selections) else {
            return .noAlternativesAvailable
        }

        var seenExerciseSets: Set<Set<String>> = [Set(day.exercises.map(\.name))]
        var alternatives: [DaySpec] = []
        var attempts = 0
        let maxAttempts = count * 8

        while alternatives.count < count, attempts < maxAttempts {
            attempts += 1
            let candidates = strengthCandidates(
                for: selection, goal: input.trainingGoal ?? .functional, baselineBands: input.baselineBands,
                equipmentProfile: input.equipmentProfile, shuffle: true
            )
            guard let picked = candidates.randomElement() else { break }
            let pickedNames = Set(picked.exercises.map(\.name))
            guard !pickedNames.isEmpty, !seenExerciseSets.contains(pickedNames) else { continue }
            seenExerciseSets.insert(pickedNames)
            alternatives.append(DaySpec(
                name: picked.name,
                localizationKey: picked.localizationKey,
                type: day.type,
                sequenceIndex: day.sequenceIndex,
                exercises: picked.exercises,
                timeFormat: picked.timeFormat,
                timeCapMinutes: picked.timeCapMinutes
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

    /// Unabhaengiges Review PR #309 ("Generator ignoriert EquipmentRequirements",
    /// Issue #308): vorher filterte dieser Pool ausschliesslich nach der groben
    /// `Equipment`-Kategorie (Langhantel/Kurzhantel/...) — eine Uebung mit
    /// annotiertem `equipmentRequirement` (z.B. "T-Bar Rudern" braucht eine
    /// Landmine) konnte so ausgewaehlt werden, obwohl der Nutzer das konkrete
    /// Geraet nie bestaetigt hat. `equipmentProfile` ist `nil` fuer
    /// Bestandsplaene ohne dieses Feld (siehe `PlanGeneratorInput`-Doku) — dann
    /// bleibt das bisherige, rein kategoriebasierte Verhalten unveraendert.
    /// P1-Review (Issue #314): die Equipment-Pruefung (inkl. Fail-safe fuer
    /// fehlendes `equipmentRequirement` bei bekanntem Profil) lebt jetzt
    /// vollstaendig im gemeinsamen Gate (`ExerciseEligibilityGate`) statt hier
    /// separat dupliziert zu sein — siehe dessen `equipmentProfile`-Doku.
    private static func strengthCandidates(
        for selection: PlanGeneratorTypeSelection, goal: TrainingGoal, baselineBands: BaselineBands?,
        equipmentProfile: UserEquipmentProfile?, shuffle: Bool
    ) -> [Candidate] {
        let equipmentSet = strengthEquipmentPool(for: selection)
        guard !equipmentSet.isEmpty else { return [] }
        let allowedDifficulties = difficultiesAtOrBelow(selection.experience)
        // PR-#316-Review Punkt 3 (Issue #314): Deaktivierung/Schwierigkeit/
        // Equipment jetzt vollstaendig ueber das gemeinsame Gate (GIF-
        // Bedingungen vorerst wirkungslos, siehe
        // ExerciseEligibilityGate.isStrictGateActive).
        let equipmentPool = ExerciseLibraryData.all.filter {
            equipmentSet.contains($0.equipment) && !$0.isCardio
                && ExerciseEligibilityGate.isEligible($0, equipmentProfile: equipmentProfile, allowedDifficulties: allowedDifficulties)
        }
        let pool: [ExerciseTemplateSpec]
        if let bands = baselineBands {
            pool = equipmentPool.filter { spec in
                guard let minBand = spec.effectiveBaselineMinBand else { return true }
                return bands.band(for: spec.primaryMuscle).meetsMinimum(minBand)
            }
        } else {
            pool = equipmentPool
        }
        guard !pool.isEmpty else { return [] }

        let byMuscle = groupedByMuscle(pool, shuffle: shuffle)
        let muscleOrder = MuscleGroup.allCases
        let (sets, repsMin, repsMax, restSeconds, targetRir) = strengthVolume(for: selection.experience, goal: goal)
        // Befund 8 (Issue #310): die alte, rein dauerbasierte Formel konnte das
        // Zeitbudget der Basisauswahl bereits bei kurzen/anspruchsvollen
        // Kombinationen (z.B. advanced + kurze Session) ueberschreiten, bevor
        // `ensureWeeklyMuscleCoverage` ueberhaupt zum Zug kam. `min(...)` mit der
        // alten Formel stellt sicher, dass sich am Ergebnis nur dort etwas
        // aendert, wo die alte Formel tatsaechlich zu viel versprochen hat -
        // jede Session, deren altes Ergebnis schon ins Budget passte, bleibt
        // bytegleich (siehe Testmatrix in PlanGeneratorTests.swift).
        let exerciseCountByDuration = max(3, min(7, selection.sessionDurationMinutes / 7))
        let fullCost = estimatedAddSeconds(sets: sets, restSeconds: restSeconds)
        let exerciseCountByBudget = max(1, min(7, (selection.sessionDurationMinutes * 60) / fullCost))
        let exerciseCount = min(exerciseCountByDuration, exerciseCountByBudget)
        let kindLabel = germanTypeLabel(selection.kind)
        let kindKey = selection.kind.titleKey
        // Mehrere Gerätearten kombiniert: der Tages-Titel soll den
        // Trainingssplit beschreiben ("Push & Pull"), nicht pauschal eine
        // einzelne Geräteart nennen, die den Tag gar nicht exklusiv traegt.
        let isMixedEquipment = equipmentSet.count > 1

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
                result.append(kettlebellEmomCandidate(
                    pool: pool, muscleOrder: muscleOrder, kindLabel: kindLabel, kindKey: kindKey,
                    isMixedEquipment: isMixedEquipment,
                    sessionDurationMinutes: selection.sessionDurationMinutes,
                    shuffle: shuffle,
                    experience: selection.experience
                ))
                continue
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
            var muscleCursor = selection.daysPerWeek < 4 ? dayIndex : 0
            var guardCount = 0
            // F2: Equipment-Vielfalt-Bonus pro Tag; CNS-Last-Tracking.
            var usedEquipmentToday: Set<Equipment> = []
            var cnsLoadToday = 0.0
            let maxPicksForAnyMuscle = byMuscle.values.map(\.count).max() ?? 1
            while selectedSpecs.count < exerciseCount, guardCount < dayMuscleOrder.count * maxPicksForAnyMuscle {
                defer { guardCount += 1 }
                let muscle = dayMuscleOrder[muscleCursor % dayMuscleOrder.count]
                muscleCursor += 1
                guard let group = byMuscle[muscle], !group.isEmpty else { continue }
                let available = group.filter { c in !selectedSpecs.contains(where: { $0.name == c.name }) }
                guard !available.isEmpty else { continue }
                let spec = shuffle
                    ? available.randomElement()!
                    : available.max(by: {
                        exerciseScore($0, goal: goal, experience: selection.experience,
                                      usedEquipmentToday: usedEquipmentToday, cnsLoadToday: cnsLoadToday,
                                      weeklyNames: weeklyNames)
                        < exerciseScore($1, goal: goal, experience: selection.experience,
                                         usedEquipmentToday: usedEquipmentToday, cnsLoadToday: cnsLoadToday,
                                         weeklyNames: weeklyNames)
                    })!
                selectedSpecs.append(spec)
                pickedMuscles.append(muscle)
                usedEquipmentToday.insert(spec.equipment)
                cnsLoadToday += spec.cnsDemandFactor
                hardness += strengthHardness(spec, sets: sets, experience: selection.experience)
            }
            // F5: physiologisch sinnvolle Reihenfolge — Fokus zuerst,
            // dann absteigend nach Erholungsanforderung, Ermuedungs-Puffer.
            let exercises = sortForSession(selectedSpecs, goal: goal, dayPrimaryMuscle: pickedMuscles.first).map {
                ExerciseSpec(name: $0.name, sets: sets, repsMin: repsMin, repsMax: repsMax,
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
        result = ensureWeeklyMuscleCoverage(
            result, pool: pool, goal: goal, experience: selection.experience,
            sessionDurationMinutes: selection.sessionDurationMinutes,
            sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, targetRir: targetRir
        )
        disambiguateDuplicateNames(&result)
        return result
    }

    /// Phase 3 (Issue #310, "Sinnvolle Wochenstruktur fuer 1-7 Trainingstage"):
    /// ab 4 Tagen/Woche bekommt jeder Tag einen erkennbaren Split-Typ statt der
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
    // Bugfix (Audit): war `Set<MuscleGroup>` - Swifts Hasher nutzt einen
    // zufaelligen Prozess-Seed, Set-Iterationsreihenfolge ist deshalb NICHT
    // ueber zwei Prozesslaeufe hinweg garantiert gleich. Das widersprach dem
    // deterministischen `shuffle: false`-Vertrag von `generate(from:)`, auf
    // den sich u.a. `PlanGeneratorInstantiator.recalculate` verlaesst.
    private static let majorMuscleGroups: [MuscleGroup] = [.chest, .back, .shoulders, .quads, .hamstrings, .glutes, .core]

    // Estimates seconds for one additional exercise: set work (30s/set) + rest + per-exercise overhead.
    private static func estimatedAddSeconds(sets: Int, restSeconds: Int) -> Int {
        sets * (restSeconds + 30) + 20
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
        let coveredMuscles = Set(usedNames.compactMap { ExerciseLibraryData.byName[$0]?.primaryMuscle })
        let byMuscle = Dictionary(grouping: pool, by: \.primaryMuscle)

        let budget = sessionDurationMinutes * 60
        let fullCost = estimatedAddSeconds(sets: sets, restSeconds: restSeconds)
        let minCost = estimatedAddSeconds(sets: 2, restSeconds: restSeconds)
        let isShortSession = sessionDurationMinutes <= 30

        // Remaining seconds per target day; may start negative if base exercises already fill the slot.
        var dayBudget: [Int: Int] = Dictionary(uniqueKeysWithValues: targets.map { idx in
            (idx, budget - result[idx].exercises.count * fullCost)
        })

        for muscle in majorMuscleGroups where !coveredMuscles.contains(muscle) {
            guard let available = byMuscle[muscle]?.filter({ !usedNames.contains($0.name) }), !available.isEmpty else { continue }
            // Only target days that can still fit at least a 2-set add.
            guard let targetIndex = targets
                .filter({ (dayBudget[$0] ?? 0) >= minCost })
                .min(by: { result[$0].exercises.count < result[$1].exercises.count })
            else { continue }

            let usedSets = (dayBudget[targetIndex] ?? 0) >= fullCost ? sets : 2
            let compoundBonus: (ExerciseTemplateSpec) -> Double = isShortSession ? { $0.isSystemCompound ? 0.15 : 0.0 } : { _ in 0.0 }
            let best = available.max {
                (goalFit($0, goal) - mediaPenalty(for: $0) + compoundBonus($0))
                < (goalFit($1, goal) - mediaPenalty(for: $1) + compoundBonus($1))
            }!

            result[targetIndex].exercises.append(
                ExerciseSpec(name: best.name, sets: usedSets, repsMin: repsMin, repsMax: repsMax,
                             restSeconds: restSeconds, targetRir: targetRir)
            )
            result[targetIndex].hardness += strengthHardness(best, sets: usedSets, experience: experience)
            usedNames.insert(best.name)
            dayBudget[targetIndex] = (dayBudget[targetIndex] ?? 0) - estimatedAddSeconds(sets: usedSets, restSeconds: restSeconds)
        }
        return result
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
            // DEL-247: derselbe rohe (nicht zu lokalisierende) Buchstaben-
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
        pool: [ExerciseTemplateSpec],
        muscleOrder: [MuscleGroup],
        kindLabel: String,
        kindKey: String,
        isMixedEquipment: Bool,
        sessionDurationMinutes: Int,
        shuffle: Bool,
        experience: DifficultyLevel
    ) -> Candidate {
        let byMuscle = groupedByMuscle(pool, shuffle: shuffle)
        var exercises: [ExerciseSpec] = []
        var hardness = 0.0
        var muscleCursor = 0
        var guardCount = 0
        let effectiveMinutes = min(30, max(10, sessionDurationMinutes))
        // Befund (Issue #310, "Tatsaechliches Zeitbudget"): die Haerte nutzte
        // bisher immer `sets: 3`, unabhaengig von `effectiveMinutes` - ein
        // 10-Minuten- und ein 30-Minuten-EMOM bekamen dieselbe Einordnung,
        // obwohl die 4 Uebungen bei laengerer Dauer entsprechend mehr Runden
        // durchlaufen (ca. 1 Runde/4 Min.).
        let rounds = max(1, effectiveMinutes / 4)
        while exercises.count < 4, guardCount < muscleOrder.count * 2 {
            defer { guardCount += 1 }
            let muscle = muscleOrder[muscleCursor % muscleOrder.count]
            muscleCursor += 1
            guard let group = byMuscle[muscle], let spec = group.first else { continue }
            if exercises.contains(where: { $0.name == spec.name }) { continue }
            exercises.append(ExerciseSpec(name: spec.name, sets: 1, repsMin: 12, repsMax: 12))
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
    /// "Trainingsvolumen, Intensitaet und Regeneration"): `goal` steuert jetzt
    /// Wiederholungsbereich und Ziel-RIR zusaetzlich zur bestehenden
    /// `experience`-Staffelung. Bewusst UNVERAENDERT bleiben `sets` und
    /// `restSeconds` je Erfahrungsstufe - beide gehen in
    /// `estimatedAddSeconds`/`exerciseCountByBudget` ein, auf denen wiederum
    /// die komplette Zeitbudget- und Muskel-Abdeckungs-Pruefung in
    /// `ensureWeeklyMuscleCoverage` beruht. Eine zielabhaengige Satzpausen-
    /// Aenderung wuerde dieses Budget verschieben und muesste gegen JEDE
    /// Ziel×Dauer-Kombination neu verifiziert werden (siehe Testmatrix) -
    /// Wiederholungen/RIR liefern dieselbe fachliche Differenzierung
    /// ("schwerer & naeher am Versagen" vs. "leichter & mehr Puffer") ganz
    /// ohne diese Kopplung.
    private static func strengthVolume(
        for experience: DifficultyLevel, goal: TrainingGoal
    ) -> (sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int, targetRir: Float) {
        let base: (sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int)
        switch experience {
        case .beginner:     base = (3, 10, 12, 90)
        case .intermediate: base = (3, 8, 12, 90)
        case .advanced:     base = (4, 6, 10, 100)
        }
        switch goal {
        case .strength:
            return (base.sets, max(3, base.repsMin - 3), max(5, base.repsMax - 4), base.restSeconds, 1.0)
        case .hypertrophy, .functional, .hybrid:
            return (base.sets, base.repsMin, base.repsMax, base.restSeconds, 2.0)
        case .weightLoss:
            return (base.sets, base.repsMin + 3, base.repsMax + 3, base.restSeconds, 3.0)
        case .endurance:
            return (base.sets, base.repsMin + 6, base.repsMax + 8, base.restSeconds, 3.5)
        }
    }

    // MARK: - Exercise scoring (F1–F4)

    /// Gesamtscore einer Uebung im Kontext des aktuellen Tages und der Woche.
    /// Alle Gewichte addieren sich zu 1.0 im Best-Case (keine Penalties).
    private static func exerciseScore(
        _ spec: ExerciseTemplateSpec,
        goal: TrainingGoal,
        experience: DifficultyLevel,
        usedEquipmentToday: Set<Equipment>,
        cnsLoadToday: Double,
        weeklyNames: Set<String>
    ) -> Double {
        // F1 (35 %): Ziel-Passgenauigkeit
        let gf = goalFit(spec, goal) * 0.35
        // F2 (15 %): Equipment-Vielfalt-Bonus — Aufwertung wenn Equipment heute noch nicht genutzt
        let ev = usedEquipmentToday.contains(spec.equipment) ? 0.0 : 0.15
        // F3 (40 % Strafe): technische Komplexitaet penalisieren je nach Erfahrung
        let threshold = technicalThreshold(experience)
        let tp = max(0, spec.technicalComplexityFactor - threshold) * 0.40
        // CNS-Ueberlastungs-Penalty: Compound-Stapelung bremsen
        let cnsOverload = max(0, cnsLoadToday + spec.cnsDemandFactor - 2.0) * 0.20
        // F4 (10 % Strafe): Soft-Wochenwiederholung — bereits diese Woche genutzt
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
        let focus = focusPool.sorted {
            let fa = goalFit($0, goal), fb = goalFit($1, goal)
            if fa != fb { return fa > fb }
            return $0.name < $1.name
        }.first!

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

    /// Bugfix (Nutzer-Feedback): gemeinsamer Gruppierungs-Helfer fuer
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
    /// DEL-247: `germanLabel`/`localizationKey` sitzen bewusst NEBENEINANDER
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
            case .quads, .hamstrings, .glutes, .calves: self = .legs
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
    /// Logik fuer `muscleFocusLabel`/`muscleFocusKey` (DEL-247), die nur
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

    /// DEL-247: Key-Pendant zu `muscleFocusLabel` - siehe Datei-Kommentar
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
    /// Library-Uebung ("Easy Run"/"Long Run"/"Intervalle") gewaehlt wird,
    /// Ziel-Dauer und Haerte zum Erzeugungs-Zeitpunkt - sie muss danach
    /// nirgendwo mehr gelesen werden. "Long Run" steht fuer die Tempo-
    /// Zone ein: die Library hat keine eigene Tempo-Lauf-Uebung, aber
    /// "Long Run"s DEL-098-Faktoren (0.70/0.35 systemisch/CNS) liegen
    /// bereits sinnvoll zwischen "Easy Run" (0.50/0.25) und "Intervalle"
    /// (0.75/0.55).
    private enum RunZone: Equatable {
        case easy, tempo, interval

        var exerciseName: String {
            switch self {
            case .easy:     return "Easy Run"
            case .tempo:    return "Tempo Run"
            case .interval: return "Intervalle"
            }
        }

        /// Deutsches Anker-Wort fuer den Tages-Titel - README 2.20 benutzt
        /// selbst schon "ruhig / Tempo / Intervall" fuer die drei Zonen.
        var germanLabel: String {
            switch self {
            case .easy:     return "Ruhiger Lauf"
            case .tempo:    return "Tempolauf"
            case .interval: return "Intervalle"
            }
        }

        /// DEL-247: echte NEUE Keys (Namespace `planBuilder.day.*`) - anders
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

    private static func cardioCandidates(for selection: PlanGeneratorTypeSelection) -> [Candidate] {
        // README 2.35: Zeitformat-Wahl im Wizard gilt nur fuer Laufen/
        // Radfahren (die vier Kraft-Arten haben keinen Format-Picker in
        // Schritt 1, siehe PlanBuilderView) - baut hier komplett anders als
        // die Zonen-/Einzel-Cardio-Logik unten, deshalb ein frueher Abzweig.
        if let format = selection.timeFormat {
            return timedCardioCandidates(for: selection, format: format)
        }

        let durationFactor = Double(selection.sessionDurationMinutes) / 30.0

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
                        name: "Radfahren (outdoor)",
                        sets: 1, repsMin: 0, repsMax: 0,
                        isCardio: true,
                        targetDurationMinutes: selection.sessionDurationMinutes,
                        enduranceSportKind: .cycling
                    )],
                    timeFormat: nil,
                    timeCapMinutes: nil,
                    hardness: 20 * durationFactor,
                    focusMuscle: nil,
                    dayType: .cardio,
                    enduranceSportKind: .cycling
                )
            }
            disambiguateDuplicateNames(&result)
            return result
        }

        // README 2.18/2.20: Reihenfolge so gewaehlt, dass bei genau zwei
        // Tagen niemals zwei harte Einheiten (Tempo/Intervall) zusammen
        // herauskommen - "ruhig" deckt die Luecke.
        let cycle: [RunZone] = [.easy, .interval, .tempo]
        let zones = (0..<selection.daysPerWeek).map { cycle[$0 % cycle.count] }

        var result = (0..<selection.daysPerWeek).map { dayIndex in
            let zone = zones[dayIndex]
            let title = zone.germanLabel
            let exercise: ExerciseSpec
            switch zone {
            case .interval:
                exercise = ExerciseSpec(
                    name: zone.exerciseName,
                    sets: 6, repsMin: 1, repsMax: 1,
                    restSeconds: 90,
                    isCardio: true,
                    targetDistanceKm: 0.4,
                    enduranceSportKind: .running,
                    coachingRationale: "key:planBuilder.rationale.interval.generic"
                )
            case .easy, .tempo:
                exercise = ExerciseSpec(
                    name: zone.exerciseName,
                    sets: 1, repsMin: 0, repsMax: 0,
                    isCardio: true,
                    targetDurationMinutes: selection.sessionDurationMinutes,
                    enduranceSportKind: .running,
                    coachingRationale: zone == .easy
                        ? "key:planBuilder.rationale.easy.generic"
                        : "key:planBuilder.rationale.tempo.generic"
                )
            }
            return Candidate(
                name: title,
                localizationKey: zone.localizationKey,
                exercises: [exercise],
                timeFormat: nil,
                timeCapMinutes: nil,
                hardness: zone.baseHardness * durationFactor,
                focusMuscle: nil,
                dayType: .cardio,
                enduranceSportKind: .running
            )
        }
        // Bugfix (Audit): der 3-Zonen-Zyklus wiederholt sich ab Tag 4 (z.B.
        // 5x/Woche -> Tag 1 und 4 beide "Ruhiger Lauf") - ohne Disambiguierung
        // stehen dann zwei identisch benannte Lauf-Tage in der Uebersicht.
        disambiguateDuplicateNames(&result)
        return result
    }

    /// README 2.35: Laufen/Radfahren mit gewaehltem Zeitformat (AMRAP/EMOM/
    /// Auf Zeit) bekommen eine einzelne, wiederholte Cardio-Uebung statt
    /// mehrerer Kraft-Uebungen pro Runde - "dieselbe Mechanik, nur mit einer
    /// Uebung" (README-Formulierung). Referenziert bewusst die eigenen
    /// "Lauf-Intervall"/"Rad-Intervall"-Library-Eintraege statt "Easy Run"/
    /// "Radfahren (outdoor)" wiederzuverwenden: nur die neuen Eintraege sind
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
        let exerciseName = selection.kind == .running ? "Lauf-Intervall" : "Rad-Intervall"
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
        // Gleicher Bugfix wie beim uniformen Radfahren-Zweig oben: mehrere
        // Tage derselben Trainingsart brauchen eindeutige Titel.
        disambiguateDuplicateNames(&result)
        return result
    }

    // MARK: - Ordering

    /// Sortiert absteigend nach Haerte, dann abwechselnd vom haertesten und
    /// leichtesten Ende genommen ("Zick-Zack-Merge") - verteilt die
    /// anstrengendsten Einheiten ueber die Woche, statt sie zu clustern.
    private static func spreadByHardness(_ candidates: [Candidate]) -> [Candidate] {
        let sorted = candidates.sorted { $0.hardness > $1.hardness }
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
