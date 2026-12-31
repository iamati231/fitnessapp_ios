#if canImport(SwiftData)
import Foundation
import SwiftData
import DeltiqCore

/// Seeds the `ExerciseTemplate` library with the canonical entries from
/// `ExerciseLibraryData`. Idempotent: skips if any template already exists.
///
/// Called from `RootView.task` on every app launch (cheap — one fetch-count
/// query), from the onboarding as a safety net and right after "App
/// zuruecksetzen" (which deletes all templates). New users get the full
/// library on first start; existing users with hand-added custom templates
/// aren't disturbed.
@MainActor
public enum LibrarySeeder {

    /// Returns true if the library was actually seeded (was empty before),
    /// false if it was already populated.
    ///
    /// Idempotenz-Check zählt NUR System-Templates
    /// (`isCustom == false`). Vorher wurde `FetchDescriptor<ExerciseTemplate>()`
    /// ohne Predicate verwendet — also ALLE Templates inkl. Custom. Effekt:
    /// sobald der User eine eigene Übung anlegt (oder via Daten-Import 3
    /// Custom-Templates reinkommen), ist `existing > 0` und der Seeder
    /// verweigert das Seeding der System-Library für immer. Resultat: leere
    /// "Übungsbibliothek" bis auf die Custom-Einträge. Mit dem Predicate
    /// re-seedet der Seeder die System-Library, sobald sie fehlt — Custom-
    /// Templates blockieren das nicht mehr.
    @discardableResult
    public static func seedIfNeeded(in context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        // Ein fehlgeschlagener Fetch (`try?` → nil →
        // `?? 0`) wurde bisher wie "Bibliothek ist leer" behandelt und hat
        // bei JEDEM App-Start die komplette ~229-Eintraege-Library erneut
        // eingefuegt — sichtbar als 8-fache Dubletten nach 8 Starts. Ein
        // echter Fetch-Fehler darf niemals als "leer" interpretiert werden;
        // im Zweifel nichts tun, der naechste Start versucht es erneut.
        let existing: Int
        do {
            existing = try context.fetchCount(descriptor)
        } catch {
            return false
        }
        guard existing == 0 else { return false }

        for spec in ExerciseLibraryData.all {
            let template = ExerciseTemplate(
                name: spec.name,
                equipment: spec.equipment,
                primaryMuscle: spec.primaryMuscle,
                isCustom: false,
                difficultyLevel: spec.difficultyLevel,
                isSystemCompound: spec.isSystemCompound,
                isTimeBased: spec.isTimeBased,
                // Cardio-Flag aus Spec propagieren, sodass Ad-Hoc-
                // Cardio-Einheiten (Freier Lauf, Radfahren, ...) korrekt
                // klassifiziert in den Picker landen.
                isCardio: spec.isCardio,
                enduranceSportKind: spec.enduranceSportKind,
                // Belastungsfaktoren aus der Spec uebernehmen,
                // sodass der spaetere Recovery-Score schon vom ersten
                // Workout an mit sinnvollen Werten rechnen kann.
                systemicFatigueFactor: spec.systemicFatigueFactor,
                localMuscleDamageFactor: spec.localMuscleDamageFactor,
                cnsDemandFactor: spec.cnsDemandFactor,
                axialLoadFactor: spec.axialLoadFactor,
                technicalComplexityFactor: spec.technicalComplexityFactor,
                recoveryClass: spec.recoveryClass,
                // i18n-Lookup-Key + isSystemProvided-Flag.
                // Beide propagieren aus der Spec — Library-Eintraege
                // mit annotiertem Key bekommen multilinguale Anzeige,
                // alle anderen fallen auf das deutsche `name` zurueck.
                localizationKey: spec.localizationKey,
                isSystemProvided: true,
                isDeactivated: spec.isDeactivated
            )
            context.insert(template)
        }
        return true
    }

    /// README 2.35: One-Shot-Backfill fuer NEUE System-Library-Eintraege.
    ///
    /// `seedIfNeeded` seedet nur ein KOMPLETT leeres System-Library-Set
    /// (siehe dortiger Kommentar) - jeder Bestandsnutzer, der die App schon
    /// vor einem neu hinzugekommenen `ExerciseLibraryData.all`-Eintrag
    /// gestartet hat, bekommt diesen neuen Eintrag NIE in die persistierte
    /// `ExerciseTemplate`-Tabelle. `ExerciseLibraryPickerSheet`/
    /// `ExerciseLibraryView` fragen aber genau diese Tabelle ab (nicht
    /// `ExerciseLibraryData.all` direkt) - ohne diesen Backfill waere ein
    /// neuer Eintrag fuer alle Bestandsnutzer dauerhaft unsichtbar im
    /// Picker. Konkreter Ausloeser: die "Run Interval"/"Cycling Interval"-
    /// Eintraege aus README 2.35 (Ad-Hoc-Zeitformat-Start, 43b) - generisch
    /// gehalten, damit jede kuenftige Library-Erweiterung automatisch
    /// nachzieht, statt denselben Bug bei der naechsten neuen Uebung zu
    /// wiederholen.
    ///
    /// Strategie: Diff zwischen `ExerciseLibraryData.all`-Namen und den
    /// bereits persistierten System-Template-Namen (`isCustom == false`);
    /// jeder fehlende Name wird als neues `ExerciseTemplate` nachgezogen -
    /// identischer Konstruktions-Code wie `seedIfNeeded`s Schleife.
    ///
    /// Idempotent: nach dem ersten erfolgreichen Pass ist die Differenzmenge
    /// leer, der Fetch bleibt aber (wie bei den anderen Backfills) guenstig
    /// genug fuer jeden App-Start. Auf einem frischen Install laeuft
    /// `seedIfNeeded` VOR diesem Aufruf und hat bereits alle Namen inseriert,
    /// die Differenzmenge ist dann ebenfalls leer.
    ///
    /// Returns: Anzahl der nachgezogenen Eintraege.
    @discardableResult
    public static func backfillNewLibraryEntriesIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        // Wie bei `seedIfNeeded` — ein fehlgeschlagener
        // Fetch darf nicht als "keine Namen vorhanden" gelten, sonst wuerde
        // JEDER Library-Eintrag faelschlich als "fehlt noch" erneut eingefuegt.
        let existingTemplates: [ExerciseTemplate]
        do {
            existingTemplates = try context.fetch(descriptor)
        } catch {
            return 0
        }
        let existingNames = Set(existingTemplates.map(\.name))

        var updated = 0
        for spec in ExerciseLibraryData.all where !existingNames.contains(spec.name) {
            let template = ExerciseTemplate(
                name: spec.name,
                equipment: spec.equipment,
                primaryMuscle: spec.primaryMuscle,
                isCustom: false,
                difficultyLevel: spec.difficultyLevel,
                isSystemCompound: spec.isSystemCompound,
                isTimeBased: spec.isTimeBased,
                isCardio: spec.isCardio,
                enduranceSportKind: spec.enduranceSportKind,
                systemicFatigueFactor: spec.systemicFatigueFactor,
                localMuscleDamageFactor: spec.localMuscleDamageFactor,
                cnsDemandFactor: spec.cnsDemandFactor,
                axialLoadFactor: spec.axialLoadFactor,
                technicalComplexityFactor: spec.technicalComplexityFactor,
                recoveryClass: spec.recoveryClass,
                localizationKey: spec.localizationKey,
                isSystemProvided: true,
                isDeactivated: spec.isDeactivated
            )
            context.insert(template)
            updated += 1
        }
        return updated
    }

    /// Synchronisiert `isDeactivated` von `ExerciseLibraryData.all`
    /// auf bereits persistierte System-Templates.
    ///
    /// Anders als die uebrigen Backfills in dieser Datei: KEIN Nil-Gate,
    /// sondern ein Resync bei JEDEM Start. Die GIF-Bibliotheks-Bereinigung
    /// deaktiviert Uebungen schrittweise ueber mehrere PRs hinweg —
    /// ein einmaliger Backfill wuerde eine spaetere Spec-Aenderung an einer
    /// bereits einmal synchronisierten Zeile nie wieder nachziehen. Guenstig
    /// genug fuer jeden App-Start: identischer Fetch wie
    /// `backfillNewLibraryEntriesIfNeeded` oben, Schreibzugriff nur bei
    /// tatsaechlicher Abweichung.
    ///
    /// Returns: Anzahl der tatsaechlich geaenderten Zeilen.
    @discardableResult
    public static func syncDeactivationFlagsIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        let existingTemplates: [ExerciseTemplate]
        do {
            existingTemplates = try context.fetch(descriptor)
        } catch {
            return 0
        }
        guard !existingTemplates.isEmpty else { return 0 }

        let deactivatedNames = Set(ExerciseLibraryData.all.filter(\.isDeactivated).map(\.name))
        var updated = 0
        for template in existingTemplates {
            let shouldBeDeactivated = deactivatedNames.contains(template.name)
            if template.isDeactivated != shouldBeDeactivated {
                template.isDeactivated = shouldBeDeactivated
                updated += 1
            }
        }
        return updated
    }

    /// Zieht Korrekturen an Katalogeintraegen auf bestehende System-Vorlagen nach (Review PL2-08). Wie
    /// `syncDeactivationFlagsIfNeeded` bei jedem Start, geschrieben wird nur bei Abweichung. Eigene Uebungen bleiben.
    @discardableResult
    public static func syncCatalogMetadataIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        let templates = (try? context.fetch(descriptor)) ?? []
        var updated = 0
        for template in templates {
            guard let spec = ExerciseLibraryData.byName[template.name] else { continue }
            let changes: [Bool] = [
                sync(template, \.equipment, spec.equipment),
                sync(template, \.primaryMuscle, spec.primaryMuscle),
                sync(template, \.difficultyLevel, spec.difficultyLevel),
                sync(template, \.isSystemCompound, spec.isSystemCompound),
                sync(template, \.isTimeBased, spec.isTimeBased),
                sync(template, \.isCardio, spec.isCardio),
                sync(template, \.enduranceSportKind, spec.enduranceSportKind),
                sync(template, \.systemicFatigueFactor, spec.systemicFatigueFactor),
                sync(template, \.localMuscleDamageFactor, spec.localMuscleDamageFactor),
                sync(template, \.cnsDemandFactor, spec.cnsDemandFactor),
                sync(template, \.axialLoadFactor, spec.axialLoadFactor),
                sync(template, \.technicalComplexityFactor, spec.technicalComplexityFactor),
                sync(template, \.recoveryClass, spec.recoveryClass),
                sync(template, \.localizationKey, spec.localizationKey)
            ]
            if changes.contains(true) { updated += 1 }
        }
        return updated
    }

    private static func sync<Value: Equatable>(
        _ template: ExerciseTemplate, _ keyPath: ReferenceWritableKeyPath<ExerciseTemplate, Value>, _ value: Value
    ) -> Bool {
        guard template[keyPath: keyPath] != value else { return false }
        template[keyPath: keyPath] = value
        return true
    }

    /// Backfill `enduranceSportKind` onto existing system templates.
    ///
    /// `seedIfNeeded`/`backfillNewLibraryEntriesIfNeeded` insert new templates
    /// with the correct sport kind, but pre-existing templates got nil because
    /// the field didn't exist yet. This one-shot pass writes the sport kind from
    /// `ExerciseLibraryData.all` onto every system template where it is still nil.
    /// Idempotent: after the first run all matched templates have a value, so the
    /// filter finds nothing on subsequent launches.
    @discardableResult
    public static func backfillEnduranceSportKindIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false && $0.enduranceSportKindRaw == nil }
        )
        let templates: [ExerciseTemplate]
        do {
            templates = try context.fetch(descriptor)
        } catch {
            return 0
        }
        guard !templates.isEmpty else { return 0 }
        var sportKindByName: [String: String] = [:]
        for spec in ExerciseLibraryData.all {
            if let kind = spec.enduranceSportKind {
                sportKindByName[spec.name] = kind.rawValue
            }
        }
        var updated = 0
        for template in templates {
            if let raw = sportKindByName[template.name] {
                template.enduranceSportKindRaw = raw
                updated += 1
            }
        }
        return updated
    }

    /// Propagiert enduranceSportKind auf bestehende Plan-Exercises,
    /// die vor dem DayEditorView-/ActiveWorkoutView-Fix angelegt wurden.
    /// Primär: exerciseTemplateID → System-Template. Fallback: Name-Match gegen
    /// System-Templates für HealthKit-importierte Exercises (day == nil, keine
    /// exerciseTemplateID weil ExerciseTemplateIDBackfill.doneKey bereits gesetzt
    /// war; ExternalWorkoutImportService.backfillEnduranceSportKindIfNeeded läuft
    /// nur bei neuen Syncs und heilt keine alten nil-Einträge).
    /// Idempotent — Predicate filtert nur nil-Eintraege.
    @discardableResult
    public static func backfillExerciseEnduranceSportKindIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<Exercise>(
            predicate: #Predicate { $0.isCardio == true && $0.enduranceSportKindRaw == nil }
        )
        let exercises: [Exercise]
        do {
            exercises = try context.fetch(descriptor)
        } catch {
            return 0
        }
        guard !exercises.isEmpty else { return 0 }
        // Lookup-Tabellen aus persistierten System-Templates aufbauen (nicht
        // aus ExerciseLibraryData.all), damit nur tatsächlich vorhandene,
        // eindeutig zugeordnete Templates als Quelle dienen.
        let templateDescriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isSystemProvided == true }
        )
        let systemTemplates = (try? context.fetch(templateDescriptor)) ?? []
        var sportKindByTemplateID: [UUID: String] = [:]
        var sportKindByName: [String: String] = [:]
        for t in systemTemplates {
            if let raw = t.enduranceSportKindRaw {
                sportKindByTemplateID[t.id] = raw
                sportKindByName[t.name] = raw
            }
        }
        guard !sportKindByTemplateID.isEmpty else { return 0 }
        var updated = 0
        for exercise in exercises {
            // templateID-Pfad zuerst; faellt auf Name durch wenn ID fehlt oder
            // auf ein nicht mehr existierendes Template zeigt (Dedup-Migration).
            let raw = exercise.exerciseTemplateID.flatMap { sportKindByTemplateID[$0] }
                      ?? sportKindByName[exercise.name]
            if let raw {
                exercise.enduranceSportKindRaw = raw
                updated += 1
            }
        }
        return updated
    }

    /// Gruppiert alle System-Templates (`isCustom == false`) case-insensitiv
    /// nach `name` und behaelt pro Gruppe genau EINEN Eintrag — bevorzugt
    /// den mit gesetztem `localizationKey` (deterministische Wahl, falls sich
    /// Duplikate je unterscheiden sollten; im Normalfall sind alle Kopien
    /// identisch, da sie aus derselben `ExerciseLibraryData`-Spec stammen).
    /// Custom-Templates (`isCustom == true`) sind nie betroffen — Nutzer
    /// koennen bewusst mehrere eigene Uebungen mit gleichem Namen anlegen.
    ///
    /// Sicher bzgl. bestehender Referenzen: `Exercise`/`ExerciseLog`/
    /// `PersonalRecordEntry` speichern `exerciseTemplateID` als reinen
    /// UUID-Scalar-Wert (KEIN `@Relationship`, siehe `ExerciseTemplate.id`-
    /// Dokumentation) — PR-/Verlaufs-Gruppierung vergleicht nur diesen
    /// gespeicherten Wert, ohne die lebende `ExerciseTemplate`-Zeile erneut
    /// aufzuloesen. Loeschen ueberzaehliger Duplikate kann also keine
    /// bestehende Historie brechen. Sollte eine bereits adoptierte Exercise
    /// zufaellig auf die ID eines geloeschten Duplikats zeigen: NICHT mehr
    /// via `ExerciseTemplateIDBackfill.runIfNeeded` geheilt (dessen
    /// Konsistenz-Check ist einmalig, siehe `doneKey` dort — ein Dedup-Fund
    /// NACH gesetztem Flag wird dort nie wieder angefasst; genau dieses
    /// Muster hat bereits `backfillExerciseEnduranceSportKindIfNeeded` hier
    /// im File einmal lokal reparieren muessen, siehe 607922a1). Fuer den
    /// Plan-Pfad faengt `Exercise.catalogIdentity(in:)` das stattdessen ab:
    /// eine gesetzte, aber nicht mehr auffindbare ID faellt auf denselben
    /// alias-faehigen Namens-Lookup zurueck wie eine Zeile ohne ID.
    ///
    /// Idempotent: nach dem ersten Durchlauf hat jede Namensgruppe genau
    /// einen Eintrag, der Gruppierungs-Schritt findet dann nichts mehr.
    ///
    /// Returns: Anzahl der geloeschten Duplikate.
    @discardableResult
    public static func deduplicateTemplatesIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        let systemTemplates: [ExerciseTemplate]
        do {
            systemTemplates = try context.fetch(descriptor)
        } catch {
            return 0
        }
        guard systemTemplates.count > 1 else { return 0 }

        var byName: [String: [ExerciseTemplate]] = [:]
        for template in systemTemplates {
            byName[template.name.lowercased(), default: []].append(template)
        }

        var removed = 0
        for group in byName.values where group.count > 1 {
            let sorted = group.sorted { lhs, rhs in
                (lhs.localizationKey != nil ? 0 : 1) < (rhs.localizationKey != nil ? 0 : 1)
            }
            for duplicate in sorted.dropFirst() {
                context.delete(duplicate)
                removed += 1
            }
        }
        return removed
    }

    /// Benennt System-Vorlagen aus aelteren Installationen (deutsche Katalognamen) auf den kanonischen englischen
    /// Namen um, bevor Backfills nach Namen vergleichen. Eigene Uebungen bleiben unberuehrt; idempotent.
    @discardableResult
    public static func renameLegacySystemTemplatesIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == false }
        )
        guard let templates = try? context.fetch(descriptor) else { return 0 }
        var renamed = 0
        for template in templates {
            guard let canonical = ExerciseLegacyNames.canonicalByLegacyName[template.name] else { continue }
            template.name = canonical
            renamed += 1
        }
        return renamed
    }

    /// One-Shot-Backfill der Snapshot-Felder auf vorhandenen
    /// `ExerciseLog`-Eintraegen. Bestand aus den Pre-DEL-051-Versionen hat
    /// `exerciseNameSnapshot == nil` — `resolvedExerciseName` fallback'ed
    /// zwar auf `log.exercise?.name`, aber sobald eine Plan-Uebung jemals
    /// geloescht/getauscht wird, sind die Logs ohne Live-Referenz orphan
    /// UND ohne Snapshot. Dieser Pass schreibt die Snapshots EINMALIG auf
    /// alle bestehenden Logs nach, solange die Exercise noch da ist.
    ///
    /// Idempotent: ueberspringt Logs, die bereits einen Snapshot tragen, und
    /// orphan-Logs ohne erreichbare Exercise. Wird einmal pro App-Launch
    /// aus `RootView.task` aufgerufen — cheap genug, der FetchDescriptor
    /// erlaubt einen Filter auf nil-Snapshot, sodass der Bulk-Run nach dem
    /// ersten erfolgreichen Backfill leer durchlaeuft.
    ///
    /// Returns: Anzahl der nachgezogenen Eintraege (fuer Logging/Telemetry).
    @discardableResult
    public static func backfillLogSnapshotsIfNeeded(in context: ModelContext) -> Int {
        let pendingDescriptor = FetchDescriptor<ExerciseLog>(
            predicate: #Predicate { $0.exerciseNameSnapshot == nil }
        )
        let pending = (try? context.fetch(pendingDescriptor)) ?? []
        var updated = 0
        for log in pending {
            guard let exercise = log.exercise else { continue }
            log.exerciseNameSnapshot       = exercise.customName ?? exercise.name
            log.exerciseIsCardioSnapshot   = exercise.isCardio
            log.exerciseIsTimeBasedSnapshot = exercise.isTimeBased
            updated += 1
        }
        updated += backfillLaterLogSnapshotsIfNeeded(in: context)
        return updated
    }

    /// Zweiter Nachzieh-Pass fuer `exerciseRoleSnapshot`/
    /// `exerciseEnduranceSportKindSnapshot`/`exerciseOrderIndexSnapshot` —
    /// alle drei kamen NACH `exerciseNameSnapshot` dazu, also traegt zu
    /// diesem Zeitpunkt praktisch JEDER Bestands-Log bereits einen
    /// `exerciseNameSnapshot` (seit DEL-051). Das Gate oben
    /// (`exerciseNameSnapshot == nil`) erreicht diese drei neueren Felder
    /// deshalb nie — eigenes Gate auf `exerciseRoleSnapshot == nil` statt
    /// dessen, das die ueberwiegende Mehrheit der betroffenen Zeilen trifft
    /// (alle drei Felder wurden zur gleichen Zeit eingefuehrt), mit
    /// Backfill pro Feld statt pauschal, falls eine Zeile nur eins davon
    /// vermisst.
    private static func backfillLaterLogSnapshotsIfNeeded(in context: ModelContext) -> Int {
        let pendingDescriptor = FetchDescriptor<ExerciseLog>(
            predicate: #Predicate { $0.exerciseRoleSnapshot == nil }
        )
        let pending = (try? context.fetch(pendingDescriptor)) ?? []
        var updated = 0
        for log in pending {
            guard let exercise = log.exercise else { continue }
            var changed = false
            if log.exerciseRoleSnapshot == nil {
                log.exerciseRoleSnapshot = exercise.role.rawValue
                changed = true
            }
            if log.exerciseEnduranceSportKindSnapshot == nil, exercise.isCardio {
                log.exerciseEnduranceSportKindSnapshot = exercise.enduranceSportKindRaw
                changed = true
            }
            if log.exerciseOrderIndexSnapshot == nil {
                log.exerciseOrderIndexSnapshot = exercise.orderIndex
                changed = true
            }
            if changed { updated += 1 }
        }
        return updated
    }

    /// One-Shot-Backfill der `localizationKey`-Felder auf vorhandenen
    /// `TrainingPlan` + `TrainingDay`-Eintraegen. Pre-DEL-123-Daten haben den
    /// Key nicht — die Plan-Listen zeigen deutsche Strings im EN/TR-Modus.
    ///
    /// Strategie: konservatives Matching ueber `plan.programType` -> Template-
    /// Lookup. Nur wenn `plan.name` noch exakt der Template-DE-Name ist
    /// (also der User den Plan NICHT manuell umbenannt hat), schreiben wir
    /// den `localizationKey` rein. User-Custom-Renamen bleiben unangetastet
    /// und rendern weiter den User-getippten String.
    ///
    /// Day-Level: das gleiche Muster ueber `day.name == daySpec.name`. Rest-
    /// Tage (type == .rest mit Auto-Erzeugung) bekommen pauschal
    /// `day.restDay.title` falls sie noch den deutschen Default tragen.
    ///
    /// Idempotent: ueberspringt alle Plaene + Tage, die bereits einen Key
    /// tragen. Bei einem Cold-Start nach der ersten erfolgreichen Migration
    /// laeuft die Funktion praktisch leer durch.
    ///
    /// Das Plan-Gate (`plan.localizationKey == nil`) liess
    /// einen Tag fuer immer ohne Key zurueck, wenn er beim EINEN Durchlauf,
    /// in dem sein Plan bearbeitet wurde, weder der Ruhetag-Sonderfall war
    /// noch einen Namenstreffer in `daySpecsByName` fand — sein Plan faellt
    /// danach aus `pending` heraus und der Tag wird nie wieder besucht. Ein
    /// zweiter, vom Plan-Status entkoppelter Pass holt genau diese
    /// zurueckgebliebenen Tage direkt ueber ein eigenes Tag-Level-Gate nach.
    ///
    /// Returns: Anzahl der gesetzten Plan-Keys (Day-Updates implizit).
    @discardableResult
    public static func backfillPlanLocalizationKeysIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<TrainingPlan>(
            predicate: #Predicate { $0.localizationKey == nil }
        )
        let pending = (try? context.fetch(descriptor)) ?? []

        let templatesByID = Dictionary(
            uniqueKeysWithValues: ProgramTemplates.all.map { ($0.id, $0) }
        )

        var updated = 0
        for plan in pending {
            guard let template = templatesByID[plan.programType] else {
                // Wizard-Plaene vor Einfuehrung des Katalog-Schluessels: der
                // unveraenderte System-Name bekommt ihn nachtraeglich, damit
                // EN/TR "Custom Plan"/"Özel Plan" statt Deutsch sehen.
                if plan.programType == TrainingPlan.generatedProgramType,
                   plan.name == TrainingPlan.generatedPlanName {
                    plan.localizationKey = TrainingPlan.generatedPlanLocalizationKey
                    updated += 1
                }
                continue   // Custom-Plan ohne Template-Origin — Skip
            }
            // Konservatives Match: nur wenn der User den Plan-Namen NICHT
            // veraendert hat, propagieren wir den localizationKey.
            // Custom-Rename ist erkennbar daran, dass plan.name vom
            // Template-Default abweicht.
            guard plan.name == template.name else { continue }
            plan.localizationKey = template.localizationKey
            updated += 1

            // DaySpec-Index aufbauen und Tag-Namen matchen. Crash-sicher
            // (uniquingKeysWith statt uniqueKeysWithValues): Tag-Namen sind
            // frei vergeben und nicht eindeutigkeitsgeprueft, anders als IDs.
            let daySpecsByName = Dictionary(
                template.days.map { ($0.name, $0) },
                uniquingKeysWith: { first, _ in first }
            )
            for day in plan.days where day.localizationKey == nil {
                if day.type == .rest && day.name == "Ruhetag" {
                    day.localizationKey = "day.restDay.title"
                } else if let spec = daySpecsByName[day.name] {
                    day.localizationKey = spec.localizationKey
                }
            }
        }

        // Zweiter Pass: Tage, deren Plan laengst einen Key traegt, aber die
        // selbst noch keinen haben (siehe Bugfix-Hinweis oben). Ein frischer
        // Fetch sieht bereits die obigen In-Context-Aenderungen, also tauchen
        // soeben erst gesetzte Tage hier nicht nochmal auf.
        let danglingDayDescriptor = FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.localizationKey == nil }
        )
        let danglingDays = (try? context.fetch(danglingDayDescriptor)) ?? []
        var daySpecsByNameCache: [String: [String: DaySpec]] = [:]
        for day in danglingDays {
            guard let plan = day.plan, let template = templatesByID[plan.programType],
                  plan.name == template.name else { continue }
            if day.type == .rest && day.name == "Ruhetag" {
                day.localizationKey = "day.restDay.title"
                continue
            }
            let specsByName = daySpecsByNameCache[template.id] ?? Dictionary(
                template.days.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first }
            )
            daySpecsByNameCache[template.id] = specsByName
            if let spec = specsByName[day.name] {
                day.localizationKey = spec.localizationKey
            }
        }

        return updated
    }

    /// One-Shot-Backfill der `customName`-Felder auf SwiftData-Modellen.
    ///
    /// Pre-DEL-125 wurde der USER-Override direkt ins `name`-Feld geschrieben.
    /// Dadurch haben User-renamte Eintraege ihren custom Wert in `name` —
    /// gleichzeitig stoert das die Library/Template-Lookup-Logik, die ueber
    /// den deutschen System-Namen matcht.
    ///
    /// Strategie: konservativer Sweep. Pro Modell wird gecheckt, ob `name`
    /// dem System-Default entspricht. Wenn ja → nichts tun (User hat nicht
    /// umbenannt). Wenn nein → User hat umbenannt → `customName = name`
    /// setzen. `name` bleibt wie es ist (kein Restore moeglich ohne den
    /// urspruenglichen Template-Wert zu kennen, aber das ist OK — der
    /// Library-Lookup fuer Custom-Names schlaegt sowieso fehl und faellt
    /// zurueck auf raw name; mit customName-Override wird das nie sichtbar).
    ///
    /// Idempotent: filtert auf `customName == nil`. Nach erstem Erfolg leer.
    ///
    /// Returns: Anzahl der Eintraege mit gesetztem customName (Exercise +
    /// Plan + Day insgesamt).
    @discardableResult
    public static func backfillCustomNamesIfNeeded(in context: ModelContext) -> Int {
        var updated = 0

        // ─── Exercises ───────────────────────────────────────────────
        let libraryNames = Set(ExerciseLibraryData.all.map { $0.name })
        let exDescriptor = FetchDescriptor<Exercise>(
            predicate: #Predicate { $0.customName == nil }
        )
        let pendingExercises = (try? context.fetch(exDescriptor)) ?? []
        for exercise in pendingExercises {
            // System-Default = jeder Name, der im Library-Katalog steht.
            // Wenn der Name NICHT in der Library ist, hat der User entweder
            // umbenannt ODER eine Custom-Uebung selbst angelegt — beide Faelle
            // sollen ihren Namen in customName festhalten.
            //
            // Erst kanonisieren (`ExerciseLegacyNames`, wie `renameLegacySystem-
            // TemplatesIfNeeded` oben und `ExerciseLog.resolvedExerciseName`):
            // ein Exercise-Row, der VOR einem Katalog-Rename instanziiert wurde,
            // traegt sonst fuer immer den alten Namen als "User hat umbenannt",
            // obwohl der User die Uebung nie angefasst hat.
            if !libraryNames.contains(ExerciseLegacyNames.canonicalName(for: exercise.name)) {
                exercise.customName = exercise.name
                updated += 1
            }
        }

        // ─── Plans ───────────────────────────────────────────────────
        let templatesByID = Dictionary(
            uniqueKeysWithValues: ProgramTemplates.all.map { ($0.id, $0) }
        )
        let planDescriptor = FetchDescriptor<TrainingPlan>(
            predicate: #Predicate { $0.customName == nil }
        )
        let pendingPlans = (try? context.fetch(planDescriptor)) ?? []
        for plan in pendingPlans {
            let isSystemDefault: Bool = {
                guard let template = templatesByID[plan.programType] else {
                    // Wizard-Plan ("Plan bauen"): synthetische Huelle, bewusst
                    // nicht in `ProgramTemplates.all` — sein Name ist ein
                    // System-Default, keine Nutzer-Umbenennung.
                    if plan.programType == TrainingPlan.generatedProgramType {
                        return plan.name == TrainingPlan.generatedPlanName
                    }
                    // Custom-Plan ohne Template-Origin: nur der noch
                    // unbenannte Leer-Plan traegt einen System-Namen. Ohne
                    // diese Ausnahme wuerde sein deutscher Name beim naechsten
                    // Start als `customName` festgeschrieben und der
                    // Katalog-Schluessel waere wirkungslos.
                    return plan.localizationKey == TrainingPlan.blankPlanLocalizationKey
                        && plan.name == TrainingPlan.blankPlanName
                }
                return plan.name == template.name
            }()
            if !isSystemDefault {
                plan.customName = plan.name
                updated += 1
            }
        }

        // ─── Days ────────────────────────────────────────────────────
        let dayDescriptor = FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.customName == nil }
        )
        let pendingDays = (try? context.fetch(dayDescriptor)) ?? []
        for day in pendingDays {
            // System-Defaults sind die DaySpec-Namen aus dem Template +
            // unser Auto-Rest-Day "Ruhetag". Alles andere ist Custom.
            let isSystemDefault: Bool = {
                if day.type == .rest && day.name == "Ruhetag" { return true }
                if DefaultDayName.isAppGiven(
                    name: day.name, localizationKey: day.localizationKey, isInPlan: day.plan != nil
                ) { return true }
                // Wizard-Tage: Name stammt aus dem generierten `DaySpec`, ein
                // Template-Origin existiert nicht. `generatorSequenceIndex`
                // ist der Erzeugungs-Beweis (nur `build` stempelt ihn); ohne
                // diese Ausnahme friert der Name als `customName` fest — und
                // weil `customName` im Fingerprint steckt, sieht "Neu rechnen"
                // danach jeden Tag als editiert.
                if day.generatorSequenceIndex != nil { return true }
                guard let plan = day.plan,
                      let template = templatesByID[plan.programType] else { return false }
                return template.days.contains { $0.name == day.name }
            }()
            if !isSystemDefault {
                day.customName = day.name
                updated += 1
            }
        }

        // ─── Altbestand: von diesem Pass frueher eingefrorene Wizard-Namen ──
        // Vor obiger Ausnahme hat jeder App-Start Wizard-Plaene/-Tage
        // festgeschrieben (`customName == name`). Verlustfrei rueckbaubar:
        // `customName` ist dann nur eine Kopie des System-Namens, `name`
        // bleibt unveraendert. Eine echte Umbenennung (`customName != name`)
        // bleibt unangetastet. Nicht in `updated` eingerechnet (zaehlt nur
        // neu GESETZTE customNames).
        let generatedType = TrainingPlan.generatedProgramType
        let frozenPlans = (try? context.fetch(FetchDescriptor<TrainingPlan>(
            predicate: #Predicate { $0.programType == generatedType && $0.customName != nil }
        ))) ?? []
        for plan in frozenPlans where plan.customName == plan.name {
            plan.customName = nil
        }
        let frozenDays = (try? context.fetch(FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.generatorSequenceIndex != nil && $0.customName != nil }
        ))) ?? []
        for day in frozenDays where day.customName == day.name {
            day.customName = nil
        }
        // Spontane Tage, die dieser Pass frueher eingefroren hat (Review PL2-10).
        let namedDays = (try? context.fetch(FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.customName != nil }
        ))) ?? []
        for day in namedDays where day.plan == nil
            && DefaultDayName.adHocNames.contains(day.name) && day.customName == day.name {
            day.customName = nil
        }

        return updated
    }

    /// Phase 5: stempelt Wizard-Tage um, deren `generationFingerprint`
    /// aus der Formel VOR #227 stammt (ohne `isCompound`/`smartProgressionEnabled`/
    /// `progressionStep`/`cardioEquipment` pro Uebung). Ohne diesen Pass sieht
    /// "Neu rechnen" jeden vor dem 2026-11-29 erzeugten Plan als komplett
    /// editiert und meldet still "nichts umgeschrieben".
    ///
    /// Verlustfrei und konservativ: umgestempelt wird NUR, wenn der Stempel
    /// exakt der Legacy-Formel ueber den LIVE-Inhalt entspricht (= seit der
    /// Erzeugung nichts an den damals erfassten Feldern geaendert). Ein
    /// tatsaechlich editierter Tag passt auf keine der beiden Formeln und
    /// bleibt "editiert". MUSS NACH `backfillCustomNamesIfNeeded` laufen —
    /// `customName` steckt im Fingerprint. Idempotent.
    ///
    /// Returns: Anzahl umgestempelter Tage.
    @discardableResult
    public static func restampLegacyGenerationFingerprintsIfNeeded(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.generationFingerprint != nil }
        )
        var restamped = 0
        for day in (try? context.fetch(descriptor)) ?? [] {
            guard let stamp = day.generationFingerprint else { continue }
            let current = day.currentContentFingerprint
            guard stamp != current, stamp == day.legacyContentFingerprintBeforeExerciseEditorFields else { continue }
            day.generationFingerprint = current
            restamped += 1
        }
        return restamped
    }

    /// One-Shot-Backfill fuer spontane (ad-hoc) Workouts.
    ///
    /// Vor DEL-150 wurde der ephemere `TrainingDay` einer spontanen Session
    /// mit hartcodiertem DE-`name` ("Spontanes Workout") und OHNE
    /// `localizationKey` angelegt. Folge: im Trainingsverlauf erschien der
    /// Titel auf TR/EN-iPhones weiterhin deutsch (z.B. "Spontanes Workout"
    /// statt "Anlık Antrenman").
    ///
    /// Strategie: fuer jede ad-hoc-Session mit lebender Day-Reference ohne
    /// `localizationKey` wird `session.adHoc.dayName` gesetzt, sodass
    /// `TrainingDay.displayName` den Key in die aktuelle Locale resolved.
    /// Zusaetzlich wird der stale `dayName`-Snapshot genullt — die
    /// Day-Reference ist die Source-of-Truth fuer den Titel, und wenn der Day
    /// jemals nullified wird, soll der generische i18n-Fallback greifen statt
    /// des eingefrorenen deutschen Strings.
    ///
    /// Der Name-Guard ("Spontanes Workout"/"Spontanes Training") schuetzt
    /// gegen versehentliches Ueberschreiben — ad-hoc-Tage tragen immer einen
    /// dieser Auto-Defaults.
    ///
    /// Idempotent: filtert auf `day.localizationKey == nil`. Nach dem ersten
    /// erfolgreichen Pass laeuft die Funktion leer durch.
    ///
    /// Returns: Anzahl der reparierten Sessions.
    @discardableResult
    public static func backfillAdHocDayLocalizationIfNeeded(in context: ModelContext) -> Int {
        // Von den Tagen aus, nicht von den Sessions: eine verwaiste Tag-Referenz wuerde hier bei
        // jedem Start zum Absturz fuehren (Audit S1-01).
        let descriptor = FetchDescriptor<TrainingDay>(
            predicate: #Predicate { $0.localizationKey == nil }
        )
        let days = (try? context.fetch(descriptor)) ?? []
        var updated = 0
        for day in days where day.name == "Spontanes Workout" || day.name == "Spontanes Training" {
            let sessions = day.sessions.filter(\.isAdHoc)
            guard !sessions.isEmpty else { continue }
            day.localizationKey = "session.adHoc.dayName"
            for session in sessions {
                session.dayName = nil
                updated += 1
            }
        }
        return updated
    }

    /// One-Shot-Backfill der Custom-Exercise-Metadaten. Vor DEL-163
    /// kopierte der Adopt-Pfad (`addExercise(from:)`) Muskel + Equipment NICHT
    /// vom Template auf die `Exercise` — bereits adoptierte Custom-Uebungen
    /// haben daher `primaryMuscleRaw == nil` und fallen im Editor auf
    /// Brust/Koerpergewicht zurueck.
    ///
    /// Strategie: jede Exercise ohne Muskel-Override mit einem passenden
    /// CUSTOM-Template (Match ueber `exerciseTemplateID`) bekommt Muskel +
    /// Equipment aus dem Template nachgezogen. System-Uebungen (kein
    /// Custom-Template-Match) bleiben unangetastet — sie loesen ihren
    /// Muskel ueber den Library-Lookup.
    ///
    /// Vorher matchte diese Funktion nur ueber `exercise.name
    /// == customTemplate.name` — OHNE die eigentlich vorhandene stabile
    /// `exerciseTemplateID` zu pruefen. Legte ein User ein Custom-Template
    /// mit demselben Namen wie eine bereits adoptierte, noch unbackfillte
    /// System-Uebung an (keine Namens-Eindeutigkeits-Pruefung beim Anlegen),
    /// bekam die SYSTEM-Uebung faelschlich die Muskel-/Equipment-Daten des
    /// voellig unverwandten Custom-Templates uebergeschrieben — genau der
    /// Fall, den der Docstring oben ("System-Uebungen bleiben unangetastet")
    /// explizit ausschliessen wollte.
    ///
    /// Idempotent: filtert auf `primaryMuscleRaw == nil`. Nach erstem Erfolg
    /// laeuft die Funktion leer durch.
    @discardableResult
    public static func backfillCustomExerciseMetadataIfNeeded(in context: ModelContext) -> Int {
        let exDescriptor = FetchDescriptor<Exercise>(
            predicate: #Predicate { $0.primaryMuscleRaw == nil }
        )
        let pending = (try? context.fetch(exDescriptor)) ?? []
        guard !pending.isEmpty else { return 0 }

        let tplDescriptor = FetchDescriptor<ExerciseTemplate>(
            predicate: #Predicate { $0.isCustom == true }
        )
        let customTemplates = (try? context.fetch(tplDescriptor)) ?? []
        guard !customTemplates.isEmpty else { return 0 }
        let byID = Dictionary(
            customTemplates.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var updated = 0
        for exercise in pending {
            guard let templateID = exercise.exerciseTemplateID,
                  let template = byID[templateID] else { continue }
            exercise.primaryMuscleRaw = template.primaryMuscle.rawValue
            exercise.equipmentRaw = template.equipment.rawValue
            updated += 1
        }
        return updated
    }
}
#endif
