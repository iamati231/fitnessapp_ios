# Plan-Erstellung aus fünf Eingaben — Design

**Status:** Entwurf nach Builder-Check, wartet auf Freigabe. Gewählt: Ansatz A (Regeln zuerst, KI später als optionale Naht).
**Stand:** 2026-12-11, Code-Basis `dev` 759e41fd. Keine Umsetzung vor Freigabe.

## Ziel

Jeder neu erstellte Trainingsplan richtet sich nach denselben fünf Eingaben des Nutzers:

1. **Tage**: wie viele Tage er trainieren kann oder will
2. **Ziel**
3. **Erfahrung** (Einsteiger, Wiedereinsteiger, Erfahren): der Reiz für einen Anfänger ist ein anderer als für einen Erfahrenen
4. **Ort und Ausstattung**
5. **Start-Check** (Selbsteinschätzungs-Test), falls gemacht

Wer dieselben Tage, dasselbe Ziel und denselben Ort angibt, aber anders erfahren ist, bekommt einen erkennbar anderen Plan. „Anders“ heißt im heutigen Regelwerk: Übungsauswahl (Schwierigkeit, technische Komplexität), Geräte-Rangfolge (Einsteiger: Maschine/Kabel vor Kurzhantel vor Langhantel), Wiederholungsbereich, beim Wiedereinsteiger weniger Sätze und mehr Reserve. Mehr Unterschied bei Sätzen und Reserve wäre eine Änderung der Dosisregeln und ist eine eigene Entscheidung (Tor 3).

Die App erledigt das allein, ohne Apple-KI. Apple-KI ist eine spätere, optionale Ergänzung. Der Nutzer sieht, warum sein Plan so aussieht.

**Warum jetzt:** Der Owner will intelligentere Pläne, und ein Nutzer mit zwei Trainingstagen kann neu oder erfahren sein. Heute bekommen beide an 1–2 Tagen dieselbe Vorlage.

## Befund: was die Eingaben heute schon tun

Alle fünf Eingaben existieren und wirken. Es fehlt keine Onboarding-Frage.

| Eingabe | Wirkt heute auf | Wo gespeichert |
|---|---|---|
| Tage | Vorlagenfilter (`daysPerWeek == preferredDays`), Wochenverteilung und harte Tage im Generator (`WeeklyLoadPolicy`) | nicht im Profil; Onboarding und Builder fragen sie |
| Ziel | Vorlagenfilter und -punkte, Dosis (`PlanGenerator.strengthVolume`) | `UserBodyProfile.trainingGoal` |
| Erfahrung | Vorlagen: Einsteiger/Wiedereinsteiger brauchen das Tag `.beginner`. Generator: Übungspool, technische Schwelle, Geräte-Rangfolge (P1) und Wiederholungsbereich hängen an der Stufe (`DifficultyLevel`, aus dem Track: Einsteiger/Wiedereinsteiger → Einsteiger, Erfahren → Mittel). Wiedereinsteiger-Dosis (R6) hängt am Track | `UserBodyProfile.experienceTrack` |
| Ort, Ausstattung | Vorlagenfilter, Generator-Pool, Ersatz beim Ortswechsel | `UserBodyProfile.environment`, Ausstattungsprofil |
| Start-Check | Generator: Übungsfilter (`effectiveBaselineMinBand`) und Dosis. Vorlagen: Austausch erst nach der Wahl (`ExerciseAlternativeFinder.baselineSubstitute`) | `UserBodyProfile.baseline*` |

Erstellpfade: Onboarding-Empfehlung (`OnboardingPlanRecommender`: Vorlage, sonst Generator), Plan-Builder (`PlanBuilderView`, Generator; aus dem Onboarding komplett vorbelegt, über „+“ nur Ausstattung, Start-Check und Track, siehe L2), Vorlagen-Katalog (`ProgramTemplatePickerView`: wendet beim Übernehmen Ziel, Erfahrung und Start-Check an), Ortswechsel (`TrainingLocationEquipmentEditorView`: Ersatz).

### Die Lücken (im Code belegt)

**L1. Bei 1–2 Tagen eine Vorlage für alle Stufen.** `full_body_1x/2x`, `home_gym_1x/2x`, `bodyweight_1x/2x` und `crossfit_weighted` (3 Tage) tragen alle drei Stufen; ab 3 Tagen gibt es stufenspezifische Vorlagen.
- `full_body_2x` Tag A (Kniebeuge, Bankdrücken, Langhantelrudern, Schulterdrücken, Rumänisches Kreuzheben, 3–4×6–12) ist Mittel-/Fortgeschrittenen-Inhalt, geht aber an jeden Einsteiger mit 2 Gym-Tagen (Entscheidung (i) im Evidenzdokument). Die Vorlage trägt zudem Fokus „Anfänger“ und die Beschreibung „Ideal zum Einstieg“.
- `home_gym_*` und `bodyweight_*` sind Einsteiger-Inhalt (Goblet Squat, Liegestütz) und gehen auch an Erfahrene, weil `PlanMatchmaker.experienceTrackMatches` Erfahrene nie ausschließt.
- **Umtaggen allein reicht nicht.** `envMatches` lässt Gym-Nutzer jede Vorlage zu. Trägt `full_body_2x` Einsteiger nicht mehr, rückt für Gym-Einsteiger bei Abnehmen, Muskelaufbau und Funktional `home_gym_2x` (nur Kurzhanteln) nach; bei Kraft gibt es keinen Treffer (erzeugter Plan); bei unbestätigter Ausstattung kann `bodyweight_2x` dazukommen. Ein erzeugter Maschine/Kabel-Plan entsteht also nicht von selbst.

**L2. Der „+“-Builder startet immer mit Erfahrung „Mittel“.** `PlansListView` übergibt nur das Ausstattungsprofil. `PlanBuilderView.experience` beginnt bei `.intermediate`, unabhängig vom gespeicherten Track. Maschine/Kabel-Vorrang (P1), Übungspool und Wiederholungsbereich hängen an dieser Stufe, der Track steuert dort nur Wochenlast und Wiedereinsteiger-Dosis. Ein Einsteiger, der über „+“ baut, bekommt Mittel-Auswahl, bis er den Picker selbst umstellt. Aus dem Onboarding stimmt die Stufe.

**L3. Der Unterschied im erzeugten Plan ist klein.** `strengthVolume`: Einsteiger 3×10–12, Mittel 3×8–12, gleiche Pausen; 4×6–10 nur für `.advanced`. `Erfahren` wird auf Mittel abgebildet, `.advanced` ist über das Onboarding nicht erreichbar (nur über den Builder-Picker). Sätze und Reserve unterscheiden sich nur beim Wiedereinsteiger.

**L4. Der Start-Check zählt beim Ranking nicht.** `QuizAnswers` trägt keine Bänder. Eine Vorlage mit vielen Austauschen steht gleichauf mit einer ohne. Der Generator filtert seinen Pool dagegen von Anfang an. Ohne Start-Check gilt in den Pfaden `.conservative`, das fast nichts bestraft; Wirkung entsteht erst bei niedrigen Bändern.

**L5. Vier Eingabetypen** (`QuizAnswers`, `OnboardingPlanRequest`, `PlanGeneratorInput`, `SubstitutionContext`) tragen Teilmengen derselben Eingaben. Kein Fehler heute, aber das Risiko, dass ein Pfad eine Eingabe vergisst (L2 ist ein Beispiel).

**L6. Die Begründung nennt die Eingaben nicht.** `DosingExplanation` erklärt die Dosis (Ziel, Reserve, Wiedereinsteiger, sanfte erste Woche), nicht, welche Eingabe welche Entscheidung ausgelöst hat.

## Was Apple-KI hier leisten kann (Recherche, Apple-Doku)

- On-Device-Modell (Foundation Models) braucht iOS 26 und ein geeignetes Gerät. Die App läuft ab iOS 17, ein Teil der Nutzer hat die KI nie. Sprachen zur Laufzeit prüfen (Türkisch laut Apple erst ab iOS 26.1).
- 4.096 Token Kontext insgesamt (Anweisungen, Eingabe, Ausgabe). Laut Apple nicht geeignet für Rechnen und schlussfolgerndes Denken. Dosis und Volumen (Regeln R1–R12) darf sie deshalb nicht entscheiden.
- Nicht deterministisch, im CI nicht prüfbar (nur mit Fake).
- Ihr Wert liegt bei **Freitext** (Verletzungen, Vorlieben) und **Formulierung**. Die fünf Eingaben sind strukturiert, die Regeln werten sie deterministisch aus. Das Onboarding hat keinen Freitext.
- Muster im Repo: Modul `DeltiqAI` (Ernährung): Protokoll, Verfügbarkeitsprüfung, echtes Backend hinter `canImport(FoundationModels)` und `#available(iOS 26)`, Fakes für Tests, typisierte Ausgabe (`@Generable`).

## Nicht-Ziele

- Keine neuen Onboarding-Fragen.
- Keine KI in dieser Umsetzung (Phase 6 ist nur beschrieben).
- Keine neuen Vorlagen, keine neue Stufe „Fortgeschritten“ im `ExperienceTrack`.
- Keine Änderung der Dosierregeln R1–R12 aus PR 331 (harte Tage, Satz-Deckel, Reserve, Sätze je Stufe), außer der Owner entscheidet es an Tor 3.
- Kein Zusammenlegen der vier Eingabetypen als eigener Umbau.
- Kein Ranking im Vorlagen-Katalog (Katalog bleibt Katalog; beim Übernehmen werden die Eingaben schon angewendet).
- Keine Änderung bestehender Pläne, des Trainingsverlaufs oder der Übungsbibliothek (GIFs, Deaktivierungen).

## Anti-Ziele (würden das Vorhaben scheitern lassen, auch wenn es technisch läuft)

- Die KI schreibt oder ändert Sätze, Wiederholungen oder Übungen eines Plans.
- Gleiche Eingaben liefern bei jedem Aufruf einen anderen Plan.
- Mit KI ein besserer Plan als ohne: die Regel-Auswahl ist die Qualitätsuntergrenze für alle.
- Ein neuer Pfad umgeht Satz-Deckel oder harte Tage.
- Ein Katalog-Eintrag, dessen Text (Fokus, Beschreibung) nicht zu seinem Niveau passt, oder eine Begründung, die etwas behauptet, was der Plan nicht tut.
- Ein Gym-Einsteiger landet unbemerkt auf einem Heim-Plan, nur weil ein Tag geändert wurde (L1).
- Tests aufweichen, damit eine Änderung durchgeht.

## Randbedingungen

- `DeltiqCore` bleibt ohne KI-Abhängigkeit. `FoundationModels` wird nur in `DeltiqAI` importiert. `DeltiqAI` hat bewusst keine Abhängigkeiten (Package.swift), `DeltiqUI` hängt von beiden ab.
- Zielplattform iOS 17.
- GitHub Actions ist das Prüf-Orakel (macbox ohne Guthaben). `Tests/DeltiqUITests` laufen dort nicht. Lokal (Windows) lässt sich nur kompilieren.
- Texte in der UI: Deutsch, Englisch, Türkisch (String Catalog).
- Jede Regeländerung (Empfehlung, Dosis) nur mit Go des Owners, mit dem Phase-1-Bericht als Grundlage.
- UI-Änderungen: Prüfung mit dem Repo-Skill `apple-design` vor dem Merge.
- Keine Datenmigration, kein Eingriff in bestehende Pläne.

## Ansätze

**A. Regeln zuerst, KI später (gewählt).** Die App entscheidet deterministisch aus den fünf Eingaben. Eine KI-Naht wird erst gebaut, wenn es einen Freitext-Bedarf gibt. Vorteil: alle Nutzer bekommen denselben guten, testbaren Plan; die Regeln sind die Voraussetzung für jede spätere KI. Nachteil: keine „KI“ im Funktionsumfang bis Phase 6.

**B. Regeln plus KI-Berater gleich mit.** Die KI wählt unter regelkonformen Kandidaten und formuliert die Begründung. Kosten schon jetzt: Verfügbarkeits- und Sprachprüfung, Fallback-Pfad, nicht testbare Ausgabe, 4.096-Token-Grenze. Nutzen heute: gering, weil die Eingaben strukturiert sind und kein Freitext existiert.

**C. KI schreibt den Plan.** Verworfen: Sicherheit (Dosis), Wiederholbarkeit und Nutzer ohne KI sprechen dagegen.

**Gewählt: A.** Die Regeln müssen ohnehin für alle gut sein (Fallback), und die KI hat ohne Freitext heute nichts, was die Regeln nicht schon leisten.

## Entwurf nach Ansatz A: Phasen

Grundsatz: erst messen, dann entscheiden, dann ändern. Jede Regeländerung hat ein Tor beim Owner, mit Messdaten statt Vermutung.

### Phase 1: Messen (nur Tests, kein Produktcode)

Ein Berichtstest im Stil der bestehenden Matrix (`OnboardingPlanMatrixTests`: `scenario`, `recommended`, `builderOutcome`, `report`, `pin`): Ort × Tage 1–7 × Ziel × Erfahrung (Einsteiger, Wiedereinsteiger, Erfahren). Der Bericht enthält:
1. Je Zelle den Pfad (Vorlagen-ID oder erzeugt).
2. Zellen, in denen Einsteiger und Erfahrene dieselbe Vorlage bekommen.
3. Niveau-Passung der Vorlage **nach Übungsinhalt** (Anteil der Übungen mit `difficultyLevel` über Einsteiger bei Einsteiger-Zellen, Anteil reiner Einsteiger-Übungen bei Erfahren-Zellen), zusätzlich nach Tag. Das Tag allein erkennt genau die Allstufen-Vorlagen nicht, um die es geht.
4. **Was-wäre-wenn-Läufe**, ohne Produktänderung über `PlanMatchmaker.rankPlansDetailed(for:templates:experienceTrack:)` mit angepasster Vorlagenliste (`OnboardingPlanRecommender.recommend` nimmt die Liste nicht entgegen; bei keinem Treffer ruft der Test `generate` auf). V1: `full_body_2x` nur Mittel/Fortgeschritten. V2: V1 plus Einsteiger/Wiedereinsteiger bekommen nur Vorlagen des eigenen Ortes. Je Variante die Zellen, die sich ändern (alt → neu).
5. Je Vorlage und Start-Check-Variante (`bandVariants`): Anteil der durch `baselineSubstitute` getauschten Übungen.
6. Unterschied erzeugter Pläne Einsteiger vs. Erfahren: Anteil Maschine/Kabel/Kurzhantel/Langhantel, Sätze, Wiederholungsbereich.

Der Test ändert kein Verhalten; ein auffälliger Befund ist ein Eintrag im Bericht, kein roter Test. Der Bericht wird festgehalten (`pin`), damit spätere Änderungen bewusst sind, und endet mit einer Empfehlung je Tor.

### Phase 2: Builder-Vorbelegung (klein, eigener PR)

`PlansListView` (Aufruf von `PlanBuilderView`, Zeile 161) übergibt `preseededExperience` (aus dem gespeicherten Track) und `preseededExperienceTrack`. Der Picker bleibt änderbar; ohne Profil oder Track bleibt „Mittel“. Das wendet nur den Track an, den die anderen Pfade schon anwenden. Nicht im CI prüfbar, Prüfung im Gerätetest („+“ → Plan bauen → Einsteiger sieht „Einsteiger“ vorgewählt). Eigener Entwurfs-Call, kein Regel-Tor.

### Phase 3: Katalog ehrlich machen (Tor 1 und 2, nach Phase 1)

Inhalt hängt an den Entscheidungen. **Tor 1, Gym-Einsteiger mit 2 Tagen:**
- (a) `full_body_2x` nur für Mittel/Fortgeschritten taggen. Folge laut L1: Kurzhantel-Vorlage `home_gym_2x` für Abnehmen, Muskelaufbau, Funktional; erzeugter Plan bei Kraft.
- (b) wie (a), zusätzlich bekommen Einsteiger/Wiedereinsteiger keine ortsfremde Vorlage, solange das bestätigte Studio-Equipment reicht. Neue Matchmaker-Regel gegen die heutige Absicht in `envMatches`; Ergebnis: erzeugter Plan mit Maschine/Kabel zuerst.
- (c) alles bleibt (Entscheidung (i) bewusst akzeptiert).
Empfehlung: (b), weil es die P1-Regel „Gym-Einsteiger: Maschine/Kabel vor Kurzhantel vor Langhantel“ umsetzt, sofern Phase 1 zeigt, dass die Folgen klein sind; sonst (a). Standard ohne Antwort: (c).

Jede Option, die ein Tag ändert, ändert Fokus, Beschreibung und Tagline der Vorlage (DE/EN/TR) und ihre Katalog-Kategorie mit. `full_body_2x` trägt heute Fokus „Anfänger“; die Kategorie-Tests (`testCategoryOrderIsExact`, `testCategoryOrderCoversAllFoci`) bleiben gültig, wenn eine bestehende Kategorie gewählt wird.

**Tor 2, Erfahrene und Einsteiger-Vorlagen** (Heimgeräte und ohne Geräte, 1–2 Tage): hart (`experienceTrackMatches` verlangt auch für Erfahrene ein passendes Tag, die Vorlagen werden nach Inhalt ehrlich getaggt, Erfahrene bekommen erzeugte Pläne) oder weich (wie heute, nur der Punkte-Bonus). Hart betrifft auch Vorlagen ab 3 Tagen; Phase 1 zeigt die Wirkung. Standard ohne Antwort: weich.

Bestehende offene Entscheidungen bleiben unberührt: (c), (d), (h), (i) Rest, (j), (k) im Evidenzdokument.

### Phase 4: Start-Check ins Ranking (Tor 4, nur bei Auslöser)

Auslöser (Call des Entwurfs): Phase 1 zeigt für ein reales Start-Check-Band (nicht `.conservative`) bei einer Vorlage, die für diese Zelle Top-1 wäre, mehr als ein Drittel getauschte Übungen. Sonst entfällt die Phase. Der Owner entscheidet anhand des Berichts.

Inhalt: `QuizAnswers` bekommt die Bänder. `PlanMatchmaker` zählt je Vorlage die Übungen, deren `effectiveBaselineMinBand` das Band nicht erfüllt, mit demselben Prädikat wie `PlanGenerator.strengthPool` (nicht doppelt schreiben). Weiche Strafe je Konflikt; ab Schwelle gilt die Vorlage als nicht passend und der Generator übernimmt. Schwelle aus der Messung.

### Phase 5: „Warum dieser Plan“ (deterministisch, Tor 5, eigenes Go)

Zusätzliche Erklärzeilen, dort angezeigt, wo `DosingExplanation.keys` schon erscheint (Onboarding-Planseite, Builder, Vorlagen-Katalog): eine Zeile, welche fünf Eingaben benutzt wurden, plus je eine Zeile für jede Entscheidung, die wirklich von einer Eingabe ausgelöst wurde (z. B. Einsteiger: Maschinen vor Langhantel; Start-Check: N Übungen angepasst; 2 Tage: Ganzkörper an beiden Tagen). Jede Zeile erscheint nur, wenn der Plan es tatsächlich so tut. Texte in DE/EN/TR, HIG-Prüfung mit `apple-design`, Gerätetest durch den Owner.

### Phase 6: KI-Naht (später, eigener Entwurf, nicht Teil dieser Freigabe)

Nur beschrieben, damit Phase 1–5 nichts verbauen:
- Ort: `DeltiqAI` mit eigenen Datentypen. `DeltiqUI` übersetzt zwischen Core-Typen und KI-Typen. Core bleibt KI-frei.
- Aufgabe der KI: (a) Freitext (Verletzungen, Vorlieben) in strukturierte Einschränkungen übersetzen, (b) unter den regelkonformen Kandidaten (Top-k des Matchmakers plus erzeugter Plan) wählen, (c) die strukturierte Begründung aus Phase 5 umformulieren. Nie Sätze, Wiederholungen oder Übungen ändern.
- Absicherung: jede KI-Wahl läuft durch `PlanQualityAnalyzer` und `WeeklyLoadPolicy`; bei Fehlschlag oder Nichtverfügbarkeit gilt die Regel-Wahl. Verfügbarkeit nach dem Muster `NutritionAIAvailabilityChecking`.
- Voraussetzung: ein Freitext-Eingabefeld, das es heute nicht gibt. Ohne diesen Bedarf wird Phase 6 nicht gebaut.

## Entscheidungstore des Owners

| Tor | Wann | Frage | Standard ohne Antwort |
|---|---|---|---|
| 1 | nach Phase 1 | Gym-Einsteiger mit 2 Tagen: (a), (b) oder (c)? | (c) wie heute |
| 2 | nach Phase 1 | Erfahrene und Einsteiger-Vorlagen: hart oder weich? | weich wie heute |
| 3 | nach Phase 1 | Soll „anderer Reiz“ auch mehr Sätze oder weniger Reserve für Erfahrene heißen (Dosisregeln R2/R4 aus PR 331, `.advanced`-Dosis über das Onboarding erreichbar)? | nein, Dosis bleibt |
| 4 | nach Phase 1, nur bei Auslöser | Start-Check ins Ranking? | entfällt |
| 5 | nach Phase 3 | „Warum dieser Plan“ bauen? | nein |

Mit der Freigabe dieses Entwurfs sind **Phase 1 und Phase 2** zum Bauen frei. Phase 3–5 erst nach dem jeweiligen Tor, Phase 6 braucht einen eigenen Entwurf.

## Abnahme

- Phase 1: Bericht liegt vor und ist festgehalten, kein Produktcode geändert, GitHub-CI grün.
- Phase 2: CI grün (Kompilierung); Gerätetest durch den Owner. Nicht im CI prüfbar.
- Phase 3: je nach Entscheidung: Matrix- und Matchmaker-Tests grün, Pfadtest je geändertem Fall (Einsteiger/Wiedereinsteiger vs. Erfahren), Kategorie-Tests grün, DE/EN/TR-Texte vorhanden, Phase-1-Zahlen vorher/nachher.
- Phase 4: dieselbe Matrix mit Start-Check-Varianten ohne neue Fehlschläge, Tausch-Anteile sinken laut Bericht.
- Phase 5: je Erklärzeile ein Test, dass sie genau dann erscheint, wenn die Bedingung gilt; Gerätetest durch den Owner.
- Gesamt: Phase-1-Zahlenbild vorher/nachher als Beleg, dass Einsteiger und Erfahrene nicht mehr denselben Plan bekommen, wo es unbegründet war.

## Calls dieses Entwurfs (Owner kann sie ändern)

1. Messen vor Ändern; `full_body_2x` wird nicht mehr als eigener Vorab-Schritt umgetaggt (Builder-Check: Folgen für Gym-Einsteiger).
2. Phase 1 misst nach Übungsinhalt zusätzlich zum Tag; Was-wäre-wenn über die Vorlagenliste, ohne Produktänderung.
3. Builder-Vorbelegung (Phase 2) ist ein kleiner Eigen-PR ohne Regel-Tor.
4. Auslöser für Phase 4: mehr als ein Drittel getauschte Übungen bei einer Top-1-Vorlage und realem Band.
5. Ohne Antwort an einem Tor bleibt das heutige Verhalten.
6. Dosis (Sätze, Reserve) wird nicht angefasst.
7. Ein PR je Phase.

## Dem Builder überlassen

Namen der neuen Tests und Hilfsfunktionen, genaue Form der Phase-1-Kennzahlen und Tabellen, Schwelle in Phase 4 (aus der Messung), Schlüsselnamen und Texte der Erklärzeilen, wie das Konflikt-Prädikat zwischen Generator und Matchmaker geteilt wird, welche bestehende Kategorie `full_body_2x` bei Tag-Änderung bekommt, Reihenfolge der Dateien im Commit.
