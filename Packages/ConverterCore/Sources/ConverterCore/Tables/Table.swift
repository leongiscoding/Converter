import Foundation

/// Rows of fields, as in a CSV or TSV file.
///
/// CSV follows RFC 4180: fields are separated by commas, and a field holding a comma, a quote or
/// a line break is put in quotes, with each quote inside doubled ("say ""hi"""). TSV separates
/// fields with tabs. A tab or line break can't appear in a plain TSV field, so such fields are
/// quoted the same way, as Excel and Numbers do.
struct Table: Equatable {
    var rows: [[String]]

    enum Kind {
        case csv, tsv

        var separator: Character { self == .csv ? "," : "\t" }
    }

    // MARK: - Reading

    /// Reads `text`. CSV files that use semicolons, as Excel does in countries where the comma is
    /// the decimal mark, are recognised by their first line.
    static func read(_ text: String, as kind: Kind) -> Table {
        var separator = kind.separator
        if kind == .csv {
            // `isNewline`, because Swift counts a Windows line ending ("\r\n") as one character.
            let firstLine = text.prefix { !$0.isNewline }
            if !firstLine.contains(","), firstLine.contains(";") {
                separator = ";"
            }
        }

        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var characters = text.makeIterator()
        var pending = characters.next()
        // A field only counts as quoted if the quote is its very first character.
        var atFieldStart = true

        while let character = pending {
            pending = characters.next()
            if quoted {
                if character == "\"" {
                    if pending == "\"" {
                        field.append("\"")
                        pending = characters.next()
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
                continue
            }
            switch character {
            case "\"" where atFieldStart:
                quoted = true
                atFieldStart = false
            case separator:
                row.append(field)
                field = ""
                atFieldStart = true
            case "\n", "\r", "\r\n":
                // Swift treats "\r\n" as one character.
                row.append(field)
                rows.append(row)
                row = []
                field = ""
                atFieldStart = true
            default:
                field.append(character)
                atFieldStart = false
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return Table(rows: rows)
    }

    // MARK: - Writing

    /// The table as text, rows ending in CR LF as RFC 4180 asks.
    func text(as kind: Kind) -> String {
        rows.map { row in
            row.map { Self.quotedIfNeeded($0, kind: kind) }.joined(separator: String(kind.separator))
        }.map { $0 + "\r\n" }.joined()
    }

    private static func quotedIfNeeded(_ field: String, kind: Kind) -> String {
        let special: Set<Character> = [kind.separator, "\"", "\n", "\r", "\r\n"]
        guard field.contains(where: special.contains) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
