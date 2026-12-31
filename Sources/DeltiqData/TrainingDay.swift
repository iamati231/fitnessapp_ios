#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

@Model
public final class TrainingDay {
    /// System-Name (Template-Default, z.B. "Brust" / "Push A"). Intern fuer
    /// Template-Identifikation verwendet. Display geht ueber `displayName`.
    public var name: String

    /// User-Custom-Override. Nil = Display nutzt lokalisierten
    /// Template-Namen. Non-nil = User-getippter Name gewinnt.
    public var customName: String?

    public var weekday: Int
    public var type: DayType
    public var nextIntensity: DayIntensity

    public var plan: TrainingPlan?

    /// i18n-Lookup-Key fuer den Tag-Namen.
    /// Wird beim Plan-Adopt aus `DaySpec.localizationKey` propagiert.
    /// Optional — User-renamen-Tage + Legacy-Daten haben nil und fallen
    /// via `TrainingDay.displayName`-Extension auf rohes `name`-Feld
    /// zurueck. Lightweight-Migration kompatibel.
    public var localizationKey: String?

    /// Zeitformat dieses Tags (AMRAP/EMOM/Auf Zeit) — `nil` fuer normales
    /// Satz/Wiederholungs-Training (unveraenderter Bestandsfall). Additive,
    /// optionale Felder: bestehende Rows migrieren lightweight auf `nil`.
    public var timeFormat: WorkoutTimeFormat?
    /// AMRAP-Deckel bzw. EMOM-Gesamtdauer in Minuten. Siehe `DaySpec.timeCapMinutes`.
    public var timeCapMinutes: Int?

    /// Nur bei `timeFormat == .circuit`. Siehe `DaySpec.circuitRounds`.
    public var circuitRounds: Int?
    /// Nur bei `timeFormat == .circuit`. Siehe `DaySpec.circuitRestSeconds`.
    public var circuitRestSeconds: Int?
    /// Nur bei `timeFormat == .circuit`. Siehe `DaySpec.circuitMode`.
    public var circuitMode: CircuitRoundMode?

    /// Paket 2: nur bei `timeFormat == .enduranceIntervals`. Siehe
    /// `DaySpec`/`WorkoutTimeFormat.enduranceIntervals`-Doku.
    public var enduranceWarmupDurationSeconds: Int?
    public var enduranceCooldownDurationSeconds: Int?
    public var enduranceIntervalRounds: Int?
    public var enduranceWorkDurationSeconds: Int?
    public var enduranceWorkDistanceKm: Double?
    public var enduranceRestDurationSeconds: Int?
    /// Paket 2 (Sportart-Unterscheidung, docs/DELTIQ_DEVICE_ACCEPTANCE.md):
    /// nur die beiden Cardio-Faelle (`.running`/`.cycling`) sind gueltig.
    /// `nil` = nicht festgelegt (Altbestand vor dieser Ergaenzung, oder
    /// manuell angelegt ohne Auswahl) - wird NIE automatisch aus `name`
    /// zurueckgeraten, nur ueber eine bewusste Auswahl im Editor oder beim
    /// Generator-Handoff gesetzt. Wiederverwendet `TrainingTypeKind` statt
    /// einer dritten Enum - identisch zu `PlanGeneratorTypeSelection.kind`.
    public var enduranceSportKind: TrainingTypeKind?

    /// README 2.20: Fingerprint des Tagesinhalts unmittelbar NACH der
    /// Erzeugung durch den "Plan bauen"-Assistenten. Nil = kein Wizard-Tag
    /// (oder noch nicht generiert). "Neu rechnen" vergleicht diesen
    /// gespeicherten Wert mit `currentContentFingerprint`: stimmen sie
    /// ueberein, hat der User seit der Generierung nichts an diesem Tag
    /// geaendert und der Assistent darf ihn ueberschreiben. Weicht der
    /// Live-Wert ab (User hat Uebungen editiert/verschoben/geloescht), wird
    /// der Tag beim Neu-Rechnen uebersprungen. Bewusst KEIN reaktives
    /// Dirty-Flag an den Editor-Mutationsstellen — ein Fingerprint-Vergleich
    /// kann keinen Mutationspfad "vergessen" und dadurch still Daten
    /// ueberschreiben.
    public var generationFingerprint: String?

    /// README 2.20: 1-basierter `DaySpec.sequenceIndex`, wie er bei der
    /// Erzeugung durch den "Plan bauen"-Assistenten vergeben wurde. Nil =
    /// kein Wizard-Tag. Stabiler Anker fuer "neu rechnen": `weekday` und
    /// `type` sind in `DayEditorView` frei editierbar (Wochentag tauschen,
    /// Tag zu Ruhetag machen) - danach stimmt die Montag-first-sortierte
    /// Position eines Tages nicht mehr mit seinem urspruenglichen
    /// `sequenceIndex` ueberein. `PlanGeneratorInstantiator.recalculate`
    /// findet die Einheit eines Tages deshalb ueber diesen Wert und seine
    /// Uebungen (`RecalculationAssignment`), nicht ueber die Listenposition.
    public var generatorSequenceIndex: Int?

    /// Phase B (Laufcoaching Dual-Path, Task 5): permanenter Herkunfts-
    /// Stempel, gesetzt NUR von `ProgramInstantiator`s Auto-Rest-Day-Fill
    /// (Schritt 5 dort). Bleibt nach einer erfolgreichen Cardio-Einfuegung
    /// bewusst `true` stehen — exakt dasselbe Prinzip wie
    /// `generationFingerprint`: ein Erzeugungs-Beweis, kein "ist aktuell
    /// noch leer"-Live-Bit. `false` (Default) deckt sowohl manuell
    /// angelegte Ruhetage (`PlanEditorView.createNewDay`) als auch jeden
    /// vor dieser Ergaenzung instanziierten Alt-Plan ab — Letzteres ist ein
    /// akzeptierter Trade-off (lieber "kein Beweis" als geraten). Additive,
    /// lightweight-migration-kompatibel, gleiches Muster wie
    /// `localizationKey`/`generatorSequenceIndex`.
    public var isAutoFilledPlaceholder: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \Exercise.day)
    public var exercises: [Exercise] = []

    /// P8-Fund: ohne diese explizite inverse Relationship wendet SwiftData
    /// den `.nullify`-Delete-Rule auf `WorkoutSession.day` nicht zuverlässig
    /// an — ein bereits im Speicher gehaltenes `WorkoutSession`-Objekt behielt
    /// auf Apple-CI nach `context.delete(day)` weiterhin seine `day`-Referenz
    /// (reproduziert in `TrainingDayContentSnapshotWriterTests`). Ohne
    /// deklarierte inverse Relationship kann der Objektgraph beim Löschen
    /// nicht konsistent gehalten werden — Standardverhalten laut Apple-
    /// Dokumentation zu Core Data/SwiftData-Relationships. Nirgends sonst im
    /// Code direkt gelesen; existiert ausschließlich, damit SwiftData die
    /// Nullifizierung korrekt ausführt.
    @Relationship(deleteRule: .nullify, inverse: \WorkoutSession.day)
    public var sessions: [WorkoutSession] = []

    // MARK: - DEL-049 Archive-aware accessors

    /// User-facing exercise list: nur Uebungen, die der User aktiv sehen und
    /// trainieren soll. Filtert archivierte Eintraege (Urlaubs-Modus-Snapshots)
    /// aus, ohne sie zu loeschen. ALLE Views, die die "echte" Uebungs-Liste
    /// rendern (DayEditor, ActiveWorkout, Dashboard, PlanEditor-DayRow),
    /// muessen DIESE Property statt `exercises` lesen — sonst doppeln sich
    /// nach einem Equipment-Swap die Eintraege.
    public var activeExercises: [Exercise] {
        exercises.filter { !$0.isArchived }
    }

    /// Freie Positionsnummer fuer eine neue Uebung. `activeExercises.count` ist keine: nach dem
    /// Entfernen aus der Mitte gab es die Nummer schon (Audit S5-05).
    public func nextOrderIndex(alsoUsed: [Int] = []) -> Int {
        ((exercises.map(\.orderIndex) + alsoUsed).max() ?? -1) + 1
    }

    /// Standardname eines Ruhetags, selbst angelegt oder aus einer Vorlage.
    private var hasRestName: Bool {
        localizationKey == "day.restDay.title" || ((localizationKey ?? "").isEmpty && name == "Ruhetag")
    }

    /// Audit S7-02: ein zum Trainingstag gemachter Ruhetag bekommt den Namen eines neuen Tags.
    /// `name` landet in `WorkoutSession.dayName` und ist dort Teil des Rekord-Schluessels.
    public func changeType(to newType: DayType) {
        type = newType
        guard newType != .rest, hasRestName else { return }
        let next = DefaultDayName.numbered(taken: plan?.takenDayNames ?? [])
        name = next.name
        localizationKey = next.localizationKey
    }

    /// Inverse — alle archivierten Snapshots. Wird vom
    /// `PlanEnvironmentMigrator.restoreOriginals` durchsucht: jeder archivierte
    /// Eintrag, dessen Equipment im neuen Env wieder passt, wird reaktiviert.
    public var archivedExercises: [Exercise] {
        exercises.filter { $0.isArchived }
    }

    /// README 2.20: deterministischer Live-Fingerprint des sichtbaren
    /// Tagesinhalts — siehe `generationFingerprint`. Nutzt bewusst
    /// `activeExercises` (nicht `exercises`): ein automatischer Equipment-
    /// Swap (Urlaubs-Modus) archiviert/reaktiviert Eintraege, ohne dass der
    /// User selbst etwas editiert hat, und soll "neu rechnen" nicht
    /// blockieren. Sortiert nach `orderIndex`, damit die reine SwiftData-
    /// Relationship-Reihenfolge (nicht garantiert stabil) keinen falschen
    /// Unterschied erzeugt; `orderIndex` selbst ist Teil des Strings, damit
    /// ein reines Umsortieren (`moveExercises`) trotzdem als Aenderung zaehlt.
    ///
    /// Deckt JEDES Feld ab, das `DayEditorView`/`ExerciseEditorView`
    /// tatsaechlich editierbar machen: Tag-`customName`, `weekday`, `type`
    /// (Wochentag tauschen bzw. zu Ruhetag machen ist genauso ein Edit wie
    /// eine Uebungs-Aenderung), sowie pro Uebung `customName`, `targetRir`,
    /// `targetDistanceKm`, `targetDurationMinutes` — gerade die beiden
    /// Cardio-Ziel-Felder sind der wahrscheinlichste Edit an einem
    /// generierten Lauf-/Rad-Tag und muessen erkannt werden, sonst
    /// verwirft "neu rechnen" sie kommentarlos. `timeFormat`/`timeCapMinutes`
    /// sowie die neuen `circuitRounds`/`circuitRestSeconds`/`circuitMode`
    /// fliessen ebenfalls ein — ein Struktur-Wechsel im Tag-Editor ist
    /// genauso ein Edit. Paket 2: die `endurance*`-Felder ebenso, gleiches
    /// Prinzip. Ausserdem pro Uebung `isCompound`, `smartProgressionEnabled`,
    /// `progressionStep`, `cardioEquipment` — alle vier sind in
    /// `ExerciseEditorView` editierbar und wuerden sonst von "neu rechnen"
    /// kommentarlos verworfen.
    public var currentContentFingerprint: String {
        contentFingerprint(includingExerciseEditorFields: true)
    }

    /// Formel VOR #227 (16fd3188, 2026-11-29): ohne die vier Editor-Felder pro
    /// Uebung (`isCompound`, `smartProgressionEnabled`, `progressionStep`,
    /// `cardioEquipment`). Jeder davor gestempelte `generationFingerprint`
    /// stammt aus dieser Formel; ohne Umstempeln
    /// (`LibrarySeeder.restampLegacyGenerationFingerprintsIfNeeded`) saehe
    /// "Neu rechnen" jeden solchen Tag als editiert und uebersprang ihn
    /// stillschweigend. shortcut: nur die letzte Formel-Generation — aeltere
    /// Stempel bleiben "editiert" (konservativ, kein Datenverlust); jede
    /// kuenftige Formel-Aenderung braucht hier eine weitere Legacy-Variante.
    var legacyContentFingerprintBeforeExerciseEditorFields: String {
        contentFingerprint(includingExerciseEditorFields: false)
    }

    private func contentFingerprint(includingExerciseEditorFields: Bool) -> String {
        let exercisePart = activeExercises
            .sorted { $0.orderIndex < $1.orderIndex }
            .map { ex -> String in
                var parts: [String] = [
                    ex.name, ex.customName ?? "-", "\(ex.orderIndex)",
                    "\(ex.sets)", "\(ex.repsMin)", "\(ex.repsMax)", "\(ex.restSeconds)",
                    "\(ex.targetRir)",
                    ex.targetDistanceKm.map { "\($0)" } ?? "-",
                    ex.targetDurationMinutes.map { "\($0)" } ?? "-",
                    ex.targetPaceMinutesPerKm.map { "\($0)" } ?? "-",
                    ex.enduranceSportKindRaw ?? "-"
                ]
                if includingExerciseEditorFields {
                    parts.append(contentsOf: [
                        "\(ex.isCompound)", "\(ex.smartProgressionEnabled)", "\(ex.progressionStep)",
                        ex.cardioEquipmentRaw ?? "-"
                    ])
                }
                return parts.joined(separator: "|")
            }
            .joined(separator: ";")
        let timeFormatPart = timeFormat?.rawValue ?? "-"
        let timeCapPart = timeCapMinutes.map(String.init) ?? "-"
        let customNamePart = customName ?? "-"
        let circuitPart = "\(circuitRounds.map(String.init) ?? "-")|\(circuitRestSeconds.map(String.init) ?? "-")|\(circuitMode?.rawValue ?? "-")"
        // Als Zeichenketten-Interpolation statt Array-Literal mit gemischten
        // `.map`-Closures aufgebaut (gleiches Muster wie `circuitPart` oben)
        // - ein Array-Literal mit sechs verschiedenen `.map`-Ausdruecken
        // ueberforderte den Swift-Typchecker (CI-Fund: "unable to type-check
        // this expression in reasonable time").
        let enduranceWorkDistancePart = enduranceWorkDistanceKm.map { "\($0)" } ?? "-"
        let endurancePart = "\(enduranceWarmupDurationSeconds.map(String.init) ?? "-")|\(enduranceCooldownDurationSeconds.map(String.init) ?? "-")|\(enduranceIntervalRounds.map(String.init) ?? "-")|\(enduranceWorkDurationSeconds.map(String.init) ?? "-")|\(enduranceWorkDistancePart)|\(enduranceRestDurationSeconds.map(String.init) ?? "-")|\(enduranceSportKind?.rawValue ?? "-")"
        return "\(exercisePart)#\(timeFormatPart)#\(timeCapPart)#\(customNamePart)#\(weekday)#\(type.rawValue)#\(circuitPart)#\(endurancePart)"
    }

    public init(
        name: String,
        customName: String? = nil,
        weekday: Int,
        type: DayType = .custom,
        nextIntensity: DayIntensity = .normal,
        plan: TrainingPlan? = nil,
        localizationKey: String? = nil,
        timeFormat: WorkoutTimeFormat? = nil,
        timeCapMinutes: Int? = nil,
        circuitRounds: Int? = nil,
        circuitRestSeconds: Int? = nil,
        circuitMode: CircuitRoundMode? = nil,
        enduranceWarmupDurationSeconds: Int? = nil,
        enduranceCooldownDurationSeconds: Int? = nil,
        enduranceIntervalRounds: Int? = nil,
        enduranceWorkDurationSeconds: Int? = nil,
        enduranceWorkDistanceKm: Double? = nil,
        enduranceRestDurationSeconds: Int? = nil,
        enduranceSportKind: TrainingTypeKind? = nil,
        generationFingerprint: String? = nil,
        generatorSequenceIndex: Int? = nil,
        isAutoFilledPlaceholder: Bool = false
    ) {
        self.name = name
        self.customName = customName
        self.weekday = weekday
        self.type = type
        self.nextIntensity = nextIntensity
        self.plan = plan
        self.localizationKey = localizationKey
        self.timeFormat = timeFormat
        self.timeCapMinutes = timeCapMinutes
        self.circuitRounds = circuitRounds
        self.circuitRestSeconds = circuitRestSeconds
        self.circuitMode = circuitMode
        self.enduranceWarmupDurationSeconds = enduranceWarmupDurationSeconds
        self.enduranceCooldownDurationSeconds = enduranceCooldownDurationSeconds
        self.enduranceIntervalRounds = enduranceIntervalRounds
        self.enduranceWorkDurationSeconds = enduranceWorkDurationSeconds
        self.enduranceWorkDistanceKm = enduranceWorkDistanceKm
        self.enduranceRestDurationSeconds = enduranceRestDurationSeconds
        self.enduranceSportKind = enduranceSportKind
        self.generationFingerprint = generationFingerprint
        self.generatorSequenceIndex = generatorSequenceIndex
        self.isAutoFilledPlaceholder = isAutoFilledPlaceholder
    }
}

// MARK: - Core protocol conformances

public extension TrainingPlan {
    /// Schon vergebene Tagesnamen (auch selbst eingetragene) fuer `DefaultDayName.numbered`.
    var takenDayNames: Set<String> { Set(days.flatMap { [$0.name, $0.customName].compactMap { $0 } }) }

    /// Ein Training ist offen (laeuft oder wurde nicht beendet): dann weder Tage loeschen noch den Plan umbauen.
    var hasOpenSession: Bool { days.contains(where: \.hasOpenSession) }
}

public extension TrainingDay {
    var hasOpenSession: Bool { sessions.contains { !$0.isCompleted } }
}

/// Lets `PlanNavigator.sortByWeekdayMondayFirst` sort `[TrainingDay]` directly
/// without the view layer projecting weekdays into a separate value array.
extension TrainingDay: WeekdayProvider {}
#endif
