import XCTest

/// Audit-Fund (ponytail-audit, 2026-12-01): der Vorlauf->Start-Uebergang
/// (`session.startTime` setzen, format-eigenen "jetzt gestartet"-Marker setzen,
/// sichtbar speichern, Vorlauf-Ton, Hintergrund-Start) war in allen fuenf
/// Timer-Screens (AMRAP/EMOM/ForTime in `TimedWorkoutPlayerView.swift`,
/// `CircuitWorkoutPlayerView.swift`, `EnduranceIntervalPlayerView.swift`) fast
/// identisch kopiert - der Kaltstart-Save-Fix darin musste dadurch 5x
/// unabhaengig nachgezogen werden. Jetzt delegieren alle fuenf an die geteilte
/// `finishTimedWorkoutPreroll` (siehe deren Doc-Kommentar). Kein ViewInspector/
/// XCUITest-Harness vorhanden - folgt dem etablierten Source-Inspection-Muster
/// (siehe `TimedWorkoutPlayerSaveErrorHandlingTests`).
final class TimedWorkoutPrerollSaveDedupTests: XCTestCase {
    private var sourcesRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/DeltiqUI")
    }

    private func source(_ file: String) throws -> String {
        try String(contentsOf: sourcesRoot.appendingPathComponent("Workout/\(file)"), encoding: .utf8)
    }

    private func stripLineComments(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> Substring in
                guard let commentRange = line.range(of: "//") else { return line }
                return line[line.startIndex..<commentRange.lowerBound]
            }
            .joined(separator: "\n")
    }

    /// Die geteilte Funktion selbst muss weiterhin genau EINEN sichtbaren
    /// Save-Versuch mit Fehler-Toast in der Kaltstart-sicheren Reihenfolge
    /// enthalten: `startTime` setzen -> Marker setzen -> speichern (Fehler
    /// sichtbar statt verschluckt) -> Ton -> format-eigene Folgeaktion.
    func testSharedHelperHasColdStartSafeSaveSequenceInOrder() throws {
        let cleaned = stripLineComments(try source("TimedWorkoutPlayerView.swift"))
        guard let funcStart = cleaned.range(of: "func finishTimedWorkoutPreroll(") else {
            return XCTFail("finishTimedWorkoutPreroll not found")
        }
        let body = cleaned[funcStart.upperBound...]
        let markers = [
            "session.startTime = Date()",
            "markStarted()",
            "try modelContext.save()",
            "} catch {",
            "showTimedWorkoutSaveErrorToast(saveErrorMessage)",
            "playPrerollTone(remaining: 0, enabled: timerSoundEnabled)",
            "afterSave()",
        ]
        var searchStart = body.startIndex
        for marker in markers {
            guard let found = body.range(of: marker, range: searchStart..<body.endIndex) else {
                return XCTFail("finishTimedWorkoutPreroll must contain '\(marker)' after the preceding step")
            }
            searchStart = found.upperBound
        }
    }

    /// Genau EINE Definition + fuenf Call-Sites (AMRAP/EMOM/ForTime/Circuit/
    /// Endurance) - eine kuenftige sechste Faelligkeit hat damit nur noch
    /// eine Stelle zum Fixen.
    func testExactlyOneDefinitionAndFiveCallSites() throws {
        var occurrences = 0
        for file in ["TimedWorkoutPlayerView.swift", "CircuitWorkoutPlayerView.swift", "EnduranceIntervalPlayerView.swift"] {
            occurrences += try source(file).components(separatedBy: "finishTimedWorkoutPreroll(").count - 1
        }
        XCTAssertEqual(occurrences, 6, "1 definition + 5 call sites (AMRAP/EMOM/ForTime/Circuit/Endurance)")
    }

    /// Keiner der fuenf `finishPreroll()`-Call-Sites darf den Save wieder
    /// inline duplizieren statt ihn an die geteilte Funktion zu delegieren.
    func testNoCallSiteDuplicatesTheSaveInline() throws {
        try assertFinishPrerollDelegates(structName: "AMRAPPlayerView", nextStructName: "EMOMPlayerView", file: "TimedWorkoutPlayerView.swift")
        try assertFinishPrerollDelegates(structName: "EMOMPlayerView", nextStructName: "ForTimePlayerView", file: "TimedWorkoutPlayerView.swift")
        try assertFinishPrerollDelegates(structName: "ForTimePlayerView", nextStructName: nil, file: "TimedWorkoutPlayerView.swift")

        let circuitBody = stripLineComments(try source("CircuitWorkoutPlayerView.swift"))
        try assertFinishPrerollDelegates(in: circuitBody, label: "CircuitPlayerView")

        let enduranceBody = stripLineComments(try source("EnduranceIntervalPlayerView.swift"))
        try assertFinishPrerollDelegates(in: enduranceBody, label: "EnduranceIntervalPlayerView")
    }

    private func assertFinishPrerollDelegates(structName: String, nextStructName: String?, file: String) throws {
        let cleaned = stripLineComments(try source(file))
        guard let structStart = cleaned.range(of: "private struct \(structName)") else {
            return XCTFail("\(structName) not found")
        }
        let structEnd = nextStructName.flatMap {
            cleaned.range(of: "private struct \($0)", range: structStart.upperBound..<cleaned.endIndex)?.lowerBound
        } ?? cleaned.endIndex
        try assertFinishPrerollDelegates(in: String(cleaned[structStart.upperBound..<structEnd]), label: structName)
    }

    private func assertFinishPrerollDelegates(in cleanedScope: String, label: String) throws {
        guard let funcStart = cleanedScope.range(of: "private func finishPreroll() {") else {
            return XCTFail("\(label).finishPreroll() not found")
        }
        guard let funcEnd = cleanedScope.range(of: "\n    }", range: funcStart.upperBound..<cleanedScope.endIndex) else {
            return XCTFail("\(label).finishPreroll() body end not found")
        }
        let body = cleanedScope[funcStart.upperBound..<funcEnd.lowerBound]
        XCTAssertTrue(body.contains("finishTimedWorkoutPreroll("),
                      "\(label).finishPreroll() must delegate to the shared finishTimedWorkoutPreroll")
        XCTAssertFalse(body.contains("try modelContext.save()"),
                       "\(label).finishPreroll() must not duplicate the save inline anymore")
        XCTAssertFalse(body.contains("showTimedWorkoutSaveErrorToast($saveErrorMessage)"),
                       "\(label).finishPreroll() must not duplicate the error toast inline anymore")
    }
}
