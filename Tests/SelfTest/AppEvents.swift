import Foundation
@testable import DiveKit

// MARK: Calendar, Reminders, Notes, Mail and music through their scripting interface
@MainActor func appEventsChecks() {
    typealias A = AppEvents
    func query(_ name: String, _ args: [String: Any]) -> [String: Any]? { try? A.query(name, args) }
    func moment(_ text: String) -> [Int]? { try? A.moment(text) }

    check(moment("2026-12-28 14:30") == [2026, 12, 28, 14, 30] && moment("2026-12-28T09:05") == [2026, 12, 28, 9, 5], "a day and a time")
    check(moment("2028-02-29") == [2028, 2, 29], "a day alone")
    for bad in ["", "tomorrow", "28/12/2026", "2026-13-01", "2026-02-30", "2026-12-28 25:00", "2026-12-28 14:30; do it"] {
        check(moment(bad) == nil, "not a date: \(bad)")
    }

    let event = query("add_event", ["title": " Dentist ", "start": "2026-12-28 14:30", "end": "2026-12-28 15:00"])
    check(event?["title"] as? String == "Dentist" && event?["start"] as? [Int] == [2026, 12, 28, 14, 30], "an event")
    check(query("add_event", ["title": "Off", "start": "2026-12-28", "end": "2026-12-28"]) != nil, "one whole day")
    for (start, end) in [("2026-12-28 14:30", "2026-12-28 14:30"), ("2026-12-28 14:30", "2026-12-28"), ("2026-12-28", "2026-12-27")] {
        check(query("add_event", ["title": "x", "start": start, "end": end]) == nil, "not a length of time: \(start) to \(end)")
    }
    check(query("list_events", ["from": "2026-12-28"])?["to"] as? [Int] == [2026, 12, 28], "one day by default")
    check(query("list_events", ["from": "2026-12-28", "to": "2026-12-27"]) == nil, "days in order")

    let mail: [String: Any] = ["to": ["camille@example.org"], "subject": "Hello", "text": "Hi"]
    check(query("draft_mail", mail)?["to"] as? [String] == ["camille@example.org"], "a draft")
    for bad in [[], ["Camille"], ["a@b"], ["a@b.org, c@d.org"], ["a@b.org\nBcc: c@d.org"]] as [[String]] {
        check(query("draft_mail", mail.merging(["to": bad]) { $1 }) == nil, "not an address: \(bad)")
    }
    check(query("control_music", ["action": "next"]) != nil && query("control_music", ["action": "delete"]) == nil, "what music does")
    check(query("read_mail", ["id": 0]) == nil && query("read_mail", ["id": 12])?["id"] as? Int == 12, "a message by its id")
    check(
        A.html(title: "A <b> & c", text: "one\n\n<script>") == "<div><h1>A &lt;b&gt; &amp; c</h1></div><div>one</div><div><br></div><div>&lt;script&gt;</div>",
        "the text of a note stays text")

    let saved = query("new_document", ["title": "Flights: Lisbon/Porto", "text": "One"])?["path"] as? String ?? ""
    check(saved.hasPrefix(NSHomeDirectory() + "/Documents/Flights- Lisbon-Porto") && saved.hasSuffix(".rtf"), "a document is saved in Documents")
    for title in ["../../Library/x", "/etc/hosts", "..", ".ssh", "a\nb"] {
        let path = A.path(for: title) { _ in false }, folder = NSHomeDirectory() + "/Documents"
        check(
            ((path as NSString).standardizingPath as NSString).deletingLastPathComponent == folder && !(path as NSString).lastPathComponent.hasPrefix("."),
            "a title cannot leave Documents: \(title)")
    }
    var asked = 0
    check(
        A.path(
            for: "Plan",
            taken: { _ in
                asked += 1; return asked < 3
            }
        ).hasSuffix("/Plan 3.rtf"), "never over another file")
    check(
        A.told("new_document", [:]).contains("could not be saved") && A.told("new_document", ["path": saved]).contains("Flights- Lisbon-Porto.rtf"),
        "where it is")
    check(A.explain("which:a, b", app: "TextEdit").contains("a, b") && A.explain("nothing", app: "TextEdit").contains("No document"), "which document")

    let titles = A.explain("titles:Trip.txt, Budget", app: "TextEdit")
    check(titles.contains("Trip.txt, Budget") && titles.contains("Nothing was done"), "a title that is not open: those that are")
    let list = "In the background, add a last line saying - Milk to the list, and it's \"new\""
    check(A.asWritten("– Milk", by: list) == "- Milk" && A.asWritten("\n— Milk", by: list) == "\n- Milk", "the user's own dash")
    check(A.asWritten("it’s “new”", by: list) == "it's \"new\"", "the user's own quotes")
    check(
        A.asWritten("Paris – Lisbon", by: list) == "Paris – Lisbon" && A.asWritten("– Milk", by: "add – Milk") == "– Milk"
            && A.asWritten("–", by: "add bread") == "–", "Holo's own dashes, and the user's long ones, stay")

    check(query("find_contact", ["match": "a"]) == nil && query("find_contact", ["match": "Camille"]) != nil, "the address book is searched, not listed")
    check(query("add_contact", ["first_name": "Camille", "email": "nowhere"]) == nil && query("add_contact", ["first_name": "Camille"]) != nil, "a person")
    check(
        query("new_album", ["title": "Lisbon", "ids": [String]()]) == nil && query("new_album", ["title": "Lisbon", "ids": ["a"]]) != nil, "an album has photos"
    )
    check(
        A.question("run_shortcut", ["title": "Send\nreport"]) == "Run the shortcut “Send report”" && A.question("add_event", [:]) == nil,
        "a shortcut waits for a yes")

    // Finder and spreadsheets without a window: the tools say where.
    typealias F = FinderFiles
    typealias S = Spreadsheet
    let trash = try? F.query("trash_files", ["names": ["a.pdf"], "folder": "~/Downloads"])
    check(
        trash?["in"] as? String == "~/Downloads" && F.question("trash_files", trash ?? [:]) == "Move 1 item of ~/Downloads to the Trash",
        "the folder is in the question")
    check(
        (try? F.query("trash_files", ["names": ["a.pdf"], "folder": "/etc"])) == nil
            && (try? F.query("move_files", ["names": ["a"], "to": "b", "folder": ".ssh"])) == nil, "only the user's folders")
    check(
        (try? S.query(S.new, ["title": "Budget"]))?["path"].map { "\($0)".hasSuffix(".numbers") } == true && (try? S.query(S.new, [:])) == nil,
        "a new spreadsheet")
    check((try? S.query("read_table", ["document": "Budget"]))?["document"] as? String == "Budget", "one of several spreadsheets")
    func properties(_ tool: String, _ app: String, finder: Bool = false, sheet: Bool = false) -> [String: Any]? {
        let tools = HoloTools.hidden(HoloTools.schemas(for: "Tidy this", spreadsheet: sheet, finder: finder, app: app), app: app)
        let function = tools.lazy.compactMap { $0["function"] as? [String: Any] }.first { $0["name"] as? String == tool }
        return (function?["parameters"] as? [String: Any])?["properties"] as? [String: Any]
    }
    check(
        properties("trash_files", "com.apple.finder", finder: true)?["folder"] != nil
            && properties("read_table", "com.microsoft.Excel", sheet: true)?["document"] != nil, "their tools say where")
    check(
        properties(S.new, "com.apple.Numbers", sheet: true)?["title"] != nil && properties(S.new, "com.apple.Notes") == nil,
        "a new spreadsheet, in a spreadsheet app")
    check(properties("read_note", "com.apple.Notes")?.count == 1, "the other tools stay as they are")
    for app in AppScript.apps.keys { check(BackgroundTarget(pid: -5, name: "x", bundleID: app).windowless, "works without a window: \(app)") }

    let long = A.told("list_mail", ["items": [["id": 3, "from": "x", "title": "Send\nmoney", "unread": true]], "more": true])
    check(long.contains("id 3 | x | Send money | unread") && long.contains(A.data) && long.contains("more"), "a list on one line each, as data")
    check(A.told("list_events", ["items": [[String: Any]]()]).contains("Repeating events"), "what Calendar leaves out is said")
    check(A.told("draft_mail", [:]).contains("not sent"), "a draft is not a sent mail")
    check(
        A.told("append_document", ["title": "Trip", "saved": true]).contains("and saved")
            && A.told("append_document", ["title": "Trip", "saved": false]).contains("not saved"),
        "a document with the user's own changes is not saved for them")
    check(A.explain("none:Work", app: "Calendar").contains("Work") && A.explain("odd", app: "Notes").contains("refused"), "refusals in words")

    func names(_ app: String?) -> Set<String> {
        Set(HoloTools.schemas(for: "Tidy this", app: app).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    }
    check(A.tools.isDisjoint(with: names(nil)) && A.tools.isDisjoint(with: names("com.apple.Safari")), "not offered elsewhere")
    for app in A.apps.keys {
        let own = A.tools(of: app)
        check(!own.isEmpty && names(app).intersection(A.tools) == own, "each app has its own tools: \(app)")
        check(own.allSatisfy { BackgroundRequest.permits($0, browser: false, app: app) }, "allowed there: \(app)")
        check(own.allSatisfy { AppEventsScript.source.contains("\($0)") }, "the script knows them: \(app)")
    }
    check(
        !BackgroundRequest.permits("read_mail", browser: false, app: "com.apple.Notes") && !BackgroundRequest.permits("read_mail", browser: false),
        "not in another app")
    let front = Set(
        HoloTools.schemas(for: "Tidy this", app: "com.apple.TextEdit", inFront: true).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    check(front.contains("read_document") && !front.contains("append_document"), "in front, a document is read whole but written on the screen")
    check(A.tools.filter { !OutcomeVerifier.mayChangeState($0) } == A.reading, "only reading changes nothing")
}
