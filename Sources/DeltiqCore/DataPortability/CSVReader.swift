// Counterpart to `CSVWriter`. Takes a UTF-8 string (already decoded from
// the unpacked archive entry) and yields a header row plus typed rows.
// Each row is a `[String: String]` keyed by the header — this way the
// import service can pick fields by name and tolerate column reordering
// or new additive columns added in a future formatVersion.
//
// **Spec we accept** (slightly more lenient than RFC 4180):
//   - Field delimiter: `,`
//   - Record delimiter: `\r\n` OR `\n` (older Excel exports use CRLF,
//     macOS Numbers / Python pandas often write LF)
//   - Fields may be wrapped in double quotes; inside quotes a `""` pair
//     decodes to a single `"`
//   - Trailing empty line is tolerated and skipped
//   - First record is the header
//   - UTF-8 only (we ship UTF-8 from the exporter, so foreign-locale
//     re-encodings will surface as parse errors → captured as row errors)

import Foundation

/// A parsed CSV row: the original line index (1-based, *excluding* the
/// header) plus the field map. The line index lets the caller include
/// `row N` in error messages without having to remember to count
/// themselves.
public struct CSVRow: Sendable {
    public let lineNumber: Int
    public let fields: [String: String]

    public init(lineNumber: Int, fields: [String: String]) {
        self.lineNumber = lineNumber
        self.fields = fields
    }

    /// Convenience getter — empty string for missing keys, so the caller
    /// can write `row["weight_kg"]` without optional-chaining everywhere.
    /// The downside (typo'd column name → silent empty) is acceptable
    /// because the headers come from a fixed schema we control.
    public subscript(_ key: String) -> String {
        Self.unshieldFormula(fields[key] ?? "")
    }

    /// Inverse of `CSVWriter.needsFormulaShield`/`escape`: that shield
    /// prepends `'` on export so Excel/Numbers show `=1+1` as text instead
    /// of evaluating it, but nothing ever stripped it back off on import -
    /// a user's custom name/note starting with `=`, `+`, `-` or `@`
    /// permanently gained a leading apostrophe after a single export/
    /// import round trip. Only strips when the NEXT character is one of
    /// those trigger characters (the exact condition the writer used to
    /// decide to shield), so a field that genuinely starts with a literal
    /// apostrophe is left untouched.
    private static func unshieldFormula(_ field: String) -> String {
        guard field.first == "'" else { return field }
        let rest = field.dropFirst()
        guard let second = rest.first, "=+-@".contains(second) else { return field }
        return String(rest)
    }
}

/// Stateless reader. Initialize with the raw CSV text, then call
/// `rows()` to get the parsed rows lazily. Header is parsed eagerly so
/// the caller can sanity-check the schema before iterating.
public struct CSVReader {

    public let headers: [String]
    private let body: [(fields: [String], lineCount: Int)]
    private let firstDataLine: Int

    /// Throws `CSVReadError.empty` when the input has no data.
    public init(_ text: String) throws {
        let records = Self.parse(text)
        guard let first = records.first else {
            throw CSVReadError.empty
        }
        self.headers = first.fields
        self.body = Array(records.dropFirst())
        // Header row is line 1; first data row starts right after however
        // many physical lines the header itself consumed (normally 1).
        self.firstDataLine = 1 + first.lineCount
    }

    /// All non-header rows, in source order. Each row is keyed by the
    /// header. Rows with fewer fields than the header get padded with
    /// empty strings; surplus fields are truncated (mirrors the exporter
    /// behaviour for symmetry).
    public func rows() -> [CSVRow] {
        let count = headers.count
        var currentLine = firstDataLine
        return body.map { entry in
            var fields = entry.fields
            if fields.count < count {
                fields.append(contentsOf: Array(repeating: "", count: count - fields.count))
            } else if fields.count > count {
                fields = Array(fields.prefix(count))
            }
            var map: [String: String] = [:]
            for (h, v) in zip(headers, fields) {
                map[h] = v
            }
            let lineNumber = currentLine
            currentLine += entry.lineCount
            return CSVRow(lineNumber: lineNumber, fields: map)
        }
    }

    // MARK: - Parser

    /// Splits the text into records (each record is an array of fields).
    /// Hand-rolled state machine — Foundation has no built-in CSV parser
    /// and pulling in another dep just for this is overkill.
    ///
    /// **WICHTIG — Unicode-Scalar-Iteration statt Character-Iteration:**
    /// Swift behandelt `\r\n` als EINEN Grapheme-Cluster (ein `Character`,
    /// nicht zwei). Wenn man `for c in text { ... }` iteriert, kommt
    /// `\r\n` als ein einziges Element raus, das weder `"\r"` noch `"\n"`
    /// matched — beide Switch-Cases fielen ins `default`, der `\r\n`-Block
    /// wurde dem Feld-Content angehängt, Record-Trennung wurde nie erkannt.
    /// Resultat: das gesamte File wurde als EIN langer Header geparst,
    /// `rows = 0` für jede CSV — Bug aus DEL-186 Diagnose lokalisiert.
    ///
    /// Unicode-Scalar-Iteration (`text.unicodeScalars`) liefert jeden
    /// Code-Point einzeln (CR = U+000D, LF = U+000A bleiben getrennt),
    /// genau wie das CSV-Spec es vorsieht.
    static func parse(_ text: String) -> [(fields: [String], lineCount: Int)] {
        var records: [(fields: [String], lineCount: Int)] = []
        var currentRecord: [String] = []
        var currentField = ""
        var inQuotes = false
        // Physical lines the record-in-progress has spanned so far. A quoted
        // field may legally contain a real newline (RFC 4180) — each one
        // bumps this so the NEXT record's line number doesn't undercount.
        var linesInCurrentRecord = 1

        // Scalars in ein Array, damit wir Lookahead via Index machen können.
        let scalars = Array(text.unicodeScalars)
        var i = 0

        // Wieder-verwendbare Scalar-Konstanten (vermeidet wiederholte
        // Unicode.Scalar-Initialization in der Hot-Loop).
        let cr: Unicode.Scalar = "\r"
        let lf: Unicode.Scalar = "\n"
        let quote: Unicode.Scalar = "\""
        let comma: Unicode.Scalar = ","

        while i < scalars.count {
            let s = scalars[i]
            if inQuotes {
                if s == quote {
                    if i + 1 < scalars.count && scalars[i + 1] == quote {
                        currentField.unicodeScalars.append(quote)
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                        i += 1
                        continue
                    }
                } else {
                    // Count an embedded newline as ONE line break even for a
                    // \r\n pair (both scalars are still appended below, so the
                    // field's original bytes are untouched).
                    if s == lf {
                        linesInCurrentRecord += 1
                    } else if s == cr, !(i + 1 < scalars.count && scalars[i + 1] == lf) {
                        linesInCurrentRecord += 1
                    }
                    currentField.unicodeScalars.append(s)
                    i += 1
                    continue
                }
            }
            // Not in quotes
            switch s {
            case quote:
                // Nur am Feldanfang (davor hoechstens Leerraum oder das BOM) beginnt
                // ein Zitat. Mitten im Feld, etwa 20" in einer von Hand bearbeiteten
                // Datei, zog es sonst alle folgenden Zeilen mit sich.
                if currentField.unicodeScalars.allSatisfy({ $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }) {
                    inQuotes = true
                } else {
                    currentField.unicodeScalars.append(quote)
                }
            case comma:
                currentRecord.append(currentField)
                currentField = ""
            case cr:
                // CR allein ODER CR+LF — eat optional LF
                if i + 1 < scalars.count && scalars[i + 1] == lf {
                    i += 1
                }
                currentRecord.append(currentField)
                currentField = ""
                records.append((currentRecord, linesInCurrentRecord))
                currentRecord = []
                linesInCurrentRecord = 1
            case lf:
                currentRecord.append(currentField)
                currentField = ""
                records.append((currentRecord, linesInCurrentRecord))
                currentRecord = []
                linesInCurrentRecord = 1
            default:
                currentField.unicodeScalars.append(s)
            }
            i += 1
        }
        // Tail: dangling field/record without trailing newline
        if !currentField.isEmpty || !currentRecord.isEmpty {
            currentRecord.append(currentField)
            records.append((currentRecord, linesInCurrentRecord))
        }
        // Drop trailing empty records (a stray blank line at EOF is common)
        while let last = records.last, last.fields.count == 1 && last.fields[0].isEmpty {
            records.removeLast()
        }
        return records
    }
}

// MARK: - Errors

public enum CSVReadError: Error, LocalizedError {
    case empty

    public var errorDescription: String? {
        switch self {
        case .empty: return "CSV file is empty."
        }
    }
}

// MARK: - Typed accessors

extension CSVRow {

    /// Optional ISO-8601 parser. Accepts both with-fractional-seconds
    /// (exporter default) and without — older exports / handwritten
    /// CSVs may drop the fractional part. UTC is assumed when no offset
    /// is present.
    public func date(_ key: String) -> Date? {
        let raw = self[key]
        guard !raw.isEmpty else { return nil }
        return CSVRow.iso8601WithFraction.date(from: raw)
            ?? CSVRow.iso8601NoFraction.date(from: raw)
    }

    /// Groesser wird kein Wert, den die App schreibt. Alles darueber, `inf` und
    /// `nan` stammen aus einer bearbeiteten Datei und braechen spaeter bei
    /// `Int(...)` oder beim Rechnen ab.
    private static let largestPlausibleNumber = 1_000_000_000

    /// Locale-independent `Double` parser. Empty → nil. We DO NOT accept
    /// `","` as decimal separator — the exporter only ever emits `.` and
    /// accepting `,` here would collide with the field delimiter on
    /// malformed inputs.
    public func double(_ key: String) -> Double? {
        let raw = self[key]
        guard !raw.isEmpty, let value = Double(raw),
              abs(value) <= Double(CSVRow.largestPlausibleNumber) else { return nil }
        return value
    }

    /// `Int` parser. Empty → nil.
    public func int(_ key: String) -> Int? {
        guard let value = Int(self[key]),
              value.magnitude <= UInt(CSVRow.largestPlausibleNumber) else { return nil }
        return value
    }

    /// Boolean parser. `true` / `1` → true, `false` / `0` / empty → false.
    /// Anything else returns nil so the caller can flag the row.
    public func bool(_ key: String) -> Bool? {
        switch self[key].lowercased() {
        case "true", "1":   return true
        case "false", "0", "": return false
        default:            return nil
        }
    }

    /// Convenience: trims whitespace, returns nil if empty after trim.
    public func optionalString(_ key: String) -> String? {
        let trimmed = self[key].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static let iso8601WithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()

    private static let iso8601NoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()
}
