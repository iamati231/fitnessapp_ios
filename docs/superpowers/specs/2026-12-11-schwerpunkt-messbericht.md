# Schwerpunkt-Messbericht (Phase A)

> CI-Run: https://github.com/iamati231/fitnessapp_ios/actions/runs/48906427255  
> Branch: `feat/schwerpunkt-messbericht` → PR [#350](https://github.com/iamati231/fitnessapp_ios/pull/350)  
> Datum: 2026-12-12  
> Methode: `PlanRegionShare` via `PlanMuscleVolume`, alle `MuscleGroup`-Direktsätze gruppiert nach `MuscleRegion`

---

## 1. Vorlagen (Kraft, n=24)

4 AMRAP/Zirkel-Vorlagen (`crossfit_bodyweight_rx`, `crossfit_bodyweight_scaled`, `crossfit_weighted`, `kettlebell_complexes`) haben Kraft-Übungen, aber keine Direktsätze — das ist korrekt.

| Vorlage | Tage | Unten | Oben | Rumpf | GesäßDirekt | GesäßEffektiv |
|---------|------|-------|------|-------|-------------|----------------|
| full_body | 3 | 31% | 69% | 0% | 3 | 6.0 |
| full_body_3x_experienced | 3 | 24% | 76% | 0% | 3 | 9.0 |
| fat_loss_fullbody | 3 | 23% | 78% | 0% | 3 | 6.0 |
| home_gym_hero | 3 | 34% | 61% | 5% | 3 | 11.5 |
| bodyweight_mastery | 3 | 26% | 51% | 23% | 3 | 6.5 |
| push_pull_legs | 6 | 33% | 67% | 0% | 4 | 14.5 |
| push_pull_legs_7x | 7 | 33% | 67% | 0% | 4 | 14.5 |
| upper_lower | 4 | 43% | 57% | 0% | 3 | 11.5 |
| arnold_split | 6 | 31% | 69% | 0% | 4 | 13.0 |
| bro_split | 5 | 23% | 77% | 0% | 3 | 10.5 |
| powerlifting_5x5 | 3 | 34% | 66% | 0% | 0 | 8.0 |
| powerlifting_3x5 | 3 | 33% | 67% | 0% | 0 | 6.0 |
| football_athletic | 2 | 47% | 35% | 18% | 0 | 6.0 |
| hybrid_beginner | 4 | 26% | 61% | 13% | 0 | 3.0 |
| hybrid_balanced | 5 | 30% | 63% | 8% | 3 | 7.5 |
| hybrid_performance | 6 | 31% | 69% | 0% | 0 | 6.5 |
| kettlebell_beginner | 3 | 33% | 33% | 33% | 0 | 3.0 |
| kettlebell_advanced | 3 | 29% | 71% | 0% | 0 | 2.0 |
| full_body_1x | 1 | 40% | 50% | 10% | 2 | 5.0 |
| full_body_2x | 2 | 38% | 62% | 0% | 3 | 8.5 |
| home_gym_1x | 1 | 41% | 45% | 14% | 3 | 6.0 |
| home_gym_2x | 2 | 41% | 48% | 10% | 3 | 7.5 |
| bodyweight_2x | 2 | 44% | 33% | 22% | 3 | 7.5 |
| bodyweight_1x | 1 | 43% | 43% | 14% | 3 | 6.0 |

**Mittel (n=24):** Unten=34%, Oben=59%  
**7 Vorlagen ohne direktes Gesäßtraining:** powerlifting_5x5/3x5, football_athletic, hybrid_beginner/balanced/performance, kettlebell_beginner/advanced

---

## 2. Generierte Pläne

- **Gesamt-Zellen:** 7 Tage × 5 Ziele × 3 Orte × 3 Spuren = 315 Kombinationen
- **Ohne Direktsätze:** 63 (endurance-Ziel → AMRAP/Zirkel-Format, kein Direktsatz-Anspruch)
- **Analysiert:** 306 Pläne mit Direktsätzen

**Gesamt-Mittel:** Unten=39%, Oben=53%

**Nach Trainingsort:**
| Ort | Mittel Unten | Mittel Oben |
|-----|-------------|-------------|
| gym | 32% | 62% |
| homeGym | ~39% | ~53% |
| noEquipment | ~44% | ~44% |

**Nach Ziel:**
| Ziel | Mittel Unten |
|------|-------------|
| hypertrophy | 40% |
| strength | ~38% |
| weightLoss | ~38% |
| functional | ~38% |
| endurance | 0 (AMRAP) |

**Verteilung Unten-Anteil (n=306):**
| Bereich | Anzahl | Anteil |
|---------|--------|--------|
| <30% | 51 | 16,7% |
| 30–34% | 64 | 20,9% |
| 35–39% | 39 | 12,7% |
| 40–44% | 65 | 21,2% |
| ≥45% | 87 | 28,4% |

→ **37,6% der Pläne (115/306) haben unter 35% Unterkörper-Anteil.**

---

## 3. Befund für das Schwerpunkt-Feature

### Oben-Bias ist systemisch

Gym-Pläne sind mit 32% Unten / 62% Oben am stärksten oberlastig — vermutlich weil Maschinen/Kabel viele isolierte Oberkörper-Übungen ermöglichen. noEquipment landet mit 44%/44% fast ausgewogen.

### Ziel-Vergleich für Schwerpunkt

| Schwerpunkt-Wunsch | Aktuell (erzeugt) | Ziel-Bereich | Delta |
|-------------------|-------------------|--------------|-------|
| Ausgewogen (50/50) | 39% / 53% | 48–52% / 48–52% | +11pp Unten nötig |
| Unterkörper (60%) | 39% / 53% | 58–62% / 38–42% | +21pp Unten nötig |
| Oberkörper (60%) | 39% / 53% | 38–42% / 58–62% | schon fast erfüllt (Gym) |

### Gesäß-Lücke

7 Vorlagen haben gesaessDirekt=0 — ein Schwerpunkt "Unterkörper" kann das effektiv nicht erfüllen, wenn Squats/Deadlifts als einzige Unterkörper-Übungen vorkommen und Gesäß nur indirekt trainiert wird. Das ist beim Stärken-Modus (powerlifting) bewusst so, bei hybrid/kettlebell aber vermutlich eine Lücke.

### endurance-Ziel

Alle endurance-Pläne haben totalDirectSets=0 (AMRAP/Zirkel-Format). Ein Schwerpunkt-Signal ist hier sinnlos — entweder ausnehmen oder eigene Schwerpunkt-Logik für Cardio-Pläne entwickeln.

---

## 4. Offene Entscheidung S1 (Tor für Phase B)

**S1:** Welche Schwerpunkt-Ziele sollen in Phase B gebaut werden, und mit welchem Mechanismus?

| Option | Mechanismus | Aufwand | Risiko |
|--------|-------------|---------|--------|
| A) Gewichtungsboost | Übungen mit `MuscleRegion.lower/.upper` erhalten Bonus beim Generator | Mittel | Pläne weichen vom trainierten Profil ab |
| B) Vorlage-Filter | Nur Vorlagen wählen, die >= X% Unten/Oben haben | Gering | Kleine Auswahl, keine Generatoren betroffen |
| C) Hybrid | Generator bekommt Schwerpunkt-Ziel als Input, Vorlage-Filter als Fallback | Hoch | Komplexität, aber vollständig |

**Empfehlung:** Option B für Phase B1 (MVP, Vorlagen), dann A/C als Phase B2 (Generator).

---

*Generiert aus CI-Run 48906427255 (`PlanFocusReportTests`), 2026-12-12*
