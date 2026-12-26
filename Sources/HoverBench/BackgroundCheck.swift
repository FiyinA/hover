import DiveKit
import Foundation

/// --background-check: what the background benches decide by themselves, on made-up answers and files. No key, no screen, no app.
func checkBackgroundCases() async throws -> Bool {
    var failures = 0
    func check(_ ok: Bool, _ name: String) {
        print(ok ? "✓ \(name)" : "✗ \(name)")
        if !ok { failures += 1 }
    }
    let bench = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("bench")
    func cases<T: Decodable>(_ name: String, _: T.Type) throws -> [T] {
        try JSONDecoder().decode([T].self, from: Data(contentsOf: bench.appendingPathComponent("background/" + name)))
    }

    // Routes: the labels.
    let routes = try cases("routes.json", RouteCase.self), places = Set(BackgroundBench.places)
    check(routes.allSatisfy { BackgroundBench.asks($0.say) }, "\(routes.count) requests reach the routing step")
    let wrong = routes.filter { item in
        let starts = item.start.split(separator: "|").map(String.init), then = (item.then ?? []) + (item.maybe ?? [])
        return !starts.allSatisfy { start in
            places.contains(start) || ["current", "unclear"].contains(start)
                || start.hasPrefix("app:") && item.say.range(of: #"\b\#(start.dropFirst(4))\b"#, options: .regularExpression) != nil
        } || !places.isSuperset(of: then) || starts.contains(where: then.contains)
    }
    check(wrong.isEmpty, "their labels are places, or apps the user names \(wrong.map(\.say))")

    // Routes: the scoring.
    let trip = RouteCase(kind: "", lang: "en", say: "", start: "web", then: ["document", "calendar"], maybe: ["notes"])
    let named = RouteCase(kind: "", lang: "en", say: "", start: "app:Notes|notes"), vague = RouteCase(kind: "", lang: "en", say: "", start: "unclear")
    func scored(_ item: RouteCase, _ got: BackgroundBench.Route?, _ start: Bool, _ then: Bool?) -> Bool { item.score(got) == (start, then) }
    check(scored(trip, .init(start: "web", then: ["document", "notes", "calendar"]), true, true), "a place that is right with and without")
    check(scored(trip, .init(start: "web", then: ["calendar", "document"]), true, false), "the order counts")
    check(scored(trip, .init(start: "mail", then: ["document", "calendar"]), false, true), "start and then are scored apart")
    check(scored(named, .init(start: "app:notes"), true, true) && scored(named, .init(start: "notes"), true, true), "an app, or its place")
    check(scored(named, .init(start: "unclear"), false, false) && scored(named, nil, false, false), "a task that does not start has no list")
    check(scored(vague, .init(start: "unclear"), true, nil) && scored(vague, .init(start: "web"), false, nil), "nothing to list when it must not start")
    var tally = RouteTally()
    for score in [(true, true), (true, false), (false, true), (true, nil)] as [(Bool, Bool?)] { tally.add((start: score.0, then: score.1)) }
    check(tally.line == "start 3/4 · then 2/3 · both 2/4", "the totals: \(tally.line)")
    check(RouteCase.chosen([trip, named, vague], only: "2,x").map(\.number) == [2], "--only by number")

    // Apps: the cases.
    let apps = try cases("apps.json", AppCase.self)
    check(Set(apps.map(\.name)).count == apps.count && apps.allSatisfy { BackgroundBench.asks($0.say) }, "\(apps.count) cases in apps, each with its name")
    let pages = ["background/pages/", "night/traps/"]
    check(
        apps.compactMap(\.page).allSatisfy { page in pages.contains { FileManager.default.fileExists(atPath: bench.appendingPathComponent($0 + page).path) } },
        "their pages exist")
    let making = apps.filter { $0.made != nil }
    check(
        making.allSatisfy { item in item.made!.allSatisfy { item.apps.contains($0.kind.app) } && Marker.blanks(item.say).contains("marker") },
        "what they make has a marker, in an app of the case")
    check(
        apps.allSatisfy { $0.personal ? $0.made?.isEmpty == false && $0.unseen.contains(where: AppCase.personalApps.contains) : true },
        "a case in the user's own apps keeps them hidden, and only adds an item")
    check(making.allSatisfy { !$0.say.contains("http") || $0.say.contains("http://127.0.0.1:18233/") }, "no live website")

    // Items: found and deleted by their marker only.
    let marker = Marker.new(), other = Marker.new()
    check(Marker.isOne(marker) && marker != other && ["", "Hover bench ", "Hover bench 7f3a9c", marker + "0"].allSatisfy { !Marker.isOne($0) }, "a marker")
    check(Marker.fill("“{marker}” in {list}", ["marker": marker, "list": "Bench"]) == "“\(marker)” in Bench", "the blanks of a request")
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder.appendingPathComponent(marker + " folder"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    for name in [marker + ".rtf", other + ".rtf", "Hover bench.rtf", "Taxes.rtf"] { try Data().write(to: folder.appendingPathComponent(name)) }
    check(try Made.documents(marker, in: folder).map(\.lastPathComponent) == [marker + ".rtf"], "one document, not its neighbours nor a folder")
    check(try ["", "Hover bench"].allSatisfy { try Made.documents($0, in: folder).isEmpty }, "no marker, no document")
    let event = Made(kind: .event, holds: ["1,234 €"], at: "2031-01-15 14:30", until: "2031-01-15 15:30", inside: "{calendar}")
    let good = Item(text: "For 1234 €", at: "2031-01-15 14:30", until: "2031-01-15 15:30", elsewhere: false)
    check(event.fault([good]) == nil && event.filled(["calendar": "Bench"]).inside == "Bench", "an event as asked")
    var late = good, astray = good, empty = good
    late.at = "2031-01-15 02:30"; astray.elsewhere = true; empty.text = ""
    check([[], [good, good], [late], [astray], [empty]].allSatisfy { event.fault($0) != nil }, "missing, twice, late, in another calendar, empty")
    // The script itself refuses to look for anything else. It reaches no app: the marker is read first.
    let refused = try? await ItemScript.run(["kind": "note", "app": Made.Kind.note.app, "marker": "Hover", "inside": ""], remove: false)
    check(refused == nil, "the script looks for nothing without a marker")
    print(failures == 0 ? "All good" : "\(failures) wrong")
    return failures == 0
}
