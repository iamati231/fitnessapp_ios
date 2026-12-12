import XCTest
@testable import DeltiqCore

/// DEL-090: Tests fuer den Quiz-Score-Algorithmus.
final class PlanMatchmakerTests: XCTestCase {

    private let allTemplates = ProgramTemplates.all

    /// Hauptbeispiel aus dem Ticket: "Athletischer werden + Fortgeschritten +
    /// 5 Tage + Gym" → Top-Match sollte Hybrid Balanced sein.
    func testHybridBalancedTopMatchForAthletischFortgeschritten5DayGym() {
        let answers = QuizAnswers(
            goal: .hybrid,
            experience: .intermediate,
            preferredDays: 5,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        XCTAssertEqual(ranked.first?.id, "hybrid_balanced")
    }

    /// Powerlifting-User mit 3 Tagen Gym → 5x5 oder 3x5 sollten oben sein.
    func testPowerlifting3DayTopMatchIsAPowerliftingProgram() {
        let answers = QuizAnswers(
            goal: .strength,
            experience: .intermediate,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        let topID = ranked.first?.id ?? ""
        XCTAssertTrue(topID.contains("powerlifting"),
                      "Top-Match sollte ein Powerlifting-Plan sein, ist: \(topID)")
    }

    /// User mit kleiner Trainings-Zeit (2 Tage) → Plaene mit daysPerWeek > 2
    /// fliegen raus. Top sollte 2-Tage-Plan oder 1-Tage-Plan sein.
    func testKOMaxDaysFiltersOutLongerPlans() {
        let answers = QuizAnswers(
            goal: .hybrid,
            experience: .intermediate,
            preferredDays: 2,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        for plan in ranked {
            XCTAssertLessThanOrEqual(plan.daysPerWeek, 2,
                                     "\(plan.name) hat \(plan.daysPerWeek) Tage > 2 — Hard-Filter hat versagt")
        }
    }

    /// Smart-Onboarding-Epic Phase 6 (docs/PLAN_LOCATION_EQUIPMENT_ONBOARDING.md
    /// §3): `.noEquipment` akzeptiert jetzt wie `.homeGym` auch Home-Gym-
    /// getaggte Templates — reines Gym bleibt aber in JEDEM Fall
    /// ausgeschlossen ("Ein Gym-Plan darf nicht allein deshalb zugelassen
    /// werden, weil eine Kurzhantel vorhanden ist"). Vor Phase 6 war dieser
    /// Test strenger (nur `.noEquipment` durfte durchkommen) — die Lockerung
    /// ist eine bewusste Verhaltensaenderung, siehe die positiven/negativen
    /// Gegenproben unten (`testNoEquipmentWithConfirmed...`).
    func testKOEnvFiltersOutGymPlansButAllowsHomeGym() {
        let answers = QuizAnswers(
            goal: .functional,
            experience: .beginner,
            preferredDays: 3,
            environment: .noEquipment
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        for plan in ranked {
            XCTAssertNotEqual(plan.targetEnvironment, .gym,
                           "\(plan.name) ist .gym, sollte fuer noEquipment-User raus")
        }
    }

    /// Positiv-Fall Pflicht-Test 8: ein `.noEquipment`-User mit bestaetigt
    /// VORHANDENEN Kurzhanteln soll ein Home-Gym-getaggtes Template finden,
    /// das tatsaechlich NUR Kurzhanteln braucht — "nicht nur durch den
    /// Ortsfilter ausgeschlossen" (Vorgabe woertlich). Synthetisches
    /// Template statt eines Katalog-Eintrags: `home_gym_hero` (einziges
    /// echtes Kurzhantel-Home-Gym-Template) braucht zusaetzlich eine Bank
    /// ("Dumbbell Bench Press") und waere damit kein sauberer Beleg fuer GENAU
    /// diese Kombination.
    func testNoEquipmentWithConfirmedDumbbellsDiscoversCompatibleHomeGymTemplate() {
        let dumbbellOnlyHomeGymDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [
                ExerciseSpec(name: "Dumbbell Shoulder Press", sets: 3, repsMin: 8, repsMax: 12),
                ExerciseSpec(name: "Dumbbell Romanian Deadlift", sets: 3, repsMin: 10, repsMax: 12)
            ]
        )
        let template = ProgramTemplate(
            id: "test_dumbbell_only_homegym", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [dumbbellOnlyHomeGymDay], targetEnvironment: .homeGym
        )
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        profile.counts[.dumbbell] = 2
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback)
        XCTAssertTrue(result.templates.contains { $0.id == "test_dumbbell_only_homegym" },
                      "Mit bestaetigten 2 Kurzhanteln ist dieses Home-Gym-Template fuer einen noEquipment-User ausfuehrbar und darf nicht allein wegen des Ortstags fehlen")
    }

    /// Gegenprobe/Sicherheitsnetz zu oben: ein `.noEquipment`-User, der
    /// ausdruecklich "Nur Koerpergewicht" bestaetigt hat, darf dasselbe
    /// Home-Gym-Template weiterhin NICHT angeboten bekommen — die Lockerung
    /// von `envMatches` darf niemals die orthogonale, praezise
    /// `equipmentMatches`-Pruefung aushebeln.
    func testNoEquipmentConfirmedBodyweightOnlyStillExcludesHomeGymTemplateNeedingDumbbells() {
        let dumbbellOnlyHomeGymDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Dumbbell Shoulder Press", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_dumbbell_only_homegym_2", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [dumbbellOnlyHomeGymDay], targetEnvironment: .homeGym
        )
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 3, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.templates.contains { $0.id == "test_dumbbell_only_homegym_2" },
                       "Bestaetigt 'nur Koerpergewicht' muss ein Kurzhantel-Template weiterhin ausschliessen")
    }

    /// Pflicht-Test 7: Widerstandsband analog zu den Kurzhanteln oben — echte
    /// Katalog-Uebungen ("Band Pull-Aparts"/"Banded Squats"), die
    /// ausschliesslich `.resistanceBand` verlangen.
    func testNoEquipmentWithConfirmedResistanceBandDiscoversCompatibleHomeGymTemplate() {
        let bandOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [
                ExerciseSpec(name: "Band Pull-Aparts", sets: 3, repsMin: 15, repsMax: 20),
                ExerciseSpec(name: "Banded Squats", sets: 3, repsMin: 15, repsMax: 20)
            ]
        )
        let template = ProgramTemplate(
            id: "test_band_only_homegym", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bandOnlyDay], targetEnvironment: .homeGym
        )
        var profile = UserEquipmentProfile()
        profile.availability[.resistanceBand] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback)
        XCTAssertTrue(result.templates.contains { $0.id == "test_band_only_homegym" },
                      "Mit bestaetigtem Widerstandsband ist dieses Template fuer einen noEquipment-User ausfuehrbar")
    }

    /// Home-Gym-User → kein reines Gym-Programm sollte durchkommen, aber
    /// Bodyweight-Plaene (.noEquipment) bleiben drin.
    func testHomeGymUserAcceptsHomeGymAndBodyweight() {
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: .beginner,
            preferredDays: 3,
            environment: .homeGym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        for plan in ranked {
            XCTAssertNotEqual(plan.targetEnvironment, .gym,
                              "\(plan.name) ist .gym, sollte fuer HomeGym-User raus")
        }
    }

    /// Ergebnis-Sortierung: Goal-Match (+3) schlaegt Experience-Match (+2)
    /// schlaegt exakte Day-Count (+1). Plan mit Goal + Experience + exakter
    /// Day-Count rankt hoeher als Plan mit nur Goal.
    func testScoreOrderingMostMatchesFirst() {
        let answers = QuizAnswers(
            goal: .strength,
            experience: .intermediate,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        XCTAssertFalse(ranked.isEmpty)
        // Top-Plan muss mindestens das Goal teilen.
        XCTAssertTrue(ranked.first!.targetGoals.contains(.strength),
                      "Top-Match muss das User-Goal beruehren")
    }

    /// Fix "Doppelte Abnehmen-Semantik": eine fruehere Phase-2-Fassung hatte
    /// Templates mit `.fatloss` getaggt, waehrend Quiz/Persistenz `.weightLoss`
    /// nutzten — zwei Enum-Faelle fuer dieselbe Sache, Abnehmen-User bekamen
    /// dadurch NIE einen Ziel-Matchbonus. `.fatloss` ist entfernt, alle
    /// Templates taggen jetzt `.weightLoss`.
    func testWeightLossGoalGetsTemplateMatchBonusAndTopsWithFatburnPlan() {
        let answers = QuizAnswers(
            goal: .weightLoss,
            experience: .beginner,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        XCTAssertFalse(ranked.isEmpty)
        XCTAssertTrue(ranked.contains { $0.targetGoals.contains(.weightLoss) },
                      "Mindestens ein Template muss .weightLoss tragen und so den Zielbonus bekommen")
        XCTAssertEqual(ranked.first?.id, "fat_loss_fullbody",
                       "Top-Match fuer Abnehmen sollte das Fatburn-Ganzkoerper-Template sein, ist: \(ranked.first?.id ?? "nil")")
    }

    // MARK: Fix "doppeltes Onboarding" — Persona-Tests (ExperienceTrack statt Quiz)

    /// Persona "Abnehmen, 3 Tage, Gym, Starter" -> Ganzkoerper-Plan
    /// (Fatburn-Ganzkoerper). `experienceTrack` nutzt hier den echten
    /// Pfad ueber `asExperienceLevel`, nicht eine hart eingesetzte
    /// `ExperienceLevel` — so wie es die Onboarding-UI jetzt tut.
    func testStarterWeightLossThreeDaysGymTopsWithFullBodyPlan() {
        let track = ExperienceTrack.starter
        let answers = QuizAnswers(
            goal: .weightLoss,
            experience: track.asExperienceLevel,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "fat_loss_fullbody")
    }

    /// Persona "Muskelaufbau, 5 Tage, Gym, Erfahren" -> Split-Plan (Bro
    /// Split ist das einzige Template mit genau 5 Tagen, das zusaetzlich
    /// Hypertrophie UND Intermediate/Advanced traegt).
    func testExperiencedHypertrophyFiveDaysGymTopsWithSplitPlan() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: track.asExperienceLevel,
            preferredDays: 5,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "bro_split")
    }

    /// Harter Filter: ein Starter sieht `arnold_split` (reiner Expertenplan,
    /// `targetExperience: [.advanced]`) ueberhaupt nicht in der Liste, auch
    /// nicht weit hinten — unabhaengig vom Score.
    /// Phase 3 Catalog-Overhaul: full_body_3x_experienced muss bei erfahrenen
    /// Trainierenden mit 3 Tagen über full_body ranken (Erfahrungs-Bonus +2).
    func testExperiencedHypertrophyThreeDaysGymTopsWithFullBody3xExperienced() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: track.asExperienceLevel,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "full_body_3x_experienced")
    }

    func testStarterNeverSeesExpertOnlyPlans() {
        let answers = QuizAnswers(goal: .hypertrophy, experience: .beginner, preferredDays: 6, environment: .gym)
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: .starter)
        XCTAssertFalse(ranked.contains { $0.id == "arnold_split" })
    }

    /// Ohne `experienceTrack` (Default `nil`, z.B. bestehende Aufrufer) bleibt
    /// der reine Expertenplan weiterhin sichtbar — der harte Filter ist
    /// optional, kein globales Verhalten.
    func testExpertOnlyPlanStaysVisibleWithoutExperienceTrack() {
        let answers = QuizAnswers(goal: .hypertrophy, experience: .beginner, preferredDays: 6, environment: .gym)
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        XCTAssertTrue(ranked.contains { $0.id == "arnold_split" })
    }

    // MARK: Fix "Badge fast ueberall" — matchReasons

    func testMatchReasonsAreTrueOnlyForActualMatches() {
        let answers = QuizAnswers(
            goal: .strength, experience: .intermediate, preferredDays: 3, environment: .gym,
            equipmentPreferences: [.barbell]
        )
        guard let template = allTemplates.first(where: { $0.id == "powerlifting_3x5" }) else {
            return XCTFail("powerlifting_3x5 template not found")
        }
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: answers)
        XCTAssertTrue(reasons.goalMatch, "powerlifting_3x5 tags .strength")
        XCTAssertTrue(reasons.daysMatch, "powerlifting_3x5 runs 3 days")
        XCTAssertTrue(reasons.levelMatch, "powerlifting_3x5 tags .intermediate")
        XCTAssertTrue(reasons.equipmentMatch, "Nutzer hat Equipment-Praeferenzen gepflegt")
    }

    /// Equipment ist bereits ein harter K.O.-Filter — das Badge ist nur dann
    /// aussagekraeftig, wenn der Nutzer ueberhaupt Praeferenzen gepflegt hat
    /// (leeres Set = "nicht gepflegt", siehe `QuizAnswers.equipmentPreferences`).
    func testMatchReasonsEquipmentMatchIsFalseWithoutMaintainedPreferences() {
        let answers = QuizAnswers(goal: .strength, experience: .intermediate, preferredDays: 3, environment: .gym)
        guard let template = allTemplates.first(where: { $0.id == "powerlifting_3x5" }) else {
            return XCTFail("powerlifting_3x5 template not found")
        }
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: answers)
        XCTAssertFalse(reasons.equipmentMatch, "leeres Equipment-Set heisst 'nicht gepflegt', kein Treffer")
    }

    func testMatchReasonsAreFalseWhenNothingMatches() {
        // powerlifting_3x5 tagt targetGoals: [.strength], targetExperience:
        // [.intermediate, .advanced], daysPerWeek: 3 — .weightLoss/.beginner/6
        // treffen keins davon.
        let answers = QuizAnswers(goal: .weightLoss, experience: .beginner, preferredDays: 6, environment: .gym)
        guard let template = allTemplates.first(where: { $0.id == "powerlifting_3x5" }) else {
            return XCTFail("powerlifting_3x5 template not found")
        }
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: answers)
        XCTAssertFalse(reasons.goalMatch, "powerlifting_3x5 tags only .strength, not .weightLoss")
        XCTAssertFalse(reasons.daysMatch, "powerlifting_3x5 runs 3 days, not 6")
        XCTAssertFalse(reasons.levelMatch, "powerlifting_3x5 does not tag .beginner")
    }

    // MARK: Fix "doppeltes Onboarding" — Fallback respektiert ExperienceTrack

    /// Der Fallback-Pfad (alles rausgefiltert) muss den experienceTrack-
    /// Filter weiterhin respektieren: `crossfit_bodyweight_rx` ist
    /// `.noEquipment` aber `targetExperience: [.advanced]` — ein Starter im
    /// Fallback darf ihn nicht vorgeschlagen bekommen.
    func testFallbackRespectsExperienceTrackWhenPossible() {
        // Extremfilter wie testFallbackProducesBodyweightPlansWhenAllFiltered,
        // zusaetzlich als Starter.
        let answers = QuizAnswers(goal: .strength, experience: .advanced, preferredDays: 2, environment: .noEquipment)
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: .starter)
        XCTAssertFalse(ranked.isEmpty, "Fallback sollte weiterhin mindestens einen Plan liefern")
        XCTAssertFalse(ranked.contains { $0.id == "crossfit_bodyweight_rx" },
                       "crossfit_bodyweight_rx ist reiner Expertenplan, darf im Starter-Fallback nicht auftauchen")
        XCTAssertTrue(ranked.allSatisfy { $0.targetEnvironment == .noEquipment })
    }

    /// Smart-Onboarding-Epic Phase 4: "auch im Fallback bestaetigte
    /// Equipment-Grenzen respektieren". Beide CrossFit-Bodyweight-Templates
    /// benoetigen einen stabilen Fixpunkt: `crossfit_bodyweight_rx` braucht
    /// eine Klimmzugstange ("Pull-Up"), `crossfit_bodyweight_scaled`
    /// ersetzt diese durch Handtuch-Rudern (Tuerrahmen) — das dieselbe
    /// `.item(.pullUpBar)`-Anforderung traegt. Ein Nutzer mit bestaetigt
    /// FEHLENDER Klimmzugstange darf keines der beiden Templates auch im
    /// Fallback-Pfad vorgeschlagen bekommen.
    func testFallbackRespectsConfirmedMissingPullUpBarEvenForNoEquipmentTemplates() {
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        // preferredDays: 4 — kein 4-tägiges noEquipment-Template existiert im Katalog.
        // Sowohl Main- als auch Fallback-Pfad laufen leer → isFallback: true.
        let answers = QuizAnswers(
            goal: .strength, experience: .advanced, preferredDays: 4, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.isFallback, "Vorbedingung: 4 Tage + Advanced ohne Track muss die Hard-Filter leerlaufen lassen")
        XCTAssertFalse(result.templates.contains { $0.id == "crossfit_bodyweight_rx" },
                        "Braucht Klimmzugstange — darf auch im Fallback nicht erscheinen")
        XCTAssertFalse(result.templates.contains { $0.id == "crossfit_bodyweight_scaled" },
                       "Handtuch-Rudern benoetigt denselben Fixpunkt — auch Scaled darf nicht erscheinen")
    }

    /// Gegenprobe: eine bestaetigt VORHANDENE Klimmzugstange laesst
    /// beide CrossFit-Bodyweight-Templates (3 Tage, Ziel .functional) im Haupt-Pfad erscheinen.
    /// goalCompatible: crossfit_bodyweight_rx/scaled haben targetGoals [.functional, .weightLoss];
    /// .functional matcht — .strength wuerde sie korrekt ausschliessen.
    func testFallbackAllowsPullUpBarTemplateWhenConfirmedAvailable() {
        var profile = UserEquipmentProfile()
        profile.availability[.pullUpBar] = .available
        profile.confirmRemainingAsUnavailable()
        // preferredDays: 3 — beide CrossFit-Templates sind 3-tägig und brauchen pullUpBar.
        // Mit bestaetigt vorhandener Stange und passendem Ziel (.functional) landen sie im Haupt-Pfad.
        let answers = QuizAnswers(
            goal: .functional, experience: .advanced, preferredDays: 3, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.templates.contains { $0.id == "crossfit_bodyweight_rx" })
        XCTAssertTrue(result.templates.contains { $0.id == "crossfit_bodyweight_scaled" },
                      "Fixpunkt bestaetigt — Scaled muss ebenfalls erlaubt sein")
    }

    /// Seit bodyweight_2x in den Katalog aufgenommen wurde (2 Tage, noEquipment)
    /// ist "Strength + Advanced + 2 Tage + noEquipment" ein regulaerer Haupt-Pfad-
    /// Match — kein Fallback mehr. Regressions-Anker: bodyweight_2x bleibt erreichbar.
    func testTwoDayNoEquipmentStrengthFindsBodyweight2xInMainPath() {
        let answers = QuizAnswers(
            goal: .strength,
            experience: .advanced,
            preferredDays: 2,
            environment: .noEquipment
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "bodyweight_2x ist ein echter Haupt-Pfad-Match")
        XCTAssertFalse(result.templates.isEmpty)
        XCTAssertTrue(result.templates.allSatisfy { $0.targetEnvironment == .noEquipment })
        XCTAssertTrue(result.templates.contains { $0.id == "bodyweight_2x" },
                       "bodyweight_2x muss in den Ergebnissen erscheinen")
    }

    /// PLAN_CATALOG_AUDIT.md, Fallback-Reproduktion: der absolute Notfall-Pfad
    /// (`fallback`s letzte Stufe, "ohne Track-/Equipment-Filter") darf NIEMALS
    /// ein Template liefern, das weder zum bestaetigten Equipment noch zur
    /// bestaetigten Starter/Returner-Eignung passt — unabhaengig davon, ob der
    /// AKTUELLE Katalog diese Stufe zufaellig nie erreicht (er tut es nicht,
    /// weil `bodyweight_mastery` komplett unannotiert ist und so immer
    /// "equipment ok" durchlaeuft, siehe PLAN_CATALOG_AUDIT.md Befund 4). Ein
    /// eigenes, synthetisches Katalog-Array umgeht genau diese zufaellige
    /// Deckung und prueft die Garantie der Funktion selbst, nicht nur den
    /// heutigen Datenbestand. Erwartung: lieber ein ehrlicher Leer-Treffer
    /// (die UI zeigt dann nur noch den "Baue deinen eigenen Plan"-Einstieg)
    /// als eine stillschweigend unpassende Empfehlung.
    func testFallbackNeverDropsConfirmedTrackOrEquipmentEvenAsLastResort() {
        let advancedPullUpOnlyTemplate = ProgramTemplate(
            id: "synthetic_advanced_pullup_only",
            name: "Synthetic Advanced Pull-up Only",
            tagline: "",
            descriptionText: "",
            focus: "",
            daysPerWeek: 3,
            days: [
                DaySpec(name: "Day 1", type: .fullBody, sequenceIndex: 1, exercises: [
                    ExerciseSpec(name: "Pull-Up", sets: 3, repsMin: 5, repsMax: 8)
                ])
            ],
            targetEnvironment: .noEquipment,
            targetExperience: [.advanced],
            targetGoals: [.strength]
        )

        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable() // bestaetigt u.a. KEINE Klimmzugstange

        let answers = QuizAnswers(
            goal: .strength, experience: .advanced, preferredDays: 1, environment: .noEquipment,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(
            for: answers,
            templates: [advancedPullUpOnlyTemplate],
            experienceTrack: .starter
        )

        XCTAssertTrue(result.isFallback, "Vorbedingung: Hard-Filter muessen hier leerlaufen")
        XCTAssertTrue(result.templates.isEmpty,
                       "Das einzige Template ist weder Starter-tauglich (advanced-only) noch equipment-passend " +
                       "(bestaetigt fehlende Klimmzugstange) — ein ehrlicher Leer-Treffer schlaegt eine " +
                       "stillschweigend unpassende Empfehlung.")
    }

    // MARK: - UX-Fix "Empfehlung wirkt immer gleich" — Persona-Matrix
    //
    // Reproduzierbare Faelle aus ONBOARDING_MATCHING_AND_UX_FIX.md, VOR dem
    // eigentlichen Fix angelegt (wie dort explizit gefordert), um den echten
    // Status quo zu dokumentieren statt eine vermutete Ursache blind zu
    // fixen. Jeder Fall prueft Top-1 UND (wo sinnvoll) `matchReasons`.

    /// Starter, Gym, Muskelaufbau, 3 Tage -> einfacher Ganzkoerperplan ist
    /// laut Spec RICHTIG (keine kuenstliche Vielfalt fuer Starter erzwingen).
    func testPersonaStarterHypertrophyThreeDaysGymTopsWithSimpleFullBody() {
        let track = ExperienceTrack.starter
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: track.asExperienceLevel,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "full_body",
                        "Starter+Hypertrophie+3 Tage sollte der einfache Ganzkoerperplan sein, ist: \(ranked.first?.id ?? "nil")")
        let reasons = PlanMatchmaker.matchReasons(for: ranked.first!, answers: answers)
        XCTAssertTrue(reasons.goalMatch && reasons.daysMatch && reasons.levelMatch)
    }

    /// Returner, Gym, Kraft, 3 Tage -> ein wiedereinstiegs-tauglicher,
    /// kraftfokussierter Plan (Powerlifting 5x5 ist das einzige Template mit
    /// .strength + Beginner/Intermediate-Tag bei 3 Tagen). Keine Phase-4-
    /// Rampe wird hier vorgetaeuscht - nur Kandidat + Begruendung.
    func testPersonaReturnerStrengthThreeDaysGymTopsWithBeginnerFriendlyStrengthPlan() {
        let track = ExperienceTrack.returner
        let answers = QuizAnswers(
            goal: .strength,
            experience: track.asExperienceLevel,
            preferredDays: 3,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "powerlifting_5x5",
                        "Returner+Kraft+3 Tage sollte der Einsteiger/Intermediate-Kraftplan sein, ist: \(ranked.first?.id ?? "nil")")
    }

    /// Experienced, Gym, Muskelaufbau, 5 Tage -> Split-Plan, NIEMALS
    /// "Ganzkoerper 3x" als Top 1 (Duplikat zu
    /// `testExperiencedHypertrophyFiveDaysGymTopsWithSplitPlan` oben, hier
    /// bewusst nochmal explizit als Teil der zusammenhaengenden Persona-
    /// Matrix aus dem UX-Fix-Dokument gefuehrt).
    func testPersonaExperiencedHypertrophyFiveDaysGymNeverTopsWithFullBody() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: track.asExperienceLevel,
            preferredDays: 5,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertNotEqual(ranked.first?.id, "full_body")
        XCTAssertEqual(ranked.first?.id, "bro_split")
    }

    /// Experienced, Gym, Kraft, 4 Tage -> Upper-Lower-Split (einziges
    /// 4-Tage-Template mit .strength-Tag) vor 3-Tage-Ganzkoerper.
    func testPersonaExperiencedStrengthFourDaysGymTopsWithFourDaySplit() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .strength,
            experience: track.asExperienceLevel,
            preferredDays: 4,
            environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertEqual(ranked.first?.id, "upper_lower",
                        "Experienced+Kraft+4 Tage sollte der 4-Tage-Split sein, ist: \(ranked.first?.id ?? "nil")")
        XCTAssertNotEqual(ranked.first?.id, "full_body")
    }

    /// Experienced, Home-Gym, 3 Tage -> ein passender Home-Gym- oder
    /// Ganzkoerperplan DARF gewinnen (Spec: "keine kuenstliche Vielfalt
    /// erzwingen" bei 2-3 Tagen) - Pruefung zielt nur auf Environment-
    /// Korrektheit (kein reines .gym-Template) und ein nicht-leeres Ergebnis.
    func testPersonaExperiencedHomeGymThreeDaysAllowsFullBodyOrHomeGymPlan() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .hypertrophy,
            experience: track.asExperienceLevel,
            preferredDays: 3,
            environment: .homeGym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertFalse(ranked.isEmpty)
        XCTAssertNotEqual(ranked.first?.targetEnvironment, .gym,
                           "Home-Gym-User sollte kein reines .gym-Template als Top-Match bekommen")
    }

    /// No Equipment, 3 Tage -> Bodyweight-Plan (Environment-Hard-Filter).
    func testPersonaNoEquipmentThreeDaysTopsWithBodyweightPlan() {
        let answers = QuizAnswers(
            goal: .functional,
            experience: .beginner,
            preferredDays: 3,
            environment: .noEquipment
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: .starter)
        XCTAssertFalse(ranked.isEmpty)
        XCTAssertEqual(ranked.first?.targetEnvironment, .noEquipment)
    }

    // MARK: - UX-Fix Punkt 5 — rankPlansDetailed.isFallback

    /// Normalfall: `isFallback` ist `false`, solange die Hard-Filter nicht
    /// ALLES rausgefiltert haben.
    func testRankPlansDetailedIsNotFallbackForNormalMatch() {
        let answers = QuizAnswers(goal: .hypertrophy, experience: .intermediate, preferredDays: 3, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback)
        // full_body ist seit dem Beginner-Overhaul targetExperience:[.beginner] ->
        // full_body_3x_experienced (targetExperience:[.intermediate,.advanced]) gewinnt fuer Intermediate-User
        XCTAssertEqual(result.templates.first?.id, "full_body_3x_experienced")
    }

    /// `isFallback: true` wird gesetzt, wenn der Haupt-Pfad leer bleibt.
    /// Synthetischer Katalog: nur ein 3-Tages-Template fuer einen 2-Tage-Nutzer
    /// → Tage-Mismatch → leerer Haupt-Pfad → isFallback: true, templates leer.
    func testRankPlansDetailedFlagsFallback() {
        let threeDayTemplate = makeSynBWTemplate(id: "syn_3day", days: 3)
        let answers = QuizAnswers(goal: .strength, experience: .advanced, preferredDays: 2, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [threeDayTemplate])
        XCTAssertTrue(result.isFallback, "Kein 2-Tages-Template → Fallback (leeres Ergebnis)")
        XCTAssertTrue(result.templates.isEmpty, "Fallback ist jetzt ehrlich leer — kein stilles Matching")
    }

    /// `rankPlans` (die bestehende einfache Schnittstelle) bleibt
    /// unveraendert identisch zu `rankPlansDetailed(...).templates`.
    func testRankPlansMatchesRankPlansDetailedTemplates() {
        let answers = QuizAnswers(goal: .hybrid, experience: .intermediate, preferredDays: 5, environment: .gym)
        let simple = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates)
        let detailed = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertEqual(simple, detailed.templates)
    }

    // MARK: - Plan-Katalog-Audit (PLAN_CATALOG_AUDIT_AND_MATCHING.md) — Regressionen

    /// Reproduktion Befund 1+8 (`docs/PLAN_CATALOG_AUDIT.md`): ein Gym-Nutzer
    /// mit NUR Maschinen/Kabelzug (keine Langhantel/Kurzhantel) darf
    /// `push_pull_legs` (braucht laut Audit 40 Langhantel- + 30
    /// Kurzhantel-Saetze/Woche) nicht als passend angezeigt bekommen — vor
    /// dem Fix liess `equipmentMatches` jedes Template ohne
    /// `equipmentVariants` ungeprueft durch.
    func testMachineOnlyGymUserDoesNotMatchBarbellHeavyPushPullLegs() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .advanced, preferredDays: 6, environment: .gym,
            equipmentPreferences: [.machine, .cable]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.templates.contains { $0.id == "push_pull_legs" },
                        "push_pull_legs braucht echte Langhanteln/Kurzhanteln, die der Nutzer nicht hat")
    }

    /// Gegenprobe zum vorigen Test: mit einem vollstaendigen Equipment-Set
    /// bleibt `push_pull_legs` weiterhin erreichbar — der neue Equipment-
    /// Check blockiert nur, wenn tatsaechlich etwas fehlt.
    func testFullyEquippedGymUserStillMatchesPushPullLegs() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .advanced, preferredDays: 6, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .cable, .machine, .bodyweight]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.templates.contains { $0.id == "push_pull_legs" })
    }

    /// Reproduktion Befund 2: das Equipment-Badge darf fuer ein Template, das
    /// tatsaechlich NICHT zum gepflegten Equipment passt, nicht mehr
    /// anzeigen — vorher reichte "ueberhaupt irgendeine Praeferenz gepflegt".
    func testMatchReasonsEquipmentMatchIsFalseWhenTemplateActuallyNeedsMoreEquipment() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .advanced, preferredDays: 6, environment: .gym,
            equipmentPreferences: [.machine, .cable]
        )
        guard let template = allTemplates.first(where: { $0.id == "push_pull_legs" }) else {
            return XCTFail("push_pull_legs template not found")
        }
        let reasons = PlanMatchmaker.matchReasons(for: template, answers: answers)
        XCTAssertFalse(reasons.equipmentMatch,
                        "Nutzer hat zwar Praeferenzen gepflegt, aber push_pull_legs braucht Langhantel/Kurzhantel, die fehlen")
    }

    /// `requiredEquipment(for:)` leitet das Equipment korrekt aus den
    /// referenzierten Uebungen her und ignoriert `.bodyweight` als
    /// Anforderung (dafuer muss niemand etwas besitzen).
    func testRequiredEquipmentDerivesFromExercisesAndIgnoresBodyweight() {
        guard let pushPullLegs = allTemplates.first(where: { $0.id == "push_pull_legs" }) else {
            return XCTFail("push_pull_legs template not found")
        }
        let required = PlanMatchmaker.requiredEquipment(for: pushPullLegs)
        XCTAssertTrue(required.contains(.barbell))
        XCTAssertTrue(required.contains(.dumbbell))
        XCTAssertTrue(required.contains(.cable))
        XCTAssertTrue(required.contains(.machine))
        XCTAssertFalse(required.contains(.bodyweight), "Bodyweight ist keine Beschaffungs-Anforderung")
    }

    /// Reproduktion Befund 3 + Regression Nr. 6 aus der Vorgabe: ein Starter
    /// mit 6 frei verfuegbaren Tagen darf keinen reinen Intermediate/Advanced-
    /// Plan wie Push-Pull-Legs automatisch vorgeschlagen bekommen, nur weil
    /// `.intermediate` im Tag steht — `.beginner` muss explizit vorhanden sein.
    func testStarterWithSixFreeDaysDoesNotGetHighVolumeIntermediatePPL() {
        let answers = QuizAnswers(goal: .hypertrophy, experience: .beginner, preferredDays: 6, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates, experienceTrack: .starter)
        XCTAssertFalse(result.templates.contains { $0.id == "push_pull_legs" })
        XCTAssertFalse(result.templates.contains { $0.id == "upper_lower" })
        XCTAssertFalse(result.templates.contains { $0.id == "bro_split" })
        XCTAssertFalse(result.templates.contains { $0.id == "powerlifting_3x5" })
    }

    /// Regression Nr. 3 aus der Vorgabe: bei 6 Tagen ist Push-Pull-Legs ein
    /// gueltiger Kandidat fuer Erfahrene — kein impliziter Ausschluss nur
    /// weil Arnold Split ebenfalls 6 Tage hat (der Tage-Bonus ist entfernt,
    /// siehe `ExperienceTrackTests`).
    func testExperiencedSixDaysHypertrophyIncludesPushPullLegsAsCandidate() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: track.asExperienceLevel, preferredDays: 6, environment: .gym
        )
        let ranked = PlanMatchmaker.rankPlans(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertTrue(ranked.contains { $0.id == "push_pull_legs" })
    }

    // MARK: - Szenario 8 (PLAN_MATCHING_AND_EQUIPMENT_COMBINED.md)

    /// Direkter Unit-Test fuer `goalIsSupportedButNotPrimaryFocus`: nur
    /// `.weightLoss` qualifiziert, und nur Templates mit echtem Hypertrophie-
    /// /Kraft-Fokus — keine pauschale Freigabe (Epic-Vorgabe) und kein
    /// Zusatzpunkt fuer Funktional-/Zirkel-Ziele, die bereits ueber den
    /// Primaerfokus-Term zaehlen, falls selbst `.weightLoss`-getaggt.
    func testGoalIsSupportedButNotPrimaryFocusOnlyForWeightLossWithStrengthOrHypertrophyFocus() {
        let upperLower = allTemplates.first { $0.id == "upper_lower" }!      // [.hypertrophy, .strength]
        let crossfitWeighted = allTemplates.first { $0.id == "crossfit_weighted" }! // [.functional, .weightLoss]

        XCTAssertTrue(
            PlanMatchmaker.goalIsSupportedButNotPrimaryFocus(.weightLoss, of: upperLower),
            "Kraft-/Hypertrophie-Split unterstuetzt Abnehmen inhaltlich (Kaloriendefizit)"
        )
        XCTAssertFalse(
            PlanMatchmaker.goalIsSupportedButNotPrimaryFocus(.weightLoss, of: crossfitWeighted),
            "Hat bereits einen echten .weightLoss-Tag -> zaehlt ueber den Primaerfokus-Term, nicht hier"
        )
        XCTAssertFalse(
            PlanMatchmaker.goalIsSupportedButNotPrimaryFocus(.hypertrophy, of: upperLower),
            "Nur fuer .weightLoss aktiv — kein analoger Unterstuetzungs-Gedanke fuer andere Ziele"
        )
        XCTAssertFalse(
            PlanMatchmaker.goalIsSupportedButNotPrimaryFocus(.weightLoss, of: allTemplates.first { $0.id == "kettlebell_beginner" }!),
            "Funktionales Zirkel-Programm ohne Hypertrophie-/Kraft-Fokus bekommt keinen Support-Punkt"
        )
    }

    /// Woertliche Reproduktion von Szenario 8: "regelmaessig trainiert,
    /// Abnehmen, Gym, 4 Tage" durfte auf einem echten Geraet "CrossFit mit
    /// Gewichten" als Top-Empfehlung liefern, mit Upper-Lower (einzigem
    /// Kandidaten mit exakt 4 Tagen) komplett ausserhalb der gezeigten
    /// Alternativen. Fix: Upper-Lower muss jetzt vor allen praeferenz-
    /// getriebenen Zirkel-/CrossFit-Templates ranken, CrossFit darf nicht
    /// mehr die Top-Position belegen.
    func testScenario8ExperiencedWeightLossGymFourDaysRanksStrengthSplitAboveCircuitPreferencePrograms() {
        let track = ExperienceTrack.experienced
        let answers = QuizAnswers(
            goal: .weightLoss,
            experience: track.asExperienceLevel,
            preferredDays: 4,
            environment: .gym
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates, experienceTrack: track)
        XCTAssertFalse(result.isFallback)

        let ids = result.templates.map(\.id)
        guard let upperLowerRank = ids.firstIndex(of: "upper_lower") else {
            return XCTFail("upper_lower muss als Kandidat auftauchen (4 Tage, Gym, Erfahren)")
        }
        XCTAssertNotEqual(ids.first, "crossfit_weighted",
                           "CrossFit darf bei 'Abnehmen' nicht automatisch die Top-Empfehlung sein — das ist eine Trainingspraeferenz, keine Zielkonsequenz")
        if let crossfitRank = ids.firstIndex(of: "crossfit_weighted") {
            XCTAssertLessThan(upperLowerRank, crossfitRank,
                               "Ein zu den Tagen exakt passender Kraft-Split darf nicht hinter einem CrossFit-Programm ohne explizite Praeferenz liegen")
        }
        if let kettlebellRank = ids.firstIndex(of: "kettlebell_beginner") {
            XCTAssertLessThan(upperLowerRank, kettlebellRank,
                               "Ein zu den Tagen exakt passender Kraft-Split darf nicht hinter einem Kettlebell-Zirkel-Programm ohne explizite Praeferenz liegen")
        }
    }

    // MARK: - resolvedDays (PLAN_EQUIPMENT_MATCHING_AUDIT.md 5.4)

    /// Gemeinsame Quelle fuer Vorschau (`TemplatePreviewView.orderedDays`)
    /// und tatsaechliche Instanziierung (`ProgramInstantiator.instantiate`)
    /// — vorher duplizierte Logik, die auseinanderlaufen konnte (Fix siehe
    /// Audit-Dokument). Direkter Test gegen das echte Katalog-Template
    /// `hybrid_balanced`, das eine `.dumbbellOnly`-Variante hat.
    func testResolvedDaysUsesBaseVariantWithoutEquipmentPreferences() {
        let template = allTemplates.first { $0.id == "hybrid_balanced" }!
        let days = template.resolvedDays(forUserEquipment: [])
        XCTAssertEqual(days.first?.exercises.first?.name, "Bench Press",
                       "Leeres Equipment-Set -> Basis-/Barbell-Variante (bestehendes Verhalten)")
    }

    func testResolvedDaysUsesBaseVariantWhenBarbellGymSatisfied() {
        let template = allTemplates.first { $0.id == "hybrid_balanced" }!
        let days = template.resolvedDays(forUserEquipment: [.barbell, .dumbbell, .machine])
        XCTAssertEqual(days.first?.exercises.first?.name, "Bench Press")
    }

    func testResolvedDaysSwitchesToDumbbellVariantWhenBarbellMissing() {
        let template = allTemplates.first { $0.id == "hybrid_balanced" }!
        let days = template.resolvedDays(forUserEquipment: [.dumbbell])
        XCTAssertEqual(days.first?.exercises.first?.name, "Dumbbell Bench Press",
                       "Ohne Langhantel muss dieselbe Variante gewaehlt werden wie beim Instanziieren — das war der Vorschau/Instanziierung-Bug aus Abschnitt 5.4")
    }

    func testResolvedDaysFallsBackToBaseWhenNoVariantFitsAndTemplateHasNoVariants() {
        let template = allTemplates.first { $0.id == "upper_lower" }! // keine equipmentVariants
        let days = template.resolvedDays(forUserEquipment: [.dumbbell])
        XCTAssertEqual(days, template.days, "Ohne equipmentVariants bleibt es immer bei der Basis-Liste")
    }

    // MARK: - Vor Phase 4 (PLAN_EQUIPMENT_MATCHING_AUDIT.md): "bestaetigt leer" vs. "unbekannt"

    /// Direkte Antwort auf die Rueckfrage, ob "Nur Koerpergewicht bestaetigt"
    /// und "Ausstattung unbekannt" im Matcher beide als "kein Filter" gelten:
    /// NEIN. `[]` (nicht gepflegt) nimmt den fruehen Ausstieg in
    /// `equipmentMatches` und laesst jedes Template durch. `{.bodyweight}`
    /// (das `UserEquipmentProfile.legacyEquipmentPreferences` nach einer
    /// "Nur Koerpergewicht"-Bestaetigung liefert, siehe
    /// `EquipmentRequirementTests.testLegacyEquipmentPreferencesAlwaysIncludesBodyweight`)
    /// ist NICHT leer und durchlaeuft die echte Pruefung — geprueft sowohl
    /// fuer den aus Uebungen hergeleiteten Pfad (`push_pull_legs`, keine
    /// `equipmentVariants`) als auch den `equipmentVariants`-Pfad
    /// (`hybrid_balanced`: keines der vier `EquipmentProfile`-Anforderungs-
    /// Sets ist mit reinem Koerpergewicht erreichbar).
    func testEmptyEquipmentIsNoFilterButConfirmedBodyweightOnlyActuallyFilters() {
        // hybrid_balanced hat 5 Tage; bro_split hat ebenfalls 5 Tage (Gym, hergeleiteter Pfad).
        let unknown = QuizAnswers(
            goal: .hypertrophy, experience: .advanced, preferredDays: 5, environment: .gym,
            equipmentPreferences: []
        )
        let confirmedBodyweightOnly = QuizAnswers(
            goal: .hypertrophy, experience: .advanced, preferredDays: 5, environment: .gym,
            equipmentPreferences: [.bodyweight]
        )

        let unknownResult = PlanMatchmaker.rankPlansDetailed(for: unknown, templates: allTemplates)
        XCTAssertTrue(unknownResult.templates.contains { $0.id == "bro_split" },
                      "Unbekannte Ausstattung ist 'nicht gepflegt' -> kein Equipment-Filter (hergeleiteter Pfad)")

        let bodyweightResult = PlanMatchmaker.rankPlansDetailed(for: confirmedBodyweightOnly, templates: allTemplates)
        XCTAssertFalse(bodyweightResult.templates.contains { $0.id == "push_pull_legs" },
                       "Bestaetigtes 'Nur Koerpergewicht' ist NICHT leer und muss Langhantel/Kurzhantel-Anforderungen durchsetzen")

        // P0 Onboarding-Planempfehlung: ein Hybridplan (zwei Lauftage) wird Muskelaufbau nicht mehr angeboten
        // (`PlanMatchmaker.goalCompatible`), er bleibt aber der Weg, den Variant-Pfad zu pruefen - dann mit dem Ziel,
        // fuer das er gedacht ist. Dieselben Aussagen wie zuvor, nur mit passendem Ziel.
        let unknownHybrid = QuizAnswers(
            goal: .hybrid, experience: .advanced, preferredDays: 5, environment: .gym, equipmentPreferences: []
        )
        let bodyweightHybrid = QuizAnswers(
            goal: .hybrid, experience: .advanced, preferredDays: 5, environment: .gym, equipmentPreferences: [.bodyweight]
        )
        XCTAssertTrue(
            PlanMatchmaker.rankPlansDetailed(for: unknownHybrid, templates: allTemplates).templates
                .contains { $0.id == "hybrid_balanced" },
            "Unbekannte Ausstattung ist 'nicht gepflegt' -> kein Equipment-Filter (Variant-Pfad)"
        )
        XCTAssertFalse(
            PlanMatchmaker.rankPlansDetailed(for: bodyweightHybrid, templates: allTemplates).templates
                .contains { $0.id == "hybrid_balanced" },
            "Keine der vier EquipmentProfile-Varianten ist mit reinem Koerpergewicht erreichbar"
        )
        XCTAssertFalse(
            unknownResult.templates.contains { $0.id == "hybrid_balanced" },
            "Muskelaufbau bekommt keinen Hybridplan mit Lauftagen angeboten"
        )
    }

    // MARK: - Phase 1 Regressions (Smart-Onboarding-Epic)

    /// Befund 1+2+5: Abnehmen 2×/Woche Gym -> full_body_2x oben, kein footballAthletic,
    /// kein 1-Tages-Plan, alle Ergebnisse exakt 2 Tage.
    func testWeightLossTwoDayGymFindsFullBody2xNotFootballAthletic() {
        let answers = QuizAnswers(
            goal: .weightLoss, experience: .beginner, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Abnehmen 2x Gym muss einen echten Match liefern, nicht Fallback")
        XCTAssertEqual(result.templates.first?.id, "full_body_2x",
                       "full_body_2x muss Top-1 fuer Abnehmen 2x Gym sein")
        XCTAssertFalse(result.templates.contains { $0.id == "football_athletic" },
                       "football_athletic darf nie in allgemeinen Ergebnissen erscheinen (isSportSpecific)")
        XCTAssertFalse(result.templates.contains { $0.id == "full_body_1x" },
                       "1-Tages-Template darf nicht erscheinen wenn 2 Tage gewuenscht")
        XCTAssertTrue(result.templates.allSatisfy { $0.daysPerWeek == 2 },
                      "Alle Ergebnisse muessen exakt 2 Tage haben — kein stilles Ueberschreiten")
    }

    /// Befund 5: footballAthletic taucht auch bei Kraft/Hybrid-Zielen nicht auf.
    func testFootballAthleticNeverAppearsInGeneralMatchmaking() {
        let strengthAnswers = QuizAnswers(
            goal: .strength, experience: .intermediate, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine]
        )
        let hybridAnswers = QuizAnswers(
            goal: .hybrid, experience: .advanced, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine]
        )
        let strengthResult = PlanMatchmaker.rankPlansDetailed(for: strengthAnswers, templates: allTemplates)
        let hybridResult = PlanMatchmaker.rankPlansDetailed(for: hybridAnswers, templates: allTemplates)
        XCTAssertFalse(strengthResult.templates.contains { $0.id == "football_athletic" },
                       "football_athletic darf bei Kraft-Ziel nicht erscheinen")
        XCTAssertFalse(hybridResult.templates.contains { $0.id == "football_athletic" },
                       "football_athletic darf bei Hybrid-Ziel nicht erscheinen")
    }

    /// Befund 4+6: 2 Tage noEquipment -> bodyweight_2x im HAUPT-Pfad (nicht Fallback).
    func testTwoDayNoEquipmentFindsBodyweight2xInMainPath() {
        let answers = QuizAnswers(
            goal: .functional, experience: .beginner, preferredDays: 2, environment: .noEquipment,
            equipmentPreferences: [.bodyweight]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "bodyweight_2x muss im Haupt-Pfad gefunden werden, nicht Fallback")
        XCTAssertTrue(result.templates.contains { $0.id == "bodyweight_2x" },
                      "bodyweight_2x muss fuer 2-Tage noEquipment erscheinen")
    }

    /// Befund 4: 1 Tag homeGym -> home_gym_1x gefunden.
    func testOneDayHomeGymFindsHomeGym1x() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .homeGym,
            equipmentPreferences: [.dumbbell]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.templates.contains { $0.id == "home_gym_1x" },
                      "home_gym_1x muss fuer 1-Tag homeGym erscheinen")
    }

    /// Befund 4: 2 Tage homeGym -> home_gym_2x gefunden.
    func testTwoDayHomeGymFindsHomeGym2x() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .intermediate, preferredDays: 2, environment: .homeGym,
            equipmentPreferences: [.dumbbell]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.templates.contains { $0.id == "home_gym_2x" },
                      "home_gym_2x muss fuer 2-Tage homeGym erscheinen")
    }

    /// Befund 3+4: 1 Tag noEquipment -> bodyweight_1x im Haupt-Pfad.
    func testOneDayNoEquipmentFindsBodyweight1x() {
        let answers = QuizAnswers(
            goal: .functional, experience: .beginner, preferredDays: 1, environment: .noEquipment,
            equipmentPreferences: [.bodyweight]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "bodyweight_1x muss im Haupt-Pfad gefunden werden, nicht Fallback")
        XCTAssertTrue(result.templates.contains { $0.id == "bodyweight_1x" },
                      "bodyweight_1x muss fuer 1-Tag noEquipment erscheinen")
        XCTAssertTrue(result.templates.allSatisfy { $0.daysPerWeek == 1 },
                      "Alle Ergebnisse muessen exakt 1 Tag haben")
    }

    /// Befund 1 (Fallback-Fix): Ein Nutzer der 5 Tage noEquipment will soll keinen
    /// Plan mit anderer Tagesanzahl vorgeschlagen bekommen — auch nicht im Fallback.
    func testFallbackRespectsPreferredDaysForBodyweightPath() {
        let answers = QuizAnswers(
            goal: .functional, experience: .beginner, preferredDays: 5, environment: .noEquipment,
            equipmentPreferences: [.bodyweight]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.isFallback, "5-Tage noEquipment landet im Fallback (kein Katalog-Template)")
        XCTAssertTrue(result.templates.allSatisfy { $0.daysPerWeek == 5 },
                      "Fallback darf keinen Plan mit weniger/mehr Tagen liefern — das waere stillschweigendes Ueberschreiten")
    }

    // MARK: - Synthetische Kataloge: Fallback-Pfad Isolation

    /// Gemeinsamer Fabrik-Helfer fuer synthetische noEquipment-Templates in
    /// diesen Isolationstests — nicht fuer Produktions-Matching-Tests, die
    /// den echten `allTemplates`-Katalog verwenden sollen.
    private func makeSynBWTemplate(
        id: String,
        days: Int = 2,
        goals: [TrainingGoal] = [.strength],
        experience: [ExperienceLevel] = [.beginner, .intermediate, .advanced],
        isSportSpecific: Bool = false,
        requiresPullUpBar: Bool = false
    ) -> ProgramTemplate {
        ProgramTemplate(
            id: id, name: id, tagline: "", descriptionText: "", focus: "",
            daysPerWeek: days,
            days: [DaySpec(name: "Day", type: .fullBody, sequenceIndex: 1, exercises: [
                ExerciseSpec(
                    name: requiresPullUpBar ? "Pull-Up" : "Push-Up",
                    sets: 3, repsMin: 8, repsMax: 15
                )
            ])],
            targetEnvironment: .noEquipment,
            targetExperience: experience,
            targetGoals: goals,
            isSportSpecific: isSportSpecific
        )
    }

    /// Leerer Katalog → isFallback + leere Ergebnisliste.
    func testFallbackSyntheticEmptyCatalogReturnsEmpty() {
        let answers = QuizAnswers(goal: .strength, experience: .advanced, preferredDays: 2, environment: .noEquipment)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [])
        XCTAssertTrue(result.isFallback)
        XCTAssertTrue(result.templates.isEmpty)
    }

    /// Falsche Tagesanzahl: Template hat 3 Tage, Nutzer will 2 → leerer Fallback.
    /// Stille Tages-Ueberschreitung ist verboten.
    func testFallbackSyntheticWrongDayCountReturnsEmpty() {
        let wrongDays = makeSynBWTemplate(id: "syn_3day", days: 3)
        let answers = QuizAnswers(goal: .strength, experience: .advanced, preferredDays: 2, environment: .noEquipment)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [wrongDays])
        XCTAssertTrue(result.isFallback)
        XCTAssertTrue(result.templates.isEmpty,
                       "Kein Template mit exakt 2 Tagen → leerer Fallback, kein stilles Ueberschreiten")
    }

    /// Fehlendes Equipment: Template braucht Klimmzugstange, die bestaetigt fehlt.
    /// Der Fallback respektiert Equipment-Grenzen auch als letzter Ausweg.
    func testFallbackSyntheticMissingEquipmentReturnsEmpty() {
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        let pullUpOnly = makeSynBWTemplate(id: "syn_pullup", requiresPullUpBar: true)
        let answers = QuizAnswers(
            goal: .strength, experience: .advanced, preferredDays: 2, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [pullUpOnly])
        XCTAssertTrue(result.isFallback)
        XCTAssertTrue(result.templates.isEmpty,
                       "Klimmzugstange fehlt bestaetigt → Template auch im Fallback gesperrt")
    }

    /// Sport-spezifisches Template wird aus dem Haupt-Pfad ausgeschlossen;
    /// das normale Template erscheint im Ergebnis — kein Fallback noetig.
    func testSportSpecificTemplateExcludedFromMainPath() {
        let sport = makeSynBWTemplate(id: "syn_sport", isSportSpecific: true)
        let normal = makeSynBWTemplate(id: "syn_normal")
        let answers = QuizAnswers(goal: .strength, experience: .advanced, preferredDays: 2, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [sport, normal])
        XCTAssertFalse(result.isFallback, "normales Template trifft den Haupt-Pfad")
        XCTAssertFalse(result.templates.contains { $0.id == "syn_sport" },
                        "Sport-spezifisch bleibt draussen")
        XCTAssertTrue(result.templates.contains { $0.id == "syn_normal" })
    }

    /// Ungeeigneter ExperienceTrack: Advanced-only Template fuer einen Starter-Nutzer
    /// → leerer Fallback. Der Starter-Filter gilt auch im letzten Ausweg-Pfad.
    func testFallbackSyntheticWrongExperienceTrackReturnsEmpty() {
        let expertOnly = makeSynBWTemplate(id: "syn_expert", experience: [.advanced])
        let answers = QuizAnswers(goal: .strength, experience: .beginner, preferredDays: 2, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(
            for: answers, templates: [expertOnly], experienceTrack: .starter
        )
        XCTAssertTrue(result.isFallback)
        XCTAssertTrue(result.templates.isEmpty,
                        "Reiner Advanced-Plan darf dem Starter-Nutzer auch im Fallback nicht erscheinen")
    }

    /// Ziel-inkompatibles Template: ein reines Kraft-Template fuer einen Ausdauer-
    /// Nutzer wird im Haupt-Pfad ausgeschlossen → leeres Ergebnis → isFallback.
    func testGoalIncompatibleTemplateExcludedFromMainPath() {
        let strengthOnly = makeSynBWTemplate(id: "syn_strength_only", goals: [.strength])
        let answers = QuizAnswers(goal: .endurance, experience: .advanced, preferredDays: 2, environment: .gym)
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [strengthOnly])
        XCTAssertTrue(result.isFallback)
        XCTAssertTrue(result.templates.isEmpty,
                       "Kraft-Template ist fuer Ausdauer-Nutzer nicht kompatibel — kein stilles Fehlmatching")
    }

    // MARK: - Kraft+Gym Regressionstests (Finding 1 goalCompatible-Regression)
    //
    // Review PR #307 Runde 5, Punkt 1+3: Trainingsort UND Equipment
    // entscheiden gemeinsam, nicht `targetEnvironment` allein. Volle
    // Gym-Ausstattung -> die tatsaechliche Top-Empfehlung UND ihre Uebungen
    // pruefen (nicht pauschal "alle Ergebnisse sind .gym" — ein
    // equipment-kompatibler Home-Gym-Plan darf daneben auftauchen). Bei
    // eingeschraenkter Ausstattung entweder einen konkreten kompatiblen Plan
    // ODER einen expliziten `isFallback`-Status nachweisen, nie nur ein
    // schwaches "irgendwas fehlt".

    /// Gym + Kraft + 1 Tag + volle Ausstattung → full_body_1x ist Top-Match,
    /// kein automatischer Bodyweight-Plan (home_gym_1x traegt kein .strength-
    /// Tag und faellt unabhaengig schon ueber goalCompatible raus).
    func testStrengthOneDayGymFullEquipmentFindsFullBody1x() {
        let answers = QuizAnswers(
            goal: .strength, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine, .cable]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Kraft 1 Tag Gym muss einen echten Match liefern")
        XCTAssertEqual(result.templates.first?.id, "full_body_1x",
                       "full_body_1x muss Top-Empfehlung fuer Kraft 1 Tag Gym sein")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei vorhandener Kraftausstattung kein automatischer reiner Bodyweight-Plan")
        let exerciseNames = Set(result.templates.first?.days.flatMap { $0.exercises.map(\.name) } ?? [])
        XCTAssertTrue(exerciseNames.contains("Bench Press"),
                      "Top-Empfehlung muss die erwarteten Gym-Uebungen enthalten")
    }

    /// Gym + Kraft + 1 Tag + nur Kurzhanteln: full_body_1x scheitert am
    /// Equipment (braucht Maschine/Langhantel/Kabelzug), home_gym_1x traegt
    /// kein .strength-Ziel, Bodyweight wird bei bestaetigter Kurzhantel-
    /// Ausstattung nicht automatisch empfohlen → kein Katalog-Match, der
    /// dynamische Builder muss greifen.
    func testStrengthOneDayGymLimitedEquipmentNoBodyweightOnly() {
        let answers = QuizAnswers(
            goal: .strength, experience: .intermediate, preferredDays: 1, environment: .gym,
            equipmentPreferences: [.dumbbell]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.isFallback,
                      "Kein Katalog-Template passt zu Kraft + 1 Tag + nur Kurzhanteln — dynamischer Builder muss greifen")
        XCTAssertTrue(result.templates.isEmpty)
    }

    /// Gym + Kraft + 2 Tage + volle Ausstattung → full_body_2x ist Top-Match
    /// (Umgebungs-Bonus entscheidet deterministisch gegen das equipment-
    /// kompatible, aber ortsfremde home_gym_2x — siehe `goalIsSupportedBut...`
    /// Score-Kommentar in PlanMatchmaker), kein automatischer Bodyweight-Plan.
    func testStrengthTwoDayGymFullEquipmentFindsFullBody2x() {
        let answers = QuizAnswers(
            goal: .strength, experience: .intermediate, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine, .cable]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Kraft 2 Tage Gym muss einen echten Match liefern")
        XCTAssertEqual(result.templates.first?.id, "full_body_2x",
                       "full_body_2x muss Top-Empfehlung fuer Kraft 2 Tage Gym sein")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei vorhandener Kraftausstattung kein automatischer reiner Bodyweight-Plan")
    }

    /// Gym + Kraft + 2 Tage + nur Langhantel: full_body_2x scheitert am
    /// Equipment (braucht zusaetzlich Maschine/Kurzhantel), home_gym_2x
    /// traegt kein .strength-Ziel, Bodyweight automatisch ausgeschlossen →
    /// kein Katalog-Match.
    func testStrengthTwoDayGymLimitedEquipmentNoBodyweightOnly() {
        let answers = QuizAnswers(
            goal: .strength, experience: .advanced, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.isFallback,
                      "Kein Katalog-Template passt zu Kraft + 2 Tage + nur Langhantel — dynamischer Builder muss greifen")
        XCTAssertTrue(result.templates.isEmpty)
    }

    /// Gym + Abnehmen + 2 Tage + volle Ausstattung → full_body_2x oben, aber
    /// das equipment-kompatible home_gym_2x bleibt zusaetzlich erreichbar
    /// ("Ein Gym-Nutzer mit Kurzhanteln darf durchaus einen kompatiblen
    /// Home-Gym-Plan erhalten" — Review-Vorgabe woertlich).
    func testWeightLossTwoDayGymFullEquipmentFindsGymPlan() {
        let answers = QuizAnswers(
            goal: .weightLoss, experience: .beginner, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Abnehmen 2 Tage Gym muss einen echten Match liefern")
        XCTAssertEqual(result.templates.first?.id, "full_body_2x",
                       "full_body_2x muss Top-Empfehlung fuer Abnehmen 2 Tage Gym sein")
        XCTAssertTrue(result.templates.contains { $0.id == "home_gym_2x" },
                      "Equipment-kompatibler Home-Gym-Plan bleibt fuer Gym-Nutzer erreichbar")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei vorhandener Kraftausstattung kein automatischer reiner Bodyweight-Plan")
    }

    /// Gym + Abnehmen + 2 Tage + nur Kurzhanteln: full_body_2x scheitert am
    /// Equipment, home_gym_2x braucht ausschliesslich Kurzhanteln und wird
    /// zur einzigen, konkreten Top-Empfehlung — demonstriert direkt "Ein
    /// Gym-Nutzer mit Kurzhanteln darf einen kompatiblen Home-Gym-Plan
    /// erhalten", statt nur eine schwache Negativ-Pruefung.
    func testWeightLossTwoDayGymLimitedEquipmentNoBodyweightOnly() {
        let answers = QuizAnswers(
            goal: .weightLoss, experience: .beginner, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.dumbbell]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Kurzhantel-only muss den kompatiblen Home-Gym-Plan finden")
        XCTAssertEqual(result.templates.first?.id, "home_gym_2x",
                       "home_gym_2x ist der einzige equipment-kompatible 2-Tage-Plan fuer Abnehmen + nur Kurzhanteln")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment })
    }

    /// Gym + Muskelaufbau + 2 Tage + volle Ausstattung → full_body_2x oben,
    /// kein automatischer Bodyweight-Plan (bodyweight_2x traegt ohnehin kein
    /// .hypertrophy-Ziel).
    func testHypertrophyTwoDayGymFullEquipmentFindsGymPlan() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .intermediate, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.barbell, .dumbbell, .machine, .cable]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Muskelaufbau 2 Tage Gym muss einen echten Match liefern")
        XCTAssertEqual(result.templates.first?.id, "full_body_2x",
                       "full_body_2x muss Top-Empfehlung fuer Muskelaufbau 2 Tage Gym sein")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei vorhandener Kraftausstattung kein automatischer reiner Bodyweight-Plan")
    }

    /// Gym + Muskelaufbau + 2 Tage + nur Maschinen: full_body_2x (braucht
    /// zusaetzlich Langhantel/Kurzhantel) UND home_gym_2x (braucht
    /// Kurzhantel) scheitern am Equipment, bodyweight_2x traegt kein
    /// .hypertrophy-Ziel → kein Katalog-Match.
    func testHypertrophyTwoDayGymLimitedEquipmentNoBodyweightOnly() {
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .intermediate, preferredDays: 2, environment: .gym,
            equipmentPreferences: [.machine]
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.isFallback,
                      "Kein Katalog-Template passt zu Muskelaufbau + 2 Tage + nur Maschinen — dynamischer Builder muss greifen")
        XCTAssertTrue(result.templates.isEmpty)
    }

    /// Review Punkt 3: mindestens ein Limited-Equipment-Test nutzt die
    /// praezise `UserEquipmentProfile`-Pruefung (Phase 4) statt nur das grobe
    /// Legacy-Set — und verifiziert eine echte Top-Empfehlung samt Uebungen.
    /// Bestaetigt: 2 Kurzhanteln + verstellbare Bank, alles andere
    /// bestaetigt nicht vorhanden.
    func testGymUserWithConfirmedDumbbellProfileGetsHomeGymPlanNotBodyweight() {
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        profile.counts[.dumbbell] = 2
        profile.availability[.adjustableBench] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .weightLoss, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Bestaetigte Kurzhantel+Bank-Ausstattung muss home_gym_1x finden")
        XCTAssertEqual(result.templates.first?.id, "home_gym_1x")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei bestaetigter echter Ausstattung kein automatischer Bodyweight-Plan")
        let exerciseNames = Set(result.templates.first?.days.flatMap { $0.exercises.map(\.name) } ?? [])
        XCTAssertTrue(exerciseNames.contains("Goblet Squat"),
                      "Top-Empfehlung muss die erwarteten Home-Gym-Uebungen enthalten")
    }

    // MARK: - Phase 2 (Issue #308): bodyweightRecommendationAllowed — Home-Gym-Symmetrie + Trainingshilfen

    /// Spiegelt `testGymUserWithConfirmedDumbbellProfileGetsHomeGymPlanNotBodyweight`
    /// fuer `.homeGym` — vorher galt die Bodyweight-Sperre nur fuer `.gym`.
    func testHomeGymUserWithConfirmedDumbbellProfileGetsHomeGymPlanNotBodyweight() {
        var profile = UserEquipmentProfile()
        profile.availability[.dumbbell] = .available
        profile.counts[.dumbbell] = 2
        profile.availability[.adjustableBench] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .weightLoss, experience: .beginner, preferredDays: 1, environment: .homeGym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertFalse(result.isFallback, "Bestaetigte Kurzhantel+Bank-Ausstattung muss home_gym_1x finden")
        XCTAssertEqual(result.templates.first?.id, "home_gym_1x")
        XCTAssertFalse(result.templates.contains { $0.targetEnvironment == .noEquipment },
                      "Bei bestaetigter echter Ausstattung kein automatischer Bodyweight-Plan (Home-Gym-Nutzer)")
    }

    /// Unabhaengiges Review PR #309 Runde 2: eine bestaetigt VORHANDENE
    /// Klimmzugstange gehoert inhaltlich zur Bodyweight-/Calisthenics-
    /// Trainingsphilosophie selbst ("Calisthenics und Uebungen mit
    /// Trainingshilfen nicht mit komplett geraetefreien Plaenen
    /// gleichsetzen", Review-Vorgabe woertlich) — sie darf Bodyweight-/
    /// Klimmzug-`.noEquipment`-Templates NICHT mehr ausschliessen. Ersetzt
    /// die vorherige (vom Review als Regression identifizierte) Fassung
    /// dieses Tests, die das Gegenteil verlangte.
    func testGymUserWithOnlyConfirmedPullUpBarStillSeesBodyweightAndPullUpTemplates() {
        let pullUpDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Pull-Up", sets: 3, repsMin: 5, repsMax: 8)]
        )
        let template = ProgramTemplate(
            id: "test_pullupbar_only_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [pullUpDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.pullUpBar] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback,
                      "Bestaetigt vorhandene Klimmzugstange muss ein Klimmzug-noEquipment-Template weiterhin zulassen")
        XCTAssertTrue(result.templates.contains { $0.id == "test_pullupbar_only_noequipment" })
    }

    /// Unabhaengiges Review PR #309 Runde 4 (Issue #308), Punkt 2: korrigiert die
    /// vorherige (vom Review explizit als falsch identifizierte — Widerstandsband
    /// wird woertlich als eines der faelschlich inkludierten Items genannt)
    /// Fassung dieses Tests. Ein Widerstandsband ist, anders als eine einzelne
    /// Fussschlaufe/ein einzelner Befestigungspunkt, FUER SICH bereits echtes,
    /// nutzbares Equipment (es gibt selbst-verankerte Band-Uebungen, die
    /// ausschliesslich `.item(.resistanceBand)` brauchen) — ein reines
    /// Bodyweight-Template, das selbst KEINE Band-Uebung enthaelt, ist dann
    /// nicht mehr die beste Empfehlung. Siehe
    /// `testHomeGymUserWithResistanceBandAndBandTemplateStillSeesIt` fuer die
    /// Gegenprobe mit einem Template, das die Ausstattung selbst nutzt.
    func testHomeGymUserWithOnlyConfirmedResistanceBandExcludesBandlessBodyweightTemplate() {
        let bodyweightOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Jump Squat", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_band_only_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bodyweightOnlyDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.resistanceBand] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .homeGym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.templates.contains { $0.id == "test_band_only_noequipment" },
                      "Ein bestaetigtes Widerstandsband ist echtes Equipment — ein Template ohne jede Band-Uebung ist dann nicht mehr die beste Empfehlung")
    }

    /// Gegenprobe zu oben: dasselbe bestaetigte Widerstandsband, aber das
    /// Template nutzt es selbst (eine Band-Uebung) — `referencedItems(in:)`
    /// enthaelt `.resistanceBand` dann bereits, die Band-Uebung zaehlt nicht
    /// als "zusaetzliches" Equipment und das Template bleibt empfohlen.
    func testHomeGymUserWithResistanceBandAndBandTemplateStillSeesIt() {
        let bandDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Band Pull-Through", sets: 3, repsMin: 10, repsMax: 15)]
        )
        let template = ProgramTemplate(
            id: "test_band_uses_band_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bandDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.resistanceBand] = .available
        profile.availability[.anchorPoint] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .homeGym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback,
                      "Ein Template, das die bestaetigte Band-Ausstattung selbst nutzt, muss empfohlen werden")
        XCTAssertTrue(result.templates.contains { $0.id == "test_band_uses_band_noequipment" })
    }

    /// Gegenprobe: ECHTES Equipment (Klimmzugstange UND eine Kurzhantel)
    /// muss weiterhin ausschliessen — nur die beiden Calisthenics-Aids
    /// selbst sind von der Ausschluss-Regel ausgenommen, nicht "irgendein
    /// bisschen Equipment neben einer Stange".
    func testGymUserWithPullUpBarPlusRealEquipmentStillExcludesBodyweightTemplate() {
        let bodyweightOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Jump Squat", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_pullupbar_plus_dumbbell_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bodyweightOnlyDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.pullUpBar] = .available
        profile.availability[.dumbbell] = .available
        profile.counts[.dumbbell] = 2
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.templates.contains { $0.id == "test_pullupbar_plus_dumbbell_noequipment" },
                      "Echtes Gewicht-Equipment (Kurzhantel) muss den Bodyweight-Plan weiterhin ausschliessen, auch wenn zusaetzlich eine Klimmzugstange vorhanden ist")
    }

    /// Unabhaengiges Review PR #309 Runde 4 (Issue #308): ein Befestigungspunkt
    /// ALLEIN ist genau wie eine Fussschlaufe ohne Kabelstation funktionslos —
    /// jede Uebung, die ihn braucht, verlangt per `.all([...])` zusaetzlich ein
    /// Widerstandsband (siehe `ExerciseLibraryData`), das hier NICHT bestaetigt
    /// ist. `PlanMatchmaker.hasRealEquipmentBeyond` wertet die volle
    /// Anforderungs-Baumlogik aus, nicht einzelne Items isoliert, und laesst die
    /// Bodyweight-Empfehlung deshalb zu.
    func testGymUserWithOnlyConfirmedAnchorPointStillSeesBodyweightTemplate() {
        let bodyweightOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Jump Squat", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_anchorpoint_only_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bodyweightOnlyDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.anchorPoint] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback,
                      "Bestaetigt vorhandener Befestigungspunkt muss ein Bodyweight-Template weiterhin zulassen")
        XCTAssertTrue(result.templates.contains { $0.id == "test_anchorpoint_only_noequipment" })
    }

    /// Unabhaengiges Review PR #309 Runde 4 (Issue #308), Punkt 2: korrigiert die
    /// vorherige (vom Review als falsch identifizierte) Fassung dieses Tests, die
    /// genau das Gegenteil verlangte. Eine Fussschlaufe ALLEIN ist fuer sich
    /// funktionslos — jede Uebung, die sie braucht, verlangt per `.all([...])`
    /// IMMER zusaetzlich eine Kabelstation (siehe `ExerciseLibraryData`), die hier
    /// NICHT bestaetigt ist. "Ein vorhandenes Zubehoerteil allein darf auch nicht
    /// saemtliche geraetefreie Plaene ausschliessen" (Review-Vorgabe woertlich) —
    /// ohne Kabelstation bleibt die Fussschlaufe unbenutzbar und darf die
    /// automatische Bodyweight-Empfehlung deshalb nicht ausschliessen. Siehe
    /// `testGymUserWithAnkleStrapPlusCableStationExcludesBodyweightTemplate` fuer
    /// die Gegenprobe MIT Kabelstation.
    func testGymUserWithOnlyConfirmedAnkleStrapAloneStillSeesBodyweightTemplate() {
        let bodyweightOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Jump Squat", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_anklestrap_only_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bodyweightOnlyDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.ankleStrap] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.isFallback,
                      "Eine fuer sich funktionslose Fussschlaufe (ohne Kabelstation) darf ein Bodyweight-Template weiterhin zulassen")
        XCTAssertTrue(result.templates.contains { $0.id == "test_anklestrap_only_noequipment" })
    }

    /// Gegenprobe zu oben: ERST mit der zugehoerigen Kabelstation wird die
    /// Fussschlaufe zu echtem, tatsaechlich nutzbarem Equipment (z.B. "Kabel
    /// Beinbeuge stehend", `.all([.item(.cableStation), .item(.ankleStrap)])`) —
    /// und muss die automatische Bodyweight-Empfehlung dann weiterhin ausschliessen.
    func testGymUserWithAnkleStrapPlusCableStationExcludesBodyweightTemplate() {
        let bodyweightOnlyDay = DaySpec(
            name: "Ganzkörper", type: .fullBody, sequenceIndex: 1,
            exercises: [ExerciseSpec(name: "Jump Squat", sets: 3, repsMin: 8, repsMax: 12)]
        )
        let template = ProgramTemplate(
            id: "test_anklestrap_plus_cable_noequipment", name: "Test", tagline: "Test", descriptionText: "Test", focus: "Test",
            daysPerWeek: 1, days: [bodyweightOnlyDay], targetEnvironment: .noEquipment
        )
        var profile = UserEquipmentProfile()
        profile.availability[.ankleStrap] = .available
        profile.availability[.cableStation] = .available
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .hypertrophy, experience: .beginner, preferredDays: 1, environment: .gym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [template])
        XCTAssertFalse(result.templates.contains { $0.id == "test_anklestrap_plus_cable_noequipment" },
                      "Fussschlaufe UND Kabelstation zusammen sind echtes, nutzbares Equipment — muss den Bodyweight-Plan ausschliessen")
    }

    /// Gegenprobe: bestaetigt NICHTS vorhanden (alles explizit unavailable)
    /// darf Bodyweight-Plaene fuer Home-Gym-Nutzer weiterhin nicht
    /// ausschliessen — die Erweiterung auf `.homeGym` darf nicht
    /// ueberschiessen. Gleiche Vorbedingung wie
    /// `testTwoDayNoEquipmentStrengthFindsBodyweight2xInMainPath`, nur mit
    /// explizit bestaetigtem (statt fehlendem) Profil und `.homeGym` statt
    /// `.noEquipment`.
    func testHomeGymUserWithNothingConfirmedAvailableStillFindsBodyweight2x() {
        var profile = UserEquipmentProfile()
        profile.confirmRemainingAsUnavailable()
        let answers = QuizAnswers(
            goal: .strength, experience: .advanced, preferredDays: 2, environment: .homeGym,
            equipmentProfile: profile
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: allTemplates)
        XCTAssertTrue(result.templates.contains { $0.id == "bodyweight_2x" },
                      "Bestaetigt 'nichts vorhanden' darf bodyweight_2x fuer Home-Gym-Nutzer nicht ausschliessen")
    }

    // MARK: - Finding 2: EnduranceModality (modalityMatches)
    //
    // Review Punkt 2: `.both` muss BEIDE Disziplinen verlangen, nicht nur
    // eine (die vorherige `isDisjoint`-Pruefung war eine OR- statt
    // AND-Pruefung). Synthetische Templates mit kontrolliertem
    // `enduranceSportKind` statt Katalog-Namen, damit der Test unabhaengig
    // von echten Cardio-Uebungsnamen bleibt.

    private func makeEnduranceTemplate(id: String, kinds: [TrainingTypeKind]) -> ProgramTemplate {
        ProgramTemplate(
            id: id, name: id, tagline: "", descriptionText: "", focus: "",
            daysPerWeek: 1,
            days: [DaySpec(name: "Day", type: .fullBody, sequenceIndex: 1, exercises:
                kinds.map { kind in
                    ExerciseSpec(name: "Cardio", sets: 1, repsMin: 1, repsMax: 1, isCardio: true, enduranceSportKind: kind)
                }
            )],
            targetEnvironment: .gym,
            targetExperience: [.beginner, .intermediate, .advanced],
            targetGoals: [.hybrid]
        )
    }

    func testEnduranceModalityRunningRequiresRunningKind() {
        let runningOnly = makeEnduranceTemplate(id: "syn_running", kinds: [.running])
        let cyclingOnly = makeEnduranceTemplate(id: "syn_cycling", kinds: [.cycling])
        let answers = QuizAnswers(
            goal: .hybrid, experience: .intermediate, preferredDays: 1, environment: .gym,
            enduranceModality: .running
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [runningOnly, cyclingOnly])
        XCTAssertTrue(result.templates.contains { $0.id == "syn_running" })
        XCTAssertFalse(result.templates.contains { $0.id == "syn_cycling" })
    }

    func testEnduranceModalityCyclingRequiresCyclingKind() {
        let runningOnly = makeEnduranceTemplate(id: "syn_running2", kinds: [.running])
        let cyclingOnly = makeEnduranceTemplate(id: "syn_cycling2", kinds: [.cycling])
        let answers = QuizAnswers(
            goal: .hybrid, experience: .intermediate, preferredDays: 1, environment: .gym,
            enduranceModality: .cycling
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [runningOnly, cyclingOnly])
        XCTAssertFalse(result.templates.contains { $0.id == "syn_running2" })
        XCTAssertTrue(result.templates.contains { $0.id == "syn_cycling2" })
    }

    /// Regressionstest fuer die isDisjoint->isSubset-Korrektur: vor dem Fix
    /// haette JEDES der beiden Einzeldisziplin-Templates faelschlich
    /// bestanden (OR-Semantik). Nur das Template mit BEIDEN Disziplinen darf
    /// durchkommen.
    func testEnduranceModalityBothRequiresRunningAndCyclingNotEither() {
        let runningOnly = makeEnduranceTemplate(id: "syn_running3", kinds: [.running])
        let cyclingOnly = makeEnduranceTemplate(id: "syn_cycling3", kinds: [.cycling])
        let both = makeEnduranceTemplate(id: "syn_both3", kinds: [.running, .cycling])
        let answers = QuizAnswers(
            goal: .hybrid, experience: .intermediate, preferredDays: 1, environment: .gym,
            enduranceModality: .both
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [runningOnly, cyclingOnly, both])
        XCTAssertFalse(result.templates.contains { $0.id == "syn_running3" },
                       "Nur Laufen reicht fuer .both nicht — Regression der isDisjoint-Logik")
        XCTAssertFalse(result.templates.contains { $0.id == "syn_cycling3" },
                       "Nur Radfahren reicht fuer .both nicht")
        XCTAssertTrue(result.templates.contains { $0.id == "syn_both3" },
                      "Nur ein Template mit BEIDEN Disziplinen erfuellt .both")
    }

    /// Review PR #307 Runde 6, Punkt 1: Regressionstest fuer den
    /// `guard !kinds.isEmpty else { return true }`-Bug — ein `.hybrid`-
    /// Template OHNE jede annotierte Ausdauerdisziplin darf bei gesetzter
    /// `enduranceModality` nicht bestehen, auch wenn `goalCompatible`
    /// (`.hybrid` in `targetGoals`) fuer sich allein bestehen wuerde.
    func testHybridTemplateWithoutAnnotatedEnduranceKindFailsModalityFilter() {
        let strengthOnlyHybrid = ProgramTemplate(
            id: "syn_hybrid_no_cardio_kind", name: "syn_hybrid_no_cardio_kind",
            tagline: "", descriptionText: "", focus: "",
            daysPerWeek: 1,
            days: [DaySpec(name: "Day", type: .fullBody, sequenceIndex: 1, exercises: [
                ExerciseSpec(name: "Back Squat", sets: 3, repsMin: 5, repsMax: 8)
            ])],
            targetEnvironment: .gym,
            targetExperience: [.beginner, .intermediate, .advanced],
            targetGoals: [.hybrid]
        )
        let answers = QuizAnswers(
            goal: .hybrid, experience: .intermediate, preferredDays: 1, environment: .gym,
            enduranceModality: .running
        )
        let result = PlanMatchmaker.rankPlansDetailed(for: answers, templates: [strengthOnlyHybrid])
        XCTAssertTrue(result.isFallback,
                      "Ein .hybrid-Template ganz ohne annotierte Ausdauerdisziplin darf bei gesetzter enduranceModality nicht bestehen")
        XCTAssertTrue(result.templates.isEmpty)
    }

    /// Review PR #307 Runde 6, Punkt 2: die bisherigen synthetischen
    /// EnduranceModality-Tests nutzen ausschliesslich Cardio-Tage. Dieser
    /// Test prueft stattdessen ein echtes Katalog-Template mit GEMISCHTEN
    /// Kraft- UND Ausdauer-Tagen (`hybrid_beginner`: 2 Strength- + 2
    /// Running-Tage) — modalityMatches muss allein auf Basis der Cardio-Tage
    /// entscheiden, die Kraft-Tage duerfen die Disziplin-Pruefung nicht
    /// verfaelschen. Isoliert auf genau dieses eine Template, damit ein
    /// Ausschluss eindeutig der Modality-Pruefung zuzuordnen ist (nicht
    /// zufaellig aus einer sonst schon leeren Ergebnisliste).
    func testHybridRealCatalogTemplateWithStrengthAndRunningRespectsModality() {
        guard let hybridBeginner = allTemplates.first(where: { $0.id == "hybrid_beginner" }) else {
            return XCTFail("Katalog-Template 'hybrid_beginner' fehlt — Test kann echte Kraft+Ausdauer-Daten nicht pruefen")
        }
        let runningAnswers = QuizAnswers(
            goal: .hybrid, experience: .beginner, preferredDays: 4, environment: .gym,
            enduranceModality: .running
        )
        let runningResult = PlanMatchmaker.rankPlansDetailed(for: runningAnswers, templates: [hybridBeginner])
        XCTAssertFalse(runningResult.isFallback,
                       "hybrid_beginner hat echte Running-Tage (Easy Run/Long Run) und muss bei enduranceModality .running bestehen")
        XCTAssertEqual(runningResult.templates.first?.id, "hybrid_beginner")

        let cyclingAnswers = QuizAnswers(
            goal: .hybrid, experience: .beginner, preferredDays: 4, environment: .gym,
            enduranceModality: .cycling
        )
        let cyclingResult = PlanMatchmaker.rankPlansDetailed(for: cyclingAnswers, templates: [hybridBeginner])
        XCTAssertTrue(cyclingResult.isFallback,
                      "hybrid_beginner hat ausschliesslich Running-Cardio (Strength-Tage tragen kein enduranceSportKind) — darf bei enduranceModality .cycling nicht bestehen")
        XCTAssertTrue(cyclingResult.templates.isEmpty)
    }
}
