# Plan-Erstellung aus fünf Eingaben — Design

**Status:** Entwurf, wartet auf Freigabe. Gewählt: Ansatz A (Regeln zuerst, KI später als optionale Naht).
**Stand:** 2026-12-11, Code-Basis `dev` 759e41fd. Keine Umsetzung vor Freigabe.

## Ziel

Jeder neu erstellte Trainingsplan richtet sich nach denselben fünf Eingaben des Nutzers:

1. **Tage**: wie viele Tage er trainieren kann oder will
2. **Ziel**
3. **Erfahrung** (Einsteiger, Wiedereinsteiger, Erfahren): der Reiz für einen Anfänger ist ein anderer als für einen Erfahrenen
4. **Ort und Ausstattung**
5. **Start-Check** (Selbsteinschätzungs-Test), falls gemacht

Wer dieselben Tage, dasselbe Ziel und denselben Ort angibt, aber anders erfahren ist, bekommt einen erkennbar anderen Plan (Übungsauswahl, Geräte, Volumen, Reserve). Die App erledigt das allein, ohne Apple-KI. Apple-KI ist eine spätere, optionale Ergänzung. Der Nutzer sieht, warum sein Plan so aussieht.

**Warum jetzt:** Der Owner will intelligentere Pläne, und ein Nutzer mit zwei Trainingstagen kann neu oder erfahren sein. Heute bekommen beide an 1–2 Tagen dieselbe Vorlage.

## Befund: was die Eingaben heute schon tun

Alle fünf Eingaben existieren und wirken. Es fehlt keine Onboarding-Frage.

| Eingabe | Wirkt heute auf | Wo gespeichert |
|---|---|---|
| Tage | Vorlagenfilter (`daysPerWeek == preferredDays`), Wochenverteilung und harte Tage im Generator (`WeeklyLoadPolicy`) | nicht im Profil; Onboarding und Builder fragen sie |
| Ziel | Vorlagenfilter und -punkte, Dosis (`PlanGenerator.strengthVolume`) | `UserBodyProfile.trainingGoal` |
| Erfahrung | Einsteiger/Wiedereinsteiger: Vorlage muss `.beginner` tragen. Generator: Übungspool, Dosis (R4), Maschine/Kabel vor Kurzhantel vor Langhantel (P1), Wiedereinsteiger-Dosis (R6) | `UserBodyProfile.experienceTrack` |
| Ort, Ausstattung | Vorlagenfilter, Generator-Pool, Ersatz beim Ortswechsel | `UserBodyProfile.environment`, Ausstattungsprofil |
| Start-Check | Generator: Übungsfilter (`effectiveBaselineMinBand`) und Dosis. Vorlagen: Austausch erst nach der Wahl (`ExerciseAlternativeFinder.baselineSubstitute`) | `UserBodyProfile.baseline*` |

Erstellpfade: Onboarding-Empfehlung (`OnboardingPlanRecommender`: Vorlage, sonst Generator), Plan-Builder (`PlanBuilderView`: Generator, übernimmt gespeicherte Eingaben aus dem Profil), Vorlagen-Katalog (`ProgramTemplatePickerView`: wendet beim Übernehmen Ziel, Erfahrung und Start-Check an), Ortswechsel (`TrainingLocationEquipmentEditorView`: Ersatz).

### Die Lücken (im Code belegt)

**L1. Bei 1–2 Tagen eine Vorlage für alle Stufen.** `full_body_1x/2x`, `home_gym_1x/2x`, `bodyweight_1x/2x` und `crossfit_weighted` (3 Tage) tragen alle drei Stufen. Ab 3 Tagen gibt es stufenspezifische Vorlagen. Zwei Folgen:
- `full_body_2x` Tag A (Kniebeuge, Bankdrücken, Langhantelrudern, Schulterdrücken, Rumänisches Kreuzheben, 3–4×6–12) ist Mittel-/Fortgeschrittenen-Inhalt, geht aber an jeden Einsteiger mit 2 Gym-Tagen (Entscheidung (i) im Evidenzdokument).
- `home_gym_*` und `bodyweight_*` sind Einsteiger-Inhalt (Goblet Squat, Liegestütz) und gehen auch an Erfahrene. Grund: `PlanMatchmaker.experienceTrackMatches` schließt Erfahrene nie aus.

**L2. Der Start-Check zählt beim Ranking nicht.** `QuizAnswers` trägt keine Bänder. Eine Vorlage, bei der viele Übungen getauscht werden müssen, steht im Ranking gleichauf mit einer ohne Tausch. Der Generator filtert seinen Pool dagegen von Anfang an.

**L3. Vier Eingabetypen** (`QuizAnswers`, `OnboardingPlanRequest`, `PlanGeneratorInput`, `SubstitutionContext`) tragen Teilmengen derselben Eingaben. Das ist heute kein Fehler, aber ein Risiko, dass ein Pfad eine Eingabe vergisst.

**L4. Die Begründung nennt die Eingaben nicht.** `DosingExplanation` erklärt die Dosis (Ziel, Reserve, Wiedereinsteiger, sanfte erste Woche), aber nicht, welche Eingabe welche Entscheidung ausgelöst hat.

## Was Apple-KI hier leisten kann (Recherche, Apple-Doku)

- On-Device-Modell (Foundation Models) braucht iOS 26 und ein geeignetes Gerät. Die App läuft ab iOS 17, ein Teil der Nutzer hat die KI nie. Sprachen zur Laufzeit prüfen (Türkisch laut Apple erst ab iOS 26.1).
- 4.096 Token Kontext insgesamt (Anweisungen, Eingabe, Ausgabe). Laut Apple nicht geeignet für Rechnen und schlussfolgerndes Denken. Dosis und Volumen (Regeln R1–R12) darf sie deshalb nicht entscheiden.
- Nicht deterministisch, im CI nicht prüfbar (nur mit Fake).
- Ihr Wert liegt bei **Freitext** (Verletzungen, Vorlieben) und **Formulierung**. Die fünf Eingaben sind strukturiert; die Regeln werten sie deterministisch aus. Das Onboarding hat keinen Freitext.
- Muster im Repo: Modul `DeltiqAI` (Ernährung): Protokoll, Verfügbarkeitsprüfung, echtes Backend hinter `canImport(FoundationModels)` und `#available(iOS 26)`, Fakes für Tests, typisierte Ausgabe (`@Generable`).

## Nicht-Ziele

- Keine neuen Onboarding-Fragen.
- Keine KI in dieser Umsetzung (Phase 4 ist nur beschrieben).
- Keine neuen Vorlagen, keine neue Stufe „Fortgeschritten“ im `ExperienceTrack` (Einsteiger/Wiedereinsteiger → `.beginner`, Erfahren → `.intermediate`).
- Keine Änderung der Dosierregeln R1–R12 aus PR 331 (harte Tage, Satz-Deckel, Reserve).
- Kein Zusammenlegen der vier Eingabetypen als eigener Umbau.
- Kein Ranking im Vorlagen-Katalog (Katalog bleibt Katalog; beim Übernehmen werden die Eingaben schon angewendet).
- Keine Änderung bestehender Pläne, des Trainingsverlaufs oder der Übungsbibliothek (GIFs, Deaktivierungen).

## Anti-Ziele (würden das Vorhaben scheitern lassen, auch wenn es technisch läuft)

- Die KI schreibt oder ändert Sätze, Wiederholungen oder Übungen eines Plans.
- Gleiche Eingaben liefern bei jedem Aufruf einen anderen Plan.
- Mit KI ein besserer Plan als ohne: die Regel-Auswahl ist die Qualitätsuntergrenze für alle.
- Ein neuer Pfad umgeht Satz-Deckel oder harte Tage.
- Die Begründung behauptet etwas, was der Plan nicht tut.
- Tests aufweichen, damit eine Änderung durchgeht.

## Randbedingungen

- `DeltiqCore` bleibt ohne KI-Abhängigkeit. `FoundationModels` wird nur in `DeltiqAI` importiert. `DeltiqAI` hat bewusst keine Abhängigkeiten (Package.swift), `DeltiqUI` hängt von beiden ab.
- Zielplattform iOS 17.
- GitHub Actions ist das Prüf-Orakel (macbox ohne Guthaben). `Tests/DeltiqUITests` laufen dort nicht. Lokal (Windows) lässt sich nur kompilieren.
- Texte in der UI: Deutsch, Englisch, Türkisch (String Catalog).
- Änderungen an Empfehlungsregeln aus PR 331 nur mit Entscheidung des Owners.
- UI-Änderungen: Prüfung mit dem Repo-Skill `apple-design` vor dem Merge.
- Keine Datenmigration, kein Eingriff in bestehende Pläne.

## Ansätze

**A. Regeln zuerst, KI später (gewählt).** Die App entscheidet deterministisch aus den fünf Eingaben. Eine KI-Naht wird erst gebaut, wenn es einen Freitext-Bedarf gibt. Vorteil: alle Nutzer bekommen denselben guten, testbaren Plan; die Regeln sind die Voraussetzung für jede spätere KI. Nachteil: keine „KI“ im Funktionsumfang bis Phase 4.

**B. Regeln plus KI-Berater gleich mit.** Die KI wählt unter regelkonformen Kandidaten und formuliert die Begründung. Kosten schon jetzt: Verfügbarkeits- und Sprachprüfung, Fallback-Pfad, nicht testbare Ausgabe, 4.096-Token-Grenze. Nutzen heute: gering, weil die Eingaben strukturiert sind und kein Freitext existiert.

**C. KI schreibt den Plan.** Verworfen: Sicherheit (Dosis), Wiederholbarkeit und Nutzer ohne KI sprechen dagegen.

**Gewählt: A.** Begründung: die Regeln müssen ohnehin für alle gut sein (Fallback), und die KI hat ohne Freitext heute nichts, was die Regeln nicht schon leisten.

## Entwurf nach Ansatz A: Phasen

Reihenfolge ist Absicht: erst ehrlich taggen, dann messen, dann nur ändern, was die Messung zeigt.

### Phase 0: Ehrliches Tagging von `full_body_2x` (klein, Go nötig)

`ProgramTemplates.swift`: `full_body_2x.targetExperience` von `[.beginner, .intermediate, .advanced]` auf `[.intermediate, .advanced]`.
- Wirkung: Einsteiger und Wiedereinsteiger mit Gym und 2 Tagen bekommen den erzeugten Plan (Maschine/Kabel zuerst, R4-Dosis). Erfahrene unverändert.
- Betroffene Tests: `PlanMatchmakerTests` (Top-1-Fälle mit `QuizAnswers` ohne Track), `OnboardingPlanMatrixTests` (Persona 01: Gym, 2 Tage, Einsteiger), Dokumente `PLAN_CATALOG_AUDIT.*` und `TRAININGSPLANUNG_EVIDENZ.md`. Ein neuer Test hält fest: Einsteiger/Wiedereinsteiger + Gym + 2 Tage → erzeugter Pfad, Erfahren → `full_body_2x`.
- Bewusst nicht Teil davon: die anderen Allstufen-Vorlagen (einsteigersicher), `crossfit_weighted` (offene Entscheidung (j)), `fat_loss_fullbody` und `hybrid_beginner` (Rest von (i)).

### Phase 1: Messen statt raten (nur Tests, kein Produktcode)

Ein Berichtstest im Stil der bestehenden Matrix (`OnboardingPlanMatrixTests`: `scenario`, `recommended`, `builderOutcome`, `report`, `pin`): Ort × Tage 1–7 × Ziel × Erfahrung (Einsteiger, Wiedereinsteiger, Erfahren). Je Zelle der Pfad (Vorlagen-ID oder erzeugt) und Kennzahlen. Ausgabe:
1. Zellen, in denen Einsteiger und Erfahrene dieselbe Vorlage bekommen.
2. Zellen, in denen die Vorlage das abgebildete Niveau gar nicht trägt.
3. Je Vorlage und Start-Check-Variante (`bandVariants`) die Zahl der Austausche durch `baselineSubstitute`.

Die Ergebnisse werden festgehalten (`pin`), damit spätere Änderungen bewusst sind, und dienen als Entscheidungsgrundlage für Phase 2 und für die Erfahrenen-Frage (siehe Entscheidungen). Außerdem prüft ein Test, dass Onboarding-Empfehlung und Plan-Builder für dieselben fünf Eingaben dieselbe Erfahrungs-Dosierung auslösen; Lücken, die er findet, sind Fehlerbehebungen innerhalb dieser Phase.

### Phase 2: Start-Check ins Ranking (nur wenn Phase 1 es begründet)

`QuizAnswers` bekommt die Bänder. `PlanMatchmaker` zählt je Vorlage die Übungen, deren `effectiveBaselineMinBand` das Band nicht erfüllt, mit demselben Prädikat wie `PlanGenerator.strengthPool` (nicht doppelt schreiben). Weiche Strafe je Konflikt; ab einer Schwelle gilt die Vorlage als nicht passend und der Generator übernimmt. Die Schwelle kommt aus der Phase-1-Messung, nicht vom Schreibtisch. Zeigt die Messung keinen Bedarf, entfällt die Phase.

### Phase 3: „Warum dieser Plan“ (deterministisch, eigenes Go)

Zusätzliche Erklärzeilen, dort angezeigt, wo `DosingExplanation.keys` schon erscheint (Onboarding-Planseite, Builder, Vorlagen-Katalog): eine Zeile, welche fünf Eingaben benutzt wurden, plus je eine Zeile für jede Entscheidung, die wirklich von einer Eingabe ausgelöst wurde (z. B. Einsteiger: Maschinen vor Langhantel; Start-Check: N Übungen angepasst; 2 Tage: Ganzkörper an beiden Tagen). Jede Zeile erscheint nur, wenn der Plan es tatsächlich so tut (Anti-Ziel „Text ≠ Plan“). Texte in DE/EN/TR, HIG-Prüfung mit `apple-design`, Gerätetest durch den Owner.

### Phase 4: KI-Naht (später, eigener Entwurf, nicht Teil dieser Freigabe)

Nur beschrieben, damit Phase 0–3 nichts verbauen:
- Ort: `DeltiqAI` mit eigenen Datentypen. `DeltiqUI` übersetzt zwischen Core-Typen und KI-Typen. Core bleibt KI-frei.
- Aufgabe der KI: (a) Freitext (Verletzungen, Vorlieben) in strukturierte Einschränkungen übersetzen, (b) unter den regelkonformen Kandidaten (Top-k des Matchmakers plus erzeugter Plan) wählen, (c) die strukturierte Begründung aus Phase 3 umformulieren. Nie Sätze, Wiederholungen oder Übungen ändern.
- Absicherung: jede KI-Wahl läuft durch `PlanQualityAnalyzer` und `WeeklyLoadPolicy`; bei Fehlschlag oder Nichtverfügbarkeit gilt die Regel-Wahl. Verfügbarkeit nach dem Muster `NutritionAIAvailabilityChecking`.
- Voraussetzung: ein Freitext-Eingabefeld im Onboarding oder Builder, das es heute nicht gibt. Ohne diesen Bedarf wird Phase 4 nicht gebaut.

## Abnahme

- Phase 0: bestehende Matrix- und Matchmaker-Tests grün, neuer Pfadtest grün, GitHub-CI grün.
- Phase 1: Bericht liegt vor, festgehalten, kein Produktcode geändert.
- Phase 2: dieselbe Matrix, mit Start-Check-Varianten, ohne neue Fehlschläge; Tausch-Zahlen sinken laut Bericht.
- Phase 3: je Erklärzeile ein Test, dass sie genau dann erscheint, wenn die Bedingung gilt; alle drei Sprachen vorhanden; Gerätetest durch den Owner.
- Gesamt: das Phase-1-Zahlenbild vorher/nachher als Beleg, dass Einsteiger und Erfahrene nicht mehr denselben Plan bekommen, wo es unbegründet war.
- Nicht prüfbar im CI: Aussehen und Tippflächen der UI (Gerätetest).

## Entscheidungen des Owners (offen)

1. **Freigabe dieses Entwurfs** deckt Phase 0, 1 und (nach Messung) 2 ab. Phase 3 braucht ein eigenes Go. Phase 4 einen eigenen Entwurf.
2. **Erfahrene und Einsteiger-Vorlagen** (nach Phase 1): sollen Erfahrene Vorlagen, die nur Einsteiger tragen, nie bekommen (harte Regel, mehr erzeugte Pläne, härter getroffen im Katalog) oder nur seltener (weiche Regel, wie heute)? Betrifft 1–2-Tage-Vorlagen für Heimgeräte und ohne Geräte.
3. Bestehende offene Entscheidungen bleiben unberührt: (c), (d), (h), (i) Rest, (j), (k) im Evidenzdokument.

## Dem Builder überlassen

Namen der neuen Tests und Hilfsfunktionen, die genaue Form der Phase-1-Kennzahlen, die Schwelle in Phase 2 (aus der Messung), Schlüsselnamen und Texte der Erklärzeilen, wie das Konflikt-Prädikat zwischen Generator und Matchmaker geteilt wird, Reihenfolge der Dateien im Commit, Aufteilung in PRs (ein PR je Phase empfohlen).
