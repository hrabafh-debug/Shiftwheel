import Foundation

/// CSV ↔ TSV without a spreadsheet app. Quoting follows RFC 4180; a CSV with semicolons (what Czech Excel writes)
/// is detected automatically.
enum SeparatedValues {
    /// Rows of fields.
    static func parse(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character? = iterator.next()
        var started = false

        while let character = pending {
            pending = iterator.next()
            started = true
            if inQuotes {
                if character == "\"" {
                    if pending == "\"" {
                        field.append("\"")
                        pending = iterator.next()
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else if character == "\"" && field.isEmpty {
                inQuotes = true
            } else if character == delimiter {
                row.append(field)
                field = ""
            } else if character == "\n" || character == "\r\n" || character == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                started = false
            } else {
                field.append(character)
            }
        }
        if started || !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    /// Picks `;`, tab or `,` for a CSV – whichever is most common in the first line outside quotes.
    static func detectDelimiter(_ text: String) -> Character {
        var counts: [Character: Int] = [",": 0, ";": 0, "\t": 0]
        var inQuotes = false
        for character in text {
            if character == "\"" { inQuotes.toggle() }
            if !inQuotes {
                if character == "\n" || character == "\r\n" || character == "\r" { break }
                if counts[character] != nil { counts[character, default: 0] += 1 }
            }
        }
        let best = counts.max { $0.value < $1.value }
        return (best?.value ?? 0) > 0 ? (best?.key ?? ",") : ","
    }

    static func serialize(_ rows: [[String]], delimiter: Character) -> String {
        rows.map { row in
            row.map { field in
                let needsQuotes = field.contains(delimiter) || field.contains("\"") || field.contains("\n") || field.contains("\r")
                return needsQuotes ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
            }.joined(separator: String(delimiter))
        }.joined(separator: "\n") + (rows.isEmpty ? "" : "\n")
    }

    /// `from` is detected for CSV (comma / semicolon / tab) and fixed for TSV.
    static func convert(_ text: String, to target: DocumentTarget, from source: DocumentFormat) -> String {
        var content = text
        if content.hasPrefix("\u{FEFF}") { content.removeFirst() }
        let inputDelimiter: Character = source == .tsv ? "\t" : detectDelimiter(content)
        let outputDelimiter: Character = target == .tsv ? "\t" : ","
        return serialize(parse(content, delimiter: inputDelimiter), delimiter: outputDelimiter)
    }
}
