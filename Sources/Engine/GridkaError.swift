import Foundation

enum GridkaError: LocalizedError {
    case databaseInitFailed
    case connectionFailed
    case queryFailed(String)
    case fileNotFound(String)
    case loadFailed(String)
    case invalidExpression(String)
    /// The FileSession was shut down (tab/window closed) while an async operation
    /// was in flight. This is a normal cancellation, not a user-visible error. (US-004)
    case sessionShutDown
    /// Copy Selection builds its text in memory, so it refuses selections above a row limit.
    case selectionTooLarge(selected: Int, limit: Int)
    /// Copy Selection also refuses a selection whose text grows past a byte budget.
    case selectionTextTooLarge(limitBytes: Int)

    var errorDescription: String? {
        switch self {
        case .databaseInitFailed:
            return "Failed to initialize DuckDB database"
        case .connectionFailed:
            return "Failed to create DuckDB connection"
        case .queryFailed(let message):
            return "Query failed: \(message)"
        case .fileNotFound(let path):
            return "File not found: \(path)"
        case .loadFailed(let message):
            return "Failed to load file: \(message)"
        case .invalidExpression(let message):
            return message
        case .sessionShutDown:
            return "Session was closed"
        case .selectionTooLarge(let selected, let limit):
            return "\(selected) rows are selected, but Copy Selection handles at most \(limit) rows. Use File > Save As to export a larger result."
        case .selectionTextTooLarge(let limitBytes):
            let limitText = ByteCountFormatter.string(fromByteCount: Int64(limitBytes), countStyle: .memory)
            return "The selected cells add up to more than \(limitText), the most Copy Selection puts on the clipboard. Use File > Save As to export a larger result."
        }
    }
}
