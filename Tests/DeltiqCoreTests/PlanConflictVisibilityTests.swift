import XCTest
@testable import DeltiqCore

/// Phase 4 (Issue #311, Abnahme-Nachbesserung): ein CONFLICT der Testmatrix ist nur dann KEINE
/// verdeckte Luecke, wenn der Nutzer ihn sieht. Diese Tests belegen das fuer jeden Einschraenkungs-Code:
/// (1) jeder Code hat eine Oberflaeche, (2) der Analyzer kann keinen neuen Code ohne diese Entscheidung
/// erzeugen, (3) die Oberflaeche ist im UI-Quelltext tatsaechlich verdrahtet (die UI-Tests laufen im
/// GitHub-CI nicht - dieser Quelltext-Scan schon), (4) die Hinweistexte existieren in allen Sprachen.
///
/// Grenze: der Quelltext-Scan belegt die Verdrahtung, nicht die Darstellung auf dem Geraet.
final class PlanConflictVisibilityTests: XCTestCase {

    private static func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    /// Alle Einschraenkungs-Codes: die des Analyzers plus `distributionConflict` (Builder-Verteilung, von der Matrix gemeldet).
    private static let knownLimitationCodes: Set<String> = [
        "emptyPool", "poolLacksMuscle", "poolLacksPattern", "timeTooShortForMuscle", "timeTooShortForPattern",
        "baselineEmptiesDay", "baselineConflict", "equipmentUnknown", "templateLacksMuscle", "templateIndirectOnlyMuscle",
        "templateLacksPattern", "distributionConflict"
    ]

    func testEveryKnownLimitationCodeHasAUserSurface() {
        for code in Self.knownLimitationCodes.sorted() {
            XCTAssertNotNil(PlanQualityReport.Finding(code: code, detail: "").userSurface, "\(code): der Nutzer sieht diese Einschraenkung nirgends")
        }
        XCTAssertNil(PlanQualityReport.Finding(code: "irgendeinNeuerCode", detail: "").userSurface,
                     "ein unbekannter Code hat KEINE Oberflaeche - die Matrix wertet ihn als invisibleConflict (FAIL)")
    }

    func testAnalyzerCannotEmitALimitationCodeWithoutASurfaceDecision() throws {
        let analyzer = try Self.source("Sources/DeltiqCore/Programs/PlanQualityAnalyzer.swift")
        let regex = try NSRegularExpression(pattern: #"limitations\.append\(\s*\.init\(\s*code:\s*"([A-Za-z]+)""#)
        let found = Set(regex.matches(in: analyzer, range: NSRange(analyzer.startIndex..., in: analyzer)).compactMap { match -> String? in
            Range(match.range(at: 1), in: analyzer).map { String(analyzer[$0]) }
        })
        XCTAssertGreaterThanOrEqual(found.count, 8, "der Scan muss die Einschraenkungs-Codes finden: \(found.sorted())")
        XCTAssertTrue(found.isSubset(of: Self.knownLimitationCodes),
                      "neuer Einschraenkungs-Code ohne Oberflaechen-Entscheidung: \(found.subtracting(Self.knownLimitationCodes).sorted())")
    }

    func testCoverageNoticesCarryCauseAndSubjectAndAreDeduplicated() {
        let findings: [PlanQualityReport.Finding] = [
            .init(code: "poolLacksMuscle", detail: "back", subject: .muscle(.back)),
            .init(code: "timeTooShortForPattern", detail: "verticalPull", subject: .pattern(.verticalPull)),
            .init(code: "templateLacksMuscle", detail: "core", subject: .muscle(.core)),
            .init(code: "templateIndirectOnlyMuscle", detail: "glutes", subject: .muscle(.glutes)),
            .init(code: "poolLacksMuscle", detail: "back (nochmal)", subject: .muscle(.back)),
            .init(code: "baselineConflict", detail: "Tag: Uebung entfernt"),
            .init(code: "equipmentUnknown", detail: "Kabelzug")
        ]
        let notices = PlanCoverageNotice.notices(from: findings)
        XCTAssertEqual(notices.map(\.cause), [.catalog, .time, .template, .indirect])
        XCTAssertEqual(notices.map(\.subject), [.muscle(.back), .pattern(.verticalPull), .muscle(.core), .muscle(.glutes)])
        // Equipment-/Baseline-Konflikte haben eigene Banner in der Vorschau, sie sind keine Abdeckungs-Hinweise.
        XCTAssertEqual(Set(notices.map(\.id)).count, notices.count)
    }

    func testNoticesWithTheSameCauseShareOneLine() {
        let findings: [PlanQualityReport.Finding] = [
            .init(code: "poolLacksMuscle", detail: "back", subject: .muscle(.back)),
            .init(code: "timeTooShortForPattern", detail: "verticalPull", subject: .pattern(.verticalPull)),
            .init(code: "templateLacksMuscle", detail: "core", subject: .muscle(.core)),
            .init(code: "templateIndirectOnlyMuscle", detail: "glutes", subject: .muscle(.glutes)),
            .init(code: "poolLacksPattern", detail: "horizontalPull", subject: .pattern(.horizontalPull)),
        ]

        let lines = PlanCoverageNotice.lines(PlanCoverageNotice.notices(from: findings))

        // Verschiedene Ursachen bleiben getrennt, in der Reihenfolge ihres ersten Auftretens.
        XCTAssertEqual(lines.map(\.cause), [.catalog, .time, .template, .indirect])
        XCTAssertEqual(lines.map(\.subjects), [
            [.muscle(.back), .pattern(.horizontalPull)], [.pattern(.verticalPull)], [.muscle(.core)], [.muscle(.glutes)],
        ])
        XCTAssertEqual(Set(lines.map(\.id)).count, lines.count)
        XCTAssertEqual(PlanCoverageNotice.lines([]), [])
    }

    func testEveryRealCoverageLimitationBecomesANotice() {
        // Echte Plaene (Builder, kein Equipment, kurze Einheit): jeder Abdeckungs-Befund hat einen Gegenstand
        // UND taucht als Hinweis auf - sonst waere er fuer den Nutzer unsichtbar.
        var checked = 0
        for goal in TrainingGoal.allCases where goal != .endurance {
            for minutes in [15, 20, 45] {
                let selections = GoalDrivenPlanSelectionBuilder.makeSelections(
                    goal: goal, enduranceModality: nil, totalDaysPerWeek: 2, sessionDurationMinutes: minutes,
                    experience: .beginner, equipmentPreferences: [.bodyweight]
                )
                var profile = UserEquipmentProfile()
                profile.confirmRemainingAsUnavailable()
                let input = PlanGeneratorInput(
                    selections: selections, equipmentPreferences: [.bodyweight], usesFixedWeekdays: false,
                    trainingGoal: goal, baselineBands: .conservative, equipmentProfile: profile, experienceTrack: .starter
                )
                let result = PlanGenerator.generate(from: input)
                let limitations = PlanQualityAnalyzer.analyze(result, input: input).limitations
                let coverage = limitations.filter { $0.userSurface == .coverageNotice }
                let notices = PlanCoverageNotice.notices(for: result, input: input)
                for finding in coverage {
                    guard let subject = finding.subject else { return XCTFail("\(finding.code): Abdeckungs-Befund ohne Gegenstand") }
                    XCTAssertTrue(notices.contains { $0.subject == subject }, "\(finding.code)/\(subject): kein Hinweis fuer den Nutzer")
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 0, "ohne Equipment muss es Abdeckungs-Befunde geben, sonst prueft der Test nichts")
    }

    func testEveryCoverageSurfaceIsWiredIntoTheUI() throws {
        let builder = try Self.source("Sources/DeltiqUI/Workout/PlanBuilderView.swift")
        XCTAssertTrue(builder.contains("PlanCoverageNotice.notices(for: result, input: currentInput)"), "Builder-Ergebnis: Hinweise berechnen")
        XCTAssertTrue(builder.contains("PlanCoverageNoticeView(notices: notices)"), "Builder-Ergebnis: Hinweise anzeigen")
        XCTAssertTrue(builder.contains("planBuilder.result.distributionConflict"), "Verteilungskonflikt anzeigen")
        XCTAssertTrue(builder.contains("distributionConflict != nil"), "Verteilungskonflikt sperrt die Uebernahme")
        XCTAssertTrue(builder.contains("planBuilder.result.empty.title"), "Leer-Zustand anzeigen")

        let picker = try Self.source("Sources/DeltiqUI/Workout/ProgramTemplatePickerView.swift")
        let body = try NSRegularExpression(pattern: #"equipmentStatusBanner\s+baselineConflictBanner\s+coverageNoticeBanner"#)
        XCTAssertNotNil(body.firstMatch(in: picker, range: NSRange(picker.startIndex..., in: picker)),
                        "Vorlagen-Vorschau: Equipment-, Baseline- und Abdeckungs-Banner im Body")
        XCTAssertTrue(picker.contains("PlanCoverageNoticeView(notices: notices)"), "Vorlagen-Vorschau: Hinweise anzeigen")
        XCTAssertTrue(picker.contains("forResolved: resolvedSelection"), "Vorlagen-Vorschau: gleiche Auswahl wie Speichern")

        let onboarding = try Self.source("Sources/DeltiqUI/OnboardingView.swift")
        let cardStart = try XCTUnwrap(onboarding.range(of: "private func recommendedPlanCard(")?.lowerBound)
        XCTAssertTrue(onboarding[cardStart...].prefix(3_500).contains("coverageHint(for: template)"),
                      "Onboarding: die Top-Empfehlung zeigt den Hinweis selbst (\"Fertig\" uebernimmt sie ohne Vorschau)")
        XCTAssertTrue(onboarding.contains("onboarding.plan.coverageNotice.hint"))
        // Das Ziel entscheidet, welche Muskeln DIREKT trainiert sein muessen - beide Aufrufer muessen es durchreichen.
        let hintStart = try XCTUnwrap(onboarding.range(of: "private func coverageHint(for template: ProgramTemplate)")?.lowerBound)
        let hintBody = String(onboarding[hintStart...].prefix(1_800))
        XCTAssertNotNil(try NSRegularExpression(pattern: #"PlanQualityAnalyzer\.analyze\([^)]*goal: trainingGoal"#)
            .firstMatch(in: hintBody, range: NSRange(hintBody.startIndex..., in: hintBody)), "Onboarding: der Hinweis kennt das Trainingsziel des Nutzers")
        XCTAssertNotNil(try NSRegularExpression(pattern: #"forResolved: resolvedSelection[^)]*goal: goal"#)
            .firstMatch(in: picker, range: NSRange(picker.startIndex..., in: picker)), "Vorlagen-Vorschau: der Hinweis kennt das Trainingsziel")

        // Jede Ursache hat in der Hinweis-Karte einen Fall UND einen Schluessel (ein neuer Fall ohne Text waere unsichtbar).
        let noticeView = try Self.source("Sources/DeltiqUI/Workout/PlanCoverageNoticeView.swift")
        XCTAssertTrue(noticeView.contains("ForEach(PlanCoverageNotice.lines(notices))"), "je Ursache eine Zeile")
        for cause in PlanCoverageNotice.Cause.allCases {
            XCTAssertTrue(noticeView.contains("case .\(cause.rawValue):"), "\(cause): kein Fall in PlanCoverageNoticeView")
            XCTAssertTrue(noticeView.contains("\"plan.coverageNotice.\(cause.rawValue)\""), "\(cause): Schluessel fehlt als Literal (Dead-Catalog-Audit)")
        }
    }

    func testNoticeStringsExistInEveryLanguage() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI/Resources/Localizable.xcstrings"))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: Any])
        let keys = ["plan.coverageNotice.title", "plan.coverageNotice.catalog", "plan.coverageNotice.time",
                    "plan.coverageNotice.template", "plan.coverageNotice.indirect", "onboarding.plan.coverageNotice.hint",
                    "plan.coverageNotice.catalogFlagged"]
            + PlanMovementPattern.fundamentals.map { "plan.pattern." + $0.rawValue }
        for key in keys {
            let entry = try XCTUnwrap(strings[key] as? [String: Any], "\(key) fehlt im String-Katalog")
            let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any], "\(key): keine Uebersetzungen")
            for language in ["de", "en", "tr"] {
                let unit = (localizations[language] as? [String: Any])?["stringUnit"] as? [String: Any]
                XCTAssertFalse((unit?["value"] as? String ?? "").isEmpty, "\(key): \(language) fehlt")
            }
        }
        for key in PlanCoverageNotice.Cause.allCases.map({ "plan.coverageNotice." + $0.rawValue }) {
            let localizations = (strings[key] as? [String: Any])?["localizations"] as? [String: Any]
            for language in ["de", "en", "tr"] {
                let value = ((localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
                XCTAssertTrue(value?.contains("%@") ?? false, "\(key), \(language): Platzhalter fuer die Gegenstaende fehlt")
            }
        }
    }

    // MARK: - Zeitbudget der Vorlagen

    func testSessionEstimateFollowsTheBuilderFormulaForStrengthAndTheDurationForCardio() {
        let strength = DaySpec(name: "Kraft", type: .fullBody, sequenceIndex: 1, exercises: [
            ExerciseSpec(name: "Kniebeugen", sets: 3, repsMin: 8, repsMax: 12, restSeconds: 90),
            ExerciseSpec(name: "Bench Press", sets: 4, repsMin: 5, repsMax: 8, restSeconds: 120),
            ExerciseSpec(name: "Easy Run", sets: 1, repsMin: 1, repsMax: 1, restSeconds: 0, targetRir: 0, isCardio: true, targetDurationMinutes: 5, role: .warmup)
        ])
        // 3 * (90 + 30) + 20 = 380 s, 4 * (120 + 30) + 20 = 620 s, Cardio-Aufwaermen 5 min = 300 s.
        XCTAssertEqual(PlanTimeEstimate.seconds(of: strength), 380 + 620 + 300)

        let emom = DaySpec(name: "EMOM", type: .fullBody, sequenceIndex: 2, exercises: [
            ExerciseSpec(name: "Kettlebell Swing", sets: 10, repsMin: 2, repsMax: 2)
        ], timeFormat: .emom, timeCapMinutes: 10)
        XCTAssertEqual(PlanTimeEstimate.seconds(of: emom), 600)
    }

    func testMatchmakerOffersNoTemplateThatExceedsAStatedSessionDuration() {
        for goal in TrainingGoal.allCases {
            for days in 1...7 {
                let base = QuizAnswers(goal: goal, experience: .intermediate, preferredDays: days, environment: .gym)
                let unlimited = PlanMatchmaker.rankPlans(for: base, templates: ProgramTemplates.all)
                for minutes in [15, 20, 30, 45, 60, 90] {
                    let stated = QuizAnswers(goal: goal, experience: .intermediate, preferredDays: days, environment: .gym, sessionMinutes: minutes)
                    let offered = PlanMatchmaker.rankPlans(for: stated, templates: ProgramTemplates.all)
                    XCTAssertTrue(Set(offered.map(\.id)).isSubset(of: Set(unlimited.map(\.id))), "eine Dauer-Vorgabe darf nichts hinzufuegen")
                    for template in offered {
                        for day in template.days {
                            let seconds = PlanTimeEstimate.seconds(of: day)
                            XCTAssertNotNil(seconds, "\(template.id)/\(day.name): nicht schaetzbare Tage duerfen bei einer Dauer-Vorgabe nie angeboten werden")
                            XCTAssertLessThanOrEqual(
                                seconds ?? .max, minutes * 60,
                                "\(template.id)/\(day.name) dauert laenger als die vorgegebenen \(minutes) Min."
                            )
                        }
                    }
                }
            }
        }
    }

    func testAnalyzerFlagsAnOfferedTemplateDayThatExceedsTheStatedDuration() {
        let days = [DaySpec(name: "Lang", type: .fullBody, sequenceIndex: 1, exercises: [
            ExerciseSpec(name: "Kniebeugen", sets: 5, repsMin: 5, repsMax: 5, restSeconds: 180),
            ExerciseSpec(name: "Bench Press", sets: 5, repsMin: 5, repsMax: 5, restSeconds: 180)
        ])]
        let selection = ResolvedPlanSelection(
            templateID: "synthetic", variantProfile: nil, days: days, equipmentStatus: .available,
            appliedAdaptation: nil, consideredButUnresolvedAdaptations: [], ruleSetVersion: "test", equipmentSnapshot: .gymFull
        )
        func codes(_ budget: Int?) -> Set<String> {
            Set(PlanQualityAnalyzer.analyze(
                resolved: selection, requestedDays: 1, profile: .gymFull, bands: .conservative, sessionBudgetMinutes: budget
            ).issues.map(\.code))
        }
        XCTAssertFalse(codes(nil).contains("overBudget"), "ohne Vorgabe gibt es kein Budget zu verletzen")
        XCTAssertFalse(codes(60).contains("overBudget"), "2 x 5 x (180 + 30) + 40 s = 36 Min. passen in 60 Min.")
        XCTAssertTrue(codes(20).contains("overBudget"))
    }
}
