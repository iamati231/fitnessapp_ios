# Plan-Erstellung aus fünf Eingaben — Umsetzungsplan (Phase 1 und 2)

> **Für Agent-Worker:** REQUIRED SUB-SKILL: `superpowers:subagent-driven-development` (empfohlen) oder `superpowers:executing-plans`, Aufgabe für Aufgabe. Schritte mit Checkboxen (`- [ ]`).

**Ziel:** Phase 1 (Messbericht: wo bekommen Einsteiger und Erfahrene denselben Plan?) und Phase 2 (der „+“-Builder startet mit der gespeicherten Erfahrung) aus dem freigegebenen Entwurf bauen. Phase 3–5 bekommen nach ihren Toren eigene Pläne, Phase 6 einen eigenen Entwurf.

**Architektur:** Phase 1 ist ein neuer Core-Test `PlanExperienceReportTests`. Er nutzt die Bausteine aus `OnboardingPlanMatrixTests` und druckt in 378 Läufen (126 Zellen × 3 Tracks) Pfad, Niveau-Passung nach Übungsinhalt, Was-wäre-wenn-Varianten, Start-Check-Tausch und erzeugte Pläne; die Kernzahlen werden festgehalten. Kein Produktcode. Phase 2 ist ein zusätzliches Argument im `PlanBuilderView`-Aufruf von `PlansListView` plus angepasste Quelltext-Tests.

**Tech Stack:** Swift 6, XCTest (`DeltiqCoreTests`), SwiftUI (`DeltiqUI`), GitHub Actions `apple-ci-comparison.yml` (läuft auf `pull_request`) als Orakel.

**Spec:** `docs/superpowers/specs/2026-12-11-plan-erstellung-fuenf-eingaben-design.md`

**PRs:** A = Aufgaben 1–5, Branch `feat/plan-erfahrung-messbericht`, im Worktree `wt_design` per `git switch -c` aus `docs/plan-erstellung-fuenf-eingaben` geschnitten (trägt Entwurf und diesen Plan mit). B = Aufgabe 6, Branch `fix/builder-erfahrung-vorbelegung` in einem neuen Worktree von `origin/dev`. Unabhängig voneinander.

**Prüfen ohne Xcode:** Lokal wird nur kompiliert: `swift build --target DeltiqCoreTests` (30–90 s; „complete“ unter 5 s direkt nach einem Lauf ist Cache, kein Beweis). Tests laufen nur in der CI. „Test schlägt fehl“ heißt in den Aufgaben 1–4 deshalb Kompilierfehler wegen fehlender Helfer; „grün“ gilt erst nach dem CI-Lauf in Aufgabe 5. `DeltiqUI` ist unter Windows nicht kompilierbar, Aufgabe 6 prüft per `grep` und CI. Der erste Build in einem neuen Worktree löst Abhängigkeiten auf; scheitert er am bekannten Windows-Berechtigungsfehler (ZIPFoundation), ist die CI das Orakel, nichts umgehen.

## Global Constraints

- Zielplattform iOS 17; `DeltiqCore` ohne KI-Abhängigkeit.
- GitHub Actions ist das Prüf-Orakel (macbox ohne Guthaben). `Tests/DeltiqUITests` laufen dort nicht, die Tests unter `Tests/DeltiqCoreTests` (auch Quelltext-Scans) schon.
- Phase 1 und 2 ändern keine Empfehlungs- oder Dosisregel. Regeländerungen nur mit Go des Owners an den Toren 1–4 des Entwurfs.
- Kein TestFlight-Upload (löst nur der Owner aus). Mergen nur auf ausdrückliches Wort des Owners; PRs als Draft öffnen.
- Keine frisch gebaute `.exe` ausführen (IT-Sicherheitsregel, nicht umgehen).
- Commit-Trailer `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`; PR-Beschreibung endet mit `🤖 Generated with [Claude Code](https://claude.com/claude-code)`. Commit- und PR-Titel ASCII-sicher, `git commit -F <Datei>`, `gh pr create --body-file <Datei>`, Push als `git push origin HEAD:refs/heads/<branch>`.
- CI nie pollen: ein `gh run watch <id>` im Hintergrund, Log mit `gh run view <id> --log | grep <Muster>` lesen.
- Code-Kommentare ohne Umlaute (ue/oe/ae), Bezeichner englisch; Doku, PR- und Berichtstexte deutsch.

## Review Focus

Fälle, die der Entwurf nahelegt, die aber leicht durchrutschen. Der jeweilige Test steht in der genannten Aufgabe.

1. Ältere Profile ohne gespeicherten Track öffnen „+“: der Builder bleibt bei „Mittel“, nichts bricht (Aufgabe 6: der Quelltext-Test pinnt die Optional-Kette `experienceTrack?.asExperienceLevel.asDifficultyLevel`).
2. Zellen ohne Plan (`conflict:*`, z. B. Ausdauer mit zu wenigen Tagen): der Bericht druckt sie als Pfad, statt abzustürzen oder sie zu überspringen (Aufgabe 1: der Selbsttest läuft über alle 378 Läufe).
3. Vorlagen mit Übungsnamen, die die Bibliothek nicht kennt, und leere Tageslisten: Anteile zählen „unbekannt“ getrennt, Summe 1, kein NaN (Aufgabe 2).
4. Tausch-Anteil bei gleichnamigen Paaren (Zeitformat-Tage) und entfernten Übungen: Multimenge je Tag, nicht Menge (Aufgabe 4).
5. Jede Was-wäre-wenn-Variante ändert nur, was sie sagt: V1 nur das Tag von `full_body_2x`, V2 nur Einsteiger/Wiedereinsteiger, V3 nur Erfahrene (Aufgabe 3).

## Dateien

- Create: `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`: Messbericht-Test (Aufgaben 1–4).
- Create: `docs/superpowers/specs/<Datum>-plan-erstellung-messbericht.md`: Bericht mit Empfehlung je Tor (Aufgabe 5).
- Modify: `Sources/DeltiqUI/Workout/PlansListView.swift` (Aufruf von `PlanBuilderView`, derzeit Zeile 161) und `Tests/DeltiqCoreTests/PlanBuilderStartCheckWiringTests.swift` (Aufgabe 6).

## Aufgabe 1: Gerüst des Messberichts (Zellen, Pfad, Selbsttest)

**Files:** Create `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`.

**Interfaces:**
- Consumes (alle `internal static` in `OnboardingPlanMatrixTests`): `baseShape(for: EnvironmentType) -> Shape`, `scenario(_ goal:, _ level: ExperienceLevel, days: Int, shape: Shape, track: ExperienceTrack?) -> Scenario`, `context(_ s: Scenario) -> EquipmentPlanningContext`, `request(_ s: Scenario, _ context: EquipmentPlanningContext) -> OnboardingPlanRequest`, `recommended(_ s: Scenario) -> Outcome` mit `Outcome.path: String`, `Outcome.days: [DaySpec]`, `Outcome.kind`.
- Produces:
```swift
typealias Matrix = OnboardingPlanMatrixTests
struct Cell { let shape: Matrix.Shape; let days: Int; let goal: TrainingGoal; var key: String }  // "\(goal.rawValue)/\(shape.name)/\(days)d"
enum Variant: String, CaseIterable { case current }   // Aufgabe 3 ergänzt v1, v2, v3
static func cells() -> [Cell]                                                      // 126: Tage 1...7 × TrainingGoal.allCases × EnvironmentType.allCases
static func scenario(_ cell: Cell, _ track: ExperienceTrack) -> Matrix.Scenario    // Stufe = track.asExperienceLevel
static func request(_ cell: Cell, _ track: ExperienceTrack) -> OnboardingPlanRequest
static func path(_ cell: Cell, _ track: ExperienceTrack, _ variant: Variant) -> String
static let tag = "ERFAHRUNG-BERICHT"   // Präfix jeder Berichtszeile
```
Pfad-Beschriftungen wie in `OnboardingPlanMatrixTests`: `template:<id>`, `generated`, `conflict:tooFewDays`, `conflict:noExercises`.

- [ ] **Schritt 1: Test schreiben.** `testHarnessPathEqualsProductionRecommendationInEveryRun`: `XCTAssertEqual(Self.cells().count, 126)`; für jede Zelle und jeden `ExperienceTrack.allCases`: `XCTAssertEqual(Self.path(cell, track, .current), Matrix.recommended(Self.scenario(cell, track)).path, "\(cell.key)/\(track.rawValue)")`.
- [ ] **Schritt 2:** `swift build --target DeltiqCoreTests`. Erwartet: Fehler, `cells`/`path` fehlen.
- [ ] **Schritt 3: Helfer implementieren.** `path` bildet `OnboardingPlanRecommender.recommend` nach: erster Treffer von `PlanMatchmaker.rankPlansDetailed(for: request.quizAnswers, templates: <Liste der Variante>, experienceTrack: request.track).templates` → `template:<id>`; sonst `OnboardingPlanRecommender.generate(request)` → `.generated` = `generated`, `.conflict(.tooFewDays(_))` = `conflict:tooFewDays`, `.conflict(.noExercises)` = `conflict:noExercises`, `.template` unmöglich (`XCTFail`). Für `.current` ist die Liste `ProgramTemplates.all`.
- [ ] **Schritt 4:** `swift build --target DeltiqCoreTests`. Erwartet: Erfolg.
- [ ] **Schritt 5: Commit** `test(planung): Messbericht-Geruest (Zellen, Pfad, Selbsttest)`.

## Aufgabe 2: Gleiche Vorlage, Niveau-Passung nach Inhalt, erzeugte Pläne (Kennzahlen 1–3 und 6)

**Files:** Modify `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`.

**Interfaces:**
- Consumes: Aufgabe 1 (`cells`, `path`, `scenario`, `tag`).
- Produces:
```swift
struct ContentShares { var beginner = 0.0; var intermediate = 0.0; var advanced = 0.0; var unknown = 0.0 }
static func contentShares(_ days: [DaySpec]) -> ContentShares        // Anteile an allen Übungen; alles 0 bei leerer Eingabe
static let aboveBeginnerThreshold = 0.5   // Einsteiger-Zelle auffällig ab diesem Anteil Übungen über Einsteiger-Niveau
static let beginnerContentThreshold = 0.8 // Erfahren-Zelle auffällig ab diesem Anteil reiner Einsteiger-Übungen
static func top1Templates() -> [String: [ExperienceTrack: Int]]       // Vorlagen-ID → Anzahl Zellen als Top-1 je Track (.current)
```
Das Niveau einer Übung ist `ExerciseLibraryData.byName[name]?.difficultyLevel`; fehlt der Name, zählt sie als `unknown`.

- [ ] **Schritt 1: Test** `testContentSharesCountUnknownNamesSeparatelyAndSumToOne`: Tag aus zwei Einsteiger-Übungen und einer Fortgeschrittenen-Übung (Namen per `ExerciseLibraryData.all.first { $0.difficultyLevel == … }`) plus „Unbekannte Uebung“ → beginner 0.5, advanced 0.25, unknown 0.25, intermediate 0 (Genauigkeit 1e-9); leere Eingabe → alle Anteile 0 (kein NaN).
- [ ] **Schritt 2:** `swift build --target DeltiqCoreTests`. Erwartet: Fehler, `contentShares` fehlt.
- [ ] **Schritt 3: Helfer implementieren** (`contentShares`, `top1Templates`).
- [ ] **Schritt 4: Berichtstests** (drucken, kein Pin; Pins in Aufgabe 5). Zeilenformate, alle mit Präfix `ERFAHRUNG-BERICHT`:
  - `testReportSameTemplateForBeginnersAndExperienced`: je Zelle mit `path(starter) == path(experienced)` und Präfix `template:` die Zeile `gleiche-vorlage <cell.key> <id>`; vorweg `gleiche-vorlage anzahl=<n>`.
  - `testReportTemplateContentLevelAndTop1Counts`: je Top-1-Vorlage `vorlage <id> tags=<Stufen mit "/"> inhalt=B<p>%/I<p>%/A<p>%/?<p>% top1=starter:<n>,returner:<n>,erfahren:<n>` (Inhalt aus `contentShares(template.days)`); danach je Zelle `starter-ueberinhalt <cell.key> <id> <p>%` (Einsteiger-Zelle, Anteil Übungen über Einsteiger-Niveau ≥ `aboveBeginnerThreshold`) und `erfahren-einsteigerinhalt <cell.key> <id> <p>%` (Erfahren-Zelle, Einsteiger-Anteil ≥ `beginnerContentThreshold`).
  - `testReportGeneratedPlansByExperience`: je Ort und Track über alle Zellen mit `Matrix.recommended(...).kind == .generated` eine Zeile `erzeugt <shape.name> <track> zellen=<n> maschineKabel=<p>% kurzhantel=<p>% langhantel=<p>% koerpergewicht=<p>% uebrige=<p>% saetzeProUebung=<x.xx> wdhMin=<x.x>` (Mittel von `ExerciseSpec.sets` und `.repsMin`; Geräteart aus `ExerciseLibraryData.byName[name]?.equipment`: `.machine`/`.cable` = maschineKabel, `.dumbbell` = kurzhantel, `.barbell` = langhantel, `.bodyweight` = koerpergewicht, alles andere und unbekannte Namen = uebrige).
- [ ] **Schritt 5:** `swift build --target DeltiqCoreTests`. Erwartet: Erfolg. **Commit** `test(planung): Messbericht Kennzahlen Vorlage, Niveau-Passung, erzeugte Plaene`.

## Aufgabe 3: Was-wäre-wenn-Varianten (Kennzahl 4)

**Files:** Modify `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`.

**Interfaces:**
- Consumes: Aufgabe 1 und 2 (`path`, `request`, `contentShares`, `beginnerContentThreshold`).
- Produces: `Variant` um drei Fälle erweitert, jeweils gegen `.current` verglichen:
  - `v1`: `full_body_2x` trägt nur `[.intermediate, .advanced]`.
  - `v2`: wie `v1`, dazu für Track `starter`/`returner` nur Vorlagen mit `targetEnvironment == request.environment` (Entwurf: „nur Vorlagen des eigenen Ortes“).
  - `v3`: Liste wie `.current`, aber für Track `.experienced` ohne Vorlagen mit `contentShares($0.days).beginner >= beginnerContentThreshold`.
```swift
static func templates(for variant: Variant, request: OnboardingPlanRequest) -> [ProgramTemplate]
static func generatedVerdict(_ cell: Cell, _ track: ExperienceTrack) -> (verdict: PlanQualityReport.Verdict, firstDay: String)
private extension ProgramTemplate { func withTargetExperience(_ levels: [ExperienceLevel]) -> ProgramTemplate }  // ruft die öffentliche Memberwise-init mit allen Feldern inkl. `slots` auf
```
`generatedVerdict` ruft `OnboardingPlanRecommender.generate(request)` und bewertet ein `.generated(g)` mit `PlanQualityAnalyzer.analyze(g.result, input: g.input).verdict`; `firstDay` sind die Übungsnamen von `g.result.days.first?.spec`, mit `;` getrennt.

- [ ] **Schritt 1: Tests.**
  - `testV1ChangesOnlyTheExperienceTagOfFullBody2x`: `templates(for: .v1, …).filter { !ProgramTemplates.all.contains($0) }.map(\.id) == ["full_body_2x"]`, dessen `targetExperience == [.intermediate, .advanced]`.
  - `testV2OnlyChangesBeginnersAndReturners`: für Track `.experienced` ist `path(.v2) == path(.v1)` in jeder Zelle.
  - `testV3OnlyChangesExperiencedRuns`: für Tracks ≠ `.experienced` ist `path(.v3) == path(.current)`.
- [ ] **Schritt 2:** `swift build --target DeltiqCoreTests`. Erwartet: Fehler, `v1`/`templates(for:)` fehlen.
- [ ] **Schritt 3: Implementieren** (`withTargetExperience`, `templates(for:request:)`, `path` für alle Varianten, `generatedVerdict`).
- [ ] **Schritt 4: Berichtstest** `testReportWhatIfVariants`: je Variante `wennDann <v1|v2|v3> aenderungen=<n>`; je geänderten Lauf `wennDann <variante> <cell.key> <track> <alt> -> <neu>` und, wenn `<neu> == generated`, angehängt ` urteil=<pass|conflict|fail> tag1=<firstDay>`.
- [ ] **Schritt 5:** `swift build --target DeltiqCoreTests`. Erwartet: Erfolg. **Commit** `test(planung): Messbericht Was-waere-wenn-Varianten V1 bis V3`.

## Aufgabe 4: Start-Check-Tausch und Auslöser für Phase 4 (Kennzahl 5)

**Files:** Modify `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`.

**Interfaces:**
- Consumes: Aufgabe 2 (`top1Templates`), `Matrix.bandVariants` (Namen `conservative`, `veryLow`, `high`, `mixed`).
- Produces:
```swift
static func swappedCount(before: [DaySpec], after: [DaySpec]) -> Int            // je Tag (gleicher Index): Übungen aus `before`, die in `after` keine 1:1-Entsprechung nach Namen haben (Multimenge)
static func swapShare(_ template: ProgramTemplate, bands: BaselineBands) -> Double   // Anteil getauschter Übungen an allen; 0 bei leerer Vorlage
static let phase4Threshold = 1.0 / 3.0
```
`swapShare` löst die Vorlage wie `Matrix.resolvedOutcome` auf: Szenario `s = Matrix.scenario(goal, .beginner, days: template.daysPerWeek, shape: Matrix.baseShape(for: template.targetEnvironment))` mit `goal = template.targetGoals.first ?? .functional`, dann `PlanSelectionResolver.resolve(template:profile: Matrix.context(s).effectiveProfile, context: SubstitutionContext(goal: s.goal, experienceTrack: s.track))` und `.withBaselineSubstitution(bands:)`; verglichen werden `days` vor und nach dem Tausch.

- [ ] **Schritt 1: Tests.**
  - `testSwappedCountComparesPerDayAsMultiset`: Tage mit beliebigen Namen: `[A,A]` → `[A]` ergibt 1; `[A,B]` → `[A,C]` ergibt 1; `[A,B]` → `[B,A]` ergibt 0; `[A]` → `[A]` ergibt 0.
  - `testSwapShareIsMonotoneInTheBands`: für jede nicht sportspezifische Vorlage in `ProgramTemplates.all`: `0 <= swapShare(high) <= swapShare(conservative) <= swapShare(veryLow) <= 1`.
- [ ] **Schritt 2:** `swift build --target DeltiqCoreTests`. Erwartet: Fehler, `swappedCount`/`swapShare` fehlen.
- [ ] **Schritt 3: Implementieren.**
- [ ] **Schritt 4: Berichtstest** `testReportBaselineSwapsAndPhase4Trigger`: je Top-1-Vorlage `tausch <id> conservative=<p>% veryLow=<p>% high=<p>% mixed=<p>%`; zum Schluss `ausloeser-phase4=<ja|nein> vorlagen=<ids>`, wobei `ja`, wenn irgendeine Top-1-Vorlage bei `veryLow` oder `mixed` einen Anteil über `phase4Threshold` hat.
- [ ] **Schritt 5:** `swift build --target DeltiqCoreTests`. Erwartet: Erfolg. **Commit** `test(planung): Messbericht Start-Check-Tausch und Ausloeser Phase 4`.

## Aufgabe 5: CI-Lauf, Zahlen festhalten, Messbericht, PR A

**Files:** Modify `Tests/DeltiqCoreTests/PlanExperienceReportTests.swift`; Create `docs/superpowers/specs/<Datum>-plan-erstellung-messbericht.md`.

- [ ] **Schritt 1: Stand prüfen.** `git fetch origin`; `git log --oneline origin/dev..HEAD` zeigt nur Entwurf, Plan und Test-Commits. Hat sich `dev` bewegt: `git rebase origin/dev`.
- [ ] **Schritt 2: Pushen und PR öffnen.** `git push origin HEAD:refs/heads/feat/plan-erfahrung-messbericht`; `gh pr create --draft --base dev --head feat/plan-erfahrung-messbericht --title "test(planung): Messbericht Plan-Erstellung nach Erfahrung (Phase 1)" --body-file <Datei>` (Inhalt: was, warum, Link zum Entwurf, „kein Produktcode“, Platzhalter für die Zahlen).
- [ ] **Schritt 3: Erster CI-Lauf.** `gh run watch <id>` im Hintergrund. Erwartet: grün, der Selbsttest aus Aufgabe 1 besteht. Rot: Fehler im Log lesen, Helfer korrigieren, erneut pushen. Danach `gh run view <id> --log | grep "ERFAHRUNG-BERICHT" > <Scratchpad>/bericht.txt`.
- [ ] **Schritt 4: Zahlen festhalten** (Kernzahlen statt Vollpin der Tabellen: ein Vollpin machte jede spätere Katalogänderung zu einem roten Test; die Tabellen bleiben im Messbericht). Aus `bericht.txt` fünf Konstanten in die Berichtstests übernehmen: Anzahl `gleiche-vorlage`, Anzahl Änderungen von `v1`, `v2`, `v3`, Auslöser Phase 4 (Wahrheitswert und Vorlagenliste). Je ein `XCTAssertEqual` mit der Meldung „Messbericht-Zahl geaendert: Bericht neu lesen und die Zahl bewusst anpassen (Entwurf 2026-12-11, Tore 1 bis 4)“. Pushen, zweiter CI-Lauf grün.
- [ ] **Schritt 5: Messbericht schreiben** (`docs/superpowers/specs/<Datum>-plan-erstellung-messbericht.md`): Stand und CI-Lauf, dann je Abschnitt eine Tabelle aus `bericht.txt`: 1 gleiche Vorlage, 2 Niveau-Passung der Top-1-Vorlagen (Tag und Inhalt), 3 Was-wäre-wenn V1/V2/V3 mit Urteilen, 4 Start-Check-Tausch und Auslöser, 5 erzeugte Pläne Einsteiger vs. Erfahren. Am Ende „Empfehlung je Tor“, jeweils mit Zahlen begründet:
  - Tor 1 (Folgen „klein“ heißt hier: nur Gym-Läufe mit 1–2 Tagen ändern sich merklich): (b), wenn alle geänderten Gym-Läufe in V2 auf `generated` mit `urteil=pass` enden und `tag1` Maschine/Kabel vor Kurzhantel zeigt; sonst (a), wenn V1 keinen Gym-Lauf auf eine `bodyweight_*`-Vorlage lenkt; sonst (c). Die Zahlen gehen mit der Empfehlung an den Owner, die Entscheidung bleibt seine.
  - Tor 2: hart, wenn in allen V3-Läufen der neue Pfad `generated` mit `urteil=pass` oder eine Vorlage unter `beginnerContentThreshold` ist; sonst weich.
  - Tor 3: nein, außer die Zeilen aus 5 zeigen keinen Unterschied bei Auswahl und Wiederholungen (dann dem Owner melden).
  - Tor 4: Auslöser ja/nein aus dem Log.
- [ ] **Schritt 6: Commit, Push, abschließen.** `docs(planung): Messbericht Plan-Erstellung nach Erfahrung`; CI grün. Messbericht dem Owner senden (`SendUserFile`), PR-Beschreibung mit den Zahlen aktualisieren. PR bleibt Draft; mergen nur auf ausdrückliches Wort.

## Aufgabe 6: Builder-Vorbelegung aus dem gespeicherten Track (Phase 2, PR B)

**Files:** Modify `Sources/DeltiqUI/Workout/PlansListView.swift` (Aufruf in `.sheet(isPresented: $showingPlanBuilder)`), `Tests/DeltiqCoreTests/PlanBuilderStartCheckWiringTests.swift`.

**Interfaces:**
- Consumes: `PlanBuilderView.init(… preseededExperience: DifficultyLevel? …, preseededEquipmentProfile: …)` (Parameterreihenfolge der Deklaration: `preseededExperience` steht **vor** `preseededEquipmentProfile`), `UserBodyProfile.experienceTrack: ExperienceTrack?`, `ExperienceTrack.asExperienceLevel`, `ExperienceLevel.asDifficultyLevel`.
- Produces: der „+“-Builder startet für Einsteiger und Wiedereinsteiger mit „Einsteiger“, für Erfahrene mit „Mittel“, ohne Track weiter mit „Mittel“; der Picker bleibt änderbar. Abweichung vom Entwurf (der auch `preseededExperienceTrack` nennt): nur `preseededExperience`, weil `PlanBuilderView.currentInput` den Track schon als `preseededExperienceTrack ?? profiles.first?.experienceTrack` liest; ein zweites Argument wäre dieselbe Information.

- [ ] **Schritt 1: Tests anpassen und ergänzen** in `PlanBuilderStartCheckWiringTests`:
  - `testThePlanListOpensTheBuilderWithoutBandsSoTheFallbackDecides`: statt der alten Gesamtzeichenkette `XCTAssertEqual(count("preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)", in: list), 1)`; `XCTAssertFalse(list.contains("preseededBaselineBands"))` bleibt.
  - Neu `testThePlanListSeedsTheBuilderExperienceFromTheStoredTrack`: `XCTAssertEqual(count("PlanBuilderView(preseededExperience: profiles.first?.experienceTrack?.asExperienceLevel.asDifficultyLevel, preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)", in: list), 1)`.
  - Neu `testEachTrackMapsToTheDifficultyTheBuilderIsSeededWith`: `.starter` und `.returner` → `.beginner`, `.experienced` → `.intermediate` (über `asExperienceLevel.asDifficultyLevel`).
- [ ] **Schritt 2: Fehlschlag zeigen.** `grep -c "preseededExperience: profiles.first" Sources/DeltiqUI/Workout/PlansListView.swift` → `0` (der Quelltext-Test ist damit rot).
- [ ] **Schritt 3: Aufruf ändern** in `PlansListView.swift` auf die eine Zeile `PlanBuilderView(preseededExperience: profiles.first?.experienceTrack?.asExperienceLevel.asDifficultyLevel, preseededEquipmentProfile: equipmentPlanningContext.effectiveProfile)` (`profiles` ist dort bereits die `@Query`).
- [ ] **Schritt 4: Prüfen.** Dasselbe `grep -c` ergibt `1`; `swift build --target DeltiqCoreTests` erfolgreich; alle anderen Aufrufer von `PlanBuilderView(` unverändert (`git grep -n "PlanBuilderView(" -- Sources`: nur `OnboardingView` und `PlansListView`).
- [ ] **Schritt 5: Commit** `fix(builder): Plus-Builder startet mit der gespeicherten Erfahrung`; Branch pushen, Draft-PR gegen `dev` (Beschreibung: Problem „startet immer mit Mittel, P1 greift nur bei Einsteiger“, Änderung, Gerätetest unten), CI grün abwarten.
- [ ] **Gerätetest für den Owner** (in die PR-Beschreibung): Profil mit Einsteiger → „+“ → Plan bauen → Erfahrung zeigt „Einsteiger“ vorgewählt und lässt sich ändern; Profil Erfahren → „Mittel“; Profil ohne gespeicherte Erfahrung → „Mittel“.

## Selbst-Review

- **Spec-Abdeckung:** Phase 1 Punkte 1–6 (Pfad je Zelle, gleiche Vorlage, Niveau-Passung nach Inhalt und Tag, Was-wäre-wenn, Start-Check-Tausch, erzeugte Pläne): Aufgaben 1–4. Festhalten und Empfehlung je Tor: Aufgabe 5. Phase 2: Aufgabe 6. Bewusste Abweichungen vom Entwurf: V3 ergänzt ihn, um Tor 2 („Phase 1 zeigt die Wirkung“) mit Zahlen zu belegen; Kernzahlen statt Vollpin; Phase 2 übergibt nur `preseededExperience`. Schwellen 0.5 und 0.8 sind Calls dieses Plans.
- **Nicht in diesem Plan:** Phase 3–5 (nach den Toren), Phase 6 (eigener Entwurf).
- **Typkonsistenz:** `Cell`, `Variant`, `path`, `request`, `scenario`, `tag`, `contentShares`, `top1Templates`, `beginnerContentThreshold`, `templates(for:request:)`, `generatedVerdict`, `swappedCount`, `swapShare`, `phase4Threshold` sind je in einer Aufgabe definiert und in den späteren mit gleichem Namen verwendet.
- **Verhältnis:** der Plan nennt Signaturen, Testnamen und Werte; Rümpfe schreibt der Umsetzer.
