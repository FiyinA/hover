import AppKit
import AVFAudio
import CoreVideo
import Foundation
@testable import DiveKit

// MARK: image budget, normalization, credentials
@MainActor func imageBudgetChecks() async {

    do {
        // The request body keeps the OpenAI-compatible shape of each message.
        func wire(_ m: Message) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: m.json, options: [.sortedKeys]), as: UTF8.self)
        }
        let call = HoloClient.ToolCall(id: "c1", name: "click", arguments: #"{"x":1}"#)
        check(
            wire(.assistant("", calls: [call]))
                == #"{"content":null,"role":"assistant","tool_calls":[{"function":{"arguments":"{\"x\":1}","name":"click"},"id":"c1","type":"function"}]}"#
                && wire(.tool("c1", "OK")) == #"{"content":"OK","role":"tool","tool_call_id":"c1"}"#
                && wire(.assistant("Done")) == #"{"content":"Done","role":"assistant"}"#
                && wire(Agent.observation(Data([1]), context: "c"))
                    == #"{"content":[{"text":"<observation>\n","type":"text"},{"image_url":{"url":"data:image\/jpeg;base64,AQ=="},"type":"image_url"},{"text":"\nc\n<\/observation>","type":"text"}],"role":"user"}"#,
            "messages keep their request JSON")
        func obs() -> Message { Agent.observation(Data([1, 2, 3]), context: "c") }
        var messages: [Message] = [.system("s")] + (0..<5).map { _ in obs() }
        Agent.trimImages(&messages, keep: 3)
        let images = messages.compactMap(\.parts).map {
            $0.filter {
                if case .image = $0 { return true }
                return false
            }.count
        }
        check(images == [0, 0, 1, 1, 1], "keeps the last 3 screenshots: \(images)")
        let evicted = messages[1].parts?.contains(.text("[screenshot evicted]")) ?? false
        check(evicted, "evicted screenshot keeps a placeholder in its wrapper")
    }
    do {
        var m: [Message] = [.system("s")]
        for i in 0..<30 {
            m.append(.user("The user says: request \(i)"))
            m.append(.assistant("", calls: []))
            m.append(.tool("c", "ok"))
        }
        Agent.compact(&m, record: false)
        check(m.count <= 61 && m[0].role == .system, "history compacted to ≤ 60 + system (\(m.count))")
        check(m[1].text?.hasPrefix("The user says:") == true, "compaction cuts at the start of a request")
    }
    do {
        // "Go to 3:33" stopped for clicking the same place again and again: the next request must not copy the clicks.
        func step(_ id: String, _ name: String, _ args: String) -> [Message] {
            [
                Agent.observation(Data([1]), context: "Pointer at 359,898."),
                .assistant("", calls: [.init(id: id, name: name, arguments: args)]), .tool(id, "✓"),
            ]
        }
        let request: [Message] = [.system("s"), .user("The user says: Go to 3:33")]
        let opened = step("a", "open_app", #"{"name":"Google Chrome"}"#)
        let clicks =
            step("b", "click", #"{"element":"Video progress bar","x":359,"y":898}"#) + step("c", "move_to", #"{"x":360,"y":897}"#)
            + step("d", "click", #"{"element":"Video progress bar","x":359,"y":898}"#)
        let play = step("e", "click", #"{"element":"Play button","x":28,"y":781}"#)
        let last = Agent.observation(Data([1]), context: "Pointer at 359,898.")
        let bar = PointerAction(name: "click", args: ["x": 359, "y": 898, "element": "Video progress bar"])!
        var m = request + opened + clicks + play + [last]
        Agent.forgetRepeats(&m, after: 1, of: [bar], correction: " in the other tab")
        check(
            Array(m.dropLast()) == request + opened + play && m.last?.role == .assistant && m.last?.toolCalls.isEmpty == true,
            "the repeated steps leave the history, the others and the request stay")
        let line = m.last?.text ?? ""
        check(
            line.contains("“Video progress bar”") && line.contains("did not work") && line.contains("in the other tab") && !line.contains("359"),
            "one line says what was tried, without where")
        let next = PointerAction(name: "click", args: ["x": 359, "y": 880, "element": "Subtitles checkbox"])!
        let beside = step("b", "click", #"{"element":"Video progress bar","x":359,"y":898}"#)
        var near = request + beside + [last]
        Agent.forgetRepeats(&near, after: 1, of: [next])
        check(Array(near.dropLast()) == request + beside, "a click on the item next to the repeated one stays")
        let slider = #"{"element":"Volume slider","x1":359,"y1":898,"x2":500,"y2":898}"#
        let drag = PointerAction(name: "drag_and_drop", args: ["x1": 359, "y1": 898, "x2": 500, "y2": 898, "element": "Volume slider"])!
        let scroll = step("s", "scroll", #"{"x":359,"y":898,"direction":"down"}"#)
        var dragged = request + step("d", "drag_and_drop", slider) + scroll + [last]
        Agent.forgetRepeats(&dragged, after: 1, of: [drag])
        check(Array(dragged.dropLast()) == request + scroll, "a repeated drag leaves the history, a scroll at the same place stays")
        var same = request + opened
        Agent.forgetRepeats(&same, after: 1, of: [])
        check(same == request + opened, "nothing repeated, nothing changed")
    }
    do {
        // A real-sized frame is shrunk once it is no longer the latest.
        let big = NSImage(size: NSSize(width: 1280, height: 800), flipped: false) { r in
            for i in 0..<400 {
                NSColor(calibratedHue: CGFloat(i % 37) / 37, saturation: 0.8, brightness: 0.9, alpha: 1).setFill()
                NSRect(x: CGFloat(i * 31 % 1280), y: CGFloat(i * 17 % 800), width: 40, height: 30).fill()
            }
            return true
        }
        let jpeg = ScreenCapture.encodeJPEG(big.cgImage(forProposedRect: nil, context: nil, hints: nil)!, quality: 0.95)!
        var m: [Message] = [Agent.observation(jpeg, context: "a")]
        Agent.demoteOlder(&m)
        let url: String = {
            if case .image(let url)? = m[0].parts?[1] { return url }
            return ""
        }()
        check(jpeg.count > 45_000 && url.count < jpeg.count, "older frames are shrunk (\(jpeg.count) → \(url.count * 3 / 4) bytes)")
    }
    check(Agent.needsThinking("Reason carefully before you start") && Agent.needsThinking("Think carefully"), "explicit reasoning")
    check(!Agent.needsThinking("play chess for me") && !Agent.needsThinking("turn on dark mode"), "the domain cannot force a model mode")
    check(Agent.addressed("Holo, open Safari") == "open Safari" && Agent.addressed("Halo open my mail") == "open my mail", "wake word")
    check(Agent.addressed("OK Holo turn on dark mode") == "turn on dark mode", "ok holo")
    check(Agent.addressed("so I'm going to grab lunch") == nil && Agent.addressed("after Camille.") == nil, "room talk is ignored")
    check(
        Agent.addressed("Hover, open Safari") == "open Safari" && Agent.addressed("hey Hover open my mail") == "open my mail",
        "the app's name wakes it")
    check(Agent.addressed("hover over the menu") == nil && Agent.addressed("Hover the first link.") == nil, "hover is also a verb")
    check(
        Agent.isNewTask("hey hover open the calendar app") && Agent.isAnswerRequest("hey hover what is on my screen"),
        "the name before a request does not hide it")
    do {
        let files = FileManager.default
        let library = files.temporaryDirectory.appendingPathComponent("hover-former-name-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? files.removeItem(at: library) }
        func file(_ path: String) -> URL { library.appendingPathComponent(path) }
        func write(_ path: String) {
            try? files.createDirectory(at: file(path).deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(path.utf8).write(to: file(path))
        }
        write("Application Support/HoloPrime/AppPreferences/a.txt"); write("Logs/HoloPrime/old"); write("Logs/Hover/new")
        FormerName.moveFiles(in: library)
        check(
            files.fileExists(atPath: file("Application Support/Hover/AppPreferences/a.txt").path)
                && !files.fileExists(atPath: file("Application Support/HoloPrime").path), "files kept under the former name move once")
        check(
            files.fileExists(atPath: file("Logs/HoloPrime/old").path) && files.fileExists(atPath: file("Logs/Hover/new").path),
            "files already under the new name are never replaced")
    }
    check(Agent.addressed("Holo") == nil, "the wake word alone is not a request")
    check(Agent.normalize("Turn on dark mode, please!") == Agent.normalize("turn on dark mode please"), "normalize ignores punctuation and case")
    check(HoloTools.keyCombo("⌘+⇧+T") == "cmd+shift+t", "symbols")
    check(Agent.intentKey("Turn on dark mode") == Agent.intentKey("Turn on dark mode please"), "politeness does not change the intent")
    check(Agent.intentKey("um open Notes please") == "open notes", "fillers dropped")
    check(Agent.intentKey("turn on dark mode") != Agent.intentKey("turn on light mode"), "different requests differ")

    do {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hover-selftest-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(".env.holo")
        try? "# comment\nexport HOLO_API_KEY=\"hk-test\"\n".write(to: file, atomically: true, encoding: .utf8)
        check(Credentials.read(file)["HOLO_API_KEY"] == "hk-test", "reads quoted, exported values")
        try? FileManager.default.removeItem(at: dir)
    }
}

@MainActor func historyRecordChecks() async {
    do {
        // With a record, dropped requests leave one line each, merged across compactions.
        func request(_ i: Int) -> [Message] {
            [
                .user("The user says: request \(i)\n(Notes: hint)"),
                .assistant("", calls: [HoloClient.ToolCall(id: "a\(i)", name: "answer", arguments: "{\"content\":\"answer \(i)\"}")]),
                .tool("a\(i)", "answered"),
            ]
        }
        var m: [Message] = [.system("s")]
        for i in 0..<30 { m += request(i) }
        m += [.user("The user says: open Notes"), .assistant("Notes is open.")]
        Agent.compact(&m, record: true)
        let first = m[1].text ?? ""
        check(
            first.hasPrefix(HistoryRecord.requestsHeader) && first.contains("- “request 0” → answer 0") && !first.contains("Notes: hint"),
            "dropped requests leave their words and answers")
        check(m[2].text?.hasPrefix("The user says:") == true && m.count <= 62, "record sits before the kept requests")
        for i in 30..<60 { m += request(i) }
        Agent.compact(&m, record: true)
        let merged = m[1].text ?? ""
        check(
            merged.components(separatedBy: HistoryRecord.requestsHeader).count == 2 && merged.contains("“request 0”")
                && merged.contains("“request 30”"), "a second compaction extends the same record")
        var plain: [Message] = [.system("s")]
        for i in 0..<30 { plain += request(i) }
        var spoken = plain
        let before = spoken.count, gate = Agent.gate(for: "And Friday?", after: &spoken)
        check(spoken.count < before && gate.mark == spoken.count, "a spoken request shortens the history too, before it marks its place")
        Agent.compact(&plain, record: false)
        check(plain[1].text?.hasPrefix("The user says:") == true, "no record unless asked")
    }
    do {
        // Dropped rounds leave one line per call: its words without coordinates, and its result.
        let task = "The user says: process the inbox"
        var history: [Message] = [.system("s"), .user(task)]
        for i in 1...40 {
            history.append(Agent.observation(Data(), context: "step \(i)"))
            let args = "{\"element\":\"Reject INV-\(1000 + i)\",\"x\":\(100 + i),\"y\":512}"
            history.append(.assistant("", calls: [HoloClient.ToolCall(id: "t\(i)", name: "click", arguments: args)]))
            history.append(.tool("t\(i)", "OK\nclicked Reject"))
            WorkingMemory.boundHistory(&history, after: 1, limit: 10, record: true)
            let rounds = history.filter { $0.parts != nil }.count
            check(rounds <= 10, "rounds stay bounded with a record (\(rounds))")
        }
        let note = history[2].text ?? ""
        check(note.hasPrefix(HistoryRecord.stepsHeader) && history[2].role == .user, "record right after the request")
        check(
            note.contains("- click “Reject INV-1001” · ok") && !note.contains("512"),
            "a line per call, without coordinates: \(note.split(separator: "\n").dropFirst().first ?? "")")
        check(note.components(separatedBy: HistoryRecord.stepsHeader).count == 2, "one record, extended at each drop")
        let lines = note.split(separator: "\n").count - 1
        let kept = history.filter { $0.role == .assistant }.count
        check(lines + kept == 40, "every call is either kept or recorded (\(lines) + \(kept))")
        var long: [Message] = [.system("s"), .user(task)]
        for i in 1...400 {
            long.append(Agent.observation(Data(), context: "step \(i)"))
            long.append(
                .assistant("", calls: [HoloClient.ToolCall(id: "t\(i)", name: "write", arguments: "{\"text\":\"\(String(repeating: "x", count: 80))\"}")]))
            long.append(.tool("t\(i)", "OK"))
            WorkingMemory.boundHistory(&long, after: 1, limit: 10, record: true)
        }
        let capped = long[2].text ?? ""
        check(capped.count <= 3_000 && capped.contains(HistoryRecord.omitted), "a long record drops its oldest lines and says so")
        check(
            HistoryRecord.describe("hotkey", arguments: "{\"keys\":[\"cmd\",\"c\"]}") == "hotkey cmd, c"
                && HistoryRecord.describe("wait", arguments: "") == "wait"
                && HistoryRecord.describe("write", arguments: "{\"element\":\"Search\",\"text\":\"Dune\",\"mode\":\"replace\",\"submit\":true,\"x\":3}")
                    == "write “Search” “Dune” submit",
            "a call in a few words")
        check(
            HistoryRecord.outcome("✓ click 10 20\nclicked Save") == "ok" && HistoryRecord.outcome("OK") == "ok"
                && HistoryRecord.outcome("✗ Not clicked: the screen changed") == "✗ Not clicked: the screen changed"
                && HistoryRecord.outcome("✓ click 1 2\n✗ press return") != "ok", "ok only when nothing failed")
    }
}

/// A server with a short context: what Holo thought and what its tools gave back count too, not only the text of the screens.
@MainActor func wholeHistoryChecks() {
    /// What stays of `steps` steps, bounded at each one as in a task.
    func kept(_ steps: Int, thought: Int, result: Int, size: Int = 40_000, whole: Bool = true) -> (rounds: Int, written: Int, most: Int) {
        var history: [Message] = [.system("s"), .user("The user says: compare the files")], most = 0
        func written() -> Int { history.dropFirst(2).reduce(0) { $0 + $1.written } }
        for i in 1...steps {
            WorkingMemory.boundHistory(&history, after: 1, limit: 40, size: size, whole: whole, record: true)
            history.append(Agent.observation(Data(), context: "step \(i)"))
            Agent.appendRound(
                to: &history, content: "", calls: [.init(id: "\(i)", name: "read", arguments: #"{"file":\#(i)}"#)],
                outputs: [String(repeating: "r", count: result)], reasoning: String(repeating: "t", count: thought))
            most = max(most, written())
        }
        return (history.filter { $0.parts != nil }.count, written(), most)
    }
    let before = kept(39, thought: 1_000, result: 12_000, whole: false), after = kept(39, thought: 1_000, result: 12_000)
    check(before.most > 500_000, "counted by its screens alone, a history grows with what is read: \(before.most)")
    check(after.most < 40_000 + 13_100 + 3_000 && after.rounds >= 1, "all counted, it stays bounded: \(after)")
    let short = kept(39, thought: 1_000, result: 1_000, size: 10_000)
    check(short.most < 10_000 + 2_100 + 3_000 && short.rounds >= 2, "and four times shorter once a server refused it: \(short)")
    check(kept(20, thought: 800, result: 100).rounds == 20, "an ordinary task keeps every step")
    check(kept(6, thought: 0, result: 60_000).rounds == 2, "the last step always stays, with the new one")
}

/// On the user's own server a request extends the one before, so that only what is new is read.
@MainActor func steadyPromptChecks() {
    let task = "The user says: approve the invoices"
    func image(_ i: Int, _ size: String) -> Data { Data("\(size) \(i)".utf8) }
    var history: [Message] = [.system("s"), .user(task)], steady = SteadyPrompt()
    /// The next step: its request on H's servers, then on one's own. Observations get lighter as `Agent.observing` makes them.
    func step(_ i: Int) -> (h: [Message], own: [Message]) {
        if i > 1 {
            Agent.appendRound(to: &history, content: "", calls: [.init(id: "\(i)", name: "click", arguments: "{}")], outputs: ["ok"], reasoning: "r\(i)")
        }
        WorkingMemory.writeDown(&history, after: 1)
        for j in history.indices where history[j].pictures == 1 { history[j].parts?[1] = .jpeg(image(j, "small")) }
        history.append(Agent.observation(image(i, "whole"), context: "step \(i)"))
        history[history.count - 1].screen = ScreenText(lines: ["Invoice \(i)"])
        Agent.trimImages(&history, keep: 3)
        let request = TaskEvidence.applying("Step \(i)/60.", to: history)
        return (request, steady.next(request))
    }
    func kept(_ a: [Message], _ b: [Message]) -> Int { zip(a, b).prefix { $0.json as NSDictionary == $1.json as NSDictionary }.count }
    var before = step(1), extended = 0
    check(before.own == before.h, "the first request is the same everywhere")
    for i in 2...13 {
        let now = step(i)
        check(kept(before.h, now.h) < before.h.count, "the history changes at step \(i)")
        if kept(before.own, now.own) == before.own.count { extended += 1 } else { check(now.own == now.h, "else the history as it stands (step \(i))") }
        check(now.own.count == now.h.count && now.own.last == now.h.last, "the same steps, and the same screen now")
        check(now.own.reduce(0) { $0 + $1.pictures } <= 5, "five screenshots at most")
        for (own, h) in zip(now.own, now.h) { check(own.pictures >= h.pictures, "no screenshot is missing") }
        before = now
    }
    check(extended == 9, "of 12 requests, all but 3 extend the one before: \(extended)")

    // A question beside the task extends its last request, and the next step still does.
    let aside = steady.aside(history + [.user([.jpeg(image(0, "whole")), .text("Which one is late?")])])
    check(kept(before.own, aside) == before.own.count && aside.count == before.own.count + 1, "a side question reads only itself")
    // The same step asked again, with the user's words.
    var again = history
    again[again.count - 1].closingText = "\nstep 13\nThe user says: only the late ones\n</observation>"
    let asked = steady.next(again)
    check(asked.last == again.last && kept(before.own, asked) == before.own.count - 1, "asked again, only the last observation changes")
    // Whatever else changes is never sent as it was.
    let shorter = Array(history.prefix(2) + history.suffix(4))
    check(steady.next(shorter) == shorter, "dropped steps are gone")
    _ = steady.next(history)
    WorkingMemory.forgetScreens(&history)
    check(steady.next(history) == history, "another task: what the screens said is forgotten")
    check(!steady.extends, "a refused request has nothing more to leave out there")

    // From the Finder to a page and back: the tools of both, in the same order, are read once.
    func names(_ tools: [[String: Any]]) -> [String] { tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String } }
    let finder = HoloTools.schemas(for: "sort my downloads", finder: true), page = HoloTools.schemas(for: "sort my downloads \(task) top")
    var moving = SteadyPrompt()
    let first = names(moving.tools(finder)), second = names(moving.tools(page)), third = names(moving.tools(finder))
    check(first == names(finder) && Set(first).isStrictSuperset(of: FinderFiles.tools), "the first request has the tools of its app")
    check(second.starts(with: first) && second.count > first.count, "the tools of the Finder stay, the new ones come last: \(second)")
    check(third == second && Set(third).count == third.count, "back in the Finder nothing changes, and no tool is there twice")
    var changed = page
    changed[0]["function"] = ["name": names(page)[0], "description": "new"]
    check((moving.tools(changed)[0]["function"] as? [String: Any])?["description"] as? String == "new", "a tool that changed is sent as it is now")

    var plain = SteadyPrompt()
    plain.pictures = 0
    _ = plain.next(before.h)
    check(plain.aside(before.h + [.user("Why?")]) == before.h + [.user("Why?")], "none kept: always the history as it stands")
}
