import Foundation
@testable import DiveKit

// MARK: Numbers and Excel through their scripting interface
@MainActor func spreadsheetChecks() async {
    typealias S = Spreadsheet
    check(S.Cell("$ab$12") == S.Cell(row: 12, column: 28) && S.letters(28) == "AB" && S.letters(26) == "Z" && S.letters(703) == "AAA", "addresses")
    for bad in ["", "A", "12", "A0", "A1B", "ZZZZ1", "XFE1", "A1048577", "É1", "A1'];x"] { check(S.Cell(bad) == nil, "not a cell: \(bad)") }
    check(S.box("D10:B2").map { $0 == [2, 2, 10, 4] } == true && S.box("B2").map { $0 == [2, 2, 2, 2] } == true, "ranges")
    check(S.box("A1:B2:C3") == nil && S.box("B2:") == nil, "not ranges")

    func query(_ name: String, _ args: [String: Any]) -> [String: Any]? { try? S.query(name, args) }
    let write = query("write_cells", ["cell": "B2", "rows": [["Rent", 900, NSNull(), "=SUM(B2:B3)"], ["12.5", "0612345678", "007 bis"]]])
    let cells = write?["cells"] as? [[String: Any]] ?? []
    check(cells.compactMap { $0["a"] as? String } == ["B2", "C2", "E2", "B3", "C3", "D3"], "null leaves its cell alone")
    check(cells.count == 6 && cells[3]["v"] as? Double == 12.5 && cells[3]["text"] == nil, "a number sent as text is a number")
    check(
        cells.count == 6 && cells[4]["text"] as? Bool == true && cells[4]["v"] as? String == "0612345678" && cells[5]["text"] == nil,
        "a phone number keeps its zero")
    check(query("write_cells", ["cell": "B2", "rows": Array(repeating: [1, 2], count: 201)]) == nil, "too many cells")
    check(query("write_cells", ["cell": "XFD1", "rows": [[1, 2]]]) == nil, "past the edge")
    check(
        query("write_cells", ["cell": "B2", "rows": [[["a"]]]]) == nil && query("write_cells", ["cell": "B2", "rows": [[NSNull()]]]) == nil, "nothing to write")
    check(query("format_cells", ["range": "B2:B4"]) == nil && query("format_cells", ["range": "B2", "fill": "mauve"]) == nil, "a format to apply")
    check(query("format_cells", ["range": "B2", "format": "percent"])?["format"] as? String == "percent", "a format")
    check(
        query("sort_table", ["column": "B", "order": "up"]) == nil && query("sort_table", ["column": "B2", "order": "ascending"]) == nil,
        "a sort needs its column and order")
    check(query("sort_table", ["column": "B", "order": "ascending"])?["row"] == nil, "the row of the header is only known when it is given")
    check(query("sort_table", ["column": "B", "order": "ascending", "header_row": 4])?["row"] as? Int == 4, "a header lower down")
    check(query("sort_table", ["column": "B", "order": "ascending", "header_row": 0]) == nil, "rows start at 1")
    #if !os(Windows)
        /// What is sorted by column B, or why nothing is. `rows`: a letter for each filled cell. `around`: what Excel finds around a cell;
        /// without it, the app is Numbers.
        func sorted(_ rows: [String], around: String? = nil, _ more: String = "") -> String {
            let app = """
                const rows = \(rows), width = Math.max(...rows.map(r => r.length));
                let done = 'nothing';
                /** One value for each cell of "A1:B2", row by row. */
                const cells = (a, f) => {
                    const [x, y] = (a + ':' + a).split(':').map(e => e.match(/^([A-Z])(\\d+)$/)).map(m => [Number(m[2]), m[1].charCodeAt(0) - 64]);
                    return Array.from({ length: y[0] - x[0] + 1 }, (_, r) => Array.from({ length: y[1] - x[1] + 1 }, (_, c) => f(x[0] + r, x[1] + c)));
                };
                const filled = (r, c) => (rows[r - 1][c - 1] || ' ') === ' ' ? null : 'x', ranges = f => new Proxy({}, { get: (_, a) => f(a) });
                const excel = ranges(a => ({
                    value: () => cells(a, filled), formula: () => cells(a, filled), currentRegion: { getAddress: () => '\(around ?? "")' },
                    sort: o => { done = a + ', ' + o.header; },
                }));
                const table = {
                    name: () => 'T', rowCount: () => rows.length, columnCount: () => width, headerRowCount: () => 1, footerRowCount: () => 0,
                    columns: rows, sort: o => { done = o.inRows ? o.inRows.a : 'all'; },
                    ranges: ranges(a => ({ a, cells: {
                        name: () => cells(a, (r, c) => letters(c) + r).flat(), value: () => cells(a, filled).flat(), formula: () => cells(a, () => null).flat()
                    } })),
                };
                const sheet = { name: () => 'S', usedRange: { getAddress: () => '$A$1:' + letters(width) + rows.length }, ranges: excel, tables: Object.assign([table], { name: () => ['T'] }) };
                const book = { id: () => 'D', name: () => 'D', fullName: () => 'D', activeSheet: sheet };
                const app = {
                    workbooks: [book], activeWorkbook: book, activeSheet: sheet, documents: { byId: () => book }, sorted: () => done,
                    windows: Object.assign([{ document: () => book }], { id: () => [1] }),
                };
                return () => app;
                """
            let work = "\(around == nil ? "numbers" : "excel")({ windows: [1], column: 2, header: true, \(more) }).sort()"
            return answer(of: SpreadsheetScript.source, app: app, "(\(work), Application().sorted())")
        }
        for (rows, around, more, done, what) in [
            (["ab", "ab", "ab"], "$A$1:$B$3", "", "A1:B3, header yes", "the table at the top"),
            (["t", "", "ab", "ab", "ab"], "$A$1:$B$1", "", "Error: header:A1:B1", "a title and an empty row above"),
            (["ab", "ab", "", "ab", "ab"], "$A$1:$B$2", "", "Error: header:A1:B2", "a small block above"),
            (["ab", "ab", "ab", "", ""], "$A$1:$B$3", "", "A1:B3, header yes", "formatted rows without a value below"),
            (["ab c", "ab c", "ab c", "   c", "   c"], "$A$1:$B$3", "", "A1:B3, header yes", "a longer block beside"),
            (["ab c", "ab c", "   c", "ab c"], "$A$1:$B$2", "", "Error: header:A1:B2", "a small block above and another beside"),
            (["t", "ab", "ab", "ab"], "$A$1:$B$4", "", "Error: header:A1:B4", "a title right above"),
            (["", "ab", "ab"], "$A$1:$B$3", "", "Error: header:A1:B3", "an empty row above"),
            (["t", "", "ab", "ab", "ab"], "$A$3:$B$5", "row: 3", "A3:B5, header yes", "the row of the header is given"),
            (["t", "ab", "ab", "ab"], "$A$1:$B$4", "row: 2, header: false", "A2:B4, header no", "a title above is left out"),
            (["ab", "ab", "", "t"], "$A$1:$B$2", "row: 1", "A1:B2, header yes", "a note below is left out"),
            (["ab", "ab", "", "ab", "ab"], "$B$3", "row: 3", "Error: header:B3:B3", "an empty row is not a header"),
            ([" b", "ab", "ab"], "$A$1:$B$3", "row: 1", "A1:B3, header yes", "a header with an empty corner, once named"),
            (["ab", "ab", "ab"], nil, "", "all", "Numbers keeps its own header on top"),
            (["", "ab", "ab"], nil, "", "all", "even an empty one"),
            (["t", "ab", "ab", "ab"], nil, "", "Error: header:A1:B4", "Numbers with a title in the table"),
            (["t", "", "ab", "ab", "ab"], nil, "row: 3", "A4:B5", "Numbers with its header given"),
        ] {
            let now = sorted(rows, around: around, more)
            check(now == done, "\(what): \(now)")
        }
        check(S.explain("header:A1:B1", app: "Excel").contains("header_row"), "Holo is asked for the row of the header")
        // Which open document a name means.
        for (names, name, wanted) in [
            (["data.xlsx", "data.csv"], "data.csv", "1"), (["data.xlsx", "data.csv"], "data", "Error: which:data.xlsx, data.csv"),
            (["Budget.numbers", "Trip.numbers"], "Trip", "1"), (["Budget"], "Budget.numbers", "0"),
            (["Report v1.numbers"], "Report v1.2", "Error: document:Report v1.numbers"), (["A", "B"], "", "Error: which:A, B"), (["A"], "", "0"),
        ] {
            let now = answer(
                of: SpreadsheetScript.source, app: "return () => ({});",
                "pick(Object.assign(\(names.indices.map { $0 }), { name: () => \(names) }), \"\(name)\")")
            check(now == wanted, "“\(name)” among \(names): \(now)")
        }
        let books = """
            const book = n => ({ name: () => n, fullName: () => n, activeSheet: { name: () => 'S', usedRange: { getAddress: () => '$A$1:$B$2' }, ranges: {} } });
            const all = [book('Budget'), book('Payroll')], app = { workbooks: Object.assign(all, { name: () => ['Budget', 'Payroll'] }), activeWorkbook: all[1], activeSheet: all[1].activeSheet };
            return () => app;
            """
        for (asked, wanted) in [("", "Payroll"), ("hidden: true", "Error: which:Budget, Payroll"), ("hidden: true, document: 'Budget'", "Budget")] {
            let now = answer(of: SpreadsheetScript.source, app: books, "excel({ windows: [], \(asked) }).at.document")
            check(now == wanted, "the workbook, \(asked): \(now)")
        }
    #endif

    let at = ["document": "Budget", "sheet": "Sheet 1", "table": "Table 1"]
    let read = S.reading([
        "at": at, "rows": 300, "columns": 7, "box": [1, 1, 200, 7], "moreRows": true,
        "cells": [["a": "A1", "v": "Item", "f": NSNull()], ["a": "B3", "v": 12, "f": "=SUM(B1:B2)"], ["a": "A3", "v": "a\tb", "f": NSNull()]],
    ])
    check(
        read.contains("Budget › Sheet 1 › Table 1: 300 rows, 7 columns") && read.contains("\n3\ta b\t12") && read.contains("B3 =SUM(B1:B2)"),
        "a table as text: \(read)")
    check(read.contains("from row 201"), "Holo knows there is more")
    let long = S.reading([
        "at": at, "rows": 200, "columns": 1, "box": [1, 1, 200, 1],
        "cells": (1...200).map { ["a": "A\($0)", "v": String(repeating: "x", count: 100), "f": NSNull()] },
    ])
    check(long.count < S.maxText + 300 && long.contains("There is more: call read_table from row "), "a long table is cut between two rows, and says so")
    let wrote = S.written(
        ["at": at, "cells": [["a": "A1", "v": "2026-02-01"], ["a": "A2", "v": 42, "f": "=SUM(B1:B2)"], ["a": "A3", "v": 3]]],
        asked: [["a": "A1", "v": "1/2"], ["a": "A2", "v": "=SUM(B1:B2)"], ["a": "A3", "v": 3.0]])
    check(
        wrote.contains("A2 = 42") && wrote.contains("A1 holds “2026-02-01” (you wrote “1/2”)") && !wrote.contains("A3 holds"),
        "what the app changed is told: \(wrote)")

    func tools(_ sheet: Bool) -> Set<String> {
        Set(HoloTools.schemas(for: "Add a total", spreadsheet: sheet).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    }
    check(S.tools.isSubset(of: tools(true)) && S.tools.isDisjoint(with: tools(false)), "offered only with a spreadsheet in front")
    check(!OutcomeVerifier.mayChangeState("read_table") && OutcomeVerifier.mayChangeState("write_cells"), "only reading changes nothing")
    check(!S.tools.contains { BackgroundRequest.permits($0, browser: false) }, "not in the background")
}
