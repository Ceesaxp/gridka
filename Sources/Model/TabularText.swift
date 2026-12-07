import Foundation

/// Formats rows as tab-separated text for the pasteboard, in the dialect that
/// spreadsheets (Google Sheets, Excel, Numbers) read back as a rectangular range.
enum TabularText {

    /// Text for one cell. NULL becomes an empty cell: the literal "NULL" that
    /// DuckDBValue.description yields would paste as a string into every empty cell.
    static func text(for value: DuckDBValue) -> String {
        if case .null = value { return "" }
        return value.description
    }

    /// Quotes a field only when a spreadsheet would otherwise misread it: an embedded
    /// tab or line break would split the cell, and a leading quote would be taken as
    /// the start of a quoted field. Other fields stay bare so that a paste into a
    /// plain-text editor is not littered with quotes.
    static func field(_ text: String) -> String {
        let needsQuoting = text.hasPrefix("\"") || text.unicodeScalars.contains {
            $0 == "\t" || $0 == "\n" || $0 == "\r"
        }
        guard needsQuoting else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func line(_ fields: [String]) -> String {
        return fields.map(field).joined(separator: "\t")
    }
}
