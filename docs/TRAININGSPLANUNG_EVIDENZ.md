# Trainingsplanung: wissenschaftliche Grundlage, Dosierregeln und Bestandsprüfung

Stand: 2026-12-10 · Branch `fix/onboarding-plan-recommendation-p0` (PR #331) · Auftrag: „P0 – Evidenzbasierte Trainingsplanung und vereinfachtes Onboarding"

**Lesehinweis.** Die Zahlen in Deltiq (harte Tage, Wochensätze, Dosis) sind **konservative Produktregeln**. Sie sind mit den gelesenen Quellen *vereinbar*, aber *nicht daraus abgeleitet* und keine universellen wissenschaftlichen Höchstgrenzen. Wo eine Zahl eine Produktentscheidung ist, steht das ausdrücklich da.

## 1. Quellen: was gelesen wurde und wie weit das trägt

| Quelle | Gelesen | Aussage (soweit gelesen) | Grenzen |
|---|---|---|---|
| **ACSM Position Stand 2026**, Currier BS et al., *Med Sci Sports Exerc* 2026;58(4):851–872, DOI 10.1249/MSS.0000000000003897, PMID 41843416 | Abstract vollständig; vom Volltext (Europe PMC) nur die ersten ca. 40.000 von ca. 337.000 Zeichen | Überblick über 137 systematische Reviews (>30.000 Teilnehmende, gesunde Erwachsene ≥18 J., überwiegend Untrainierte). **Kraft** wird gefördert durch Lasten ≥80 % 1RM, volle Bewegungsamplitude, 2–3 Sätze, Übung früh in der Einheit, ≥2 Einheiten pro Woche. **Muskelaufbau** wird gefördert durch ≥10 Sätze pro Woche und exzentrische Überlast. **Power:** 30–70 % 1RM. Muskelversagen, Gerätetyp, Satzstruktur, Zeit unter Spannung, Blutflussrestriktion und Periodisierung beeinflussten die Ergebnisse „nicht durchgängig". | Kein standardisiertes Verfahren zur Bewertung der Gewissheit der Evidenz. Überblick über Reviews, keine eigene Primärstudie. Der ungelesene Volltext enthält u. a. Aussagen zu Pausen, Nähe zum Muskelversagen und Ausdauer-/Krafttraining kombiniert; **die sind hier nicht verwertet.** |
| **Pelland JC et al. 2026**, *Sports Med* 56(2):481–505, DOI 10.1007/s40279-025-02344-w, PMID 41343037 | nur Abstract | Mehr Wochenvolumen → mehr Muskelaufbau und Kraft, mit **abnehmendem Zusatznutzen**. Trainingsfrequenz hat bei gleichem Volumen einen vernachlässigbaren Einfluss. Die „fraktionale" Zählung (direkter Satz = 1, indirekter = 0,5) passte am besten zu den Daten. | Keine numerische Schwelle im Abstract. Volltext nicht gelesen. |
| **Currier BS et al. 2023**, *Br J Sports Med* 57(18):1211–1220, DOI 10.1136/bjsports-2023-106807, PMID 37414459 | nur Abstract | Netzwerk-Metaanalyse zu Verfahren des Krafttrainings (Kraft, Muskelaufbau, Power). | mittleres bis hohes Verzerrungsrisiko der Einzelstudien. |
| **WHO-Leitlinie 2020** (körperliche Aktivität und sitzendes Verhalten) | bekannte Kernaussagen | Erwachsene 18–64 J.: mindestens 150 min mäßige Ausdaueraktivität pro Woche (oder 75 min intensiv); Muskelkräftigung der großen Muskelgruppen an mindestens zwei Tagen. | Allgemeine Gesundheitsempfehlung, keine Trainingsplan-Dosierung. |

**Gemeinsame Grenze aller Quellen:** gesunde, überwiegend junge, untrainierte Erwachsene. Sie sagen nichts über **Wiedereinsteiger nach Pause oder Verletzung**, über die Frage „freie Tage vs. harte Einheiten", über RIR-Ziele oder Satzpausen im Detail. Deshalb sind die Regeln in Abschnitt 2 Produktentscheidungen, die zu den Quellen passen.

## 2. Dosierregeln: Grundlage, Evidenzstärke und Produktentscheidung

| # | Regel | Code | Wissenschaftliche Grundlage | Evidenzstärke / Grenzen | Deltiq-Produktentscheidung |
|---|---|---|---|---|---|
| R1 | **Harte Tage je Woche:** Einsteiger und Wiedereinsteiger 3, Erfahrene 6; freie Tage darüber sind Erholungs- bzw. Leichttage | `WeeklyLoadPolicy.recommendedTrainingDays` | ACSM 2026: Kraftzuwachs ab ≥2 Einheiten/Woche gefördert; WHO: Muskelkräftigung ≥2 Tage; Pelland 2026: Frequenz bei gleichem Volumen nebensächlich | Die Quellen belegen eine **Untergrenze (2)**, keine Obergrenze und keine Zahl „3" oder „6". Wiedereinsteiger nicht untersucht. | „5–7 verfügbare Tage" heißt **nicht** 5–7 harte Einheiten. 3 harte Tage als konservativer Start; 4 nur nach ausdrücklicher Bestätigung (Einsteiger/Wiedereinsteiger); Erfahrene bis 6; der 7. Tag ist nie ein harter Tag. Die Abweichung wird im Onboarding erklärt und muss bestätigt werden. |
| R2 | **Obergrenze der effektiven Wochensätze je Muskel** (Einsteiger 16, Wiedereinsteiger 12, Erfahrene 20; nur erzeugte Pläne) | `WeeklyLoadPolicy.weeklyEffectiveSetCeiling`, `PlanGenerator.capWeeklyVolume` | Pelland 2026 / ACSM 2026: abnehmender Zusatznutzen bei steigendem Volumen; ACSM: Muskelaufbau gefördert ab ≥10 Sätzen/Woche | **Keine Schwelle in den gelesenen Quellen.** Die Zahlen sind weich gewählt. | Mehr freie Tage dürfen nicht automatisch mehr Sätze je Muskel heißen. Der Generator wiederholte die Tagesdosis je Tag und kam bei 6–7 Tagen auf bis zu 28,5 effektive Sätze je Muskel (gemessen, CI-Lauf 48549400262: Funktional, Schultern); nach dem Deckel liegt das Maximum bei 20. Die Obergrenze liegt über der ACSM-Marke (~10), Wiedereinsteiger bewusst darunter. Der Deckel nimmt nur Sätze weg (nie unter 2 je Übung, nie eine Übung), kuratierte Vorlagen werden nicht gedeckelt, nur gemessen. |
| R3 | **Fraktionale Zählung** (direkt 1, indirekt 0,5) | `PlanMuscleVolume.effectiveSets` | Pelland 2026 | Passte am besten zu den Studiendaten; der Faktor 0,5 ist ein Durchschnitt, kein Messwert je Übung. | Reine Rechenkonvention für Planvergleich und Deckel, kein gemessener Reiz. Indirekt zählen nur Sekundärmuskeln mehrgelenkiger Übungen. |
| R4 | **Basis-Dosis je Übung:** Anfänger 3 × 10–12, Mittel 3 × 8–12, Fortgeschrittene 4 × 6–10; Pause 90/90/100 s | `PlanGenerator.strengthVolume` | ACSM 2026: 2–3 Sätze, volle Amplitude, Übung früh in der Einheit | 2–3 Sätze sind belegt, die Pausen **nicht** (aus den gelesenen Quellen). | Praxiswerte. Die Stufung nach Erfahrung ist Produktentscheidung. |
| R5 | **Zielabhängige Dosis:** Kraft 5–8 Wdh., Pause +30 s, RIR 1; Muskelaufbau/Funktional/Hybrid Basis, RIR 2; Abnehmen +3 Wdh., Pause −30 s, RIR 3; Ausdauer +6/+8 Wdh., Pause −45 s, RIR 3,5 | `PlanGenerator.strengthVolume`, Korridore in `TrainingGoal.prescriptionProblem` | ACSM 2026: Kraft ≥80 % 1RM begünstigt (5–8 Wdh. liegen etwa dort; Umrechnung Wdh. ↔ %1RM ist eine Näherung); Muskelversagen „nicht durchgängig" von Einfluss | Wiederholungsbereiche für Abnehmen/Ausdauer und alle RIR-Ziele sind **nicht** aus den Quellen belegt. Die Korridore sind Plausibilitätsgrenzen gegen falsch verdrahtete Ziele, keine Wissenschaft. | RIR 1–3,5 vermeidet Muskelversagen bei Einsteigern; die Quellen sehen darin keinen Mehrwert, also keinen Grund, es zu verlangen. Gilt nur für erzeugte Pläne; für kuratierte Vorlagen gibt es keine Dosisprüfung (siehe B4). |
| R6 | **Wiedereinstiegs-Dosis:** ein Satz weniger (nie unter 2), +1 RIR (höchstens 4), nie doppelt (auch bei „sanfter erster Woche") | `ReturnerDosing` | keine der gelesenen Quellen untersucht Wiedereinsteiger | **Keine Evidenz in den gelesenen Quellen**; vorsichtige Plausibilitätsregel. | Vorsichtiger Wiedereinstieg: etwas weniger Volumen, mehr Reserve. Es ist ein reiner Abzug, nie ein Aufschlag. |
| R7 | **Aktive Erholungstage:** 3 leichte Körpergewichtsübungen, 2 Sätze, RIR 4, zwischen die harten Tage verteilt | `ActiveRecoveryDay` | WHO: jede Aktivität zählt zur Gesamtaktivität; keine Quelle belegt diesen Inhalt | Inhalt und Umfang sind Produktentscheidung. | Leichte Bewegung statt Ruhetag oder zweiter Belastungsspitze. Für Ausdauerziele wäre leichte Ausdauer passender (B3). |
| R8 | **Übungsreihenfolge:** Fokus-/Grundübung zuerst, Rest nach Anforderung an Erholung/Technik | `PlanGenerator` (Session ordering F5) | ACSM 2026: Kraftzuwachs gefördert, wenn die Übung früh in der Einheit steht | Aus einem Überblick über Reviews; gesunde Untrainierte. | passt zur Regel; keine Änderung nötig. |
| R9 | **Abdeckung:** je Ziel direkt zu trainierende Muskeln und Bewegungsmuster | `TrainingGoal.directlyRequiredMuscles`, `requiredPatterns`, `PlanQualityAnalyzer` | WHO/ACSM: alle großen Muskelgruppen | Die Auswahl je Ziel ist Produktentscheidung. | Bleibt als harte Qualitätsprüfung für Vorlagen und erzeugte Pläne. |
| R10 | **Frequenz je Muskel** wird gemessen, nicht verlangt | `PlanMuscleVolume.frequency` | Pelland 2026: bei gleichem Volumen nebensächlich | Abstract; Volltext nicht gelesen. | Keine Mindestfrequenz je Muskel; Anzeige nur zur Information. |
| R11 | **Hybrid-/Ausdauerziele** getrennt bewerten | `GoalDrivenPlanSelectionBuilder`, `InterferenceDetector` | WHO: ≥150 min mäßige Ausdaueraktivität; ACSM-Aussagen zum kombinierten Training liegen im ungelesenen Teil | Nicht belegt. | Noch **nicht** eigens umgesetzt (B3). |
| R12 | **Anzeige-Schwellen** des Wochenvolumens (1–8 „Erhalt", 9–18 „Optimal", ≥19 „Übervolumen") | `MuscleVolumeBucket` | Der Bereich ab ~10 Sätzen stimmt zur ACSM-Marke; „Optimal" und „Übervolumen" sind **keine** belegten Begriffe | Anzeigenamen, keine Messgrößen. | Der frühere Kommentar „laut Schoenfeld-Reviews" wurde entfernt (die Quelle war nicht belegt). Die Anzeigetexte „Optimal"/„Übervolumen" bleiben vorerst, die Umbenennung ist eine Produktentscheidung (offen, siehe Abschnitt 5). |

## 3. Bestandsprüfung: Befunde

Status: **behoben** = in PR #331 umgesetzt (CI-Ergebnis siehe Abschnitt 4), **offen** = nicht umgesetzt, mit Grund.

| # | Befund (bestätigt) | Beleg | Status |
|---|---|---|---|
| B1 | Einsteiger/Wiedereinsteiger bekamen ab 4 freien Tagen 4 bis 7 harte Tage; selbst 7 freie Tage ergaben 7 volle Krafttage. | gemessen (CI-Lauf 48549400262): 7 Tage → 4 harte + 3 Erholung; vorher (Original) 7 harte | **behoben** (R1) |
| B2 | Das Wochenvolumen wuchs mit den Tagen automatisch. Erzeugte Pläne: bis zu 28,5 effektive Sätze je Muskel (Erfahrene, Funktional, 6–7 Tage, Schultern), Kraft 7 Tage 27. Kuratierte Vorlagen: Erfahrene Muskelaufbau/Abnehmen 6 Tage 14–34. | gemessen (`P0VOL`-Zeilen, CI-Läufe 48549400262 und 48558809630) | **behoben für erzeugte Pläne** (R2: jetzt höchstens 20); **offen für kuratierte Vorlagen** (B4, Entscheidung d) |
| B3 | Hybrid/Ausdauer: überzählige Tage werden mit Körpergewichts-Erholung gefüllt statt mit leichter Ausdauer; der Kraftanteil des Hybridplans wird wie Muskelaufbau dosiert; `InterferenceDetector` läuft nur in der Auswertung, nicht in der Planerzeugung. | Code-Lesung + gemessene Zeilen | **offen**: braucht eine Entscheidung zum Ausdaueranteil (wie viel leichte Ausdauer, welche Modalität), danach eigener PR |
| B4 | Kuratierte Vorlagen haben keine Dosis-/Korridorprüfung; bei ca. 276 von ca. 517 `ExerciseSpec(`-Einträgen fehlt `targetRir:` (Default 2,0; Pause Default 90 s). Kuratierte Anfänger-3-Tage-Vorlagen liegen bei ca. 6–9 effektiven Sätzen je Muskel, also unter der ACSM-Marke (~10). **Umgekehrt** liegen die kuratierten 5-/6-Tage-Splits für Erfahrene (Muskelaufbau, Abnehmen) bei bis zu 28 (5 Tage) bzw. 34 (6 Tage) effektiven Sätzen je Muskel (Schultern: 17–21 direkt + 21–25 indirekt), die 5-Tage-Vorlage enthält RIR 0 (Muskelversagen). Der Deckel R2 gilt nur für erzeugte Pläne; die Absicht „bei Erfahrenen begrenzt die Last das Wochenvolumen, nicht die Tageszahl" (`WeeklyLoadPolicy`) greift bei diesen Vorlagen also nicht. | Textsuche + gemessene Zeilen (Abschnitt 4.2) | **offen, Produktentscheidung (d)**: Die Vorlagen werden in diesem PR weder aufgebläht noch gekürzt; siehe Abschnitt 5 |
| B5 | Nutzersichtbare oder kommentierte Behauptungen ohne Quelle („evidenzbasiert", „laut Schoenfeld-Reviews"). | `MuscleVolumeBucket`, `DeloadManager`, `DashboardView`, `coaching.soft.reEntry.analytical.2` | **teilweise behoben**: Text `coaching.soft.reEntry.analytical.2` (en/de/tr) und drei Kommentare entschärft; offen: Anzeigetexte „Optimal"/„Übervolumen"; Ernährungstexte (`coaching.edu.analytical.2/7`, `coaching.lifestyle.analytical.3`) gehören nicht zur Trainingsplanung und blieben unverändert |
| B6 | Equipment (H1) Das bloße Öffnen des Ausstattungs-Editors in den Einstellungen bestätigte die Gym-Annahme; acht Spezialgeräte wurden dadurch stillschweigend „nicht vorhanden" und konnten Plan-Übungen archivieren. (H2) Individuell ausgeschlossene Geräte galten bei unbestätigter Gym-Annahme nicht, entgegen der eigenen Doku. | Code-Lesung (`TrainingLocationEquipmentEditorView`, `EquipmentPlanningResolver.resolve`) | **behoben** |
| B6b | Equipment, übrige Punkte: (M1) der Generator bevorzugt über den Vielfaltsbonus (0,15) jedes Gerät, das am Tag noch nicht vorkam, und setzte so in Gym-Plänen „Banded Squats", „Band Curls" und „Kettlebell Schulterdrücken sitzend" neben Langhantel, Kurzhantel, Maschine und Kabel (gemessen: alle 12 erzeugten Hybrid-Pläne der 70 Kombinationen); (M2) Vorlagen- und Generatorpfad behandeln unbekannte Spezialgeräte unterschiedlich; (M3) der Wechsel der Umgebung in den Einstellungen überschreibt den Entwurf; (M4) der „+"-Builder bedient das Home-Gym schwächer; (M5) drei abweichende Gym-Standards (`gymFull`, tot: `gymDefault`, `Equipment.defaultWizardSelection`). | Code-Lesung; Messzeilen `P0VOL` (Spalte `Geraete`) und `P0PLAN` | **M1 behoben** (`PlanGenerator.exerciseScore`: Band und Kettlebell bekommen keinen Vielfaltsbonus mehr, bleiben aber wählbar; gemessen in den erzeugten Gym-Plänen: Band 38 → 0, Kettlebell 44 → 12 Übungen, Tabelle 4.3; die verbleibenden 12 sind „Kettlebell Schulterdrücken sitzend" in den Hybrid-Plänen, sie liegen nach Zielpassung und Komplexität auch ohne Bonus vorn, die Ursache wurde nicht weiter untersucht; seit Planwahl P1 entfällt der Bonus ganz und die Kettlebell gehört nicht mehr zur Gym-Annahme, siehe B8); M5 **behoben** (B8); M3 **behoben** (Entwürfe je Ort); M2 und M4 **offen**; Spezialgeräte als „alle Maschinen"? **Entscheidung beim Produktverantwortlichen** |
| B7 | Ersatzübung: Option 1 („nur diese Einheit") existiert nicht, Option 2 („dauerhaft im Plan") nur im Plan-Builder, Option 3 („Gerät ausschließen") nur über die Einstellungen; der `ExerciseAlternativeFinder` lieferte alphabetisch statt nach Nähe, ohne Rangfolge. | Code-Lesung | **teilweise behoben**: Rangfolge im Finder (Bewegungsmuster, Unterart, Gelenkigkeit, Sekundärmuskeln, gewöhnliches vor seltenem Gerät, Schwierigkeit, GIF); die drei Optionen im laufenden Training sind **offen**: sie berühren den Session-Inhaltsvertrag (siehe Abschnitt 5) |
| B8 | Gym-Pläne für Einsteiger (Nutzerbefund: Gym, gemischte Ausstattung, „Push & Pull A"): (1) „Handtuch-Rudern (Türrahmen)" stand neben regulären Zug-Übungen: eine Heim-Notlösung, die nur die `.pullUpBar`-Anforderung erfüllt, ohne dass der Katalog sie als Behelf kennzeichnete; (2) Kettlebell und Widerstandsband zählten zum Gym-Standard: die Editor-Vorbelegung (`gymFull`) und `Equipment.defaultWizardSelection` (alle Kategorien) widersprachen der dokumentierten Regel von `gymDefault` („bleiben bewusst unbekannt"); (3) Einsteiger hatten keine Geräte-Rangfolge, und der Vielfaltsbonus (0,15) schob am Tag noch unbenutzte Gerätearten nach vorn. | Nutzer-Screenshot; Code-Lesung (`PlanGenerator.exerciseScore`, `EquipmentPlanningResolver.resolve`, `ExerciseEligibilityGate`); CI-Ausgabe von `GymEquipmentSelectionTests` (Abschnitt 4.5) | **behoben** (Planwahl P1): `ExerciseTemplateSpec.isImprovised` (Katalog-Merkmal, nur das Handtuch-Rudern) wird im Ranking um 0,5 abgewertet, also nur letzte Ausweichmöglichkeit und nie ausgeschlossen; Einsteiger: Maschine/Kabel +0,08, Kurzhantel +0,04, Langhantel 0 (`PlanGenerator.selectionBias`, reines Ranking, Geübte und Fortgeschrittene unberührt); Vielfaltsbonus entfernt; Gym-Annahme = `UserEquipmentProfile.gymAssumption` (`gymFull` ohne Kettlebell/Band) für Resolver, Editor-Vorbelegung und Assistenten-Vorauswahl, ausdrückliche Wahl hebt sie an (`admitting(categories:)`), Ausschlüsse gewinnen |

## 4. Messung (CI-Lauf 48558809630, Commit `7b5640a9`)

Quelle: `PlanEvidenceReportTests` und `OnboardingPlanRecommendationTests` geben je Szenario eine Zeile `P0ROW|…` bzw. `P0VOL|…` und die angezeigte Empfehlung als `=== P0PLAN …` in das Job-Log der CI aus; dieser Abschnitt ist daraus abgeleitet (Gym-Standardannahme, 45 Minuten, vorsichtiges Risikoprofil, keine Baseline-Einschränkung).

### 4.1 Die 70 gemeldeten Kombinationen (5 Ziele × 7 Tage × Einsteiger/Wiedereinsteiger)

Zelle = Weg und Wochenform: **V** = kuratierte Vorlage, **E** = aus den Antworten erzeugter Plan, `h+e` = harte Tage (Kraft- und Ausdauereinheiten) + Erholungstage. Einsteiger und Wiedereinsteiger haben dieselbe Struktur; sie unterscheiden sich in der Dosierung (Wiedereinsteiger: ein Satz weniger, mehr Reserve, niedrigere Wochenobergrenze).

**Einsteiger**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Kraft | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Abnehmen | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Funktional | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Hybrid | Konflikt | E 2+0 | E 3+0 | E 3+1 | E 3+2 | E 3+3 | E 3+4 |

**Wiedereinsteiger**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Kraft | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Abnehmen | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Funktional | V 1+0 | V 2+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 | V 3+0 |
| Hybrid | Konflikt | E 2+0 | E 3+0 | E 3+1 | E 3+2 | E 3+3 | E 3+4 |

Verteilung: **56 Vorlage, 12 erzeugter Plan, 2 sichtbarer Konflikt, 0 ohne Empfehlung** (Hybrid an einem Tag braucht einen Kraft- und einen Ausdauertag; die Oberfläche nennt den Grund und bietet „auf 2 Tage erhöhen" oder „Ziel ändern").

| Stand | ohne Empfehlung | Vorlage | erzeugt | Konflikt | harte Tage bei 7 freien Tagen |
|---|---|---|---|---|---|
| Original (vor P0) | **38 von 70** | – | – | – | 7 (sieben volle Krafttage) |
| Empfehlungsweg (Commit 37737f81, CI-Lauf 48549400262) | 0 | 26 | 42 | 2 | 4 + 3 Erholung |
| Mit Frequenzregel und Volumendeckel (dieser Lauf) | 0 | 56 | 12 | 2 | 3 (+ 4 Erholung bei erzeugten Plänen; Vorlagen behalten ihre feste Tageszahl) |

**Angezeigte Empfehlung** (Vorlagen-ID bzw. „erzeugt"; Einsteiger und Wiedereinsteiger zeigen dieselbe Vorlage):

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | `full_body_1x` | `full_body_2x` | `full_body` | `full_body` | `full_body` | `full_body` | `full_body` |
| Kraft | `full_body_1x` | `full_body_2x` | `powerlifting_5x5` | `powerlifting_5x5` | `powerlifting_5x5` | `powerlifting_5x5` | `powerlifting_5x5` |
| Abnehmen | `full_body_1x` | `full_body_2x` | `fat_loss_fullbody` | `fat_loss_fullbody` | `fat_loss_fullbody` | `fat_loss_fullbody` | `fat_loss_fullbody` |
| Funktional | `full_body_1x` | `full_body_2x` | `full_body` | `full_body` | `full_body` | `full_body` | `full_body` |
| Hybrid | Konflikt | erzeugt | erzeugt | erzeugt | erzeugt | erzeugt | erzeugt |

Die vollständigen Tagesinhalte der angezeigten Empfehlungen stehen im Bericht `p0_empfehlungen_70_kombinationen.md` (Notizordner dieser Session-Gruppe).

### 4.2 Wochenvolumen je Muskelgruppe (Gym-Standardannahme)

Effektive Sätze je Woche (direkte Sätze + 0,5 × indirekte; Rechenkonvention nach Pelland et al. 2026) über die großen Muskelgruppen (Brust, Rücken, Schultern, Quadrizeps, Beinbeuger, Gesäß, Bizeps, Trizeps): **kleinster–größter Wert**, davor die harten Tage. `V` = Vorlage (wird nur gemessen, nicht gedeckelt), `E` = erzeugter Plan (Deckel: Einsteiger 16, Wiedereinsteiger 12, Erfahrene 20); „–" = kein Kraftanteil (reine Ausdauerwoche).

**Einsteiger**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V h1: 2–8 | V h2: 6–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 |
| Kraft | V h1: 2–8 | V h2: 6–12 | V h3: 6–16 | V h3: 6–16 | V h3: 6–16 | V h3: 6–16 | V h3: 6–16 |
| Abnehmen | V h1: 2–8 | V h2: 6–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 |
| Funktional | V h1: 2–8 | V h2: 6–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 | V h3: 3–12 |
| Hybrid | – | E h1: 2–6 | E h2: 3–9 | E h2: 3–9 | E h2: 3–9 | E h2: 3–9 | E h2: 3–9 |
| Ausdauer | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – |

**Wiedereinsteiger**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V h1: 2–6 | V h2: 4–9 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 |
| Kraft | V h1: 2–6 | V h2: 4–9 | V h3: 5–13 | V h3: 5–13 | V h3: 5–13 | V h3: 5–13 | V h3: 5–13 |
| Abnehmen | V h1: 2–6 | V h2: 4–9 | V h3: 2–9 | V h3: 2–9 | V h3: 2–9 | V h3: 2–9 | V h3: 2–9 |
| Funktional | V h1: 2–6 | V h2: 4–9 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 | V h3: 2–8 |
| Hybrid | – | E h1: 2–4 | E h2: 2–6 | E h2: 2–6 | E h2: 2–6 | E h2: 2–6 | E h2: 2–6 |
| Ausdauer | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – | E h0: – |

**Erfahrene (Mittel)**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V h1: 2–8 | V h2: 6–12 | V h3: 7–19 | V h4: 11–20 | V h5: 7–28 | V h6: 14–34 | V h6: 14–34 |
| Kraft | V h1: 2–8 | V h2: 6–12 | V h3: 6–16 | V h4: 11–20 | E h5: 6–20 | V h6: 14–34 | E h6: 6–20 |
| Abnehmen | V h1: 2–8 | V h2: 6–12 | V h3: 3–12 | V h4: 11–20 | V h5: 7–28 | V h6: 14–34 | V h6: 14–34 |
| Funktional | V h1: 2–8 | V h2: 6–12 | V h0: – | E h4: 12–16 | V h0: – | E h6: 16–20 | E h6: 16–20 |
| Hybrid | – | E h1: 2–6 | E h2: 3–14 | V h2: 3–9 | V h3: 3–12 | V h3: 6–13 | E h3: 4–16 |
| Ausdauer | E h0: – | E h0: – | E h0: – | V h2: 3–9 | V h3: 3–12 | V h3: 6–13 | E h0: – |

**Erfahrene (Fortgeschritten)**

| Ziel | 1 Tag | 2 Tage | 3 Tage | 4 Tage | 5 Tage | 6 Tage | 7 Tage |
|---|---|---|---|---|---|---|---|
| Muskelaufbau | V h1: 2–8 | V h2: 6–12 | V h3: 7–19 | V h4: 11–20 | V h5: 7–28 | V h6: 14–34 | V h6: 14–34 |
| Kraft | V h1: 2–8 | V h2: 6–12 | V h3: 6–16 | V h4: 11–20 | E h5: 6–20 | V h6: 14–34 | E h6: 6–20 |
| Abnehmen | V h1: 2–8 | V h2: 6–12 | V h3: 3–12 | V h4: 11–20 | V h5: 7–28 | V h6: 14–34 | V h6: 14–34 |
| Funktional | V h1: 2–8 | V h2: 6–12 | V h0: – | E h4: 12–16 | V h0: – | E h6: 16–20 | E h6: 16–20 |
| Hybrid | – | E h1: 2–6 | E h2: 3–14 | V h2: 3–9 | V h3: 3–12 | V h3: 6–13 | E h3: 4–16 |
| Ausdauer | E h0: – | E h0: – | E h0: – | V h2: 3–9 | V h3: 3–12 | V h3: 6–13 | E h0: – |

### 4.3 Gerätemischung in der Gym-Standardannahme

| Weg | Pläne | Übungen | Langhantel | Kurzhantel | Körpergewicht | Maschine | Kabel | Kettlebell | Band |
|---|---|---|---|---|---|---|---|---|---|
| Vorlage | 114 | 1676 | 672 | 388 | 156 | 196 | 264 | 0 | 0 |
| erzeugt | 50 | 548 | 124 | 92 | 135 | 103 | 82 | 12 | 0 |


Stand vor Planwahl P1 (Commit `7b5640a9`); die Zahlen danach stehen in Abschnitt 4.5.

### 4.4 Nachweise: welche Tests welche Regel absichern

Alle Tests laufen in der CI, jeweils 0 Fehler: Stand PR 331 3138 Tests im Paketlauf plus 116 im Plan-Qualitätsbericht (Lauf 48558809630); Stand Planwahl P1 3156 plus 116 (Lauf 48628594574).

| Anforderung | Test |
|---|---|
| Alle 70 Kombinationen bekommen eine zielgerechte Empfehlung | `OnboardingPlanRecommendationTests.testTheSeventyReportedCombinationsAllGetAGoalFittingRecommendation` |
| Ganzer Onboarding-Raum (Ziele, Tage, Tracks, Ausstattungen): Plan oder auflösbarer Konflikt, nie „Kein Plan" | `testEveryOnboardingCombinationGetsAFittingPlanOrAResolvableConflict`, `testEveryOnboardingCombinationHoldsForEveryBaselineBand` |
| Freie Tage ≠ harte Einheiten, Erholung zwischen den harten Tagen | `testWeeklyLoadPolicyRecommendsFewHardDaysAndFillsTheRestWithRecovery`, `testActiveRecoveryLayoutSpreadsRecoveryBetweenHardDays`, `testStarterWithMoreFreeDaysThanRecommendedGetsThreeHardDaysAndRecoveryBetween`, `testFrequencyDeviationIsReportedOnlyWhereTheRecommendationIsBelowTheFreeDays` |
| Wochenvolumen wächst nicht mit den freien Tagen, Deckel je Muskel | `testWeeklyVolumeStopsGrowingOnceTheHardDayCapIsReached`, `testGeneratedWeeklyVolumeStaysUnderTheCeilingWhereItCanBeReduced` |
| Dosierung ohne Stapelung (Wiedereinsteiger, sanfte Woche, „sehr niedrig") | `testGeneratedPlanKeepsTheDosingRulesWithoutStackingReductions`, `testReturnerRecommendationIsDosedLowerThanStarterOnTheSamePlan`, `ReturnerDosingTests`, `BaselineDosingTests` |
| Gym ohne Pflicht-Erfassung, individuelle Ausschlüsse haben Vorrang | `testGymAssumptionNeverPlansAnExerciseOfAnExcludedDevice`, `EquipmentPlanningContextTests` (Ausschluss überlagert die Annahme, bestätigtes Profil ersetzt sie vollständig) |
| Ersatzübungen nach Nähe, Spezialgerät nie vor gleichwertigem gewöhnlichem Gerät | `ExerciseAlternativeFinderTests.testAlternativesAreRankedByClosenessToTheOriginalNotAlphabetically`, `testSpecialtyEquipmentIsNeverRankedAheadOfAnOtherwiseEquivalentOrdinaryExercise` |
| Planwahl P1: Einsteiger-Rangfolge Maschine/Kabel > Kurzhantel > Langhantel nur als Ranking, Behelfsübung nur als letzte Ausweichmöglichkeit, Kettlebell/Band nur auf ausdrückliche Wahl (Ausschlüsse gewinnen), kein Vielfaltsbonus, Heim-Training unverändert, vollständige Pläne über Ziele/Tage/Erfahrung | `GymEquipmentSelectionTests`, `EquipmentPlanningContextTests`, `OnboardingPlanMatrixTests.testGymAssumptionSeedsTheBuilderWithEveryEquipmentCategoryExceptKettlebellAndBand` |
| Ortswechsel mit Ersatz in alle Richtungen: Kompatibilität nach Geräteanforderung je Ort, jede Alternative existiert, ist aktiv und am Zielort nutzbar, Heim-Suche nie schwerer und mit gleichem Muskel/Bewegungsmuster, keine Dublette im Tag, Cardio-Geräte → Außen-Cardio | `LocationSwitchAlternativesTests`, `EquipmentCompatibilityRegressionTests`, `PlanEnvironmentMigratorTests` (SwiftData), `NoEquipmentAlternativesCompatibilityTests` |
| Tagesnamen wiederholter Tage zählen in Wochenreihenfolge hoch (Name und Schlüssel gekoppelt) | `PlanGeneratorTests.testRepeatedDayTitlesCountUpInWeekOrder` |
| Unterarm-Übungen schlagen die passende echte Bizepsübung nie, der Handgelenk-Roller braucht ein Gewicht | `ExerciseLibraryDataTests.testForearmExercisesNeverOutrankTheMatchingRealCurl`, `testWristRollerRequiresAWeight` |
| Vorschau = Speicherung = „Neu rechnen", Nutzerdaten unberührt | `OnboardingGeneratedPlanPersistenceTests` (SwiftData) |
| Die App ruft denselben Empfehlungsweg wie die Matrix, alle Texte in DE/EN/TR | `testOnboardingViewUsesTheSharedRecommendationPathForEveryOutcome`, `testNewOnboardingTextsExistInAllThreeLanguagesWithMatchingPlaceholders` |
| Die Messung selbst stimmt (bekannter Plan → bekannte Zahlen) | `PlanEvidenceReportTests` |

**Nicht durch Tests belegt:** Ersatzübung im laufenden Training (Option 1–3; nicht umgesetzt, siehe Abschnitt 5), das Verhalten der Onboarding-Oberfläche auf einem Gerät (Karte „Training und Erholung", Gym-Hinweisseite) und die praktische Abnahme im Simulator bzw. auf dem iPhone.

### 4.5 Nach Planwahl P1 (CI-Lauf 48628594574, Commit `2d61daf9`)

Dieselbe Messung wie 4.3 (Gym-Standardannahme, nur die erzeugten Pläne; die 114 Vorlagen-Pläne bleiben unverändert: 1676 Übungen, Kettlebell 0, Band 0). Die 50 erzeugten Pläne enthalten 22 reine Ausdauerpläne ohne Krafteinheit; die Zeilen zählen die 28 Pläne mit Kraftanteil.

| Erfahrung | Stand | Pläne | Übungen | Langhantel | Kurzhantel | Körpergewicht | Maschine | Kabel | Kettlebell | Band |
|---|---|---|---|---|---|---|---|---|---|---|
| Einsteiger/Wiedereinsteiger | vorher | 12 | 156 | 10 | 22 | 45 | 45 | 22 | 12 | 0 |
| Einsteiger/Wiedereinsteiger | nachher | 12 | 156 | 0 | 12 | 0 | 90 | 54 | 0 | 0 |
| Geübte/Fortgeschrittene | vorher | 16 | 392 | 114 | 70 | 90 | 58 | 60 | 0 | 0 |
| Geübte/Fortgeschrittene | nachher | 16 | 392 | 242 | 48 | 86 | 6 | 10 | 0 | 0 |

Beispiel: Gym ohne eigene Angaben, Einsteiger, Hybrid, 3 Tage, 45 Minuten (der Fall aus dem Fehlerbericht).

| Tag | Vorher | Nachher |
|---|---|---|
| Ganzkörper 1 | Flyes flach (KH), Dip (assistiert), Glute Bridge (BW), Handtuch-Rudern (Türrahmen), Kabel-Kniebeuge (Gegengewicht), Kettlebell Schulterdrücken sitzend, Klimmzug (assistiert) | Pec Deck (Butterfly), Beinstrecker, Cable Pull-Through, Dip (assistiert), Kabel Seitheben, Latzug (eng), Preacher Curl (Maschine) |
| Ganzkörper 2 | Kreuzheben (KH), Ausfallschritte (BW), Beinbeuger liegend, Dip (assistiert), Handgelenk-Curl (LH), Kabel Seitheben, Plank | Kabelrudern sitzend, Beinbeuger liegend, Dip (assistiert), Goblet Squat, Kabel Curl, Schulterdrücken (Maschine), Kabel Crunch |

Befunde:

- **Einsteiger:** Maschine und Kabel stellen 92 % der Übungen (vorher 43 %); keine Behelfsübung, keine Kettlebell, kein Band. Körpergewicht und Langhantel fallen bei Einsteigern auf null, weil sie keinen Rangbonus bekommen und für jeden Muskel eine Maschinen-/Kabelübung vergleichbarer Eignung existiert (Plank → Kabel Crunch). Das ist ein reines Ranking: ohne Maschinen/Kabel (Test „nur Langhantel") bleibt die Langhantel möglich.
- **Geübte/Fortgeschrittene:** keine Geräte-Vorliebe, aber ohne Vielfaltsbonus entscheidet allein die Zielpassung, und die liegt bei Mehrgelenksübungen meist bei der Langhantel: Langhantel 29 % → 62 %, Maschine + Kabel 30 % → 4 % der Übungen. Das folgt aus dem entfernten Bonus (Entscheidung f), nicht aus der Einsteiger-Präferenz.
- **Planqualität unverändert:** 70 gemeldete Kombinationen: 2 Konflikte, 12 erzeugt, 56 Vorlage (vorher wie nachher); die Qualitätsprüfung meldet keine leeren Tage, fehlenden Muskeln oder Bewegungsmuster im Raster aus Ziel × 1–6 Tage × Erfahrung.

### 4.6 Ortswechsel mit Ersatz in alle Richtungen (Issue 335; CI-Lauf 48678970141, Commit `a376b335`)

**Befund.** Beim Wechsel des Trainingsorts (Gym → Zuhause → ohne Geräte und zurück) tauschte die App kaum Übungen: `isCompatible` lehnte an jedem Nicht-Gym-Ort jede Übung mit Geräteanforderung ab. 234 von 322 Katalogübungen galten als „inkompatibel", obwohl 118 davon in einer Geräteklasse liegen, die im Home-Gym erlaubt ist; 25 Schlüssel der Alternativen-Tabelle hatten keine Katalogübung. Ergebnis vorher: zuhause nur 5 Übungen mit Ersatz (229 blieben unverändert im Plan), ohne Geräte 42 (192 blieben).

**Änderung.**

- Die Kompatibilität folgt der Geräteanforderung gegen eine feste Annahme je Ort (zuhause: Kurzhanteln, Kettlebell, Band; ohne Geräte: nichts), statt jede Übung mit Anforderung zu sperren.
- Alternativen-Tabelle bereinigt (jetzt 81 Schlüssel; 24 Schlüssel ohne Katalogübung korrigiert oder entfernt; jedes Ziel ist aktiv und am Zielort nutzbar). Cardio-Geräte werden zu Easy Run / Radfahren (outdoor) / Gehen, Brustpressen und Flyes gibt es auch zuhause.
- Ohne kuratierten Eintrag sucht `ExerciseLibraryData.resolveAlternative(forExerciseName:targetEnvironment:excluding:)` dieselbe Muskelgruppe und dasselbe Bewegungsmuster, nie eine schwerere Übung, Gerät vor Band vor Kettlebell. Kein Ersatz erzeugt eine Dublette im selben Tag.
- `PlanEnvironmentMigrator` übernimmt beim Tausch die Cardio-Felder (Cardio-Kennzeichen, Sportart, Ziele); die Vorschau (`previewMigrateAll`) und die Migration benutzen dieselbe Auflösung.

**Messung** (`LocationSwitchAlternativesTests.testPrintOutcomeCountsPerEnvironment`, alle 317 aktiven Katalogübungen, Quellort Gym):

| Zielort | bleibt kompatibel | kuratierter Ersatz | Heim-Suche | ohne Ersatz (Hinweis, Übung bleibt) |
|---|---|---|---|---|
| Zuhause | 148 | 66 | 93 | 10 |
| ohne Geräte | 82 | 68 | 0 | 167 |

Vorher (Abschnitt „Befund"): zuhause 5 Ersatz / 229 unverändert, ohne Geräte 42 / 192.

**Bewusst nicht geändert.** Ohne jedes Gerät bleiben Zug- und Maschinenübungen ohne gleichwertiges Körpergewichts-Pendant ohne Ersatz (die App warnt, statt eine andere Bewegung unterzuschieben; `testNoEquipmentNeverTurnsAPullIntoAnotherMovement`, `HyperextensionAuditRegressionTests`).

**Nicht belegt:** das Verhalten der Oberfläche beim Ortswechsel auf einem Gerät; die SwiftData-Tests des Migrators laufen in der CI, nicht lokal.

### 4.7 Planaudit über Ziel, Ausstattung, Erfahrung und Tage (Audit-Lauf `48684659091`, alle 2352 Zeilen erfasst)

**Vorgehen.** Ein reiner Druck-Test (`PlanSensibilityAuditTests`, nur auf dem Audit-Branch `scratch/plan-audit-after-a`, nicht im Produkt) erzeugt über denselben Empfehlungsweg wie die Matrix jede Kombination aus 6 Zielen × 7 Ausstattungen × 4 Erfahrungsprofilen × 1–7 Tagen × 2 Wegen (Empfehlung bzw. Plan-Builder) = 2352 Pläne bei 45 Minuten Sitzungsdauer. Die Bewertung läuft außerhalb des Tests gegen den Katalog (Gerätemix, Bewegungsmuster, Tagesnamen, Wiederholungen, Behelfsübungen, Erfahrungsniveau, Dosierung).

**Behoben (Commit `a376b335`).**

| Befund | Vorher | Nachher | Absicherung |
|---|---|---|---|
| Tagesnamen eines Plans nicht in Wochenreihenfolge („Ganzkörper 1, 3, 2"): die Namen wurden vor dem Verteilen der Tage vergeben | 1067 von 2059 erzeugten Plänen (52 %) | 0 von 2060 | `renumberedInWeekOrder` in `PlanGenerator.generate`, `testRepeatedDayTitlesCountUpInWeekOrder` |
| Unterarm-Übungen („Handgelenk-Curl …") ersetzten die Bizepsübung, weil die Katalog-Ermüdungsfaktoren sie über die kuratierten Isolationsübungen hoben | 871 Pläne, davon 446 ohne jede echte Bizepsübung | 18 (alle „Home-Gym nur Kurzhanteln", jeweils mit echter Bizepsübung) | eigene niedrige Ermüdungsfaktoren; `Handgelenk-Roller` verlangt eine Kurzhantel; `testForearmExercisesNeverOutrankTheMatchingRealCurl`, `testWristRollerRequiresAWeight` |

**Geprüft, ohne Befund.** Keine zwei fast gleichen Übungen (gleicher Muskel und gleiches Bewegungsmuster) am selben Tag; keine Sprung-/Impact-Übung in erzeugten Plänen für Einsteiger/Wiedereinsteiger; keine assistierten oder Knie-Varianten in Plänen für Fortgeschrittene mit Gym; Verdikt und Konfliktgründe sind durch die Korrekturen unverändert (Vorlage/erzeugt/Builder bleiben stabil, 28 Konflikte = Hybrid-Ziel mit einem freien Tag).

**Offene Produktentscheidungen aus dem Audit (nicht geändert, weil sie Regeln aus #331/#334 berühren).**

- **(h) Wiederholungsbereich im Ziel Kraft.** Der Zielkorridor 5–8 Wiederholungen bei RIR 1 gilt für alle Übungen des Plans, auch für Isolations- und Körpergewichtsübungen („Wadenheben (BW) 3×7–8 @1"): von 6208 Kraftübungen der Kraftpläne liegen 1901 Isolationsübungen und 1787 Körpergewichtsübungen (ohne Druck/Zug) im Bereich ≤ 8. Der Grund ist die eine Dosis je Ziel (`DosingExplanationTests`, `PlanCoverageLogicTests`, `prescriptionProblem`). Empfehlung: Zubehörübungen im Basisbereich (z. B. 8–12) mit RIR +1, schwere Mehrgelenksübungen mit Gewicht (nicht Körpergewicht/Band) behalten den Kraftbereich; das ändert die Dosisregel und braucht deshalb die Entscheidung.
- **(i) Vorlagen-Pfad in der Gym-Annahme.** Die kuratierten Vorlagen (Pfad „Vorlage") sind von Planwahl P1 unberührt: Einsteiger/Wiedereinsteiger bekommen dort 40 % Langhantel, 23 % Kurzhantel, 19 % Kabel, 8 % Maschine, 7 % Körpergewicht (732 Übungen); einzelne Vorlagen bestehen ganz oder an einzelnen Tagen aus Langhantelübungen (`full_body_2x` Tag A, `fat_loss_fullbody`, `hybrid_beginner`). Gleiche Ranking-Regel wie P1 auch für Vorlagen, oder diese Vorlagen Einsteigern nicht mehr empfehlen?
- **(j) `crossfit_weighted` für Einsteiger.** Einsteiger und Wiedereinsteiger in der Gym-Annahme bekommen bei „Abnehmen" und „Funktional" mit 3–7 Tagen die Vorlage `crossfit_weighted` (AMRAP/EMOM, Thruster, Burpees, Kettlebell Swing); damit kommen Kettlebell-Übungen über den Vorlagen-Pfad doch in die Gym-Annahme. Soll die Vorlage für Einsteiger gesperrt werden?
- **(k) Wiederholte Übungen bei kleinen Pools.** Bei ≥ 3 Krafttagen wiederholen 444 von 1060 Plänen mindestens eine Übung an jedem Krafttag (Dip (assistiert) 147, Pike-Liegestütze 137, Preacher Curl (Maschine) 101, Band Curls 101, Wadenheben (BW) 70). Ursache sind kleine Übungspools für Heim-/Band-/Maschinen-Ausstattungen; die Pläne tragen einen sichtbaren Hinweis. Keine Änderung ohne mehr Katalogübungen.
- **Erfahrene/Fortgeschrittene mit Gym:** Langhantel 58 % der Übungen in erzeugten Plänen, im Plan-Builder bei Fortgeschrittenen 69 % (Entscheidung (f), siehe 4.5).
- **Rückenstrecker in „Ohne Equipment".** `Hyperextension` und `Rückenstrecken (Boden)` bleiben nach der Policy aus Issue 34 (`HyperextensionAuditRegressionTests`) ohne Geräteanforderung.

## 5. Maßnahmenplan

**In PR #331 umgesetzt:** gemeinsamer Empfehlungsweg (Vorlage → erzeugter Plan → sichtbarer Konflikt), Frequenzregel R1 samt Bestätigung im Onboarding, Wochenvolumen-Deckel R2 (folgt derselben einen Wiedereinstiegs-Entscheidung wie die Dosierung: Wiedereinsteiger **oder** sanfte erste Woche → Obergrenze 12), Gym-Annahme respektiert Ausschlüsse und wird von den Einstellungen nicht mehr unbemerkt bestätigt (B6), Band/Kettlebell ohne Vielfaltsbonus (M1), Ranking der Ersatzübungen, entschärfte Texte (B5), Messung (`PlanEvidenceReportTests`), neue Tests.

**In Planwahl P1 umgesetzt (eigener PR, auf #331 gestapelt, B8):** Behelfsübungen nur als letzte Ausweichmöglichkeit (`isImprovised`), Einsteiger-Rangfolge Maschine/Kabel > Kurzhantel > Langhantel als reines Ranking, Gym-Annahme ohne Kettlebell/Widerstandsband (`gymAssumption`; ausdrückliche Wahl zählt, Ausschlüsse gewinnen), Vielfaltsbonus entfernt, Regressionsmatrix `GymEquipmentSelectionTests`.

**Im Ortswechsel-/Planaudit-PR umgesetzt (Issue 335, auf Planwahl P1 gestapelt):** Ersatz in alle Richtungen beim Wechsel des Trainingsorts (4.6), Tagesnamen in Wochenreihenfolge und Unterarm-Übungen nicht mehr als Bizeps-Ersatz (4.7).

**Offen, in dieser Reihenfolge:**
1. **Ersatzübung im laufenden Training (B7).** Die laufende Einheit trägt ihren eigenen eingefrorenen Inhalt (`TrainingDayContentSnapshot`, `SessionContentResolver`): Anzeige und Zielwerte kommen aus dem Snapshot-Eintrag, Sätze werden gegen die Live-`Exercise` geloggt. Ein Ersatz „nur für diese Einheit" braucht eine Erweiterung dieses Vertrags (Übungsname im Eintrag ≠ Live-Übung), und ein Ersatz „dauerhaft im Plan" mitten in der Einheit lässt die archivierte Original-Übung als `removedFromLiveDay` zurück. Vor jeder Umsetzung muss geklärt sein, unter welchem Namen Sätze, Verlauf und persönliche Rekorde der Ersatzübung geführt werden (nie die des Originals überschreiben). Das lässt sich ohne Simulator/Gerät nicht verlässlich prüfen und ist deshalb ein eigener PR mit eigener Abnahme. Bausteine, die bereits stehen: Ranking im Finder, Archivierungsmuster aus `PlanEquipmentAdaptationApplier.apply` (Original archivieren, neue `Exercise` über `ProgramInstantiator.makeExercise`, `swappedFromOriginal`), Ausschluss über `UserEquipmentProfile` (`.unavailable`, wirkt jetzt auch bei unbestätigter Gym-Annahme).
2. **Hybrid/Ausdauer getrennt bewerten (B3)** nach Entscheidung zum Ausdaueranteil.
3. **Übrige Equipment-Punkte (M2–M5):** einheitliche Behandlung unbekannter Spezialgeräte in Vorlagen- und Generatorpfad, Home-Gym im „+"-Builder. (M3, der Entwurf beim Umgebungswechsel, ist mit Entwürfen je Ort erledigt. M5, die Gym-Standards, ist mit Planwahl P1 erledigt; übrig bleibt das nur in Tests genutzte `gymDefault`.)
4. **Anzeigetexte „Optimal"/„Übervolumen" (R12)** umbenennen (Produktentscheidung, betrifft den Progress-Tab).

**Entscheidungen beim Produktverantwortlichen:** (a) zählen Spezialgeräte (Smith-Maschine, GHD, Landmine, Trap-Bar) zu „allen Maschinen" der Gym-Annahme? Aktuell nein: sie bleiben „unbekannt" und werden nicht bevorzugt; (b) Umbenennung der Volumen-Anzeige (R12); (c) ob die Wiedereinsteiger-Obergrenze 12 effektive Sätze beibehalten wird; (d) **Erfahrene mit 5–6 freien Tagen:** Vorlage nur dann empfehlen, wenn ihr Wochenvolumen die Obergrenze (20) einhält, sonst den erzeugten, gedeckelten Plan. Kleinste Änderung: eine Prüfung im `OnboardingPlanRecommender`. Folge: kuratierte 5-/6-Tage-Splits werden Erfahrenen im Onboarding nicht mehr vorgeschlagen (bleiben im Katalog), und Wiedereinsteiger-Kraft (13 > 12 effektive Sätze) wechselt von der Vorlage auf einen erzeugten Plan. Ohne diese Entscheidung steigt das Volumen Erfahrener mit den freien Tagen weiter (14–34 effektive Sätze bei 6 Tagen). (e) **Behelfsübungen** (Planwahl P1): der Generator kennt die Umgebung nicht, die Abwertung gilt daher auch in Heim-Plänen (ein Handtuch-Rudern bleibt dort wählbar, wenn es die einzige Zug-Übung ist): nur für Gym-Pläne? (f) **Vielfaltsbonus** ganz entfernt statt nur abgeschwächt (Ticket D). Folge laut 4.5: Geübte/Fortgeschrittene bekommen überwiegend Langhantel (62 % der Übungen, vorher 29 %). Soll es für sie wieder mehr Mischung geben: ein sehr schwacher Bonus nur für Hauptgeräte (Maschine, Kabel, Kurzhantel), eine Zeile in `PlanGenerator.exerciseScore`. (h)–(k) aus dem Planaudit, siehe 4.7 (Wiederholungsbereich im Ziel Kraft, Gerätemix der Vorlagen für Einsteiger, `crossfit_weighted` für Einsteiger, wiederholte Übungen bei kleinen Pools). (g) **Bestehende Profile:** bereits bestätigte Ausstattungen mit Kettlebell/Band bleiben unverändert (keine Migration).

## 6. Nicht geprüft

- Volltexte der Quellen sind nur zum Teil gelesen (ACSM: erste ca. 40.000 Zeichen; Pelland, BJSM: nur Abstract). Aussagen darüber hinaus sind **nicht** belegt.
- Kein Test lief lokal (nur Typprüfung von Core und Tests); die Testläufe und Messzeilen stammen aus der CI. Der Simulator (macbox) stand nicht zur Verfügung, die Abnahme auf dem iPhone steht aus.
- Der Planaudit (4.7) deckt 45 Minuten Sitzungsdauer, die Standard-Ausdauermodalität je Ziel und die 7 Ausstattungen der Matrix ab; andere Dauern und freie Ausstattungskombinationen sind nicht durchgespielt.
- Die Inventur der Dosisregeln stammt aus einer Code-Lesung mit Stichproben; Zahlen im Code (Zeilenzählungen wie „276 von 517") sind Textsuchen, keine Parser-Ergebnisse.
