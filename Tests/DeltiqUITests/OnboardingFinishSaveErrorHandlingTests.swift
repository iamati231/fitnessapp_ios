import XCTest

/// Audit-Fund (fokussierter Onboarding-Audit, Fund 1): `finishOnboarding()`
/// speicherte Profil + initiale Messung bisher NUR innerhalb der beiden
/// optionalen Plan-Zweige - ohne explizite Plan-Auswahl, ohne Custom-Plan
/// UND einer leeren Empfehlungsliste lief die Funktion durch, ohne je zu
/// speichern. Quelltext-Pruefung, weil `save()` keinen Test-Seam fuer einen
/// echten Fehlschlag hat.
final class OnboardingFinishSaveErrorHandlingTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/OnboardingView.swift"),
                encoding: .utf8
            )
        }
    }

    private static func stripLineComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")
    }

    /// The profile/measurement save must happen unconditionally, right
    /// after the measurement insert, independent of which (if any) plan
    /// branch runs afterward.
    func testProfileAndMeasurementSaveUnconditionallyBeforeThePlanBranches() throws {
        let cleaned = Self.stripLineComments(try source)
        guard let insertRange = cleaned.range(of: "modelContext.insert(measurement)") else {
            return XCTFail("modelContext.insert(measurement) not found")
        }
        guard let planBranchRange = cleaned.range(of: "Self.templateToAdopt(", range: insertRange.upperBound..<cleaned.endIndex) else {
            return XCTFail("the plan-adopt branch not found after the measurement insert")
        }
        let between = cleaned[insertRange.upperBound..<planBranchRange.lowerBound]

        guard let tryRange = between.range(of: "try modelContext.save()") else {
            return XCTFail("a save must happen between the measurement insert and the plan branches, unconditionally")
        }
        guard let catchRange = between.range(of: "} catch {", range: tryRange.upperBound..<between.endIndex) else {
            return XCTFail("catch block not found")
        }
        XCTAssertTrue(catchRange.lowerBound > tryRange.upperBound)
    }

    private static func profileSaveCatchBody(_ cleaned: String) throws -> String {
        let saveRange = try XCTUnwrap(cleaned.range(of: "try modelContext.save()"))
        let catchRange = try XCTUnwrap(cleaned.range(of: "} catch {", range: saveRange.upperBound..<cleaned.endIndex))
        let closingRange = try XCTUnwrap(cleaned.range(of: "\n        }", range: catchRange.upperBound..<cleaned.endIndex))
        return String(cleaned[catchRange.upperBound..<closingRange.lowerBound])
    }

    /// Review OB-08: nach einem gescheiterten Speichern bleibt nichts im Kontext, sonst legt der naechste Tipp
    /// Profil und Messung doppelt an. Und es geht nicht weiter: kein Plan, keine Erinnerungen, keine Abfrage.
    func testFailedProfileSaveRemovesBothRowsAndStops() throws {
        let catchBody = try Self.profileSaveCatchBody(Self.stripLineComments(try source))
        for line in ["modelContext.delete(measurement)", "modelContext.delete(profile)", "return"] {
            XCTAssertTrue(catchBody.contains(line), "\(line) fehlt im catch-Block")
        }
    }

    /// Audit-Fix B7: der Knopf geht wieder auf und der Schritt meldet den Fehler. Die Dashboard-Meldung "Plan nicht
    /// erstellt" gehoert nicht hierher: sie ueberlebte den zweiten, gelungenen Versuch (OB-08).
    func testFailedProfileSaveIsReportedInOnboardingAndAllowsARetry() throws {
        let cleaned = Self.stripLineComments(try source)
        let catchBody = try Self.profileSaveCatchBody(cleaned)
        XCTAssertTrue(catchBody.contains("isFinishingOnboarding = false"))
        XCTAssertTrue(catchBody.contains("profileSaveFailed = true"))
        XCTAssertFalse(catchBody.contains("OnboardingPlanCreationNotice"))
        XCTAssertTrue(cleaned.contains("if profileSaveFailed {"), "die Meldung fehlt im Onboarding")
    }
}
