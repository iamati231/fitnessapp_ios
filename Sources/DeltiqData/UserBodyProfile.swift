#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Singleton-style profile entity. Only one row should exist per app install —
/// caller-side responsibility (SwiftData has no manual singleton constraint).
/// Mirrors the `user_body_profile` Room table.
@Model
public final class UserBodyProfile {
    public var birthDate: Date
    public var heightCm: Double
    public var profile: BodyFormulaProfile
    /// Target body weight entered during onboarding (Fat-Loss goal). Nil if not set (F153).
    public var goalWeightKg: Double?

    /// Deltiq-Nutrition v1 (Task 5): taegliche Ernaehrungsziele. Flaches
    /// Feld-pro-Wert-Muster wie ueberall sonst in diesem Typ (kein
    /// Blob/Struct) — jedes Feld unabhaengig optional und unabhaengig
    /// voneinander setzbar. Kein Konstruktor-Parameter noetig: reine
    /// Lightweight-Migration, Default-Literal `nil` reicht wie bei
    /// `goalWeightKg` oben. `dailyCalorieGoalKcal` kann ueber den "Aus TDEE
    /// uebernehmen"-Button in `NutritionGoalsView` einmalig mit einem
    /// Snapshot aus der TDEE-Berechnung befuellt werden — kein Live-Binding.
    public var dailyCalorieGoalKcal: Int?
    public var dailyProteinGoalG: Double?
    public var dailyCarbGoalG: Double?
    public var dailyFatGoalG: Double?

    /// Training location chosen in onboarding — drives plan recommendations (F154).
    public var environment: EnvironmentType

    /// Optionaler Vorname für Personalisierung. Wird im Onboarding
    /// als "Wie dürfen wir dich nennen?"-Feld erfasst (User kann skippen).
    /// Dashboard-Greeting nutzt ihn falls vorhanden ("Guten Morgen, Atakan"),
    /// sonst Fallback auf generische Tageszeit-Begrüßung. Nie required —
    /// nil-Lightweight-Migration für pre-DEL-141-Profile.
    public var firstName: String?

    /// Persoenlicher Coaching-Stil. Persistiert als String, sodass
    /// pre-DEL-100-Bestand via Default-Wert lightweight migriert wird.
    public var coachingToneRaw: String = CoachingTone.analytical.rawValue

    /// Langfristiges Trainings-Hauptziel. Steuert zusammen mit
    /// `coachingTone` die Matrix-Lookup-Keys der Coaching-Engine.
    public var trainingGoalRaw: String = TrainingGoal.hybrid.rawValue

    /// Dashboard-Widget-Konfiguration. Speichert die rawValues
    /// aller AKTIVEN Widgets in der gewuenschten Render-Reihenfolge.
    /// Nicht enthaltene `DashboardWidgetType`-Cases sind versteckt.
    /// Default = `DashboardWidgetType.defaultOrder` (historische Layout-
    /// Reihenfolge) — Lightweight-Migration der pre-DEL-109-Profile
    /// erbt damit das volle Set, identisches Nutzer-Erlebnis ohne
    /// "wo sind meine Cards"-Panik.
    public var activeDashboardWidgetsRaw: [String] = DashboardWidgetType.defaultOrder.map { $0.rawValue }

    /// Hero-Metric-Slots fuer die Top-Reihe des
    /// Dashboards. Length 0-3. Identisches Pattern wie
    /// `activeDashboardWidgetsRaw`: rawValues in Render-Reihenfolge,
    /// nicht-enthaltene Cases sind versteckt, Length-0 versteckt die
    /// ganze Hero-Reihe. Default = `HeroMetricType.defaultOrder`
    /// (Weight + BodyFat + FFMI) — pre-Phase-1-Profile bekommen via
    /// Lightweight-Migration das identische 3er-Set, kein visueller
    /// Bruch fuer Bestand.
    public var heroMetricSlotsRaw: [String] = HeroMetricType.defaultOrder.map { $0.rawValue }

    /// Equipment-Präferenzen des Users (Multi-Select). Steuert die
    /// Variant-Auswahl bei Templates mit `equipmentVariants` (z.B. Hybrid-
    /// Pläne in Barbell-/Dumbbell-Version). RawValues von `Equipment`.
    /// Default leer — Lightweight-Migration: pre-DEL-170-Profile kommen mit
    /// `[]` an. Plan-Matcher behandelt leeres Set wie "User hat das nicht
    /// gepflegt" und nutzt die Standard-Variante (template.days).
    public var equipmentPreferencesRaw: [String] = []

    /// Smart-Onboarding-Epic Phase 2 (PLAN_EQUIPMENT_MATCHING_AUDIT.md):
    /// dreiwertige Verfuegbarkeit je `EquipmentItem` (Zubehoer/Stationen,
    /// zusaetzlich zu den groben `equipmentPreferences` oben). Drei getrennte
    /// RawValue-Listen statt einer einzelnen mit Status-Suffix — gleiches
    /// "flaches Feld-pro-Wert"-Prinzip wie bei den Baseline-Feldern unten,
    /// jedes unabhaengig CSV-exportierbar. Ein Item in KEINER der drei Listen
    /// ist ebenfalls `.unknown` (siehe `equipmentProfile`-Accessor) — das
    /// deckt sowohl ein brandneues Item als auch ein komplett unberuehrtes
    /// Bestandsprofil (alle drei Listen leer) automatisch und korrekt ab:
    /// "eine leere alte Auswahl bleibt unbekannt". Absichtlich KEIN Backfill
    /// aus `equipmentPreferencesRaw`: dessen Eintraege konnten vor Phase 3
    /// aus einer ungeprueften Environment-Vorbelegung stammen (Audit
    /// Abschnitt 5.1/5.2), eine Uebernahme in das neue Modell waere exakt
    /// die "falsche Sicherheit aus unvollstaendigen/fraglichen Altdaten",
    /// die diese Phase vermeiden soll.
    public var equipmentAvailableItemsRaw: [String] = []
    public var equipmentUnavailableItemsRaw: [String] = []
    /// Korrektur V5 (vorher fehlend): `EquipmentProfileEditor` kann ein Item
    /// (bisher nur Bank/Klimmzugstange) explizit auf `.unknown` setzen — eine
    /// bewusste "Weiß ich nicht"-Aussage, die sich von einem nie angefassten
    /// Item unterscheidet (siehe `UserEquipmentProfile.
    /// confirmRemainingAsUnavailable`-Doc: NUR Letzteres wird dort zu
    /// `.unavailable`). Ohne eigene Raw-Liste dafuer landete ein explizites
    /// `.unknown` in KEINER der zwei Listen oben — nach dem naechsten Save/
    /// Reload war es vom Persistenz-Layer aus nicht mehr von "nie angefasst"
    /// unterscheidbar, und die naechste `confirmRemainingAsUnavailable()`
    /// (z.B. beim Abschluss der Erfassung) hat die bewusste "weiß ich nicht"-
    /// Aussage faelschlich stillschweigend zu `.unavailable` gemacht — genau
    /// der gemeldete Bug. Diese Liste macht "explizit unbekannt" zu einem
    /// eigenen, persistenten Zustand statt einer rein transienten In-Memory-
    /// Unterscheidung.
    public var equipmentUnknownItemsRaw: [String] = []

    /// Stueckzahl je `EquipmentItem`, nur fuer Items mit `supportsCount ==
    /// true` befuellt. Encoding `"itemRawValue:count"` statt eines
    /// `[String: Int]`-Feldes — konsistent mit dem Array-RawValue-Muster
    /// der uebrigen Felder hier, kein neuer Persistenz-Typ noetig. Ein
    /// fehlender Eintrag bedeutet "nicht erfasst", nicht "0".
    public var equipmentItemCountsRaw: [String] = []

    /// Ob die Equipment-Erfassung oben
    /// EXPLIZIT als vollstaendig bestaetigt wurde (ueber
    /// `confirmEquipmentProfileComplete()` oder "Nur Koerpergewicht").
    /// Default `false` — sowohl fuer ein brandneues Profil als auch fuer
    /// jedes Bestandsprofil vor dieser Phase (Lightweight-Migration).
    /// Steuert NICHT die Tri-State-Semantik selbst (die lebt rein in den
    /// drei Feldern oben, siehe `equipmentProfile`), sondern ob die aeltere
    /// `equipmentPreferences` bereits aus dem neuen Modell
    /// synchronisiert werden darf — vor der ersten Bestaetigung bliebe eine
    /// Synchronisierung sonst eine verfruehte, moeglicherweise unvollstaendige
    /// Equipment-Aussage (siehe `confirmEquipmentProfileComplete`).
    public var equipmentProfileConfirmedComplete: Bool = false

    /// Ausstattung der gerade nicht gewählten Trainingsorte (`StoredLocationEquipment`). Die Ausstattungsfelder oben
    /// gelten immer für `environment`; `switchTrainingLocation(to:)` tauscht sie beim Ortswechsel aus.
    public var equipmentByLocationRaw: [String] = []

    /// Wochenziel für den Trainings-Streak (1-7 Workouts/Woche).
    /// Der Kalender-Streak zählt nur Wochen, die dieses Ziel
    /// erfüllen. Default 1 = altes "mindestens ein Workout"-Verhalten —
    /// Lightweight-Migration für Bestand.
    public var weeklyWorkoutGoal: Int = 1

    /// Smart-Onboarding-Epic: verhaltens-/pausenbasierte Track-Einstufung
    /// (Einstieg/Wiedereinstieg/volle Automatik) — separat von
    /// `coachingTone`/`trainingGoal`. Nil = noch nicht hergeleitet (z. B.
    /// Bestandsnutzer vor diesem Update). `ExperienceTrackBackfill` befuellt
    /// es einmalig aus der Trainingshistorie; die Onboarding-Flow-Frage
    /// (spaetere Phase) ueberschreibt es danach mit einer expliziten Antwort.
    /// Bewusst `String?` statt eines defaulteten Strings wie bei
    /// `coachingToneRaw`: ein drittes, neutrales "nicht gesetzt"-Signal wird
    /// gebraucht, damit der Backfill genau einmal greift.
    public var experienceTrackRaw: String?

    /// `nil` = Nutzer wurde noch nicht gefragt. Gleicher Speicher-Stil wie `experienceTrackRaw`.
    public var trainingFocusRaw: String?

    // MARK: - Start-Check (optionaler Baseline-Check im Onboarding)
    //
    // Flaches Feld-pro-Wert-Muster (wie bei den Cardio-Feldern oben), nicht
    // ein JSON-Blob: das Projekt hat genau einen Blob-Praezedenzfall
    // (`TrainingPlan.generatorInputRaw`, ein einmal geschriebener/wieder
    // eingelesener Wizard-Input) — hier dagegen soll jedes Einzelfeld
    // unabhaengig CSV-exportierbar und `nil`-faehig sein, exakt wie bei den
    // Cardio-Feldern. Alle Felder bleiben unabhaengig optional — ein Check
    // darf teilweise ausgefuellt sein (z. B. nur Push-up getestet).
    // Bestandsnutzer ohne Check: alles `nil`, kein Backfill/Migration
    // erzwungen (Epic: "Alte Nutzer: keine Baseline = unknown").

    public var baselineDate: Date?
    public var baselineSourceRaw: String?
    public var baselineSafetyStatusRaw: String?
    public var baselineVersion: Int?

    public var baselinePushUpVariantRaw: String?
    public var baselinePushUpCleanReps: Int?

    public var baselineChairSquatCleanReps: Int?
    public var baselineChairSquatDurationSeconds: Int?

    public var baselinePullVariantRaw: String?
    public var baselinePullCleanReps: Int?
    public var baselinePullLoadKg: Double?
    public var baselinePullRir: Double?

    public var baselinePlankSeconds: Int?

    public var baselineCardioAnswerRaw: String?

    public var baselinePushSelfAssessmentRaw: String?
    public var baselineLegsSelfAssessmentRaw: String?
    public var baselinePullSelfAssessmentRaw: String?

    public var baselineDesiredFirstWeekIntensityRaw: String?

    public var ageYears: Int {
        Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 0
    }

    /// Plausibler Bereich fuer `birthDate` — niemand ist
    /// aelter als ~125 Jahre oder in der Zukunft geboren. `OnboardingView`
    /// erzwingt das schon ueber den DatePicker-Bound (`minBirthDate`), aber
    /// `DataImportService.importProfile` konnte diese Grenze bisher umgehen
    /// (ein Backup-Archiv ist kein UI-Formular) — ein zukuenftiges `birthDate`
    /// liess `ageYears` oben negativ werden, was direkt in
    /// `BodyCalculations.bmrMifflinStJeor` einfliesst.
    public static func isPlausibleBirthDate(_ date: Date, now: Date = .init()) -> Bool {
        guard let minDate = Calendar.current.date(byAdding: .year, value: -125, to: now) else { return true }
        return date >= minDate && date <= now
    }

    /// Convenience-Accessor mit Default-Fallback, falls jemand einen
    /// invaliden String reinschreibt.
    public var coachingTone: CoachingTone {
        get { CoachingTone(rawValue: coachingToneRaw) ?? .analytical }
        set { coachingToneRaw = newValue.rawValue }
    }

    public var trainingGoal: TrainingGoal {
        get {
            // Smart-Onboarding-Epic: "fatloss" war kurzzeitig ein eigener
            // TrainingGoal-Fall auf diesem Branch, bevor er wieder mit
            // .weightLoss zusammengelegt wurde (doppelte Abnehmen-Semantik,
            // siehe TrainingGoal-Doc-Kommentar). Toleranter Fallback statt
            // stillem Sprung auf .hybrid, falls ein zwischenzeitlicher Build
            // den Rohwert bereits geschrieben oder exportiert hat.
            if trainingGoalRaw == "fatloss" { return .weightLoss }
            return TrainingGoal(rawValue: trainingGoalRaw) ?? .hybrid
        }
        set { trainingGoalRaw = newValue.rawValue }
    }

    /// `nil` bedeutet "noch nicht hergeleitet" (siehe `experienceTrackRaw`) —
    /// anders als die uebrigen Raw-Accessors hier daher KEIN Default-Fallback
    /// bei fehlendem Wert, nur bei einem ungueltigen (sollte nie vorkommen).
    public var experienceTrack: ExperienceTrack? {
        get { experienceTrackRaw.flatMap { ExperienceTrack(rawValue: $0) } }
        set { experienceTrackRaw = newValue?.rawValue }
    }

    /// `nil`/unbekannter Wert → `.balanced` (kein Fokus). `nil` heisst "nie gefragt".
    public var trainingFocus: TrainingFocus {
        get { trainingFocusRaw.flatMap { TrainingFocus(rawValue: $0) } ?? .balanced }
        set { trainingFocusRaw = newValue.rawValue }
    }

    /// Setzt/liest den kompletten Start-Check in einem Schritt, auf Basis
    /// der flachen Einzelfelder oben. `nil` heisst "noch nie durchgefuehrt"
    /// (Bestandsnutzer, oder Nutzer hat "Spaeter machen" gewaehlt und noch
    /// nicht nachgeholt) — die drei Pflichtfelder von `BaselineAssessment`
    /// (`date`/`source`/`desiredFirstWeekIntensity`) muessen ALLE gueltig
    /// vorliegen, sonst gibt es keinen sinnvollen teil-rekonstruierten
    /// Check. `safetyStatus` gehoert bewusst NICHT dazu (Modul-5-Audit):
    /// `nil` ist dort ein legitimer Zustand ("Frage nie gestellt", z.B.
    /// aeltere gespeicherte Checks), kein Zeichen fuer einen unvollstaendig
    /// gespeicherten Check — gleiches Muster wie `experienceTrack` oben.
    public var baselineAssessment: BaselineAssessment? {
        get {
            guard let baselineDate,
                  let sourceRaw = baselineSourceRaw, let source = BaselineSource(rawValue: sourceRaw),
                  let intensityRaw = baselineDesiredFirstWeekIntensityRaw,
                  let intensity = FirstWeekIntensity(rawValue: intensityRaw)
            else { return nil }

            let safetyStatus = baselineSafetyStatusRaw.flatMap(SafetyStatus.init(rawValue:))

            let pushUp: PushUpAssessment? = baselinePushUpVariantRaw
                .flatMap(PushUpVariant.init(rawValue:))
                .flatMap { variant in baselinePushUpCleanReps.map { PushUpAssessment(variant: variant, cleanReps: $0) } }

            let chairSquat: ChairSquatAssessment? = baselineChairSquatCleanReps.flatMap { reps in
                baselineChairSquatDurationSeconds.map { ChairSquatAssessment(cleanReps: reps, durationSeconds: $0) }
            }

            let pull: PullAssessment? = baselinePullVariantRaw
                .flatMap(PullVariant.init(rawValue:))
                .flatMap { variant in
                    baselinePullCleanReps.map { reps in
                        PullAssessment(variant: variant, cleanReps: reps, loadKg: baselinePullLoadKg, rir: baselinePullRir)
                    }
                }

            let plank = baselinePlankSeconds.map { PlankAssessment(seconds: $0) }
            let cardio = baselineCardioAnswerRaw.flatMap(CardioBaselineAnswer.init(rawValue:)).map { CardioBaseline(answer: $0) }

            return BaselineAssessment(
                date: baselineDate,
                source: source,
                safetyStatus: safetyStatus,
                version: baselineVersion ?? BaselineAssessment.currentVersion,
                pushUp: pushUp,
                chairSquat: chairSquat,
                pull: pull,
                plank: plank,
                cardio: cardio,
                pushSelfAssessment: baselinePushSelfAssessmentRaw.flatMap(SelfAssessmentAnswer.init(rawValue:)),
                legsSelfAssessment: baselineLegsSelfAssessmentRaw.flatMap(SelfAssessmentAnswer.init(rawValue:)),
                pullSelfAssessment: baselinePullSelfAssessmentRaw.flatMap(SelfAssessmentAnswer.init(rawValue:)),
                desiredFirstWeekIntensity: intensity
            )
        }
        set {
            baselineDate = newValue?.date
            baselineSourceRaw = newValue?.source.rawValue
            baselineSafetyStatusRaw = newValue?.safetyStatus?.rawValue
            baselineVersion = newValue?.version
            baselineDesiredFirstWeekIntensityRaw = newValue?.desiredFirstWeekIntensity.rawValue

            baselinePushUpVariantRaw = newValue?.pushUp?.variant.rawValue
            baselinePushUpCleanReps = newValue?.pushUp?.cleanReps

            baselineChairSquatCleanReps = newValue?.chairSquat?.cleanReps
            baselineChairSquatDurationSeconds = newValue?.chairSquat?.durationSeconds

            baselinePullVariantRaw = newValue?.pull?.variant.rawValue
            baselinePullCleanReps = newValue?.pull?.cleanReps
            baselinePullLoadKg = newValue?.pull?.loadKg
            baselinePullRir = newValue?.pull?.rir

            baselinePlankSeconds = newValue?.plank?.seconds
            baselineCardioAnswerRaw = newValue?.cardio?.answer.rawValue

            baselinePushSelfAssessmentRaw = newValue?.pushSelfAssessment?.rawValue
            baselineLegsSelfAssessmentRaw = newValue?.legsSelfAssessment?.rawValue
            baselinePullSelfAssessmentRaw = newValue?.pullSelfAssessment?.rawValue
        }
    }

    /// Typed Convenience-Accessor auf die Widget-Liste. Filtered
    /// stille raw-Strings raus, die keinem aktuellen Enum-Case mehr
    /// entsprechen (z.B. nach einem Rename / Delete eines Widgets in einer
    /// Zukunfts-Welle) — verhindert dass die UI auf einem "Ghost"-Widget
    /// stehen bleibt.
    public var activeDashboardWidgets: [DashboardWidgetType] {
        get { activeDashboardWidgetsRaw.compactMap { DashboardWidgetType(rawValue: $0) } }
        set { activeDashboardWidgetsRaw = newValue.map { $0.rawValue } }
    }

    /// Typed Accessor fuer Hero-Slots. Setter clampt
    /// auf `HeroMetricType.maxSlots` (3) — wenn die UI versehentlich mehr
    /// Slots schreiben wollte, ueberlebt das Layout. Stale rawStrings
    /// werden beim Lesen rausgefiltert (gleicher Robustness-Pattern wie
    /// activeDashboardWidgets).
    public var heroMetricSlots: [HeroMetricType] {
        get { heroMetricSlotsRaw.compactMap { HeroMetricType(rawValue: $0) } }
        set {
            let clamped = Array(newValue.prefix(HeroMetricType.maxSlots))
            heroMetricSlotsRaw = clamped.map { $0.rawValue }
        }
    }

    /// Typed Accessor für Equipment-Präferenzen. Set-basiert
    /// (Reihenfolge irrelevant). Stale rawStrings (Enum-Cases existieren
    /// nicht mehr) werden beim Lesen rausgefiltert.
    public var equipmentPreferences: Set<Equipment> {
        get { Set(equipmentPreferencesRaw.compactMap { Equipment(rawValue: $0) }) }
        set { equipmentPreferencesRaw = newValue.map(\.rawValue).sorted() }
    }

    /// Typed Accessor fuer die neue,
    /// dreiwertige Equipment-Erfassung. Stale rawStrings (Enum-Cases
    /// existieren nicht mehr) werden beim Lesen rausgefiltert — gleicher
    /// Robustness-Pattern wie `equipmentPreferences`/`activeDashboardWidgets`.
    /// Ein Item darf nie gleichzeitig in mehr als einer der drei Rohlisten
    /// stehen; der Setter stellt das her, indem er aus EINER Quelle
    /// (`UserEquipmentProfile.availability`) alle drei Listen disjunkt neu
    /// schreibt (Korrektur V5: dritte Liste fuer explizites `.unknown`,
    /// siehe `equipmentUnknownItemsRaw`).
    public var equipmentProfile: UserEquipmentProfile {
        get {
            var availability: [EquipmentItem: EquipmentAvailability] = [:]
            for raw in equipmentAvailableItemsRaw {
                guard let item = EquipmentItem(rawValue: raw) else { continue }
                availability[item] = .available
            }
            for raw in equipmentUnavailableItemsRaw {
                guard let item = EquipmentItem(rawValue: raw) else { continue }
                availability[item] = .unavailable
            }
            // Korrektur V5: explizit erfasste "Weiß ich nicht"-Antworten
            // bekommen einen ECHTEN Dictionary-Eintrag (nicht bloß die
            // Abwesenheit aus beiden Listen oben) — siehe
            // `equipmentUnknownItemsRaw`-Doc.
            for raw in equipmentUnknownItemsRaw {
                guard let item = EquipmentItem(rawValue: raw) else { continue }
                availability[item] = .unknown
            }
            var counts: [EquipmentItem: Int] = [:]
            for pair in equipmentItemCountsRaw {
                let parts = pair.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, let item = EquipmentItem(rawValue: String(parts[0])),
                      let count = Int(parts[1]), count >= 0 else { continue }
                counts[item] = count
            }
            return UserEquipmentProfile(availability: availability, counts: counts)
        }
        set {
            equipmentAvailableItemsRaw = newValue.availability
                .compactMap { item, availability in availability == .available ? item.rawValue : nil }
                .sorted()
            equipmentUnavailableItemsRaw = newValue.availability
                .compactMap { item, availability in availability == .unavailable ? item.rawValue : nil }
                .sorted()
            // Korrektur V5: explizites `.unknown` separat persistieren, sonst
            // ist es nach dem Schreiben von keiner der beiden Listen oben
            // erfasst und damit ab dem naechsten Lesen ununterscheidbar von
            // einem nie angefassten Item (siehe `equipmentUnknownItemsRaw`-Doc).
            equipmentUnknownItemsRaw = newValue.availability
                .compactMap { item, availability in availability == .unknown ? item.rawValue : nil }
                .sorted()
            equipmentItemCountsRaw = newValue.counts
                .map { "\($0.key.rawValue):\($0.value)" }
                .sorted()
        }
    }

    /// Ausstattung eines Orts: für den gewählten aus den Feldern, für die anderen aus der Ablage.
    public func equipment(at location: EnvironmentType) -> LocationEquipment? {
        if location == environment {
            return LocationEquipment(profile: equipmentProfile, confirmedComplete: equipmentProfileConfirmedComplete)
        }
        return StoredLocationEquipment(raw: equipmentByLocationRaw)[location]
    }

    /// Jeder Ortswechsel läuft hierüber: die Liste des alten Orts bleibt abgelegt, die des neuen wird geladen (ohne
    /// Ablage leer und unbestätigt). `environment` direkt zu setzen gäbe dem neuen Ort die Liste des alten.
    public func switchTrainingLocation(to newLocation: EnvironmentType) {
        guard newLocation != environment else { return }
        var stored = StoredLocationEquipment(raw: equipmentByLocationRaw)
        let next = stored.switchLocation(
            from: environment, to: newLocation,
            leaving: LocationEquipment(profile: equipmentProfile, confirmedComplete: equipmentProfileConfirmedComplete))
        equipmentByLocationRaw = stored.raw
        environment = newLocation
        equipmentProfile = next.profile
        equipmentProfileConfirmedComplete = next.confirmedComplete
        if next.confirmedComplete { equipmentPreferences = next.profile.legacyEquipmentPreferences }
    }

    /// Die "vollstaendige Bestaetigung" fuer
    /// ein lebendes, bereits inserted `UserBodyProfile` (Profil-Editor —
    /// Onboarding hat noch kein Profil und ruft stattdessen direkt
    /// `UserEquipmentProfile.confirmRemainingAsUnavailable()` auf einem
    /// lokalen `@State`-Wert auf). Alles bisher nicht ausgewaehlte Item wird
    /// jetzt explizit `.unavailable`; danach ist die Erfassung abgeschlossen
    /// und die aeltere `equipmentPreferences` wird EINMALIG aus
    /// dem neuen, reicheren Modell synchronisiert — die einzige Schreibstelle
    /// dafuer seit Phase 3 die alte Checkbox-UI ersetzt hat (keine zweite,
    /// unabhaengig editierbare Equipment-Quelle mehr).
    public func confirmEquipmentProfileComplete() {
        var current = equipmentProfile
        current.confirmRemainingAsUnavailable()
        equipmentProfile = current
        equipmentProfileConfirmedComplete = true
        equipmentPreferences = current.legacyEquipmentPreferences
    }

    /// "Nur Koerpergewicht" (Audit-Vorgabe: muss ausdruecklich bestaetigt
    /// werden, nicht nur aus einer leeren Auswahl erschlossen). Setzt JEDES
    /// Item auf `.unavailable` — verwirft dabei bewusst eine eventuell
    /// zuvor begonnene Teil-Auswahl, da "nur Koerpergewicht" ihr sonst
    /// widersprechen wuerde.
    public func confirmBodyweightOnly() {
        equipmentProfile = UserEquipmentProfile()
        confirmEquipmentProfileComplete()
    }

    /// Setzt Verfuegbarkeit (und optional
    /// Stueckzahl) GENAU EINES Items und haelt `equipmentPreferences`
    /// automatisch im Sync — aber NUR wenn die Erfassung bereits bestaetigt
    /// wurde (siehe `confirmEquipmentProfileComplete`). Vor der ersten
    /// Bestaetigung bleibt die aeltere Spalte unberuehrt, damit kein
    /// Zwischenstand sie verfrueht mit einer unvollstaendigen Aussage
    /// ueberschreibt. `availability: nil` entfernt den Eintrag wieder
    /// (zurueck zu `.unknown`) — das ist, was ein erneutes Abwaehlen VOR der
    /// Bestaetigung tut, nie ein explizites `.unavailable`.
    public func setEquipmentAvailability(_ availability: EquipmentAvailability?, for item: EquipmentItem, count: Int? = nil) {
        var current = equipmentProfile
        if let availability {
            current.availability[item] = availability
        } else {
            current.availability.removeValue(forKey: item)
        }
        if let count {
            current.counts[item] = max(count, 0)
        } else {
            current.counts.removeValue(forKey: item)
        }
        equipmentProfile = current
        if equipmentProfileConfirmedComplete {
            equipmentPreferences = current.legacyEquipmentPreferences
        }
    }

    // MARK: - DEL-Ernährungsplaner Phase 3: Ernährungspräferenzen
    //
    // Flaches Feld-pro-Wert-Muster wie bei allen anderen Profile-Erweiterungen.
    // Lightweight-Migration: Default-Literale reichen, kein VersionedSchema nötig.

    /// Ernährungsstil für den MealPlanGenerator. Default .omnivor (keine Einschränkung).
    public var mealPlanDietaryStyleRaw: String = DietaryStyle.omnivor.rawValue

    /// Halal-Anforderung: keine Rezepte mit Schweinefleisch oder Alkohol. Default false.
    public var mealPlanRequiresHalal: Bool = false

    /// Ausgeschlossene Allergene (RecipeAllergen.rawValue). Default leer.
    public var mealPlanAllergenExclusionsRaw: [String] = []

    /// Vom Nutzer manuell ausgeschlossene Rezept-IDs. Default leer.
    public var mealPlanExcludedRecipeIDsRaw: [String] = []

    public var nutritionPreferences: UserNutritionPreferences {
        get {
            UserNutritionPreferences(
                dietaryStyle: DietaryStyle(rawValue: mealPlanDietaryStyleRaw) ?? .omnivor,
                requiresHalal: mealPlanRequiresHalal,
                allergenExclusions: Set(mealPlanAllergenExclusionsRaw.compactMap { RecipeAllergen(rawValue: $0) }),
                excludedRecipeIDs: Set(mealPlanExcludedRecipeIDsRaw)
            )
        }
        set {
            mealPlanDietaryStyleRaw = newValue.dietaryStyle.rawValue
            mealPlanRequiresHalal = newValue.requiresHalal
            mealPlanAllergenExclusionsRaw = newValue.allergenExclusions.map(\.rawValue).sorted()
            mealPlanExcludedRecipeIDsRaw = newValue.excludedRecipeIDs.sorted()
        }
    }

    /// Dieselben Filter in gespeicherter Form - fuer Sicherung und Wiederherstellung.
    public var nutritionFilterFields: NutritionFilterFields {
        get {
            NutritionFilterFields(
                dietaryStyleRaw: mealPlanDietaryStyleRaw,
                requiresHalal: mealPlanRequiresHalal,
                allergenExclusionsRaw: mealPlanAllergenExclusionsRaw,
                excludedRecipeIDsRaw: mealPlanExcludedRecipeIDsRaw
            )
        }
        set {
            mealPlanDietaryStyleRaw = newValue.dietaryStyleRaw
            mealPlanRequiresHalal = newValue.requiresHalal
            mealPlanAllergenExclusionsRaw = newValue.allergenExclusionsRaw
            mealPlanExcludedRecipeIDsRaw = newValue.excludedRecipeIDsRaw
        }
    }

    public init(
        birthDate: Date,
        heightCm: Double,
        profile: BodyFormulaProfile,
        firstName: String? = nil,
        goalWeightKg: Double? = nil,
        environment: EnvironmentType = .gym,
        coachingTone: CoachingTone = .analytical,
        trainingGoal: TrainingGoal = .hybrid,
        // Optionale Equipment-Präferenzen. Default leer — der Matcher
        // behandelt das wie "nicht gepflegt" und nimmt die Standard-Variante.
        equipmentPreferences: Set<Equipment> = [],
    ) {
        self.birthDate = birthDate
        self.heightCm = heightCm
        self.profile = profile
        self.firstName = firstName
        self.goalWeightKg = goalWeightKg
        self.environment = environment
        self.coachingToneRaw = coachingTone.rawValue
        self.trainingGoalRaw = trainingGoal.rawValue
        self.equipmentPreferencesRaw = equipmentPreferences.map(\.rawValue).sorted()
        activeDashboardWidgetsRaw = DashboardWidgetType.defaultOrder.map { $0.rawValue }
    }
}
#endif
