# Messbericht: Plan-Erstellung nach Erfahrung (Phase 1)

Stand 2026-12-11. Messung: [CI-Lauf 48863650476](https://github.com/iamati231/fitnessapp_ios/actions/runs/48863650476) auf `9b417c60` ([PR 347](https://github.com/iamati231/fitnessapp_ios/pull/347)), Test `PlanExperienceReportTests`. Grundlage: [Entwurf Plan-Erstellung aus fünf Eingaben](2026-12-11-plan-erstellung-fuenf-eingaben-design.md) (Tore 1 bis 4).

**Was gemessen wurde:** 7 Tage × 6 Ziele × 3 Orte = 126 Zellen, je für Einsteiger, Wiedereinsteiger und Erfahrene (378 Läufe), mit Vorlagenliste und Regeln des Katalogs auf dev `759e41fd`. **Produktcode wurde nicht geändert.** Die Empfehlung je Tor folgt den Regeln aus dem Umsetzungsplan; **entschieden wird nichts, die Tore bleiben beim Owner.**

## Kurzfassung

- **Gleiche Vorlage:** In 24 von 126 Zellen bekommen Einsteiger und Erfahrene dieselbe Vorlage, alle bei höchstens 3 Tagen (20 Zellen mit 1 bis 2 Tagen, 4 mit 3 Tagen) und nur in den Zielen Funktional, Muskelaufbau, Kraft und Abnehmen. Ab 4 Tagen nie.
- **Passung nach Übungsinhalt:** 44 von 126 Einsteiger-Zellen bekommen eine Vorlage, die zu mindestens 50 % aus Mittel- oder Fortgeschritten-Übungen besteht; 6 Erfahrenen-Zellen (Ohne Geräte, 1 und 2 Tage) bekommen eine Vorlage mit 90 bis 100 % Einsteiger-Übungen.
- **Läufe ohne Plan:** 9 von 378 Läufen enden heute in einem sichtbaren Konflikt statt in einem Plan (Ziel Hybrid, Tage 1, alle Orte, alle Stufen, Pfad `conflict:tooFewDays`; Abschnitt 6).
- **Was-wäre-wenn:** V1 (`full_body_2x` nur Mittel/Fortgeschritten) ändert 8 Läufe, V2 (dazu nur ortseigene Vorlagen für Einsteiger und Wiedereinsteiger) 8, V3 (Erfahrene ohne Einsteiger-Vorlagen) 6 von 378; in allen übrigen ändert sich nichts.
- **Erzeugte Pläne, gleiche Zellen:** Gym: gleiche Übungsliste in 0 von 34 Zellen, unterschieden in Geräteart und Wiederholungen; Zuhause (Heim-Gym): gleiche Übungsliste in 0 von 34 Zellen, unterschieden in Geräteart und Wiederholungen; Ohne Geräte: gleiche Übungsliste in 0 von 34 Zellen, unterschieden in Wiederholungen.
- **Start-Check:** Bei „sehr niedrig“ (`veryLow`) tauscht er 14 bis 85 % der Übungen einer Top-1-Vorlage aus, bei `conservative` (kein Test) und `high` nichts. Auslöser Phase 4: **ja**.
- **Empfehlung je Tor** (nach Regel, entschieden wird nichts): Tor 1 Option (b); Tor 2 hart, aber ohne belegten Gewinn; Tor 3 nein; Tor 4 Phase 4 lohnt. Begründung im letzten Abschnitt.

## 1 Gleiche Vorlage für Einsteiger und Erfahrene

**24 von 126 Zellen.** Je Zelle (Ziel, Ort, Tage) steht Top-1 der Einsteiger (die Vorlage, die der Matchmaker an erste Stelle setzt) gegen Top-1 der Erfahrenen; gezählt wird, wo beide dieselbe Vorlage bekommen.

| Vorlage | Zellen | Tage | Orte | Ziele |
|---|---|---|---|---|
| `full_body_1x` | 4 | 1 | Gym | Funktional, Muskelaufbau, Kraft, Abnehmen |
| `full_body_2x` | 4 | 2 | Gym | Funktional, Muskelaufbau, Kraft, Abnehmen |
| `bodyweight_1x` | 3 | 1 | Ohne Geräte | Funktional, Kraft, Abnehmen |
| `bodyweight_2x` | 3 | 2 | Ohne Geräte | Funktional, Kraft, Abnehmen |
| `home_gym_1x` | 3 | 1 | Zuhause (Heim-Gym) | Funktional, Muskelaufbau, Abnehmen |
| `home_gym_2x` | 3 | 2 | Zuhause (Heim-Gym) | Funktional, Muskelaufbau, Abnehmen |
| `home_gym_hero` | 2 | 3 | Zuhause (Heim-Gym) | Muskelaufbau, Abnehmen |
| `fat_loss_fullbody` | 1 | 3 | Gym | Abnehmen |
| `powerlifting_5x5` | 1 | 3 | Gym | Kraft |

Zellen mit gleicher Vorlage nach Ort und Tagen:

| Ort | 1 T | 2 T | 3 T | 4 T | 5 T | 6 T | 7 T |
|---|---|---|---|---|---|---|---|
| Gym | 4 | 4 | 2 | 0 | 0 | 0 | 0 |
| Zuhause (Heim-Gym) | 3 | 3 | 2 | 0 | 0 | 0 | 0 |
| Ohne Geräte | 3 | 3 | 0 | 0 | 0 | 0 | 0 |

Betroffen sind nur die Ziele Funktional, Muskelaufbau, Kraft und Abnehmen; bei Hybrid und Ausdauer bekommen Einsteiger und Erfahrene in keiner Zelle dieselbe Vorlage. Ab 4 Tagen nie.

## 2 Niveau-Passung der Top-1-Vorlagen

Inhalt = Anteil der Übungen nach `difficultyLevel` der Bibliothek (B Einsteiger, I Mittel, A Fortgeschritten, ? unbekannt). Top-1 = in wie vielen der 126 Zellen die Vorlage je Stufe an erster Stelle steht.

| Vorlage | Tag (Erfahrung) | Inhalt B / I / A / ? | Top-1 Einsteiger | Top-1 Wiedereinst. | Top-1 Erfahren |
|---|---|---|---|---|---|
| `home_gym_hero` | beginner, intermediate | 37 / 63 / 0 / 0 % | 10 | 10 | 2 |
| `full_body` | beginner | 33 / 67 / 0 / 0 % | 10 | 10 | 0 |
| `full_body_1x` | advanced, beginner, intermediate | 38 / 63 / 0 / 0 % | 4 | 4 | 4 |
| `full_body_2x` | advanced, beginner, intermediate | 18 / 82 / 0 / 0 % | 4 | 4 | 4 |
| `fat_loss_fullbody` | beginner, intermediate | 28 / 72 / 0 / 0 % | 5 | 5 | 1 |
| `powerlifting_5x5` | beginner, intermediate | 23 / 69 / 8 / 0 % | 5 | 5 | 1 |
| `bodyweight_1x` | advanced, beginner, intermediate | 100 / 0 / 0 / 0 % | 3 | 3 | 3 |
| `bodyweight_2x` | advanced, beginner, intermediate | 90 / 10 / 0 / 0 % | 3 | 3 | 3 |
| `home_gym_1x` | advanced, beginner, intermediate | 50 / 50 / 0 / 0 % | 3 | 3 | 3 |
| `home_gym_2x` | advanced, beginner, intermediate | 30 / 70 / 0 / 0 % | 3 | 3 | 3 |
| `push_pull_legs` | advanced, intermediate | 37 / 57 / 6 / 0 % | 0 | 0 | 3 |
| `upper_lower` | advanced, intermediate | 38 / 58 / 4 / 0 % | 0 | 0 | 3 |
| `bro_split` | advanced, intermediate | 36 / 61 / 4 / 0 % | 0 | 0 | 2 |
| `hybrid_balanced` | advanced, intermediate | 20 / 73 / 7 / 0 % | 0 | 0 | 2 |
| `hybrid_beginner` | beginner, intermediate | 30 / 70 / 0 / 0 % | 0 | 0 | 2 |
| `hybrid_performance` | advanced | 28 / 67 / 6 / 0 % | 0 | 0 | 2 |
| `push_pull_legs_7x` | advanced | 42 / 53 / 5 / 0 % | 0 | 0 | 2 |
| `crossfit_weighted` | advanced, beginner, intermediate | 50 / 38 / 13 / 0 % | 0 | 0 | 1 |
| `full_body_3x_experienced` | advanced, intermediate | 24 / 71 / 6 / 0 % | 0 | 0 | 1 |
| `kettlebell_complexes` | advanced, intermediate | 20 / 50 / 30 / 0 % | 0 | 0 | 1 |

**Einsteiger-Zellen, deren Top-1-Vorlage zu mindestens 50 % aus Mittel- oder Fortgeschritten-Übungen besteht:** 44 von 126.

| Vorlage | Zellen | Anteil über Einsteiger | Orte | Tage |
|---|---|---|---|---|
| `full_body` | 10 | 67 % | Gym | 3, 4, 5, 6, 7 |
| `home_gym_hero` | 10 | 63 % | Zuhause (Heim-Gym) | 3, 4, 5, 6, 7 |
| `fat_loss_fullbody` | 5 | 72 % | Gym | 3, 4, 5, 6, 7 |
| `powerlifting_5x5` | 5 | 77 % | Gym | 3, 4, 5, 6, 7 |
| `full_body_1x` | 4 | 63 % | Gym | 1 |
| `full_body_2x` | 4 | 82 % | Gym | 2 |
| `home_gym_1x` | 3 | 50 % | Zuhause (Heim-Gym) | 1 |
| `home_gym_2x` | 3 | 70 % | Zuhause (Heim-Gym) | 2 |

**Erfahrenen-Zellen, deren Top-1-Vorlage zu mindestens 80 % aus Einsteiger-Übungen besteht:** 6 von 126.

| Vorlage | Zellen | Anteil Einsteiger-Übungen | Orte | Tage |
|---|---|---|---|---|
| `bodyweight_1x` | 3 | 100 % | Ohne Geräte | 1 |
| `bodyweight_2x` | 3 | 90 % | Ohne Geräte | 2 |

**Lesart:** 18 von 20 Top-1-Vorlagen bestehen zu mindestens 50 % aus Mittel- oder Fortgeschritten-Übungen, nur `bodyweight_1x`, `bodyweight_2x` mehrheitlich aus Einsteiger-Übungen. Der Anteil über Einsteiger-Niveau trennt die Stufen deshalb kaum; aussagekräftig ist der Rand: Körpergewichts-Vorlagen (`bodyweight_1x` 100 % und `bodyweight_2x` 90 %) sind fast reine Einsteiger-Übungen und die Top-1 der 6 Erfahrenen-Zellen ohne Geräte.

## 3 Was-wäre-wenn (ohne Produktänderung)

V1: `full_body_2x` nur Mittel/Fortgeschritten. V2: V1, dazu bekommen Einsteiger und Wiedereinsteiger nur Vorlagen des eigenen Ortes. V3: Erfahrene bekommen keine Vorlage, die zu mindestens 80 % aus Einsteiger-Übungen besteht (Näherung für „hart“ in Tor 2). Gezählt wird je Lauf (Zelle × Stufe). Urteil des Qualitätsprüfers: `pass` = keine Einschränkung; `conflict` = sichtbarer Hinweis im Plan (z. B. Zeitbudget zu klein für volle Abdeckung oder keine Übung im Katalog für eine Muskelgruppe oder ein Bewegungsmuster); `fail` = Defekt. „Heute“ ist das Urteil des Plans, den die App jetzt liefert, „Ersatz“ das des erzeugten Plans (nur wo der Lauf dort endet).

### V1: 8 geänderte Läufe von 378

| Zelle | Stufe | heute | Urteil heute | Ersatz | Urteil Ersatz | Grenzen des Ersatzes | Erster Tag des Ersatzes (Auszug) |
|---|---|---|---|---|---|---|---|
| Funktional, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |
| Funktional, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |
| Muskelaufbau, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |
| Muskelaufbau, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |
| Kraft, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Kraft, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Dumbbell Step-Up, … |
| Abnehmen, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |
| Abnehmen, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `home_gym_2x` | - | - | - |

Alle Läufe: Ort Gym; Tage 2; Stufe Einsteiger und Wiedereinsteiger. In den übrigen 370 Läufen ändert sich nichts.

### V2: 8 geänderte Läufe von 378

| Zelle | Stufe | heute | Urteil heute | Ersatz | Urteil Ersatz | Grenzen des Ersatzes | Erster Tag des Ersatzes (Auszug) |
|---|---|---|---|---|---|---|---|
| Funktional, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Funktional, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Muskelaufbau, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Muskelaufbau, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Kraft, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Kraft, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Dumbbell Step-Up, … |
| Abnehmen, Gym, 2 T | Wiedereinsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |
| Abnehmen, Gym, 2 T | Einsteiger | `full_body_2x` | pass | `generated` | pass | - | Pec Deck, Assisted Dip, Cable Lateral Raise, … |

Alle Läufe: Ort Gym; Tage 2; Stufe Einsteiger und Wiedereinsteiger. In den übrigen 370 Läufen ändert sich nichts.

### V3: 6 geänderte Läufe von 378

| Zelle | Stufe | heute | Urteil heute | Ersatz | Urteil Ersatz | Grenzen des Ersatzes | Erster Tag des Ersatzes (Auszug) |
|---|---|---|---|---|---|---|---|
| Funktional, Ohne Geräte, 1 T | Erfahren | `bodyweight_1x` | conflict | `generated` | conflict | `poolLacksMuscle`, `poolLacksPattern` ×2 | Push-Up, Bodyweight Calf Raise, Glute Bridge, … |
| Funktional, Ohne Geräte, 2 T | Erfahren | `bodyweight_2x` | conflict | `generated` | conflict | `poolLacksMuscle`, `poolLacksPattern` ×2 | Push-Up, Bodyweight Calf Raise, Glute Bridge, … |
| Kraft, Ohne Geräte, 1 T | Erfahren | `bodyweight_1x` | conflict | `generated` | conflict | `poolLacksPattern` ×2 | Push-Up, Glute Bridge, Hyperextension, … |
| Kraft, Ohne Geräte, 2 T | Erfahren | `bodyweight_2x` | conflict | `generated` | conflict | `poolLacksPattern` ×2 | Push-Up, Glute Bridge, Hyperextension, … |
| Abnehmen, Ohne Geräte, 1 T | Erfahren | `bodyweight_1x` | conflict | `generated` | conflict | `poolLacksMuscle`, `poolLacksPattern` ×2 | Push-Up, Bodyweight Calf Raise, Glute Bridge, … |
| Abnehmen, Ohne Geräte, 2 T | Erfahren | `bodyweight_2x` | conflict | `generated` | conflict | `poolLacksMuscle`, `poolLacksPattern` ×2 | Push-Up, Bodyweight Calf Raise, Glute Bridge, … |

Alle Läufe: Ort Ohne Geräte; Tage 1 und 2; Stufe Erfahren. In den übrigen 372 Läufen ändert sich nichts.

## 4 Start-Check-Tausch

Anteil der Übungen einer Top-1-Vorlage, die `baselineSubstitute` austauscht oder entfernt. Varianten: `conservative` = Standardwerte ohne gemachten Test (Drücken, Beine, Ziehen und Rumpf `low`), `veryLow` und `high` = alle Bewegungsfamilien gleich, `mixed` = gemischt (Drücken `veryLow`, Beine `high`, Ziehen `low`, Rumpf `moderate`). Gemessen je Vorlage an ihrem eigenen Ort, mit dem ersten Ziel der Vorlage, Stufe Einsteiger. Auslöser Phase 4: mehr als ein Drittel bei `veryLow` oder `mixed` (Anzeige gerundet).

| Vorlage | conservative | veryLow | high | mixed |
|---|---|---|---|---|
| `bodyweight_1x` | 0 % | 14 % | 0 % | 14 % |
| `bodyweight_2x` | 0 % | 20 % | 0 % | 10 % |
| `bro_split` | 0 % | 64 % | 0 % | 29 % |
| `crossfit_weighted` | 0 % | 63 % | 0 % | 25 % |
| `fat_loss_fullbody` | 0 % | 72 % | 0 % | 33 % |
| `full_body` | 0 % | 67 % | 0 % | 33 % |
| `full_body_1x` | 0 % | 63 % | 0 % | 25 % |
| `full_body_2x` | 0 % | 82 % | 0 % | 36 % |
| `full_body_3x_experienced` | 0 % | 76 % | 0 % | 35 % |
| `home_gym_1x` | 0 % | 50 % | 0 % | 25 % |
| `home_gym_2x` | 0 % | 70 % | 0 % | 30 % |
| `home_gym_hero` | 0 % | 63 % | 0 % | 26 % |
| `hybrid_balanced` | 0 % | 73 % | 0 % | 27 % |
| `hybrid_beginner` | 0 % | 60 % | 0 % | 20 % |
| `hybrid_performance` | 0 % | 61 % | 0 % | 22 % |
| `kettlebell_complexes` | 0 % | 85 % | 0 % | 20 % |
| `powerlifting_5x5` | 0 % | 77 % | 0 % | 23 % |
| `push_pull_legs` | 0 % | 63 % | 0 % | 26 % |
| `push_pull_legs_7x` | 0 % | 58 % | 0 % | 24 % |
| `upper_lower` | 0 % | 63 % | 0 % | 21 % |

**Auslöser Phase 4: ja.** Bei `veryLow` liegen 18 von 20 Top-1-Vorlagen über einem Drittel (17 über der Hälfte), bei `mixed` 2 (`full_body_2x`, `full_body_3x_experienced`); bei `conservative` (Höchstwert 0 %) und `high` (Höchstwert 0 %) tauscht der Start-Check nichts. Unter einem Drittel bleiben bei `veryLow`: `bodyweight_1x`, `bodyweight_2x`.

**Lesart:** Wer im Start-Check überall „sehr niedrig“ erreicht, behält bei 17 von 20 Vorlagen weniger als die Hälfte der Übungen. Das Ranking sieht die Bänder heute nicht; der Tausch folgt erst nach der Wahl der Vorlage.

## 5 Erzeugte Pläne: Einsteiger vs. Erfahrene

Gemessen werden die Arbeitsübungen der harten Krafttage, ohne Aktive-Erholung-Tage, Ausdauer-Einträge und Warm-up; Haltezeiten (Sekunden) zählen nicht in die Wiederholungen. Anteile je Geräteart, Mittelwerte je Übung.

**5a Gleiche Zellen, nur die Stufe wechselt.** `generate` wird für jede Zelle des Ortes mit beiden Stufen aufgerufen, unabhängig davon, ob die App dort heute eine Vorlage empfiehlt. Das zeigt, ob der Generator nach Erfahrung unterscheidet. Gezählt werden nur Zellen, in denen `generate` für beide Stufen einen Plan mit Kraft-Arbeitsübungen baut; 8 der 42 Zellen je Ort entfallen (Konflikt ohne Plan oder ein Plan ohne Kraft-Arbeitsübungen, z. B. reine Ausdauer).

| Ort | Zellen | davon mit gleicher Übungsliste für beide Stufen |
|---|---|---|
| Gym | 34 | 0 |
| Zuhause (Heim-Gym) | 34 | 0 |
| Ohne Geräte | 34 | 0 |

| Ort | Stufe | Maschine/Kabel | Kurzhantel | Langhantel | Körpergewicht | Sätze/Übung | Wdh. (Minimum) |
|---|---|---|---|---|---|---|---|
| Gym | Einsteiger | 86% | 13% | 0% | 1% | 2.98 | 10.1 |
| Gym | Erfahren | 3% | 15% | 60% | 22% | 2.78 | 8.1 |
| Zuhause (Heim-Gym) | Einsteiger | 0% | 50% | 0% | 50% | 2.96 | 10.0 |
| Zuhause (Heim-Gym) | Erfahren | 0% | 67% | 0% | 33% | 2.94 | 8.1 |
| Ohne Geräte | Einsteiger | 0% | 0% | 0% | 100% | 3.00 | 10.0 |
| Ohne Geräte | Erfahren | 0% | 0% | 0% | 100% | 2.71 | 8.1 |

Beispiel, Muskelaufbau mit 3 Tagen, erster Tag des Plans:

- Gym, Einsteiger: Pec Deck, Assisted Dip, Cable Lateral Raise, Leg Extension, Machine Preacher Curl, Reverse Grip Machine Lat Pulldown, Plank
- Gym, Erfahren: Bench Press, Back Squat, Standing Overhead Press, Wide-Grip Pull-Up, Barbell Bent-Over Row, Close-Grip Bench Press, Plank
- Zuhause (Heim-Gym), Einsteiger: Dumbbell Deadlift, Bodyweight Hip Thrust, Dumbbell Seated Calf Raise, Dumbbell Step-Up, Front Raise, Towel Row (Doorframe)
- Zuhause (Heim-Gym), Erfahren: Chin-Up, Dumbbell Thruster, Concentration Curl, Dumbbell Romanian Deadlift, Lateral Raise, Triceps Dips
- Ohne Geräte, Einsteiger: Push-Up, Bodyweight Calf Raise, Bodyweight Lunges, Floor Back Extension, Glute Bridge, Pike Push-up
- Ohne Geräte, Erfahren: Push-Up, Bodyweight Calf Raise, Glute Bridge, Hyperextension, Jump Squat, Pike Push-up

**5b Was die App heute erzeugt.** Nur die Läufe, in denen die App keine Vorlage empfiehlt (Spalte Zellen: Läufe mit erzeugtem Plan; der Mix zählt nur deren Kraft-Arbeitsübungen); die Zellenmenge unterscheidet sich je Stufe, der Vergleich ist daher nicht zellgleich.

| Ort | Stufe | Zellen | Maschine/Kabel | Kurzhantel | Langhantel | Körpergewicht | Sätze/Übung | Wdh. (Minimum) |
|---|---|---|---|---|---|---|---|---|
| Gym | Einsteiger | 13 | 92% | 8% | 0% | 0% | 3.00 | 10.0 |
| Gym | Wiedereinsteiger | 13 | 92% | 8% | 0% | 0% | 2.00 | 10.0 |
| Gym | Erfahren | 12 | 4% | 12% | 62% | 22% | 2.69 | 7.1 |
| Zuhause (Heim-Gym) | Einsteiger | 25 | 0% | 52% | 0% | 48% | 2.95 | 8.8 |
| Zuhause (Heim-Gym) | Wiedereinsteiger | 25 | 0% | 50% | 0% | 50% | 2.00 | 8.7 |
| Zuhause (Heim-Gym) | Erfahren | 33 | 0% | 68% | 0% | 32% | 2.93 | 7.9 |
| Ohne Geräte | Einsteiger | 35 | 0% | 0% | 0% | 100% | 3.00 | 10.0 |
| Ohne Geräte | Wiedereinsteiger | 35 | 0% | 0% | 0% | 100% | 2.00 | 9.9 |
| Ohne Geräte | Erfahren | 35 | 0% | 0% | 0% | 100% | 2.69 | 8.1 |

Wiedereinsteiger liegen bei genau 2.00 Sätzen je Übung (`ReturnerDosing`: ein Satz weniger, nie unter zwei); die Wiederholungsreserve wurde nicht gemessen.

## 6 Läufe ohne Plan

Jeder der 378 Läufe endet heute auf einem von drei Wegen: eine **Vorlage** (der Matchmaker findet eine), ein **erzeugter Plan** (keine Vorlage, `generate` baut einen) oder ein **sichtbarer Konflikt** (kein Plan; im Onboarding sieht der Nutzer den Grund und wählt den Weg: je nach Konflikt mehr Tage, anderes Ziel, eigener Plan im Builder oder bewusst ohne Plan).

| Ort | Stufe | Zellen | Vorlage | Erzeugter Plan | Konflikt |
|---|---|---|---|---|---|
| Gym | Einsteiger | 42 | 28 | 13 | 1 |
| Gym | Wiedereinsteiger | 42 | 28 | 13 | 1 |
| Gym | Erfahren | 42 | 29 | 12 | 1 |
| Zuhause (Heim-Gym) | Einsteiger | 42 | 16 | 25 | 1 |
| Zuhause (Heim-Gym) | Wiedereinsteiger | 42 | 16 | 25 | 1 |
| Zuhause (Heim-Gym) | Erfahren | 42 | 8 | 33 | 1 |
| Ohne Geräte | Einsteiger | 42 | 6 | 35 | 1 |
| Ohne Geräte | Wiedereinsteiger | 42 | 6 | 35 | 1 |
| Ohne Geräte | Erfahren | 42 | 6 | 35 | 1 |

Summe: 378 Läufe, davon 143 Vorlage, 226 erzeugter Plan, 9 Konflikt.

Läufe im Konflikt:

| Zelle | Ort | Stufe | Pfad |
|---|---|---|---|
| Hybrid, 1 T | Gym | Einsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Gym | Wiedereinsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Gym | Erfahren | `conflict:tooFewDays` |
| Hybrid, 1 T | Zuhause (Heim-Gym) | Einsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Zuhause (Heim-Gym) | Wiedereinsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Zuhause (Heim-Gym) | Erfahren | `conflict:tooFewDays` |
| Hybrid, 1 T | Ohne Geräte | Einsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Ohne Geräte | Wiedereinsteiger | `conflict:tooFewDays` |
| Hybrid, 1 T | Ohne Geräte | Erfahren | `conflict:tooFewDays` |

`conflict:tooFewDays`: das Ziel braucht mehr Trainingstage, als der Nutzer gewählt hat (Hybrid: ein Krafttag plus ein Tag je Ausdauerart); im Onboarding steht dann „Dein Ziel braucht mindestens N Trainingstage pro Woche, du hast M gewählt“.

Keiner dieser Läufe wird von V1 bis V3 (Abschnitt 3) geändert.

## Empfehlung je Tor

Nach den Regeln aus dem Umsetzungsplan; die Zahlen gehen mit der Empfehlung an den Owner, die Entscheidung bleibt seine.

- **Tor 1 (Gym-Einsteiger mit 2 Tagen): Option (b).** V2 ändert 8 Läufe von 378, alle bei Ort Gym, Tage 2, Stufe Einsteiger und Wiedereinsteiger. Alle 8 Gym-Läufe enden in einem erzeugten Plan mit Urteil `pass`: ja; der erste Tag beginnt mit Maschine/Kabel vor Kurzhantel: ja. Zum Vergleich Option (a) allein (V1): 8 Läufe ändern sich, 6 auf `home_gym_2x`, 2 auf einen erzeugten Plan, 0 auf eine Körpergewichts-Vorlage. `home_gym_2x` ist eine Vorlage für den Ort Zuhause (Heim-Gym), für Gym-Nutzer also ortsfremd; Option (b) verhindert das.
  Optionen laut Entwurf: (a) nur `full_body_2x` umtaggen, (b) zusätzlich keine ortsfremde Vorlage für Einsteiger und Wiedereinsteiger, (c) alles bleibt (Standard ohne Antwort).
- **Tor 2 (Erfahrene und Einsteiger-Vorlagen): hart.** V3 ändert 6 Läufe (Ort Ohne Geräte; Tage 1 und 2; Stufe Erfahren). Heute liefert die App dort Urteil `conflict` (6×), der erzeugte Ersatz bekäme `conflict` (6×) mit den Grenzen `poolLacksMuscle`, `poolLacksPattern`. Hart würde also kuratierte Körpergewichts-Vorlagen gegen erzeugte Pläne tauschen, deren Urteil nicht schlechter ist als heute. V3 nähert „hart“ nur über die 80-%-Schwelle an; bei den Vorlagen ab 3 Tagen ändert sich in dieser Näherung nichts.
  **Kein belegter Gewinn:** Ob der erzeugte Plan für Erfahrene fordernder ist als die Vorlage, zeigt die Messung nicht: `poolLacksMuscle` und `poolLacksPattern` heißen, dass der Katalog für diese Ausstattung und Stufe keine Übung für eine Muskelgruppe oder ein Bewegungsmuster hat, die Lücke bleibt also auch im erzeugten Plan.
  Optionen laut Entwurf: hart (Erfahrene bekommen nur passend getaggte Vorlagen, sonst erzeugte Pläne) oder weich (wie heute, nur der Punkte-Bonus; Standard ohne Antwort).
- **Tor 3 (Dosis: mehr Sätze oder weniger Reserve für Erfahrene): nein (Standard).** Einsteiger gegen Erfahrene in gleichen Zellen (Abschnitt 5a) – Gym: Unterschied in Geräteart und Wiederholungen, Sätze je Übung 2.98 gegen 2.78; Zuhause (Heim-Gym): Unterschied in Geräteart und Wiederholungen, Sätze je Übung 2.96 gegen 2.94; Ohne Geräte: Unterschied in Wiederholungen, Sätze je Übung 3.00 gegen 2.71. Erfahrene bekommen je Übung in keinem Ort mehr Sätze als Einsteiger; weniger sind es in Gym (2.78 statt 2.98) und Ohne Geräte (2.71 statt 3.00), gleich viele (Unterschied höchstens 0.1) in Zuhause (Heim-Gym). Wiederholungsreserve und Wochenvolumen wurden nicht gemessen. Standard ohne Antwort: nein, die Dosis bleibt.
- **Tor 4 (Start-Check ins Ranking): Phase 4 lohnt (Auslöser erfüllt).** Bei `veryLow` liegen 18 von 20 Top-1-Vorlagen über einem Drittel getauschter Übungen; die Schwelle für „nicht mehr passend“ wäre aus dieser Messung zu setzen. Standard ohne Antwort: entfällt.

## Grenzen der Messung

- Die Zellen bilden die Onboarding-Anfrage nach: Standardausstattung je Ort, 45 Minuten, Start-Check ohne Test (konservativ). Nutzer mit bestätigten Geräten oder echtem Test können abweichen.
- Das Niveau nach `difficultyLevel` ist grob; das Tag allein erkennt die Allstufen-Vorlagen nicht (Abschnitt 2).
- V3 ist eine Näherung für „hart“ (Schwelle 80 % Einsteiger-Inhalt). Eine andere Schwelle oder ein anderes Tagging kann andere Vorlagen treffen.
- Das Urteil „Ersatz“ gilt nur für Läufe, die in einem erzeugten Plan enden; für die Vorlage, die V1 oder V2 vorschlägt, wurde kein Urteil gemessen.
- Der Start-Check-Tausch wird je Vorlage mit der Standardausstattung ihres eigenen Ortes, ihrem ersten Ziel und der Stufe Einsteiger aufgelöst, nicht in den Zellen, in denen sie Top-1 ist. Das trifft die 10 Vorlagen, die nie für Einsteiger oder Wiedereinsteiger Top-1 sind (`bro_split`, `crossfit_weighted`, `full_body_3x_experienced`, `hybrid_balanced`, `hybrid_beginner`, `hybrid_performance`, `kettlebell_complexes`, `push_pull_legs`, `push_pull_legs_7x`, `upper_lower`). Bei `crossfit_weighted` und `kettlebell_complexes` kommt dazu, dass der Standardort der Vorlage (Zuhause) keine Kettlebell hat, der aufgelöste Plan also vom Gym-Plan abweicht, in dem sie Top-1 sind. Der Auslöser hängt nicht an diesen Vorlagen: auch ohne sie liegen 8 über einem Drittel.
- Die erzeugten Pläne (Abschnitt 5) sind an den Arbeitsübungen der harten Krafttage gemessen; Einsteiger haben mehr Aktive-Erholung-Tage als Erfahrene, deren Übungen und die Haltezeiten in Sekunden zählen bewusst nicht mit.
- Der Zellenvergleich (5a) ruft `generate` auch dort auf, wo die App heute eine Vorlage empfiehlt; er zeigt die Fähigkeit des Generators, nicht, was Nutzer heute sehen (das zeigt 5b).
- Wiederholungsreserve und Wochenvolumen sind nicht Teil der Messung.
- Gemessen wird in der CI; lokal laufen die Tests nicht (Windows-Rechner, Sicherheitsregel für neue Programme). Fünf Kernzahlen (Abschnitt 1, V1 bis V3, Auslöser Phase 4) sind im Test gepinnt; eine Katalogänderung lässt ihn mit der Aufforderung scheitern, diesen Bericht neu zu lesen.
- Nachlesen: `swift test --filter PlanExperienceReportTests`, Zeilen mit `ERFAHRUNG-BERICHT` im Log.
