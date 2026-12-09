# DEL-??? Doppelreduktion nach Absence-Deload verhindern

## Status
**Umgesetzt mit #318 (Punkt 3)** als Zeitfenster-Variante von **Option B**, ohne neuen Zustand.

`ProgressionApplicator` liest den vorhandenen Zeitstempel `AbsenceDeload.lastAppliedKey`. Liegt der letzte
Absence-Deload weniger als `AbsenceDeload.reapplyCooldownDays` (14) Tage vor dem Ende der Session
(`ComebackAdvisor.isWithinReturnWindow`), wird ein Abwärts-Verdikt (`.deload`) zum Halten — **aber nur pro Übung
und nur bei Rückkehr-Schwäche** (`ComebackAdvisor.holdsDeloadAsReturnNoise`). Die erste Fassung hielt im ganzen
Fenster *jedes* Abwärts-Verdikt aller Übungen fest; das widersprach dem Abschnitt „Warum nicht einfach sperren?“
(echte Überlastung muss weiter gesenkt werden). Gehalten wird nur, wenn **alles** zutrifft:

1. Die Session liegt im Fenster.
2. **Diese Übung wurde tatsächlich reduziert**: ihre Last liegt unter der Last der letzten Session vor der
   Absence-Reduktion (aus den `ExerciseLog`s der Übung abgeleitet, kein neuer Zustand). Ohne Vor-Pausen-Historie
   oder bei gleicher/höherer Last gilt das Abwärts-Verdikt wie immer.
3. Das Versagen ist **nicht deutlich**: kein Satz bis zum Versagen bei höchstens der Hälfte der Mindestwiederholungen
   (`ComebackAdvisor.isClearFailure`; 5er-Untergrenze: 2 oder weniger, 8er-Untergrenze: 4 oder weniger).
4. Das Versagen ist **nicht wiederholt**: in keiner früheren Session seit der Reduktion wurde die Untergrenze schon
   bis zum Versagen verfehlt. Das erste knappe Verfehlen ist Rückkehr-Schwäche, das zweite echte Überlastung.

Aufwärts-Verdikte und Sessions ohne Absence-Deload laufen unverändert. Die Entscheidung hängt an den Logs und am
Zeitstempel, nicht am geänderten `suggestedWeight` — `evaluateOnly` (Replay) sagt nach `apply` dasselbe. Die
Szenarien unten sind getestet in `ReturnWindowDeloadTests` (Regel) und `ProgressionApplicatorTargetRIRTests`
(Verdrahtung). Der Zeitstempel ist der Marker des Schreibers selbst; die Frage nach dem „letzten Schreiber“ aus
Option B stellt sich dadurch nicht.

Mit demselben Review: **eine Reduktion erhöht nie ein Gewicht.** `ProgressionEvaluator.weightAfterDeload` (eine
Schrittweite weniger, nie unter eine Schrittweite, `nil` bei Gewicht ≤ Schrittweite) ersetzt das alte
`max(Schritt, Gewicht − Schritt)` im Applicator, das aus 2,0 kg bei Schrittweite 2,5 ein „Deload“ auf 2,5 kg machte.
Dasselbe gilt für `ComebackAdvisor.reducedWeight` (Ergebnis ≤ Ausgangsgewicht) und `DeloadManager.startDeload`
(Übung bleibt unberührt, wenn sich nichts senken lässt).

Nicht umgesetzt: Option A (Session-Zähler, weiterer Shared-State) und Option C (RIR-Puffer statt
Gewichtssperre). Offen, falls ein 14-Tage-Fenster fachlich nicht genügt (z. B. bei seltenem Training, wenn nur
eine Session ins Fenster fällt) — dann ist ein Zähler (A) die nächste Stufe.

Der Rest dieses Dokuments ist der ursprüngliche Klärungsstand (Historie).

## Problem

`AbsenceDeload.apply` reduziert Gewichte und speichert keinen
`deloadOriginalWeight`-Snapshot (absichtlich, da der alte Stand nach
Wochen Pause keine gültige Referenz mehr wäre). Das bedeutet:

- Der Schutz in `ProgressionApplicator`, der `.increaseWeight` bei
  gesetztem `deloadOriginalWeight` vetiert, greift hier **nicht**.
- Auch der umgekehrte Fall ist nicht geschützt: zeigt ein Nutzer nach der
  Rückkehr ein `.decreaseWeight`-Verdikt (weniger Wiederholungen als die
  untere Grenze), schreibt `ProgressionApplicator` eine **weitere Reduktion
  auf das bereits reduzierte Comeback-Gewicht**.

## Vollständiger Ablauf heute

```
AbsenceDeload.apply(factor: 0.85)
  → exercise.suggestedWeight = reducedWeight(...)   // z. B. 100 → 85 kg
  → kein deloadOriginalWeight                       // bewusst leer

Nächste Session: Nutzer schafft nur 6 Reps (Untergrenze 8)
  → ProgressionEvaluator → .decreaseWeight
  → ProgressionApplicator.apply → suggestedWeight = 82.5 kg   // 2. Reduktion
```

Eine dritte Reduktion durch den nächsten schlechten Tag ist ebenfalls möglich.

## Unterschiede der drei Reduktionspfade

| Pfad | Signal | Snapshot? | Timer? | Endet wie? |
|---|---|---|---|---|
| Overreaching-Deload | steigende CNS-Last + hartes Gefühl | `deloadOriginalWeight` | `deload_until` | `endDeload()` stellt Original exakt zurück |
| Absence-Comeback | Pause > Schwelle, etablierte Last | keiner | keiner | Progression schreibt Gewicht schrittweise hoch |
| Normale Progression (abwärts) | Reps < untere Grenze | keiner | keiner | Nächste gute Session → aufwärts |

## Warum nicht einfach sperren?

Eine pauschale Sperre (`guard lastAbsenceDeloadAt < 14 days else { skip }`)
wäre falsch:

- Ein Nutzer, der nach dem Comeback wirklich zu viel lädt und echte
  Überlastungszeichen zeigt, soll weiterhin gewarnt und gesenkt werden
  können.
- Die Comeback-Reduktion ist der **neue Stand**. Weitere Korrekturen
  basieren auf diesem Stand, nicht auf dem alten Pre-Pause-Gewicht.
- Ein harter Block würde Progression und Deload-Logik koppeln — zwei
  getrennte Schreiber auf dasselbe Feld.

## Fachliche Fragen vor der Implementierung

1. **Ist eine weitere leistungsbasierte Senkung nach dem Comeback gewollt?**
   Die wissenschaftliche Antwort: Nein, wenn die Ursache die Rückkehr-Schwäche
   ist (Bindegewebe, Technik). Ja, wenn der Nutzer die Comeback-Last schlicht
   überschätzt hat.

2. **Wo ist die Grenze zwischen "noch normaler Rückkehr" und "echter Überlast"?**
   Vorschlag: Wenn ein `.decreaseWeight`-Verdikt innerhalb der ersten
   `N` Kraft-Sessions nach einem `AbsenceDeload.apply` auftritt, gilt es
   als Rückkehr-Rauschen → halten oder ignorieren. Ab Session N+1 läuft
   normale Progression.

3. **Wie wird "nach einem Absence-Deload" detektiert?**
   `AbsenceDeload.lastAppliedKey` (UserDefaults) gibt den Zeitstempel.
   `ProgressionApplicator` hat derzeit keine Kenntnis dieses Keys — der
   müsste injiziert oder über einen neuen Feldwert auf `Exercise`/`WorkoutSession`
   weitergegeben werden.

## Lösungsoptionen (noch keine Entscheidung)

**Option A — Session-Zähler nach Comeback**
Nach `AbsenceDeload.apply` auf `UserProfile` oder ähnlichem einen Zähler
setzen (`comebackSessionsRemaining = 3`). `ProgressionApplicator` zieht
bei jedem Abwärtsverdikt 1 ab und überspringt die Senkung solange > 0.
Einfach, aber der Zähler ist ein weiterer Shared-State.

**Option B — Relativer Boden**
`ProgressionApplicator` prüft: wurde `suggestedWeight` in den letzten
14 Tagen von außen gesenkt (durch einen anderen Schreiber)? Wenn ja,
kein zweites Abwärtsverdikt. Setzt voraus, dass der letzte Schreiber
identifizierbar ist — heute nicht der Fall.

**Option C — RIR-Puffer-Anpassung statt Gewichtssperre**
Statt Gewichtssenkung den `targetRir` für N Sessions nach dem Comeback
erhöhen. Der Nutzer trainiert leichter, ohne dass das Gewicht weiter fällt.
Technisch aufwändiger, fachlich korrekter (Detraining betrifft
Belastungstoleranz, nicht Maximalkraft).

## Verifikationsszenarien (für Tests des zukünftigen Fixes)

- Nutzer kommt nach 30 Tagen Pause zurück, akzeptiert 15 % Comeback-Reduktion,
  schafft in Session 1 nur 6 von 8 Reps: **kein zweites Abwärtsverdikt**.
- Nutzer kommt zurück, akzeptiert Reduktion, schafft in Session 1 die volle
  Wiederholungszahl: **normales Aufwärtsverdikt möglich**.
- Nutzer ohne Absence-Deload schafft zu wenig Reps: **normales Abwärtsverdikt
  bleibt erhalten** (kein übermäßiger Schutz).
- Übung, die die Absence-Reduktion nicht berührt hat (keine Vor-Pausen-Historie oder gleiches Gewicht), im selben
  Fenster: **normales Abwärtsverdikt**; die reduzierte Übung derselben Session bleibt gehalten.
- Reduzierte Übung, Versagen deutlich unter der Untergrenze (≤ Hälfte): **Reduktion bleibt möglich**.
- Reduzierte Übung, zweites Verfehlen seit der Reduktion: **Reduktion bleibt möglich**.
- Gewicht ≤ Schrittweite (auch < 2,5 kg): **kein „Deload“, der das Gewicht erhöht**.

## Referenzen

- `Sources/DeltiqData/AbsenceDeload.swift` — `apply`, `assess`
- `Sources/DeltiqData/ProgressionApplicator.swift` — `apply`, `evaluateOnly`
- `Sources/DeltiqCore/Progression/ComebackAdvisor.swift` — `prescription`
- DEL-239 (Absence-Deload-Design), DEL-242 (bekannte Lücke dokumentiert in
  `ComebackAdvisor.swift:127-136`)
- `Tests/DeltiqDataTests/ProgressionApplicatorDeloadConflictTests.swift` —
  bestehende Veto-Tests für den Overreaching-Pfad
