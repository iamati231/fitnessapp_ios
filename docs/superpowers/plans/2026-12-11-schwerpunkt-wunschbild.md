# Schwerpunkt im Trainingsplan (Wunschbild) — Umsetzungsplan

> **Für Claude Code.** Schritt für Schritt abarbeiten. Pro Phase ein Draft-PR.
> Ablage im Repo: `docs/superpowers/plans/2026-12-11-schwerpunkt-wunschbild.md`

**Ziel:** Der Plan richtet sich nach einem wählbaren Schwerpunkt: *Ausgewogen*, *Unterkörper und Po* oder *Oberkörper*. Die App schlägt den Schwerpunkt nach Geschlecht vor, der Nutzer kann ihn ändern. Die neuen Übungen aus Issue #349 werden dafür genutzt.

**Architektur:** Eine neue Eingabe `TrainingFocus` in `DeltiqCore`. Sie wirkt an genau zwei Stellen: in der Übungsauswahl des Generators und als kuratierter Tausch von Zubehörübungen in Vorlagen. Das Geschlecht selbst ist nie Eingabe der Planung, nur die Vorauswahl in der Oberfläche liest es.

**Basis:** `dev` @ `759e41f`. Alle Code-Angaben unten sind an diesem Stand geprüft.

---

## 0. Auftrag des Owners (2026-12-11)

| Entscheidung | Wert |
|---|---|
| Vorauswahl nach Geschlecht | Ja. Weiblich → Unterkörper und Po. Männlich → Oberkörper. |
| Schwerpunkt als neue Onboarding-Frage | Ja. Sichtbar, jederzeit änderbar. |
| Vorlagen | Varianten bestehender Vorlagen. Keine neuen Vorlagen. |
| Neue Übungen (#349) | Müssen in Schwerpunkt-Plänen vorkommen. |

**Abweichung vom freigegebenen Entwurf** (`docs/superpowers/specs/2026-12-11-plan-erstellung-fuenf-eingaben-design.md`, PR 347): Das Nicht-Ziel „Keine neuen Onboarding-Fragen“ ist für **genau diese eine Frage** aufgehoben. Alle anderen Nicht-Ziele und Anti-Ziele des Entwurfs gelten weiter:

- Keine neuen Vorlagen.
- Keine Änderung bestehender, gespeicherter Pläne.
- Keine Datenmigration. Erlaubt ist nur ein neues optionales Feld mit `nil` als Standard (Muster `experienceTrackRaw`).
- Die KI schreibt oder ändert keine Sätze, Wiederholungen oder Übungen.
- Gleiche Eingaben liefern immer denselben Plan.

---

## 1. Warum (Kurzfassung der Recherche)

- Frauen und Männer bauen Muskeln relativ gleich gut auf (Roberts et al. 2020, Metaanalyse; Refalo et al. 2025). → **Gleiche Dosierung.** Sätze, Wiederholungen, Pausen und Reserve hängen nicht vom Geschlecht ab.
- Die Ziele unterscheiden sich im Mittel: Männer betonen eher den Oberkörper, Frauen eher den Unterkörper (Nuzzo, Übersichtsarbeit). → **Unterschied liegt in der Verteilung**, nicht in der Dosis. Deshalb Vorauswahl, kein Zwang.
- Zyklusbasiertes Training ist nicht belegt (Colenso-Semple 2023; Mikkonen & Häkkinen 2025). → **Nicht umsetzen.**
- Fett lässt sich nicht gezielt an einer Stelle abbauen. Krafttraining im Kaloriendefizit erhält Muskelmasse. → „Schlanker“ heißt: volles Krafttraining plus Ernährung, keine „Straffungs“-Pläne mit Mini-Gewichten.
- ACSM 2026: nach Ziel und Vorliebe individualisieren; rund 10 Sätze pro Muskel und Woche als Richtwert für Muskelaufbau.

---

## 2. Geprüfter Ist-Stand (`dev` @ `759e41f`)

**Geschlecht in der Planung:** `BodyFormulaProfile` (`male`, `female`; `Sources/DeltiqCore/BodyComposition/BodyFormulaProfile.swift`) wird nur für Körperformeln benutzt. In `Sources/DeltiqCore/Programs/` kommt es nicht vor.

**Onboarding:** `OnboardingView.Step` = `healthConnect, personalInfo, coachingStyle, enduranceModality, trainingHistory, equipmentPreferences, baselineCheck, preferencesAndPlan`. Geschlecht (`profileSex`) wird in `personalInfo` gewählt, das Ziel in `coachingStyle` (`coachingStyleStep`, ab Zeile 775). Die Vorauswahl kann also beim Ziel schon greifen.

**Generator** (`Sources/DeltiqCore/Programs/PlanGenerator.swift`):

- `strengthCandidates(...)` (Zeile 401): pro Krafttag eine Schleife. Pro Muskelbesuch **eine** Übung, bis `exerciseCount` erreicht ist.
- Besuchsreihenfolge: bei 1–3 Tagen `MuscleGroup.allCases`, Start bei `dayIndex`. Ab 4 Tagen `muscleVisitOrder(for: dayType)` = `priorityMuscles(dayType)` und danach **alle übrigen Gruppen**.
- `MuscleGroup.allCases` = chest, back, shoulders, biceps, triceps, quads, hamstrings, glutes, calves, core.
- Danach laufen `ensureWeeklyMuscleCoverage`, `ensureWeeklyPatternCoverage` und `capWeeklyVolume` (nimmt Sätze weg, nie unter 2, entfernt keine Übung).
- Alle Übungen eines Plans bekommen dieselbe Satzzahl aus `strengthVolume`.
- Wahl innerhalb einer Muskelgruppe über `exerciseScore`: `0.50 + goalFit*0.35 + selectionBias − Technik − ZNS − Wiederholung(0.10) − ohne GIF(0.08)`.

**Überschlag aus dem Code** (6 Übungen je Tag, vor Abdeckungs-Korrektur, **keine Messung**):

| Tage | Oberkörper | Unterkörper |
|---|---|---|
| 3 | 67 % | 33 % |
| 4 | 58 % | 42 % |
| 5 | 63 % | 37 % |
| 6 | 67 % | 33 % |

Der Generator plant also heute schon oberkörperlastig. Phase A misst das nach.

**Vorlagen** (eigene Auswertung, direkte Sätze nach Hauptmuskel, Basistage): 28 Vorlagen, davon 27 Kraft-Vorlagen. Mittel Unterkörper 34 %, Oberkörper 55 %. Keine Vorlage erreicht 50 % Unterkörper. 6 Vorlagen haben keine direkten Gesäß-Sätze: `powerlifting_5x5`, `powerlifting_3x5`, `hybrid_beginner`, `hybrid_performance`, `crossfit_bodyweight_rx`, `crossfit_bodyweight_scaled`. Die meisten anderen haben 3 Gesäß-Sätze pro Woche.

**Pfad-Verteilung** (Messbericht PR 347): 378 Läufe = 143 Vorlage, 226 erzeugt, 9 Konflikt. **Der Generator ist der größere Hebel.**

**Vorlagen-Auflösung:** `PlanSelectionResolver.resolve(template:profile:context:rules:)` in `ResolvedPlanSelection.swift`. Zwei Wege: `slots` (3 Vorlagen, `TemplateSlot.reviewedAlternatives`) und `equipmentVariants`. Fünf Aufrufer:

- `Sources/DeltiqData/PlanGeneratorInstantiator.swift:315`
- `Sources/DeltiqUI/OnboardingView.swift:1882` und `:2499`
- `Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift:173` und `:374`

**Hausregel im Code:** Ersatz ist immer geprüft und sichtbar („never silently substitute“, `ReviewedSubstitutionCatalog`, `reviewedAlternatives`).

**Volumen-Rechnung:** `PlanMuscleVolume(days:)` in `PlanMuscleCoverage.swift` (direkte Sätze, indirekte Sätze, `effectiveSets` = direkt + 0,5 × indirekt). Wochendeckel: `WeeklyLoadPolicy.weeklyEffectiveSetCeiling(track:)` = 16 (Einsteiger), 12 (Wiedereinsteiger), 20 (sonst).

**Ziel „Abnehmen“:** `GoalDrivenPlanSelectionBuilder.makeSelections` behandelt `.weightLoss` wie `.hypertrophy`, `.strength`, `.functional` (nur Krafttage). `strengthVolume`: +3 Wiederholungen, −30 s Pause (mindestens 45 s), Reserve 3.

**Erklärung:** `DosingExplanation.keys(...)` (`plan.dosing.*`), gezeigt in `OnboardingView`, `ProgramTemplatePickerView`, `PlanBuilderView`.

---

## 3. Regeln für den Schwerpunkt (S1–S9)

| Nr. | Regel |
|---|---|
| S1 | **Geschlecht ist keine Planeingabe.** Nur `TrainingFocus.suggested(for:)` liest es. Gleicher Schwerpunkt + gleiche übrige Eingaben = identischer Plan, egal welches Geschlecht. |
| S2 | **Ausgewogen = heute.** `trainingFocus == nil` und `.balanced` liefern exakt den heutigen Plan. Kein bestehender Test wird inhaltlich angepasst. |
| S3 | **Dosierung bleibt.** Sätze, Wiederholungen, Pause, Reserve je Übung kommen unverändert aus `strengthVolume` bzw. aus der Vorlage. Der Schwerpunkt ändert nur, **welche** Übungen im Plan stehen. |
| S4 | **Nichts fällt weg.** `goal.directlyRequiredMuscles` und `goal.requiredPatterns` bleiben erfüllt. |
| S5 | **Deckel gewinnt.** Der Wochendeckel (R2) gilt weiter. Verfehlt eine Zelle deshalb den Zielkorridor, ist das kein Fehler, sondern eine Berichtszeile. |
| S6 | **Zielkorridor** (Anteil direkter Kraft-Sätze, Rumpf zählt im Nenner mit). Startwerte, Owner bestätigt in Tor S1: |
|    | Unterkörper und Po: Unterkörper 50–60 %, Oberkörper mindestens 30 %, Gesäß ab 2 Trainingstagen mindestens 8 effektive Sätze pro Woche. |
|    | Oberkörper: Oberkörper 60–70 %, Unterkörper mindestens 25 %. |
| S7 | **Vorlagen: nur geprüfter Tausch.** Getauscht werden nur Zubehörübungen, nur gegen Einträge aus einer gepflegten Liste. Hauptübungen bleiben. |
| S8 | **Sichtbar.** Die Erklärung nennt den Schwerpunkt. Kann er nicht umgesetzt werden, steht das dort. |
| S9 | **Bestand bleibt.** Nutzer ohne gesetzten Schwerpunkt (`nil`) sehen keine Änderung. Gespeicherte Pläne werden nie umgeschrieben. |

Regionen (fest, für Messung und Regeln):

- **Unterkörper:** quads, hamstrings, glutes, calves (+ adductors, abductors, falls #349 sie einführt)
- **Oberkörper:** chest, back, shoulders, biceps, triceps
- **Neutral:** core

---

## 4. Global Constraints

- **Draft-PRs.** Mergen nur auf ausdrückliches Wort des Owners. Kein TestFlight-Upload.
- **Prüfinstanz ist GitHub-CI** (`.github/workflows/apple-ci-comparison.yml`). CI nie pollen. Lokal unter Windows nur `swiftc`-Typprüfung. Keine frisch gebaute `.exe` ausführen.
- **macbox** nur, wenn Guthaben da ist. In Worktrees immer `.scripts/macbox_verify.sh build --scheme Deltiq` bzw. `.scripts/macbox_verify.sh test --scheme DeltiqAppTests`. Exit 3 = macbox-Seite → Owner melden. Schlüssel nie im Chat erfragen.
- **TDD.** Erst roter Test, dann Code. Ein Commit je Schritt.
- **Tests:** Logik in `Tests/DeltiqCoreTests` bzw. `Tests/DeltiqDataTests`. `Tests/DeltiqUITests` laufen in CI nicht → UI-Verdrahtung per Quelltext-Scan in `DeltiqCoreTests` (Muster `PlanBuilderStartCheckWiringTests`).
- **Berichtstests** drucken mit festem Präfix und stehen in der `--filter`-Liste des Schritts „Plan-Qualitaetsbericht“ (Zeile ~119), sonst fehlt die Ausgabe im Log.
- **Sprache:** Bezeichner englisch. Code-Kommentare deutsch ohne Umlaute. Doku deutsch. Commit-Titel ASCII, `git commit -F`, `gh pr create --body-file`.
- **Texte:** DE/EN/TR vollständig, über ein idempotentes Skript in `.scripts/` (Muster `p0_onboarding_plan_recommendation_keys.py`). Danach `python .scripts/dead_catalog_v3.py` (UNUSED: 0) und `python .scripts/generate_translations_md.py`.
- **Module:** Planlogik nur in `DeltiqCore`. Kein `DeltiqAI`.
- **GIFs:** Neue GIF-Binärdateien werden nicht gebündelt, bis die Nutzungsrechte geklärt sind (Epic #314).
- **Statusmeldung** am Ende jeder Phase: PR-Link, CI-Lauf, Berichtszeilen, offene Fragen als Ja/Nein-Frage.

---

## 5. Reihenfolge und Tore

```
Phase 0  Voraussetzungen            (kein PR)
Phase A  Messen                     → Tor S1: Korridor bestätigen
Phase B  Eingabe durchreichen       (ohne Wirkung)
Phase C  Generator                  → Tor S2: Beispielpläne ansehen
Phase D  Vorlagen-Varianten         → Tor S3: Tauschliste freigeben
Phase E  Oberfläche und Texte       → Tor S4: Gerätetest
Phase F  Ziel „Abnehmen“ prüfen     → Tor S5: Vorschlag ja/nein
```

**Abhängigkeiten:**

- Phase A kann sofort starten (liest nur).
- Phase C und D starten erst, wenn #349 Tranche 1 auf `dev` ist **und** Tor 1–4 aus PR 347 entschieden sind. Sonst misst und baut man auf einem Stand, der sich noch ändert.
- **Wichtig:** #349 ändert erzeugte Pläne auch ohne Schwerpunkt (neue Kandidaten gewinnen über `exerciseScore`). Nach dem Merge von #349 den Messbericht aus PR 347 und Phase A **neu laufen lassen**.

---

## Phase 0 — Voraussetzungen (kein PR)

- [ ] **0.1** `git fetch`, Stand von `dev` notieren. Prüfen: Ist PR 347 gemergt? Ist #349 Tranche 1 gemergt?
- [ ] **0.2** Owner-Entscheidungen zu #349 liegen vor: GIF-Rechte; Adduktoren/Abduktoren als eigene `MuscleGroup`.
- [ ] **0.3** Falls #349 neue `MuscleGroup`-Fälle einführt: prüfen, dass die Generator-Reihenfolge **eingefroren** ist. `PlanGenerator.swift` nutzt `MuscleGroup.allCases` an 6 Stellen (u. a. `muscleOrder`, `muscleVisitOrder`). Neue Fälle würden die Rotation und damit **alle** erzeugten Pläne verschieben. Erwartung: eine feste Liste der heutigen zehn Gruppen im Generator; neue Gruppen kommen nur über Abdeckung und Schwerpunkt hinein. Fehlt das: Befund an Owner, nicht selbst in #349 ändern.
- [ ] **0.4** Korrekturen an der #349-Liste sind eingearbeitet (Abschnitt 7.3).

**Stopp**, wenn 0.2 fehlt. Phase A darf trotzdem laufen.

---

## Phase A — Messen (PR A, nur Tests und Doku)

### Task 1: Regionen-Anteil als reine Funktion

**Files**
- Create: `Sources/DeltiqCore/Programs/PlanRegionShare.swift`
- Create: `Tests/DeltiqCoreTests/PlanRegionShareTests.swift`

**Interfaces**
- Consumes: `PlanMuscleVolume(days:)`, `MuscleGroup`, `DaySpec`
- Produces:

```swift
public enum MuscleRegion: String, Sendable, CaseIterable {
    case lower, upper, neutral
    // Erschoepfender switch OHNE default: ein neuer MuscleGroup-Fall muss hier bewusst zugeordnet werden.
    public init(_ muscle: MuscleGroup)
}

public struct PlanRegionShare: Sendable, Equatable {
    public let directSets: [MuscleRegion: Int]
    public init(days: [DaySpec])                // zaehlt wie PlanMuscleVolume.directSets
    public var totalDirectSets: Int { get }
    public func share(of region: MuscleRegion) -> Double   // 0, wenn keine Saetze
}
```

**Steps**
- [ ] Roter Test: Plan mit 6 Sätzen quads, 3 Sätzen chest, 3 Sätzen core → lower 0,5; upper 0,25; neutral 0,25.
- [ ] Roter Test: leerer Plan → alle Anteile 0, kein Absturz.
- [ ] Roter Test: Cardio, Aufwärmsätze, Zeitformat-Tage und Erholungstage zählen nicht (gleiches Verhalten wie `PlanMuscleVolume`).
- [ ] Umsetzen, grün, Commit.

### Task 2: Berichtstest `SCHWERPUNKT-BERICHT`

**Files**
- Create: `Tests/DeltiqCoreTests/PlanFocusReportTests.swift`
- Modify: `.github/workflows/apple-ci-comparison.yml` (Test in `--filter`-Liste des Berichtsschritts)

**Interfaces**
- Consumes: `ProgramTemplates` (alle Vorlagen), Matrix-Helfer aus `OnboardingPlanMatrixTests` (`scenario`, `context`, `request`); falls PR 347 gemergt ist: `PlanExperienceReportTests.cells()` (dieselben 126 Zellen).
- Produces: Zeilen im CI-Log, Präfix `SCHWERPUNKT-BERICHT`.

**Zeilen**
```
SCHWERPUNKT-BERICHT vorlage id=<id> tage=<n> unten=<%> oben=<%> rumpf=<%> gesaessDirekt=<n> gesaessEffektiv=<x>
SCHWERPUNKT-BERICHT erzeugt ziel=<g> tage=<n> ort=<e> spur=<t> unten=<%> oben=<%> rumpf=<%> gesaessEffektiv=<x>
SCHWERPUNKT-BERICHT summe vorlagen=<n> mittelUnten=<%> mittelOben=<%> ohneGesaess=<n>
SCHWERPUNKT-BERICHT summe erzeugt=<n> mittelUnten=<%> mittelOben=<%> zellenUnter35Unten=<n>
```

**Steps**
- [ ] Test schreibt nur Bericht. Einzige harte Prüfung: jede Kraft-Vorlage und jede erzeugte Zelle liefert `totalDirectSets > 0`.
- [ ] Im PR-Text die Summenzeilen neben meine Vorab-Werte stellen (Vorlagen: 34 % / 55 %, 6 ohne Gesäß). Abweichungen erklären (meine Zählung nahm alle Übungen; `PlanMuscleVolume` filtert).
- [ ] Workflow anpassen, Commit.

### Task 3: Messbericht

**Files**
- Create: `docs/superpowers/specs/2026-12-11-schwerpunkt-messbericht.md`

**Inhalt:** Tabelle je Vorlage, Tabelle erzeugte Pläne nach Tagen und Ziel, Vergleich mit dem Überschlag aus Abschnitt 2, Liste der Vorlagen ohne direkte Gesäß-Sätze, Empfehlung zum Korridor S6.

**Befund ausdrücklich ausweisen:** Ist „Ausgewogen“ bei erzeugten Plänen tatsächlich oberkörperlastig? Das wird hier **nicht** geändert, nur gemeldet (eigene Owner-Entscheidung).

**Tor S1 (Owner):** Korridor S6 bestätigen oder ändern.

---

## Phase B — Eingabe durchreichen, ohne Wirkung (PR B)

Ziel: Der Schwerpunkt ist gespeichert und kommt überall an. **Kein Plan ändert sich.**

### Task 4: `TrainingFocus`

**Files**
- Create: `Sources/DeltiqCore/Programs/TrainingFocus.swift`
- Create: `Tests/DeltiqCoreTests/TrainingFocusTests.swift`

**Produces**
```swift
public enum TrainingFocus: String, Codable, Sendable, CaseIterable, Hashable {
    case balanced, lowerBody, upperBody

    // Einzige Stelle der Planung, die das Geschlecht liest (S1).
    public static func suggested(for sex: BodyFormulaProfile) -> TrainingFocus   // female -> lowerBody, male -> upperBody

    public var region: MuscleRegion? { get }          // balanced -> nil
    // Reihenfolge = Prioritaet. Leer bei balanced.
    public var focusMuscles: [MuscleGroup] { get }
    public var localizedNameKey: String { get }       // training.focus.<case>.label
    public var localizedBlurbKey: String { get }      // training.focus.<case>.blurb
}
```

`focusMuscles`:
- `lowerBody`: glutes, hamstrings, quads (+ abductors, adductors direkt danach, falls vorhanden)
- `upperBody`: shoulders, back, chest

**Steps**
- [ ] Rote Tests: `suggested`, `region`, `focusMuscles` liegen vollständig in `region`, `rawValue` stabil (`"balanced"`, `"lowerBody"`, `"upperBody"`).
- [ ] Quelltext-Scan-Test: `BodyFormulaProfile` kommt unter `Sources/DeltiqCore/Programs/` nur in `TrainingFocus.swift` vor (S1).
- [ ] Umsetzen, grün, Commit.

### Task 5: Speichern im Profil

**Files**
- Modify: `Sources/DeltiqData/UserBodyProfile.swift`
- Modify: `Sources/DeltiqData/Export/DataExportService.swift` (Spalte `training_focus`, additiv, hinter den jüngsten additiven Spalten)
- Modify: `Sources/DeltiqData/Export/DataImportService.swift` (`row.optionalString("training_focus")`)
- Test: `Tests/DeltiqDataTests/` (Muster der Tests zu `experienceTrackRaw`)

**Produces**
```swift
public var trainingFocusRaw: String?          // nil = nie gefragt
public var trainingFocus: TrainingFocus {      // nil oder unbekannter Wert -> .balanced
    get; set
}
```

**Steps**
- [ ] `grep -rn "experienceTrackRaw" Sources Tests` → **jede** Fundstelle ist eine Stelle, an der das neue Feld ebenfalls hin muss (Modell, Export, Import, Schema-/Migrationslisten, Testhilfen).
- [ ] Rote Tests: Standard `nil` → `.balanced`; Setzen und Lesen; unbekannter Rohwert → `.balanced`, Rohwert bleibt erhalten; Export → Import erhält den Wert; alter Export ohne Spalte → `nil`.
- [ ] Kein Backfill. Bestandsnutzer bleiben bei `nil` (S9).
- [ ] Umsetzen, grün, Commit.

### Task 6: Durchreichen

**Files**
- Modify: `Sources/DeltiqCore/Programs/OnboardingPlanRecommender.swift` (`OnboardingPlanRequest.trainingFocus: TrainingFocus = .balanced`; Weitergabe an `PlanGeneratorInput` bei Zeile ~150)
- Modify: `Sources/DeltiqCore/Programs/PlanGeneratorInput.swift` (`trainingFocus: TrainingFocus?`, Init-Parameter mit Standard `nil`)
- Modify: `Sources/DeltiqCore/Programs/ResolvedPlanSelection.swift` (`resolve(template:profile:context:focus: TrainingFocus = .balanced, rules:)`; Feld `focus` an `ResolvedPlanSelection`, Standard `.balanced`)
- Modify: `Sources/DeltiqData/PlanGeneratorInstantiator.swift` (Parameter `focus`, Standard `.balanced`, Weitergabe an `resolve`)
- Tests: `Tests/DeltiqCoreTests/TrainingFocusPassThroughTests.swift`

**Nicht anfassen:** `QuizAnswers` und `PlanMatchmaker`. Die Vorlagen-Rangfolge bleibt unverändert, der Messbericht aus PR 347 bleibt gültig. `SubstitutionContext` bleibt unverändert (er dient auch dem Gerätetausch gespeicherter Pläne in `TrainingLocationEquipmentEditorView`, dort gilt S9).

**Steps**
- [ ] Roter Test: `PlanGeneratorInput` ohne Schlüssel `trainingFocus` im JSON dekodiert zu `nil` (gespeicherte `generatorInputRaw` bleiben lesbar).
- [ ] Roter Test: `generate(input mit nil)` == `generate(input mit .balanced)` == `generate(input mit .lowerBody)` für alle Matrix-Zellen. (In Phase B hat der Schwerpunkt noch keine Wirkung. Der dritte Vergleich wird in Phase C entfernt.)
- [ ] Roter Test: `resolve(..., focus: .lowerBody)` liefert dieselben Tage wie ohne Schwerpunkt, trägt aber `focus == .lowerBody`.
- [ ] Umsetzen, grün, Commit.
- [ ] Bestehende Tests: nur Signatur-Anpassungen erlaubt. Kein erwarteter Wert darf sich ändern.

---

## Phase C — Generator (PR C)

**Start erst nach:** Tor S1, #349 Tranche 1 auf `dev`, Tor 1–4 entschieden.

### Task 7: Quote je Tag

**Files**
- Create: `Sources/DeltiqCore/Programs/FocusQuota.swift`
- Create: `Tests/DeltiqCoreTests/FocusQuotaTests.swift`

**Produces**
```swift
enum FocusQuota {
    // Anzahl der Uebungsplaetze eines Krafttages, die zuerst an Muskeln der Fokusregion gehen.
    static func focusSlots(exerciseCount n: Int, dayType: DayType, daysPerWeek: Int, focus: TrainingFocus) -> Int
}
```

**Startwerte** (Überschlag bei 6 Übungen; dürfen angepasst werden, um den Korridor S6 zu treffen — Endwerte im PR-Text dokumentieren):

| Tagestyp | Unterkörper und Po | Oberkörper |
|---|---|---|
| Ganzkörper (`.fullBody`) | ⌈0,5 · n⌉ | ⌈0,6 · n⌉ |
| Tag der Fokusregion (`.legs`, `.lower` bzw. `.push`, `.pull`, `.upper`) | ⌈0,83 · n⌉ | ⌈0,83 · n⌉ |
| Tag der Gegenregion | 2 bei n ≥ 5, sonst 1 | 3 bei 4 Tagen und n ≥ 6; sonst 2 bei n ≥ 5; sonst 1 |

`balanced` → immer 0 (Sonderfall, wird nie aufgerufen).

**Steps**
- [ ] Rote Tests für jede Tabellenzelle mit n = 3, 4, 5, 6, 7. Ergebnis nie größer als n, nie kleiner als 0.
- [ ] Umsetzen, grün, Commit.

### Task 8: Auswahl in zwei Durchgängen

**Files**
- Modify: `Sources/DeltiqCore/Programs/PlanGenerator.swift` (`generate`, `strengthCandidates`)
- Test: `Tests/DeltiqCoreTests/PlanGeneratorFocusTests.swift`

**Regel**

1. `focus == .balanced` oder `nil`: **der heutige Codepfad, Zeile für Zeile unverändert.** Keine Umformung „mit Quote 0“, sondern derselbe Zweig wie heute.
2. Sonst, pro Krafttag ohne Zeitformat, mit `q = focusSlots(...)` und `n = exerciseCount`:
   - **Fokus-Durchgang (q Plätze):** Besuchsfolge = `focus.focusMuscles`, danach die übrigen Muskeln der Fokusregion in heutiger Reihenfolge. Start rotiert mit `dayIndex`. Zyklisch besuchen, bis `q` Übungen gewählt sind oder nichts mehr passt.
   - **Rest-Durchgang (n − q Plätze):** heutige `dayMuscleOrder` mit heutigem Start. Muskeln der Fokusregion werden übersprungen, solange noch andere wählbar sind.
   - **Reihenfolge der Durchgänge:** Ganzkörpertag und Tag der Fokusregion: erst Fokus, dann Rest. **Tag der Gegenregion: erst Rest, dann Fokus**, damit `pickedMuscles.first` und damit Tagesname und Hauptmuskel unverändert bleiben.
   - **Auffangen:** Bleiben danach Plätze frei, heutige Reihenfolge ohne Einschränkung bis `n`.
3. Die Schleifen-Innenlogik bleibt gleich: Zeitbudget (`additionCost`, `budgetSeconds`), `exerciseScore`, `cnsLoadToday`, `weeklyNames`, `shuffle`.
4. Danach unverändert: `ensureWeeklyMuscleCoverage`, `ensureWeeklyPatternCoverage`, `capWeeklyVolume`, `sortForSession`.
5. Kettlebell-EMOM-Tag und Ausdauer-Selektionen: kein Schwerpunkt.

**Steps**
- [ ] Roter Test **Unverändert:** für alle Matrix-Zellen `generate(nil) == generate(.balanced)`. Bestehende Pin-Tests bleiben unangetastet grün.
- [ ] Roter Test **Bestimmt:** zweimal `generate(.lowerBody)` → gleiches Ergebnis (ohne `shuffle`).
- [ ] Roter Test **Monoton:** in jeder Zelle ist der Unterkörper-Anteil bei `.lowerBody` ≥ dem bei `.balanced`; entsprechend Oberkörper bei `.upperBody`.
- [ ] Roter Test **Nichts fällt weg (S4):** in jeder Zelle, in der `.balanced` alle `directlyRequiredMuscles` und `requiredPatterns` erfüllt, erfüllt sie auch der Schwerpunkt-Plan.
- [ ] Roter Test **Deckel (S5):** kein Muskel über `weeklyEffectiveSetCeiling(track:)`; keine Übung unter 2 Sätzen.
- [ ] Roter Test **Dosierung (S3):** Wiederholungen, Pause, Reserve je Übung stammen weiter aus `strengthVolume` (Vergleich mit `.balanced`-Plan derselben Zelle).
- [ ] Roter Test **Tagesname:** auf Tagen der Gegenregion bleibt `dayType` und der Tagesname gleich wie bei `.balanced`.
- [ ] Umsetzen, grün, Commit. Den Phase-B-Vergleich `generate(.balanced) == generate(.lowerBody)` entfernen.

### Task 9: Korridor prüfen und berichten

**Files**
- Modify: `Tests/DeltiqCoreTests/PlanFocusReportTests.swift`
- Modify: `docs/superpowers/specs/2026-12-11-schwerpunkt-messbericht.md` (Abschnitt „Nach Phase C“)

**Steps**
- [ ] Berichtszeilen je Zelle und Schwerpunkt:
  `SCHWERPUNKT-BERICHT fokus=<f> ziel=<g> tage=<n> ort=<e> spur=<t> unten=<%> oben=<%> gesaessEffektiv=<x> korridor=<ja|nein> grund=<deckel|ausstattung|tage|->`
- [ ] Harte Prüfung: Median über alle Zellen liegt im Korridor S6. Zellen außerhalb sind nur mit `grund` ≠ `-` erlaubt und stehen als feste Liste im Test. Jede neue Zelle außerhalb lässt den Test rot werden.
- [ ] Bestehende Qualitätstests (`PlanQualityTests`, `PlanEvidenceReportTests`) zusätzlich mit beiden Schwerpunkten laufen lassen: wo `.balanced` besteht, muss der Schwerpunkt-Plan bestehen.
- [ ] Sechs Beispielpläne in den Bericht (je Schwerpunkt: Einsteiger Gym 3 Tage, Erfahren Gym 4 Tage, Ohne Geräte 3 Tage), alle Tage mit Übungen.

**Tor S2 (Owner):** Beispielpläne ansehen, freigeben oder Quote ändern lassen.

---

## Phase D — Vorlagen-Varianten (PR D)

### Task 10: Datenmodell und Anwendung

**Files**
- Create: `Sources/DeltiqCore/Programs/TemplateFocusVariants.swift` (Daten + Typen)
- Create: `Sources/DeltiqCore/Programs/FocusVariantApplier.swift`
- Modify: `Sources/DeltiqCore/Programs/ResolvedPlanSelection.swift` (`resolve` wendet am Ende den Applier an; neues Feld `focusSwaps`)
- Tests: `Tests/DeltiqCoreTests/FocusVariantApplierTests.swift`

**Produces**
```swift
public struct FocusSwap: Sendable, Equatable {
    public let dayIndex: Int
    public let replaceAnyOf: [String]    // Basisname und dessen Geraete-Varianten-Namen
    public let candidates: [String]      // geprueft, in Wunschreihenfolge
}

public struct FocusSwapUsage: Sendable, Equatable {
    public let dayIndex: Int
    public let originalName: String
    public let usedName: String
}

public enum FocusOutcome: Sendable, Equatable {
    case notRequested                 // balanced
    case applied(count: Int)
    case exempt(reasonKey: String)    // Vorlage bewusst ohne Zuschnitt
    case nothingCompatible            // Liste da, aber kein Kandidat passte
}

public enum TemplateFocusVariants {
    public static let swaps: [String: [TrainingFocus: [FocusSwap]]]   // Schluessel: Vorlagen-ID
    public static let exempt: [String: String]                        // Vorlagen-ID -> Grund-Schluessel
}

public enum FocusVariantApplier {
    public static func apply(
        to selection: ResolvedPlanSelection, template: ProgramTemplate,
        focus: TrainingFocus, goal: TrainingGoal, track: ExperienceTrack?
    ) -> ResolvedPlanSelection
}
```

Neue Felder an `ResolvedPlanSelection` (mit Standardwerten, damit bestehende Aufrufer kompilieren): `focusSwaps: [FocusSwapUsage] = []`, `focusOutcome: FocusOutcome = .notRequested`.

**Regeln des Appliers**

1. `focus == .balanced` → Auswahl unverändert zurück.
2. `template.isSportSpecific` oder Vorlage in `exempt` → unverändert, `focusOutcome = .exempt`.
3. Tage mit `timeFormat != nil` oder ohne `hasPlainSets` werden nie angefasst.
4. Reihenfolge fest: Tauschliste von oben nach unten. Pro Tausch:
   - Ziel suchen: erste Übung des Tages, deren Name in `replaceAnyOf` steht. Nicht gefunden → Tausch überspringen.
   - Kandidat wählen: erster aus `candidates`, der im Katalog steht, nicht deaktiviert ist, am Tag noch nicht vorkommt und dessen `equipmentRequirement.evaluate(against:)` **mindestens so gut** ausfällt wie das der ersetzten Übung (`satisfied` > `unknown` > `unmet`).
   - Neue Vorgabe über `ExerciseAlternativeFinder.adjustedSpec(replacing:with:experience:)`; Reserve und Einheit der Vorlage bleiben.
   - **Schutzprüfung nach jedem Tausch:** `directlyRequiredMuscles` und `requiredPatterns` so gut erfüllt wie vorher **und** kein Muskel über dem Wochendeckel, der es vorher nicht war. Sonst Tausch verwerfen.
5. `equipmentStatus` darf sich durch den Applier nie verschlechtern (folgt aus Regel 4).
6. Die späteren Schritte `withBaselineSubstitution` und `withReturnerDosing` laufen wie heute auf dem Ergebnis.

**Steps**
- [ ] Rote Tests je Regel 1–5 mit kleinen Kunst-Vorlagen.
- [ ] Roter Test: zweimal anwenden → gleiches Ergebnis; Applier auf sein eigenes Ergebnis → keine weiteren Änderungen.
- [ ] Roter Test: Profil ohne passendes Gerät → Basisübung bleibt, `focusOutcome == .nothingCompatible`, keine neue Lücke.
- [ ] Umsetzen, grün, Commit.

### Task 11: Tauschlisten pflegen

**Files**
- Modify: `Sources/DeltiqCore/Programs/TemplateFocusVariants.swift`
- Test: `Tests/DeltiqCoreTests/TemplateFocusVariantsCatalogTests.swift`

**Reihenfolge:** zuerst die Vorlagen, die im Messbericht PR 347 irgendwo Platz 1 sind (`home_gym_hero`, `full_body`, `fat_loss_fullbody`, `full_body_1x`, `full_body_2x`, `bodyweight_1x`, `bodyweight_2x`, `home_gym_1x`, `home_gym_2x`, …; vollständige Liste aus `PlanExperienceReportTests.top1Templates()`). Danach die übrigen Kraft-Vorlagen.

**Was getauscht werden darf (S7)**
- Nur Übungen mit `planPattern == .isolation` oder die letzte Übung einer Gegenregion-Muskelgruppe am Tag.
- Nie die ersten zwei Übungen eines Tages.
- Nie die einzige direkte Übung eines Pflichtmuskels.
- `lowerBody`: bevorzugt Arm-Isolation und zweite Brust-/Schulter-Zubehörübung raus; Gesäß, Beinbeuger, Abduktoren/Adduktoren rein.
- `upperBody`: bevorzugt Waden- und zweite Bein-Zubehörübung raus; Schulter, Rücken, Brust rein.
- Kandidaten je Tausch: mindestens einer pro Ausstattungsklasse der Vorlage (Maschine/Kabel, freie Gewichte, Körpergewicht/Band), damit der Tausch auch zu Hause greift. Kandidaten aus Abschnitt 7.1 nutzen.

**Bewusst ohne Zuschnitt (`exempt`, mit Grund):** `powerlifting_5x5`, `powerlifting_3x5` (drei Hauptübungen pro Tag, kein Zubehör), alle Sport-Vorlagen, reine Zeitformat-Vorlagen. Jede weitere Ausnahme braucht einen Satz Begründung im PR.

**Steps**
- [ ] Roter Test **Vollständig:** jede Kraft-Vorlage steht entweder in `swaps` (mit beiden Schwerpunkten) oder in `exempt`.
- [ ] Roter Test **Gültig:** jeder Name in `replaceAnyOf` und `candidates` existiert in `ExerciseLibraryData.byName`; kein Kandidat ist deaktiviert; Kandidat liegt in der Fokusregion; `dayIndex` existiert.
- [ ] Roter Test **Kein toter Tausch:** im Standard-Gym-Profil greift jeder Tausch jeder Vorlage.
- [ ] Roter Test **Wirkung:** je Vorlage steigt der Anteil der Fokusregion gegenüber der Basis; Vorlagen mit ≥ 2 Tagen erreichen bei `lowerBody` mindestens 8 effektive Gesäß-Sätze oder stehen mit Grund in einer festen Ausnahmeliste im Test.
- [ ] Roter Test **Nichts fällt weg:** S4 und S5 für jede Vorlage × Schwerpunkt × Ausstattungsform der Matrix (`OnboardingPlanMatrixTests.extendedShapes`).
- [ ] Listen pflegen, grün, Commit je Vorlagen-Gruppe.

### Task 12: Bericht

- [ ] `SCHWERPUNKT-BERICHT variante id=<id> fokus=<f> form=<ausstattung> tausche=<n>/<m> unten=<%> oben=<%> gesaessEffektiv=<x>`
- [ ] Messbericht-Abschnitt „Nach Phase D“: Tabelle je Vorlage vorher/nachher, vollständige Tauschliste (Vorlage, Tag, alt → neu).

**Tor S3 (Owner):** Tauschliste freigeben.

---

## Phase E — Oberfläche und Texte (PR E)

Vor dem Bauen: Skill `apple-design` für die neue Frage und die Profilzeile. Skill `swiftui-pro` für die Änderungen an `OnboardingView`.

### Task 13: Onboarding-Frage

**Files**
- Modify: `Sources/DeltiqUI/OnboardingView.swift`
- Test: `Tests/DeltiqCoreTests/OnboardingFocusWiringTests.swift` (Quelltext-Scan)

**Verhalten**
- Neuer Block in `coachingStyleStep`, direkt **unter** der Zielauswahl, **vor** dem Ton. Kein neuer `Step`.
- Darstellung: Überschrift + Segment-Auswahl mit drei Optionen (`DeltiqSegmentedOption`, wie Geschlecht im Profil) + eine Zeile Beschreibung der gewählten Option + Hinweiszeile zur Vorauswahl.
- `@State private var trainingFocus: TrainingFocus` und `@State private var focusTouched = false`.
- Vorauswahl: solange `focusTouched == false`, gilt `TrainingFocus.suggested(for: profileSex)`. Ändert der Nutzer später das Geschlecht, folgt die Vorauswahl. Sobald er die Auswahl selbst antippt: `focusTouched = true`, danach nie mehr automatisch ändern.
- `planRequest` (Zeile ~1844) übergibt `trainingFocus`.
- Beide `PlanSelectionResolver.resolve`-Aufrufe (Zeilen ~1882, ~2499) übergeben `focus: trainingFocus`.
- `PlanBuilderView(initialInput: PlanGeneratorInput(...))` (Zeile ~376) übergibt `trainingFocus`.
- `finishOnboarding()` setzt `profile.trainingFocus = trainingFocus`.
- Wird das Onboarding übersprungen, bleibt `trainingFocusRaw == nil`.

**Steps**
- [ ] Rote Scan-Tests: `OnboardingView.swift` enthält `TrainingFocus.suggested(for: profileSex)`, übergibt `trainingFocus` an `OnboardingPlanRequest(`, an beide `resolve(`-Aufrufe und setzt `profile.trainingFocus`.
- [ ] Umsetzen, Typprüfung, Commit.

### Task 14: Profil

**Files**
- Modify: `Sources/DeltiqUI/Settings/ProfileEditorView.swift`

- Zeile „Schwerpunkt“ direkt unter dem Trainingsziel (Zeile ~465). Wert bei `nil`: „Ausgewogen“.
- Entwurfs-Struktur des Editors (ab Zeile ~523) um `trainingFocus` erweitern (lesen und zurückschreiben wie `trainingGoal`).
- **Kein** automatisches Setzen nach Geschlecht für Bestandsnutzer. Ändern des Geschlechts im Profil ändert den Schwerpunkt nicht.
- Ändern des Schwerpunkts ändert **keinen** gespeicherten Plan (S9). Er gilt für den nächsten neu erstellten Plan.

- [ ] Scan-Test, umsetzen, Commit.

### Task 15: „Plan bauen“ und Vorlagen-Auswahl

**Files**
- Modify: `Sources/DeltiqUI/Workout/PlanBuilderView.swift` (neuer Parameter `preseededFocus: TrainingFocus? = nil`; Auswahl am Ziel-Schritt; `currentInput` übergibt `trainingFocus`)
- Modify: `Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift` (beide `resolve`-Aufrufe mit `focus: profil.trainingFocus`; Weitergabe an den Instantiator)
- Modify: Aufrufer von `PlanGeneratorInstantiator` (Parameter `focus`)

- Standard im Builder: Schwerpunkt des Profils. Eine Änderung im Builder gilt nur für diesen Plan und schreibt nicht ins Profil.
- Prüfen und im PR beantworten: Gibt es einen Pfad, der einen **gespeicherten Vorlagen-Plan** erneut aus der Vorlage auflöst („Neu rechnen“)? Falls ja: welchen Schwerpunkt nimmt er? Kein neues Feld an `TrainingPlan` ohne Owner-Wort.

- [ ] Scan-Tests, umsetzen, Commit.

### Task 16: Erklärung

**Files**
- Modify: `Sources/DeltiqCore/Programs/DosingExplanation.swift`
- Test: `Tests/DeltiqCoreTests/DosingExplanationFocusTests.swift`

- Generator-Pfad (`keys(for input:days:)`): `input.trainingFocus` ist `lowerBody`/`upperBody` und es gibt Krafttage → Schlüssel `plan.dosing.focus.<case>` anhängen.
- Vorlagen-Pfad: `focusOutcome == .applied` → `plan.dosing.focus.<case>`. `.exempt` oder `.nothingCompatible` bei gewähltem Schwerpunkt → `plan.dosing.focus.unavailable`. `.notRequested` → nichts.
- Die drei Anzeigestellen (`OnboardingView:1612`, `ProgramTemplatePickerView:637`, `PlanBuilderView:1501`) zeigen neue Schlüssel ohne weiteren Code, wenn sie die Liste aus `DosingExplanation` nutzen. Prüfen.
- **Lücke prüfen:** `OnboardingView:1612` bedient nur den **erzeugten** Plan. Zeigt das Onboarding bei einer **Vorlagen**-Empfehlung heute eine Erklärung? Falls nein: die Schwerpunkt-Zeile dort an derselben Stelle wie beim erzeugten Plan anzeigen (S8). Im PR nennen.

- [ ] Rote Tests je Fall, umsetzen, Commit.

### Task 17: Texte

**Files**
- Create: `.scripts/schwerpunkt_keys.py` (idempotent)
- Modify: `Sources/DeltiqUI/Resources/Localizable.xcstrings` (nur über das Skript)

| Schlüssel | DE | EN | TR |
|---|---|---|---|
| `training.focus.title` | Schwerpunkt | Focus | Odak |
| `onboarding.focus.title` | Wo soll dein Plan den Schwerpunkt setzen? | Where should your plan put its focus? | Planın nereye ağırlık versin? |
| `onboarding.focus.preselected` | Vorauswahl nach deinen Angaben. Du kannst sie jederzeit ändern. | Preselected from your details. You can change it anytime. | Bilgilerine göre önceden seçildi. İstediğin zaman değiştirebilirsin. |
| `training.focus.balanced.label` | Ausgewogen | Balanced | Dengeli |
| `training.focus.lowerBody.label` | Unterkörper und Po | Lower body and glutes | Alt vücut ve kalça |
| `training.focus.upperBody.label` | Oberkörper | Upper body | Üst vücut |
| `training.focus.balanced.blurb` | Alle Muskelgruppen gleich gewichtet. | All muscle groups weighted equally. | Tüm kas grupları eşit ağırlıkta. |
| `training.focus.lowerBody.blurb` | Mehr Übungen für Beine und Gesäß. Der Oberkörper bleibt im Plan. | More exercises for legs and glutes. Upper body stays in the plan. | Bacak ve kalça için daha fazla egzersiz. Üst vücut planda kalır. |
| `training.focus.upperBody.blurb` | Mehr Übungen für Schultern, Rücken und Brust. Die Beine bleiben im Plan. | More exercises for shoulders, back and chest. Legs stay in the plan. | Omuz, sırt ve göğüs için daha fazla egzersiz. Bacaklar planda kalır. |
| `plan.dosing.focus.lowerBody` | Schwerpunkt Unterkörper und Po: mehr Übungen für Beine und Gesäß. Alle anderen Muskelgruppen bleiben im Plan. | Focus on lower body and glutes: more exercises for legs and glutes. All other muscle groups stay in the plan. | Odak alt vücut ve kalça: bacak ve kalça için daha fazla egzersiz. Diğer kas grupları planda kalır. |
| `plan.dosing.focus.upperBody` | Schwerpunkt Oberkörper: mehr Übungen für Schultern, Rücken und Brust. Alle anderen Muskelgruppen bleiben im Plan. | Focus on upper body: more exercises for shoulders, back and chest. All other muscle groups stay in the plan. | Odak üst vücut: omuz, sırt ve göğüs için daha fazla egzersiz. Diğer kas grupları planda kalır. |
| `plan.dosing.focus.unavailable` | Für diesen Plan gibt es keinen Schwerpunkt-Zuschnitt. Er bleibt ausgewogen. | This plan has no focus variant. It stays balanced. | Bu plan için odak seçeneği yok. Plan dengeli kalır. |

**Verboten in allen Texten:** „Frauenplan“, „Männerplan“, „Straffen“, „Problemzonen“, „Bikinifigur“ und Ähnliches.

- [ ] Skript schreiben, laufen lassen, `dead_catalog_v3.py` (UNUSED: 0), `generate_translations_md.py`, Commit.

**Tor S4 (Owner):** Gerätetest. Onboarding als weiblich und als männlich durchspielen, Schwerpunkt umstellen, Plan ansehen.

---

## Phase F — Ziel „Abnehmen“ prüfen (PR F, nur Bericht und Vorschlag)

**Keine Verhaltensänderung in dieser Phase.**

- [ ] Bericht für alle `.weightLoss`-Zellen: Anzahl Kraft- und Ausdauertage, Wiederholungen, Pause, Reserve, Regionen-Anteil.
- [ ] Prüfen, ob `plan.dosing.weightLoss` auf Ernährung/Kalorienziel hinweist. Falls nicht: Textvorschlag DE/EN/TR im Bericht (nicht einbauen).
- [ ] Zwei Fragen an den Owner im Bericht ausformulieren, mit Messwerten:
  1. Soll „Abnehmen“ ab 3 Trainingstagen einen Ausdauer-Baustein bekommen? (Heute: nur Krafttage.)
  2. Soll die Reserve bei „Abnehmen“ bei 3 bleiben? (Für Muskelerhalt im Defizit ist ausreichende Belastung wichtig.)

**Tor S5 (Owner):** je Frage Ja oder Nein. Umsetzung dann als eigener Plan.

---

## 7. Neue Übungen aus #349

### 7.1 Kandidaten für die Schwerpunkte

Namen im Katalog legt #349 fest. Hier Datensatz-ID und Datensatz-Name. Spalte „Gerät“ = Angabe des Datensatzes; die echte Anforderung (`equipmentRequirement`, z. B. Bank, Fußschlaufe, Klimmzugstange) legt #349 fest.

**Unterkörper und Po**

| ID | Datensatz-Name | Gerät (Datensatz) |
|---|---|---|
| 3562 | barbell glute bridge two legs on bench (Hip-Thrust-Variante) | Langhantel |
| 1409 | barbell glute bridge | Langhantel |
| 0597 | lever seated hip abduction | Maschine |
| 0598 | lever seated hip adduction | Maschine |
| 2286 | lever hip extension v. 2 | Maschine |
| 0593 | lever reverse hyperextension | Maschine |
| 0582 | lever kneeling leg curl | Maschine |
| 1425 | sled 45 degrees one leg press | Schlittenmaschine |
| 0228 | cable standing hip extension | Kabelzug |
| 0168 | cable hip adduction | Kabelzug |
| 0114 | barbell step-up | Langhantel |
| 0413 | dumbbell squat | Kurzhantel |
| 3236 | resistance band hip thrusts on knees | Band |
| 0980 | band bent-over hip extension | Band |
| 3006 | resistance band seated hip abduction | Band |
| 0628 | monster walk | Körpergewicht |
| 3561 | glute bridge march | Körpergewicht |
| 3769 | curtsey squat | Körpergewicht |
| 0710 | side hip abduction | Körpergewicht |
| 3667 | side lying hip adduction | Körpergewicht |

**Oberkörper**

| ID | Datensatz-Name | Gerät (Datensatz) |
|---|---|---|
| 0584 | lever lateral raise | Maschine |
| 1350 | lever seated row | Maschine |
| 0581 | lever high row | Maschine |
| 2285 | lever pullover | Maschine |
| 1299 | lever incline chest press | Maschine |
| 0203 | cable rear delt row (with rope) | Kabelzug |
| 0171 | cable incline fly | Kabelzug |
| 3563 | cable one arm pulldown | Kabelzug |
| 0361 | dumbbell one arm shoulder press | Kurzhantel |
| 3541 | dumbbell incline y-raise | Kurzhantel |
| 0301 | dumbbell decline bench press | Kurzhantel |
| 0993 | band reverse fly | Band |
| 0970 | band assisted pull-up | Band |
| 0651 | pull up (neutral grip) | Körpergewicht |
| 3294 | archer push up | Körpergewicht |

### 7.2 Damit neue Übungen wirklich gewählt werden

Neue Einträge mit Standard-Faktoren von `ExerciseTemplateSpec.init` (`systemicFatigue 0.35`, `localMuscleDamage 0.35`, `cns 0.25`, `axial 0.20`, `technicalComplexity 0.30`, `difficulty .intermediate`) verlieren im Generator fast immer gegen kalibrierte Einträge. Ohne gebundenes GIF kommt ein Abzug von 0,08 dazu.

**Files**
- Create: `Tests/DeltiqCoreTests/NewCatalogReachabilityTests.swift`

- [ ] Statische Liste der neuen Katalognamen im Test (`Issue349Catalog.names`, aus dem #349-PR übernommen).
- [ ] Harter Test: kein neuer Eintrag hat **alle** Faktoren auf Standardwert.
- [ ] Harter Test: jeder neue Eintrag hat das erwartete `planPattern` (Tabelle im Test). Grund: `PlanMovementPattern.classify` arbeitet über den Namen; „hip abduction“, „hip thrust“, „glute bridge“ dürfen nicht falsch einsortiert werden.
- [ ] Harter Test: jeder Kandidat aus 7.1 kommt in mindestens einer Tauschliste **oder** in mindestens einem erzeugten Schwerpunkt-Plan der Matrix vor.
- [ ] Bericht je neuem Eintrag:
  `SCHWERPUNKT-BERICHT neu name=<n> gif=<ja|nein> erzeugtAusgewogen=<n> erzeugtFokus=<n> tauschlisten=<n> alternativen=<ja|nein>`
- [ ] Einträge mit überall 0 im Messbericht als „nur von Hand wählbar“ auflisten. Das ist erlaubt, muss aber sichtbar sein.

Ohne GIF-Freigabe gilt: Übungen kommen ohne GIF. Der Generator wählt sie seltener. Die Tauschlisten der Vorlagen nutzen sie trotzdem.

### 7.3 Korrekturen an der Liste (aus deiner Prüfung, von mir gegengeprüft)

| ID | Befund | Vorgehen |
|---|---|---|
| 0222 cable side bend | `0222.gif` liegt schon im Bündel, ungebunden. | Nur Eintrag + Bindung. Keine neue Binärdatei. |
| 0635 oblique crunches floor | Doppelt zu „Cross-Body Crunch“ (DE „Crunch schräg“, ohne GIF). | Nicht aufnehmen. Stattdessen Datensatz-ID `0262` an die bestehende Übung binden. |
| 0594 lever seated calf raise | Wahrscheinlich doppelt zu „Seated Calf Press“ (gebunden an 2335). Datensatz-Anleitungen von 0594 und 2335 wirken vertauscht. | GIF ansehen. Ohne klaren Unterschied: nicht aufnehmen. |
| 0841, 0834, 1755, 0832 (mit Zusatzgewicht) | Eigene Einträge sind im Katalog üblich (`Weighted Plank`, `Weighted Russian Twist`). | Als eigene Einträge aufnehmen. |
| 3643 weighted cossack squats | Kein Gegenstück in der App. | Aufnehmen. |

Ergebnis: 104 neue Übungen plus eine Bindungs-Korrektur.

---

## 8. Review Focus

1. **S2:** Ist der `.balanced`-Pfad wirklich derselbe Code wie vorher? Diff in `strengthCandidates` Zeile für Zeile lesen.
2. **S1:** Kein Zugriff auf `BodyFormulaProfile` in der Planung außer `suggested(for:)`.
3. **Bestand:** Kein gespeicherter Plan, kein bestehendes Profil ändert sich durch ein App-Update.
4. **Tauschlisten:** Jeder Tausch fachlich sinnvoll? Keine Hauptübung getroffen? Auch zu Hause ein Kandidat?
5. **Deckel:** Wiedereinsteiger (Deckel 12) bekommen keine Übung unter 2 Sätzen und keinen Muskel über dem Deckel.
6. **Texte:** Keine Körperbild-Versprechen. DE/EN/TR vollständig.
7. **Tagesnamen** auf Split-Tagen unverändert.

## 9. Selbst-Review vor jeder Statusmeldung

- [ ] Jeder Schritt hatte zuerst einen roten Test.
- [ ] Kein bestehender Erwartungswert wurde geändert. Falls doch: einzeln im PR begründet.
- [ ] `grep -rn "BodyFormulaProfile" Sources/DeltiqCore/Programs` zeigt nur `TrainingFocus.swift`.
- [ ] `grep -rn "PlanSelectionResolver.resolve(" Sources` — jeder Aufrufer bewusst mit oder ohne `focus`.
- [ ] `grep -rn "PlanGeneratorInput(" Sources` — jeder Aufrufer geprüft.
- [ ] Berichtszeilen stehen im CI-Log (nicht nur lokal).
- [ ] PR ist Draft. Nichts gemergt. Kein TestFlight.
- [ ] Offene Punkte als Ja/Nein-Frage formuliert.

## 10. Abnahme gesamt

- Weiblich, Ziel Muskelaufbau, Gym, 3 Tage: Vorauswahl „Unterkörper und Po“. Plan liegt im Korridor S6. Mindestens eine Übung aus 7.1 im Plan.
- Männlich, gleiche Eingaben: Vorauswahl „Oberkörper“. Plan liegt im Korridor.
- Beide stellen auf „Ausgewogen“: identischer Plan wie vor diesem Vorhaben (Stand nach #349).
- Weiblich und männlich mit **gleichem** Schwerpunkt: identischer Plan.
- Bestandsnutzer nach Update: nichts ändert sich. Profil zeigt „Ausgewogen“.
- Erklärung nennt den Schwerpunkt oder sagt, dass es keinen Zuschnitt gibt.
- Alle Tore S1–S4 vom Owner bestätigt.

## 11. Nicht-Ziele

- Keine eigenen Sätze, Wiederholungen oder Pausen nach Geschlecht.
- Kein zyklusbasiertes Training.
- Keine neuen Vorlagen, keine „Frauen-“ oder „Männerpläne“.
- Keine Änderung der Vorlagen-Rangfolge (`PlanMatchmaker`).
- Keine Änderung gespeicherter Pläne, kein Backfill.
- Keine Korrektur von „Ausgewogen“ im Generator (nur Befund in Phase A).
- Keine Änderung am Ziel „Abnehmen“ (nur Bericht in Phase F).
- Keine KI.
- Keine neuen GIF-Binärdateien ohne Rechte-Freigabe.

## 12. Offene Owner-Entscheidungen

| Tor | Frage | Wann |
|---|---|---|
| vorab | GIF-Rechte für #349 | blockiert #349 |
| vorab | Adduktoren/Abduktoren als eigene Muskelgruppe | blockiert #349 und `focusMuscles` |
| S1 | Korridor S6 so richtig? | nach Phase A |
| S2 | Beispielpläne des Generators ok? | nach Phase C |
| S3 | Tauschliste der Vorlagen ok? | nach Phase D |
| S4 | Frage und Texte im Gerätetest ok? | nach Phase E |
| S5 | „Abnehmen“: Ausdauer-Baustein, Reserve | nach Phase F |
