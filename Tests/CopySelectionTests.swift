import XCTest
@testable import Gridka

final class TabularTextTests: XCTestCase {

    func testPlainFieldIsUnchanged() {
        XCTAssertEqual(TabularText.field("has, comma"), "has, comma")
        XCTAssertEqual(TabularText.field("Said \"later\""), "Said \"later\"")
    }

    func testFieldWithTabOrLineBreakIsQuoted() {
        XCTAssertEqual(TabularText.field("a\tb"), "\"a\tb\"")
        XCTAssertEqual(TabularText.field("a\nb"), "\"a\nb\"")
        XCTAssertEqual(TabularText.field("a\r\nb"), "\"a\r\nb\"")
    }

    func testFieldWithLeadingQuoteIsQuotedAndDoubled() {
        XCTAssertEqual(TabularText.field("\"x\" y"), "\"\"\"x\"\" y\"")
    }

    func testNullBecomesEmptyCell() {
        XCTAssertEqual(TabularText.text(for: .null), "")
        XCTAssertEqual(TabularText.text(for: .integer(7)), "7")
    }

    func testLineJoinsFieldsWithTabs() {
        XCTAssertEqual(TabularText.line(["a", "", "b\tc"]), "a\t\t\"b\tc\"")
    }
}

final class CopySelectionTests: XCTestCase {

    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("gridka-copy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        try super.tearDownWithError()
    }

    private func makeLoadedSession() throws -> FileSession {
        let url = directory.appendingPathComponent("data.csv")
        let csv = "id,name,note\n1,alpha,plain\n2,beta,\"has, comma\"\n3,gamma,\n4,delta,\"line1\nline2\"\n5,epsilon,last\n"
        try csv.write(to: url, atomically: true, encoding: .utf8)
        let session = try FileSession(filePath: url)
        try loadSessionFully(session)
        return session
    }

    private func selectionText(
        _ session: FileSession,
        rows: IndexSet,
        columns: [String],
        headers: Bool = false,
        maxRows: Int = FileSession.maxCopySelectionRows,
        maxBytes: Int = FileSession.maxCopySelectionBytes,
        chunkSize: Int = FileSession.copySelectionChunkSize
    ) throws -> String {
        let done = expectation(description: "copy selection")
        var outcome: Result<String, Error>?
        onMain {
            session.fetchSelectionText(
                rowIndexes: rows, columnNames: columns, includeHeaders: headers,
                maxRows: maxRows, maxBytes: maxBytes, chunkSize: chunkSize
            ) { result in
                outcome = result
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 60)
        return try XCTUnwrap(outcome).get()
    }

    func testContiguousRowsCopyAsRectangle() throws {
        let session = try makeLoadedSession()
        let text = try selectionText(session, rows: IndexSet(integersIn: 0..<2), columns: ["id", "name", "note"])
        XCTAssertEqual(text, "1\talpha\tplain\n2\tbeta\thas, comma")
    }

    func testDiscontiguousRowsKeepDisplayOrderAndEmptyCells() throws {
        let session = try makeLoadedSession()
        let text = try selectionText(session, rows: IndexSet([0, 2, 4]), columns: ["id", "name", "note"])
        XCTAssertEqual(text, "1\talpha\tplain\n3\tgamma\t\n5\tepsilon\tlast")
    }

    func testHeadersAndColumnOrderFollowTheRequestedColumns() throws {
        let session = try makeLoadedSession()
        let text = try selectionText(session, rows: IndexSet(integer: 1), columns: ["name", "id"], headers: true)
        XCTAssertEqual(text, "name\tid\nbeta\t2")
    }

    func testMultilineCellIsQuoted() throws {
        let session = try makeLoadedSession()
        let text = try selectionText(session, rows: IndexSet(integer: 3), columns: ["id", "note"])
        XCTAssertEqual(text, "4\t\"line1\nline2\"")
    }

    func testSelectionFollowsTheCurrentSort() throws {
        let session = try makeLoadedSession()
        queueStateMutation(session) { $0.sortColumns = [SortColumn(column: "id", direction: .descending)] }
        let text = try selectionText(session, rows: IndexSet(integersIn: 0..<2), columns: ["id"])
        XCTAssertEqual(text, "5\n4")
    }

    func testSelectionFollowsTheCurrentSearch() throws {
        let session = try makeLoadedSession()
        let filtered = expectation(description: "search applied")
        onMain {
            var state = session.viewState
            state.searchTerm = "gamma"
            session.updateViewState(state) { filtered.fulfill() }
        }
        wait(for: [filtered], timeout: 60)
        let text = try selectionText(session, rows: IndexSet(integer: 0), columns: ["name"])
        XCTAssertEqual(text, "gamma")
    }

    func testSelectionLargerThanOneChunkIsComplete() throws {
        let session = try makeLoadedSession()
        let text = try selectionText(session, rows: IndexSet(integersIn: 0..<5), columns: ["id"], chunkSize: 2)
        XCTAssertEqual(text, "1\n2\n3\n4\n5")
    }

    func testSelectionAboveTheLimitIsRefused() throws {
        let session = try makeLoadedSession()
        XCTAssertThrowsError(
            try selectionText(session, rows: IndexSet(integersIn: 0..<3), columns: ["id"], maxRows: 2)
        ) { error in
            guard case GridkaError.selectionTooLarge(let selected, let limit) = error else {
                return XCTFail("expected selectionTooLarge, got \(error)")
            }
            XCTAssertEqual(selected, 3)
            XCTAssertEqual(limit, 2)
        }
    }

    func testSelectionFollowsTheCurrentColumnFilter() throws {
        let session = try makeLoadedSession()
        let filtered = expectation(description: "filter applied")
        onMain {
            var state = session.viewState
            state.filters = [ColumnFilter(column: "name", operator: .startsWith, value: .string("e"))]
            session.updateViewState(state) { filtered.fulfill() }
        }
        wait(for: [filtered], timeout: 60)
        let text = try selectionText(session, rows: IndexSet(integer: 0), columns: ["id", "name"])
        XCTAssertEqual(text, "5\tepsilon")
    }

    func testChunkedCopySortedByTiedKeysHasEveryRowExactlyOnce() throws {
        let url = directory.appendingPathComponent("ties.csv")
        let rowCount = 20
        var csv = "id,grp\n"
        for id in 1...rowCount {
            csv += "\(id),\(id % 2 == 0 ? "even" : "odd")\n"
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)
        let session = try FileSession(filePath: url)
        try loadSessionFully(session)
        queueStateMutation(session) { $0.sortColumns = [SortColumn(column: "grp", direction: .ascending)] }

        let text = try selectionText(session, rows: IndexSet(integersIn: 0..<rowCount), columns: ["id"], chunkSize: 3)
        let ids = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(ids.count, rowCount, "copied \(ids)")
        XCTAssertEqual(Set(ids), Set((1...rowCount).map(String.init)), "duplicated or dropped rows: \(ids)")
        XCTAssertEqual(ids, (2...rowCount).filter { $0 % 2 == 0 }.map(String.init) + (1...rowCount).filter { $0 % 2 == 1 }.map(String.init),
                       "tied rows should fall back to file order")
    }

    func testChunkedCopyOfSortedSummaryWithTiedKeysHasEveryGroupExactlyOnce() throws {
        let url = directory.appendingPathComponent("groups.csv")
        let groupCount = 20
        var csv = "grp,val\n"
        for group in 1...groupCount {
            // Every group gets the same row count, so COUNT(*) ties across all groups.
            csv += "g\(group),1\ng\(group),2\n"
        }
        try csv.write(to: url, atomically: true, encoding: .utf8)
        let source = try FileSession(filePath: url)
        try loadSessionFully(source)

        let created = expectation(description: "summary created")
        var summaryResult: Result<FileSession, Error>?
        onMain {
            FileSession.createSummarySession(
                from: source,
                definition: GroupByDefinition(
                    groupByColumns: ["grp"],
                    aggregations: [AggregationEntry(columnName: "*", function: .count)]
                )
            ) { result in
                summaryResult = result
                created.fulfill()
            }
        }
        wait(for: [created], timeout: 60)
        let summary = try XCTUnwrap(summaryResult).get()
        defer { onMain { summary.dropSummaryTable() } }

        var summaryColumns: [String] = []
        onMain { summaryColumns = summary.columns.map(\.name) }
        let columnsRead = expectation(description: "columns read")
        onMain { columnsRead.fulfill() }
        wait(for: [columnsRead], timeout: 10)
        XCTAssertTrue(summaryColumns.contains("_gridka_rowid"), "summary table should carry a row id: \(summaryColumns)")

        queueStateMutation(summary) { $0.sortColumns = [SortColumn(column: "COUNT(*)", direction: .descending)] }
        let text = try selectionText(summary, rows: IndexSet(integersIn: 0..<groupCount), columns: ["grp"], chunkSize: 3)
        let groups = text.split(separator: "\n").map(String.init)
        XCTAssertEqual(groups.count, groupCount, "copied \(groups)")
        XCTAssertEqual(Set(groups), Set((1...groupCount).map { "g\($0)" }), "duplicated or dropped groups: \(groups)")
    }

    func testSelectionAboveTheByteBudgetIsRefused() throws {
        let session = try makeLoadedSession()
        XCTAssertThrowsError(
            try selectionText(session, rows: IndexSet(integersIn: 0..<5), columns: ["id", "name"], maxBytes: 16, chunkSize: 2)
        ) { error in
            guard case GridkaError.selectionTextTooLarge(let limitBytes) = error else {
                return XCTFail("expected selectionTextTooLarge, got \(error)")
            }
            XCTAssertEqual(limitBytes, 16)
        }
    }

    func testSelectionWithinTheByteBudgetIsCopied() throws {
        let session = try makeLoadedSession()
        // "1\talpha\n2\tbeta" is 14 bytes.
        let text = try selectionText(session, rows: IndexSet(integersIn: 0..<2), columns: ["id", "name"], maxBytes: 14)
        XCTAssertEqual(text, "1\talpha\n2\tbeta")
    }
}
