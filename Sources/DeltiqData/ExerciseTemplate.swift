#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Exercise definition — system-seeded canonical lifts plus user-custom entries.
/// Backs the Exercise Library and the "swap exercise" flow.
@Model
public final class ExerciseTemplate {
    /// Stabile Identitaet, unabhaengig
    /// vom (beim Custom-Template umbenennbaren) `name`. `Exercise`,
    /// `ExerciseLog` und `PersonalRecordEntry` referenzieren diese ID statt
    /// (nur) den Namen zu kopieren, damit ein Umbenennen Verlauf/PRs nicht
    /// mehr von der Bibliothek trennt. Bewusst ein einfacher `UUID`-Scalar,
    /// KEIN `@Relationship` — ein SwiftData-Relationship koennte eine
    /// Delete-Rule erzwingen; die harte Anforderung "Loeschen einer Vorlage
    /// darf niemals Logs/PRs mitloeschen" bleibt so strukturell garantiert,
    /// nicht nur per Konvention. Default-Literal `UUID()` sorgt dafuer, dass
    /// Lightweight-Migration jeder Bestandszeile ihre EIGENE, zufaellige ID
    /// zuweist (nicht allen dieselbe) — siehe `ExerciseTemplateIDBackfill`
    /// fuer den Ruecklink von Alt-Exercises/-Logs/-PRs auf diese IDs.
    public var id: UUID = UUID()
    public var name: String
    public var equipment: Equipment
    public var primaryMuscle: MuscleGroup
    public var isCustom: Bool
    public var difficultyLevel: DifficultyLevel
    /// True for the 5 canonical compound barbell lifts. Used by `CompoundLiftChart`
    /// to find logs via a flag-based join rather than a locale-dependent name (F137).
    public var isSystemCompound: Bool
    /// True for isometric/time-based exercises — reps records seconds held (F161).
    public var isTimeBased: Bool

    /// True fuer Cardio-Lifts. Wird vom DayEditor beim Picker-Pick
    /// auf `Exercise.isCardio` propagiert — sodass Ad-Hoc-Cardio-Einheiten
    /// (z.B. "Outdoor Run" am Ende eines Strength-Tags) automatisch korrekt
    /// klassifiziert sind. Default false → bestehende Library-Eintraege
    /// (Strength) bleiben unangetastet.
    public var isCardio: Bool = false

    /// Sportart fuer Cardio-Uebungen. Nil fuer mehrdeutige
    /// Geraete (Crosstrainer, Stepper). Lightweight-Migration: nil default.
    public var enduranceSportKindRaw: String? = nil
    public var enduranceSportKind: TrainingTypeKind? {
        get { enduranceSportKindRaw.flatMap(TrainingTypeKind.init(rawValue:)) }
        set { enduranceSportKindRaw = newValue?.rawValue }
    }

    /// i18n-Lookup-Key fuer den Anzeige-Namen. Optional. Wenn
    /// non-nil, soll `displayName` den Catalog-Eintrag dieses Keys
    /// rendern; sonst faellt es auf das rohe `name`-Feld zurueck. Custom-
    /// User-Uebungen tragen nil — wir lokalisieren keine Eigennamen.
    /// Format-Konvention: `exercise.name.{canonical}` (siehe xcstrings).
    public var localizationKey: String?

    /// True fuer Library-Seed-Eintraege; false fuer alle
    /// vom User selbst erstellten Custom-Uebungen. Erlaubt eine spaetere
    /// Locale-Switch-Migration, die nur die Library-Eintraege nachzieht.
    /// Default true ist defensiv: pre-DEL-111-Bestand vom LibrarySeeder
    /// wird damit korrekt als System-provided gekennzeichnet (Custom-
    /// User-Eintraege werden bei der LibrarySeeder-Erweiterung explizit
    /// mit `isSystemProvided: false` erzeugt).
    public var isSystemProvided: Bool = true

    /// True, sobald eine fachliche Pruefung ergeben hat, dass
    /// diese Uebung (fehlende oder fachlich falsch zugeordnete GIF-
    /// Animation) nicht mehr fuer NEUE Plan-/Picker-Auswahl angeboten
    /// werden soll. Gated nur die Kandidaten-Pools fuer neue Auswahl
    /// (`ExerciseLibraryView`) — `Exercise`/`ExerciseLog`/
    /// `PersonalRecordEntry` referenzieren weiterhin die stabile `id` und
    /// sind davon unberuehrt. Default false → Lightweight-Migration laesst
    /// bestehende Zeilen aktiv, bis `LibrarySeeder.syncDeactivationFlagsIfNeeded`
    /// sie anhand von `ExerciseLibraryData` synchronisiert.
    public var isDeactivated: Bool = false

    // MARK: - Issue #9 Custom exercise media

    /// Relative filename stored in `<application support>/custom_exercise_media/`.
    /// Nil = no local media. Lightweight migration: nil default.
    public var customMediaFilename: String? = nil

    /// Validated YouTube URL string for demonstration video.
    /// Nil = no YouTube link. Lightweight migration: nil default.
    public var customYouTubeURL: String? = nil

    // MARK: - DEL-098 Training-Intelligence-Metadaten
    //
    // Statische Belastungsfaktoren, die vom `LibrarySeeder` aus dem
    // `ExerciseTemplateSpec` propagiert und beim DayEditor-Picker-Pick
    // (`Exercise(from: template)`) auf die Plan-Uebung weitergereicht
    // werden. Defaults entsprechen "moderate Isolationsuebung" — damit
    // Lightweight-Migration der pre-DEL-098-Templates sinnvolle Startwerte
    // erhaelt, statt durchgaengig 0 zu liefern.
    public var systemicFatigueFactor: Double = 0.35
    public var localMuscleDamageFactor: Double = 0.35
    public var cnsDemandFactor: Double = 0.25
    public var axialLoadFactor: Double = 0.20
    public var technicalComplexityFactor: Double = 0.30
    /// Persistiert als String (rawValue), damit Lightweight-Migration auf
    /// pre-DEL-098-Daten funktioniert. Convenience-Accessor via `recoveryClass`.
    public var recoveryClassRaw: String = ExerciseRecoveryClass.medium.rawValue

    public var recoveryClass: ExerciseRecoveryClass {
        get { ExerciseRecoveryClass(rawValue: recoveryClassRaw) ?? .medium }
        set { recoveryClassRaw = newValue.rawValue }
    }

    /// Custom-Uebungen (alle 3 Erstellungsstellen) riefen bisher
    /// nur `ExerciseTemplate(name:equipment:primaryMuscle:isCustom:isSystemCompound:)`
    /// auf und bekamen dadurch immer die Isolations-Init-Defaults unten,
    /// unabhaengig vom gewaehlten isCompound-Flag. Compound-Satz orientiert
    /// an "Schulterdruecken (stehend)" in ExerciseLibraryData (dort selbst
    /// als "moderater Compound" dokumentiert) statt Kniebeuge/Kreuzheben,
    /// da eine beliebige User-Compound-Uebung nicht zwingend so extrem
    /// belastet wie die System-Maximalwerte.
    public static func customLoadFactors(isCompound: Bool) -> (
        systemicFatigueFactor: Double,
        localMuscleDamageFactor: Double,
        cnsDemandFactor: Double,
        axialLoadFactor: Double,
        technicalComplexityFactor: Double,
        recoveryClass: ExerciseRecoveryClass
    ) {
        isCompound
            ? (0.60, 0.55, 0.55, 0.55, 0.55, .high)
            : (0.35, 0.35, 0.25, 0.20, 0.30, .medium)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        equipment: Equipment,
        primaryMuscle: MuscleGroup,
        isCustom: Bool = false,
        difficultyLevel: DifficultyLevel = .intermediate,
        isSystemCompound: Bool = false,
        isTimeBased: Bool = false,
        isCardio: Bool = false,
        enduranceSportKind: TrainingTypeKind? = nil,
        systemicFatigueFactor: Double = 0.35,
        localMuscleDamageFactor: Double = 0.35,
        cnsDemandFactor: Double = 0.25,
        axialLoadFactor: Double = 0.20,
        technicalComplexityFactor: Double = 0.30,
        recoveryClass: ExerciseRecoveryClass = .medium,
        localizationKey: String? = nil,
        isSystemProvided: Bool = true,
        isDeactivated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.primaryMuscle = primaryMuscle
        self.isCustom = isCustom
        self.difficultyLevel = difficultyLevel
        self.isSystemCompound = isSystemCompound
        self.isTimeBased = isTimeBased
        self.isCardio = isCardio
        self.enduranceSportKindRaw = enduranceSportKind?.rawValue
        self.systemicFatigueFactor = systemicFatigueFactor
        self.localMuscleDamageFactor = localMuscleDamageFactor
        self.cnsDemandFactor = cnsDemandFactor
        self.axialLoadFactor = axialLoadFactor
        self.technicalComplexityFactor = technicalComplexityFactor
        self.recoveryClassRaw = recoveryClass.rawValue
        self.localizationKey = localizationKey
        self.isSystemProvided = isSystemProvided
        self.isDeactivated = isDeactivated
    }
}

public extension ExerciseTemplate {
    /// Stabile `id` der EINDEUTIGEN Katalog-Vorlage (`isCustom == false`) mit genau diesem Namen, sonst `nil`.
    /// Dieselbe konservative Regel wie `ExerciseTemplateIDBackfill` (exakter Name, genau ein Treffer, nie raten), nur auf den
    /// Katalog begrenzt: wer eine Katalog-Uebung anlegt (Ersatz im laufenden Workout), meint die Katalog-Vorlage - eine
    /// gleichnamige eigene Uebung zaehlt nicht mit und wird nie verwechselt. Vergibt nie eine ID; ohne eindeutigen Treffer
    /// bleibt die Zeile namensbasiert (wie vor der ID-Einfuehrung).
    static func uniqueCatalogTemplateID(named name: String, in context: ModelContext) -> UUID? {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false && $0.name == name }
        )
        guard let matches = try? context.fetch(descriptor), matches.count == 1 else { return nil }
        return matches[0].id
    }

    /// Die eigene Vorlage hinter einer Planzeile: die mit ihrer ID, sonst die einzige eigene mit diesem Namen. Bei
    /// mehreren gleichnamigen wird nicht geraten (Review PL2-05).
    static func ownTemplate(for row: Exercise, in context: ModelContext) -> ExerciseTemplate? {
        let descriptor = FetchDescriptor<ExerciseTemplate>(predicate: #Predicate { $0.isCustom == true })
        let own = (try? context.fetch(descriptor)) ?? []
        if let id = row.exerciseTemplateID { return own.first { $0.id == id } }
        let sameName = own.filter { $0.name == row.name }
        return sameName.count == 1 ? sameName.first : nil
    }
}
#endif
