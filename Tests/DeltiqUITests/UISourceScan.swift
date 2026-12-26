import Foundation
import XCTest

/// Gemeinsamer Helfer der Source-Introspection-Tests (im Repo gibt es kein SwiftUI-Render-Harness, siehe
/// `PlanBuilderResultDayRowTemplateAlignmentTests`): liest eine Quelldatei aus `Sources/DeltiqUI` und
/// schneidet den Rumpf einer Funktion per Klammer-Zaehlung aus.
enum UISourceScan {
    static func contents(of relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent() // Testdatei
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent("Sources/DeltiqUI")
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Wie `contents`, aber ohne `//`-Kommentare und mit `\n` als Zeilenende: fuer Tests, die
    /// Code suchen und nicht ueber Woerter in Kommentaren stolpern duerfen.
    static func code(of relativePath: String, file: StaticString = #filePath) throws -> String {
        try contents(of: relativePath, file: file)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { line in line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line }
            .joined(separator: "\n")
    }

    /// Rumpf der ersten Funktion, deren Signatur mit `marker` beginnt (`marker` darf vor der oeffnenden
    /// Klammer enden, wenn die Parameterliste ueber mehrere Zeilen laeuft). `nil`, wenn nicht gefunden.
    static func functionBody(startingAt marker: String, in source: String) -> String? {
        guard let markerRange = source.range(of: marker) else { return nil }
        let openBrace: String.Index
        if marker.hasSuffix("{") {
            openBrace = source.index(before: markerRange.upperBound)
        } else if let found = source[markerRange.upperBound...].firstIndex(of: "{") {
            openBrace = found
        } else {
            return nil
        }
        let bodyStart = source.index(after: openBrace)
        var depth = 1
        var index = bodyStart
        while index < source.endIndex {
            if source[index] == "{" {
                depth += 1
            } else if source[index] == "}" {
                depth -= 1
                if depth == 0 { return String(source[bodyStart..<index]) }
            }
            index = source.index(after: index)
        }
        return nil
    }
}
