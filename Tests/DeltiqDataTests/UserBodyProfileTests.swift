#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Direkte Unit-Tests fuer berechnete `UserBodyProfile`-Properties (kein
/// Export/Import-Roundtrip — dafuer `DataPortabilityRoundtripTests`).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class UserBodyProfileTests: XCTestCase {

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: config)
    }

    @discardableResult
    private func makeProfile(in context: ModelContext) -> UserBodyProfile {
        let profile = UserBodyProfile(
            birthDate: Date(timeIntervalSince1970: 760_000_000),
            heightCm: 172, profile: .male, goalWeightKg: 74, environment: .gym
        )
        context.insert(profile)
        return profile
    }

    /// Fix "Doppelte Abnehmen-Semantik": `.fatloss` existierte kurzzeitig als
    /// eigener `TrainingGoal`-Fall auf diesem Branch, bevor er wieder mit
    /// `.weightLoss` zusammengelegt wurde. Ein zwischenzeitlich geschriebener
    /// oder importierter Rohwert "fatloss" darf nicht crashen oder auf
    /// `.hybrid` zurueckfallen, sondern muss weiter als `.weightLoss` lesbar
    /// bleiben.
    func testOldFatlossRawValueDecodesToWeightLoss() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.trainingGoalRaw = "fatloss"

        XCTAssertEqual(profile.trainingGoal, .weightLoss)
    }

    /// Ein voellig unbekannter Rohwert (weder aktueller noch alter Case)
    /// faellt weiterhin auf `.hybrid` zurueck statt zu crashen.
    func testUnknownRawValueFallsBackToHybrid() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.trainingGoalRaw = "does-not-exist"

        XCTAssertEqual(profile.trainingGoal, .hybrid)
    }

    /// Setzen via die typisierte Property schreibt weiterhin den echten
    /// `TrainingGoal.weightLoss`-Rohwert, keinen alten "fatloss"-Reststand.
    func testSettingWeightLossWritesCurrentRawValue() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.trainingGoal = .weightLoss

        XCTAssertEqual(profile.trainingGoalRaw, "weightLoss")
    }

    // MARK: - Start-Check: baselineAssessment get/set

    func testBaselineAssessmentDefaultsToNil() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        XCTAssertNil(profile.baselineAssessment)
    }

    func testSettingBaselineAssessmentRoundTripsThroughFlatFields() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        let assessment = BaselineAssessment(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            source: .guidedTest,
            safetyStatus: .clear,
            pushUp: PushUpAssessment(variant: .incline, cleanReps: 6),
            chairSquat: ChairSquatAssessment(cleanReps: 9, durationSeconds: 30),
            pull: PullAssessment(variant: .assistedPullUp, cleanReps: 3),
            plank: PlankAssessment(seconds: 25),
            cardio: CardioBaseline(answer: .runsRegularly),
            pushSelfAssessment: nil,
            legsSelfAssessment: nil,
            pullSelfAssessment: nil,
            desiredFirstWeekIntensity: .comfortablyChallenging
        )

        profile.baselineAssessment = assessment

        XCTAssertEqual(profile.baselineAssessment, assessment)
        // Stichprobe auf den flachen Feldern selbst — das ist der eigentliche
        // Persistenz-Vertrag (CSV-Export liest genau diese, nicht den Struct).
        XCTAssertEqual(profile.baselinePushUpVariantRaw, "incline")
        XCTAssertEqual(profile.baselinePushUpCleanReps, 6)
        XCTAssertEqual(profile.baselineChairSquatCleanReps, 9)
        XCTAssertEqual(profile.baselinePullVariantRaw, "assistedPullUp")
        XCTAssertEqual(profile.baselineCardioAnswerRaw, "runsRegularly")
    }

    /// Fehlt eines der vier Pflichtfelder (hier: kein Datum, also "nie
    /// gesetzt"), ist das Gesamtergebnis `nil` — keine Teil-Rekonstruktion
    /// aus verwaisten Einzelfeldern.
    func testBaselineAssessmentIsNilIfRequiredFieldsAreMissingEvenWithPartialData() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.baselinePushUpVariantRaw = "standard"
        profile.baselinePushUpCleanReps = 10

        XCTAssertNil(profile.baselineAssessment)
    }

    /// Setzen von `nil` loescht alle Einzelfelder wieder — kein Karteileichen-
    /// Risiko, falls ein Nutzer seinen Check zurueckzieht.
    func testSettingNilClearsAllUnderlyingFields() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)
        profile.baselineAssessment = BaselineAssessment(
            date: Date(), source: .guidedTest, safetyStatus: .clear,
            pushUp: PushUpAssessment(variant: .standard, cleanReps: 10)
        )

        profile.baselineAssessment = nil

        XCTAssertNil(profile.baselineDate)
        XCTAssertNil(profile.baselineSourceRaw)
        XCTAssertNil(profile.baselinePushUpVariantRaw)
        XCTAssertNil(profile.baselinePushUpCleanReps)
    }

    /// Modul-5-Audit: `safetyStatus == nil` ("Frage nie gestellt", z.B.
    /// Selbsteinschaetzungs-Einstieg) ist seit diesem Fix KEIN Pflichtfeld
    /// mehr — die restlichen drei Pflichtfelder (date/source/intensity)
    /// reichen fuer eine volle Rekonstruktion, inklusive bereits erfasster
    /// Testwerte. Vorher wurde das faelschlich als "kein Check vorhanden"
    /// behandelt und der GESAMTE Check (inkl. Push-up-Daten) verworfen.
    func testBaselineAssessmentWithNilSafetyStatusStillReconstructsFully() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        let assessment = BaselineAssessment(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            source: .selfAssessment,
            safetyStatus: nil,
            pushUp: PushUpAssessment(variant: .standard, cleanReps: 12)
        )
        profile.baselineAssessment = assessment

        XCTAssertEqual(profile.baselineAssessment, assessment)
        XCTAssertNil(profile.baselineAssessment?.safetyStatus)
        XCTAssertEqual(profile.baselineAssessment?.pushUp, PushUpAssessment(variant: .standard, cleanReps: 12),
                       "Testwerte duerfen nicht verworfen werden, nur weil safetyStatus nil ist")
    }

    /// Ein unbekannter Rohwert in EINEM Unterfeld (z.B. nach einem
    /// zukuenftigen Enum-Rename) darf nicht die anderen, gueltigen Felder
    /// mitreissen — nur das betroffene Unterergebnis wird `nil`.
    func testUnknownSubFieldRawValueDropsOnlyThatSubResult() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)
        profile.baselineAssessment = BaselineAssessment(
            date: Date(timeIntervalSince1970: 1_700_000_000),
            source: .guidedTest,
            safetyStatus: .clear,
            plank: PlankAssessment(seconds: 30)
        )
        profile.baselinePushUpVariantRaw = "does-not-exist-anymore"
        profile.baselinePushUpCleanReps = 10

        XCTAssertNil(profile.baselineAssessment?.pushUp)
        XCTAssertEqual(profile.baselineAssessment?.plank, PlankAssessment(seconds: 30))
    }

    // MARK: - Geraeteliste je Trainingsort

    /// Home-Gym speichern, Trainingsort Gym, wieder Home-Gym: dieselbe Liste wie vorher.
    func testHomeGymListSurvivesASwitchToGymAndBack() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)
        profile.switchTrainingLocation(to: .homeGym)
        profile.equipmentProfile = UserEquipmentProfile(availability: [.dumbbell: .available], counts: [.dumbbell: 2])
        profile.confirmEquipmentProfileComplete()
        let homeList = profile.equipmentProfile

        profile.switchTrainingLocation(to: .gym)
        try container.mainContext.save()
        XCTAssertEqual(profile.environment, .gym)
        XCTAssertFalse(profile.equipmentProfileConfirmedComplete, "the gym does not inherit the home list")
        XCTAssertTrue(profile.equipmentProfile.statesNothing)
        XCTAssertEqual(profile.equipment(at: .homeGym), LocationEquipment(profile: homeList, confirmedComplete: true))

        profile.switchTrainingLocation(to: .homeGym)
        XCTAssertEqual(profile.environment, .homeGym)
        XCTAssertEqual(profile.equipmentProfile, homeList)
        XCTAssertTrue(profile.equipmentProfileConfirmedComplete)
        XCTAssertEqual(profile.equipmentPreferences, homeList.legacyEquipmentPreferences)
    }

    func testSwitchingToTheSameLocationChangesNothing() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)
        profile.confirmBodyweightOnly()

        profile.switchTrainingLocation(to: .gym)

        XCTAssertTrue(profile.equipmentProfileConfirmedComplete)
        XCTAssertEqual(profile.equipmentByLocationRaw, [])
    }

    // MARK: - Smart-Onboarding-Epic Phase 2: equipmentProfile get/set

    /// "Eine leere alte Auswahl bleibt unbekannt" — ein frisches Profil (wie
    /// ein echtes Bestandsprofil vor dieser Phase) liest fuer JEDES Item
    /// `.unknown`, nie `.unavailable`.
    func testEquipmentProfileDefaultsToAllUnknown() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        for item in EquipmentItem.allCases {
            XCTAssertEqual(profile.equipmentProfile.availability(for: item), .unknown)
            XCTAssertNil(profile.equipmentProfile.count(for: item))
        }
    }

    func testSettingEquipmentProfileRoundTripsThroughFlatFields() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(
            availability: [.kettlebell: .available, .pullUpBar: .unavailable],
            counts: [.kettlebell: 2]
        )

        XCTAssertEqual(Set(profile.equipmentAvailableItemsRaw), ["kettlebell"])
        XCTAssertEqual(Set(profile.equipmentUnavailableItemsRaw), ["pullUpBar"])
        XCTAssertEqual(profile.equipmentItemCountsRaw, ["kettlebell:2"])

        XCTAssertEqual(profile.equipmentProfile.availability(for: .kettlebell), .available)
        XCTAssertEqual(profile.equipmentProfile.availability(for: .pullUpBar), .unavailable)
        XCTAssertEqual(profile.equipmentProfile.availability(for: .barbell), .unknown, "Unberuehrtes Item bleibt unbekannt")
        XCTAssertEqual(profile.equipmentProfile.count(for: .kettlebell), 2)
    }

    /// Ein Item darf nie gleichzeitig in beiden Rohlisten stehen — Umschalten
    /// von verfuegbar auf nicht-verfuegbar muss den alten Eintrag ersetzen,
    /// nicht duplizieren.
    func testTogglingAvailabilityNeverLeavesItemInBothRawLists() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(availability: [.rack: .available])
        XCTAssertTrue(profile.equipmentAvailableItemsRaw.contains("rack"))
        XCTAssertFalse(profile.equipmentUnavailableItemsRaw.contains("rack"))

        profile.equipmentProfile = UserEquipmentProfile(availability: [.rack: .unavailable])
        XCTAssertFalse(profile.equipmentAvailableItemsRaw.contains("rack"))
        XCTAssertTrue(profile.equipmentUnavailableItemsRaw.contains("rack"))
    }

    /// Gleicher Robustness-Pattern wie `equipmentPreferences`/
    /// `activeDashboardWidgets`: ein veralteter Rohwert (Enum-Case existiert
    /// nicht mehr) wird beim Lesen stillschweigend uebersprungen statt zu
    /// crashen oder die uebrigen Eintraege zu verwerfen.
    func testStaleRawItemIsIgnoredOnRead() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentAvailableItemsRaw = ["kettlebell", "does-not-exist-anymore"]
        profile.equipmentItemCountsRaw = ["kettlebell:2", "garbage", "does-not-exist-anymore:3"]

        XCTAssertEqual(profile.equipmentProfile.availability(for: .kettlebell), .available)
        XCTAssertEqual(profile.equipmentProfile.count(for: .kettlebell), 2)
    }

    /// Nur Items mit `supportsCount == true` werden ueberhaupt in Betracht
    /// gezogen fuer die Stueckzahl-Erfassung in echten Aufrufen — der
    /// Accessor selbst ist zwar permissiv (encodiert, was ihm gegeben wird),
    /// aber ein Item OHNE erfasste Stueckzahl bleibt nil, niemals 0.
    func testCountDefaultsToNilNotZeroWhenNeverSet() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(availability: [.dumbbell: .available])

        XCTAssertNil(profile.equipmentProfile.count(for: .dumbbell))
    }

    /// Korrektur V5 (vorher fehlender Fall): ein explizit auf `.unknown`
    /// gesetztes Item (Bank/Klimmzugstange im `EquipmentProfileEditor`) muss
    /// als EIGENE, dritte Rohliste persistiert werden — nicht nur ueber die
    /// Abwesenheit aus den beiden anderen Listen. Vorher landete `.unknown`
    /// in KEINER der zwei Listen, war also ab dem naechsten Lesen nicht mehr
    /// von einem nie angefassten Item unterscheidbar (siehe
    /// `equipmentUnknownItemsRaw`-Doc).
    func testExplicitUnknownPersistsInItsOwnRawListAndRoundTrips() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(
            availability: [.adjustableBench: .unknown, .pullUpBar: .available]
        )

        XCTAssertEqual(profile.equipmentUnknownItemsRaw, ["adjustableBench"])
        XCTAssertFalse(profile.equipmentAvailableItemsRaw.contains("adjustableBench"))
        XCTAssertFalse(profile.equipmentUnavailableItemsRaw.contains("adjustableBench"))

        XCTAssertEqual(profile.equipmentProfile.availability(for: .adjustableBench), .unknown)
        XCTAssertEqual(profile.equipmentProfile.availability(for: .pullUpBar), .available)
    }

    /// Kernregression des gemeldeten Bugs: eine explizite "Weiß ich nicht"-
    /// Aussage fuer Bank/Klimmzugstange muss die anschliessende vollstaendige
    /// Bestaetigung der Equipment-Erfassung (`confirmEquipmentProfileComplete`,
    /// der reale Produktions-Pfad — ruft intern `equipmentProfile` GETTER,
    /// dann `confirmRemainingAsUnavailable()`, dann den SETTER auf) ueberleben
    /// — exakt wie `EquipmentRequirementTests.
    /// testConfirmRemainingAsUnavailableNeverOverridesAnExplicitlyUnknownItem`
    /// es fuer das reine Core-Struct schon verlangt, hier aber zusaetzlich
    /// durch die tatsaechliche SwiftData-Rohfeld-Persistenz hindurch. Vor dem
    /// Fix waere `.adjustableBench` nach dem Setter/Getter-Roundtrip aus
    /// KEINER Rohliste mehr lesbar gewesen (ununterscheidbar von "nie
    /// angefasst") und haette hier faelschlich `.unavailable` ergeben.
    func testExplicitlyUnknownBenchSurvivesConfirmEquipmentProfileCompleteThroughPersistence() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(availability: [.adjustableBench: .unknown])
        profile.confirmEquipmentProfileComplete()

        XCTAssertEqual(profile.equipmentProfile.availability(for: .adjustableBench), .unknown,
                       "Explizit 'weiß ich nicht' darf durch die Bestaetigung nicht zu 'nicht vorhanden' kippen")
        XCTAssertEqual(profile.equipmentProfile.availability(for: .pullUpBar), .unavailable,
                       "Ein wirklich nie angefasstes Item kippt weiterhin wie gewohnt zu unavailable")
    }

    // MARK: - Smart-Onboarding-Epic Phase 3: Bestaetigung + Legacy-Sync

    func testConfirmEquipmentProfileCompleteConvertsUnknownItemsAndSetsFlag() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.equipmentProfile = UserEquipmentProfile(availability: [.kettlebell: .available])
        profile.confirmEquipmentProfileComplete()

        XCTAssertTrue(profile.equipmentProfileConfirmedComplete)
        XCTAssertEqual(profile.equipmentProfile.availability(for: .kettlebell), .available)
        XCTAssertEqual(profile.equipmentProfile.availability(for: .barbell), .unavailable,
                       "Nicht ausgewaehlt + jetzt bestaetigt -> explizit nicht verfuegbar")
    }

    /// Zentrale Korrektheits-Anforderung: VOR der Bestaetigung darf die
    /// aeltere `equipmentPreferences`-Spalte nicht veraendert werden, sonst
    /// wuerde eine unvollstaendige Zwischenauswahl den bestehenden Plan-
    /// Matcher-Hartfilter (`PlanMatchmaker.equipmentMatches`) vorzeitig
    /// scharf schalten (leeres Set = "nicht gepflegt", ein verfruehtes
    /// `[.bodyweight]` waere bereits NICHT leer und wuerde sofort filtern).
    func testEquipmentPreferencesStaysEmptyBeforeConfirmation() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.setEquipmentAvailability(.available, for: .kettlebell)

        XCTAssertTrue(profile.equipmentPreferences.isEmpty,
                      "Vor der Bestaetigung darf die alte Spalte nicht befuellt werden")
        XCTAssertFalse(profile.equipmentProfileConfirmedComplete)
    }

    func testConfirmEquipmentProfileCompleteSyncsLegacyEquipmentPreferences() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.setEquipmentAvailability(.available, for: .kettlebell)
        profile.confirmEquipmentProfileComplete()

        XCTAssertEqual(profile.equipmentPreferences, [.bodyweight, .kettlebell])
    }

    /// Nach der ersten Bestaetigung synchronisiert jede weitere
    /// `setEquipmentAvailability`-Aenderung sofort weiter (die Erfassung
    /// gilt als abgeschlossen, ein neuer Gegenstand ist nur ein Update
    /// eines bereits vollstaendigen Bildes, kein verfruehter Zwischenstand).
    func testSetEquipmentAvailabilitySyncsLiveAfterConfirmation() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.confirmEquipmentProfileComplete() // alles unavailable, bestaetigt
        profile.setEquipmentAvailability(.available, for: .barbell)

        XCTAssertEqual(profile.equipmentPreferences, [.bodyweight, .barbell])
    }

    func testSetEquipmentAvailabilityNilRemovesEntryInsteadOfMarkingUnavailable() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.setEquipmentAvailability(.available, for: .rack)
        profile.setEquipmentAvailability(nil, for: .rack)

        XCTAssertEqual(profile.equipmentProfile.availability(for: .rack), .unknown,
                       "Ein erneutes Abwaehlen VOR der Bestaetigung macht das Item wieder unbekannt, nie explizit nicht-verfuegbar")
    }

    // MARK: - activeDashboardWidgets — Rollback-Kompatibilitaet (Commit 3e5a9f6)

    /// Bestehende Nutzer, die `trainingLoadCard` in ihrer gespeicherten
    /// Widget-Reihenfolge haben, duerfen dadurch weder crashen noch alle
    /// anderen Widgets verlieren. Der compactMap-Filter in
    /// `activeDashboardWidgets` muss den unbekannten Raw-Value stillschweigend
    /// ueberspringen und die gueltigen Widgets in ihrer Reihenfolge erhalten.
    func testRemovedTrainingLoadCardRawValueIsDroppedSilently() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        // Simuliert ein vor-Rollback gespeichertes Widget-Array:
        // trainingLoadCard ist jetzt kein gueltiger Case mehr.
        profile.activeDashboardWidgetsRaw = [
            "nextWorkout",
            "trainingLoadCard",   // entfernter Case — soll stillschweigend gefiltert werden
            "weeklyVolume",
            "cardioPace",
        ]

        let typed = profile.activeDashboardWidgets

        XCTAssertFalse(typed.map(\.rawValue).contains("trainingLoadCard"),
                       "trainingLoadCard darf nach dem Rollback nicht mehr auftauchen")
        XCTAssertEqual(typed.map(\.rawValue), ["nextWorkout", "weeklyVolume", "cardioPace"],
                       "Reihenfolge der gueltigen Widgets muss unveraendert erhalten bleiben")
    }

    /// Setter-Roundtrip nach dem Rollback: Speichern und erneutes Laden darf
    /// die entfernte Karte nicht zurueckbringen.
    func testActiveDashboardWidgetsSetterRoundTripAfterRollback() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        // Schreibe einen alten Raw-Stand zurueck (wie er in der DB stehen koennte)
        profile.activeDashboardWidgetsRaw = ["trophyRoom", "trainingLoadCard", "nutrition"]

        // Lesen, ohne aktiv etwas zu aendern
        let typed = profile.activeDashboardWidgets
        XCTAssertFalse(typed.map(\.rawValue).contains("trainingLoadCard"))
        XCTAssertEqual(typed, [.trophyRoom, .nutrition])

        // Setter mit dem bereinigten Wert aufrufen (wie DashboardSettingsView es tut)
        profile.activeDashboardWidgets = typed

        // Erneut laden — keine Zombie-Rueckkehr
        XCTAssertEqual(profile.activeDashboardWidgets, [.trophyRoom, .nutrition])
        XCTAssertFalse(profile.activeDashboardWidgetsRaw.contains("trainingLoadCard"),
                       "Nach dem Setter-Roundtrip darf kein alter Raw-Value erhalten bleiben")
    }

    func testConfirmBodyweightOnlyClearsPriorSelectionAndConfirms() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.setEquipmentAvailability(.available, for: .kettlebell, count: 2)
        profile.confirmBodyweightOnly()

        XCTAssertTrue(profile.equipmentProfileConfirmedComplete)
        XCTAssertEqual(profile.equipmentPreferences, [.bodyweight])
        for item in EquipmentItem.allCases {
            XCTAssertEqual(profile.equipmentProfile.availability(for: item), .unavailable)
        }
        XCTAssertNil(profile.equipmentProfile.count(for: .kettlebell), "Nur-Koerpergewicht verwirft eine zuvor begonnene Teil-Auswahl vollstaendig")
    }

    /// Audit-Fund (Modul Nutrition/Body/Library-Rest): `setEquipmentAvailability`
    /// und der `equipmentItemCountsRaw`-Parser akzeptierten jeden `Int`
    /// unterschiedslos, inklusive negativer Werte.
    func testEquipmentCountNeverGoesNegative() throws {
        let container = try makeContainer()
        let profile = makeProfile(in: container.mainContext)

        profile.setEquipmentAvailability(.available, for: .kettlebell, count: -3)
        XCTAssertEqual(profile.equipmentProfile.count(for: .kettlebell), 0,
                       "Negative Stueckzahl beim Schreiben muss auf 0 geklemmt werden")

        profile.equipmentItemCountsRaw = ["kettlebell:-5"]
        XCTAssertNil(profile.equipmentProfile.count(for: .kettlebell),
                     "Ein negativer Rohwert aus Alt-/Fremddaten darf beim Lesen nicht uebernommen werden")
    }
}
#endif
