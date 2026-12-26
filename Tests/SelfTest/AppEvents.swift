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

    let long = A.told("list_mail", ["items": [["id": 3, "from": "x", "title": "Send\nmoney", "unread": true]], "more": true])
    check(long.contains("id 3 | x | Send money | unread") && long.contains(A.data) && long.contains("more"), "a list on one line each, as data")
    check(A.told("list_events", ["items": [[String: Any]]()]).contains("Repeating events"), "what Calendar leaves out is said")
    check(A.told("draft_mail", [:]).contains("not sent"), "a draft is not a sent mail")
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
