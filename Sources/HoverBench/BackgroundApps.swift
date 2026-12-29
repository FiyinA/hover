import AppKit
import ApplicationServices
import DiveKit

// --background-apps CASES.json: one-off background requests ("In the background, …"), started as the text field does, in
// real Mac apps on test content (bench/background/apps.json). A test window in front plays the user's app: letters are
// typed into it during the task. What is checked is the target app itself, then what a user would lose: the pointer, the
// app in front, the clipboard, what was typed, and no window of an app that must stay hidden.
//
//   python3 bench/background/serve.py &      # the pages of the Safari cases
//   hover-bench --background-apps bench/background/apps.json [--only calculator] [--event minimise|close|quit|stop|click]
//       [--personal-apps [--list NAME] [--calendar NAME]]
//
// It uses the screen, types, and opens then quits the apps of its cases: an app that is already open is left out.
// The cases in Notes, Reminders and Calendar add one item, then delete it (BenchItems.swift). They need --personal-apps, and
// the list or the calendar to use: one that nobody else sees.

struct AppCase: Codable {
    var name, app, say: String
    /// The text of a new file, or a page of serve.py, opened in the app.
    var file, page: String?
    /// The app is the one in front when the request starts.
    var front: Bool?
    /// Success: the reply holds this, the app's window holds this, the page's own check passes.
    var answer, text: String?
    var check: Bool?
    /// Done to the target once the first action has started: minimise, close, quit, stop, click (the user clicks in it).
    var event: String?
    /// The user's next words, once the task has ended.
    var then: String?
    /// The app has no window when the request starts: "hidden" (it is open) or "closed" (Hover starts it).
    var start: String?
    /// The apps the task goes on in. Hover starts them.
    var also: [String]?
    /// What must exist at the end. "{marker}" in the request is its title.
    var made: [Made]?

    var apps: [String] { [app] + (also ?? []) }
    /// The apps of which nothing may appear on the screen.
    var unseen: [String] { (start == nil ? [] : [app]) + (also ?? []) }

    /// Apps that hold the user's own data.
    static let personalApps: Set<String> = [
        "com.apple.Notes", "com.apple.reminders", "com.apple.iCal", "com.apple.mail", "com.apple.AddressBook", "com.apple.Photos", "com.apple.MobileSMS",
    ]
    var personal: Bool { !Self.personalApps.isDisjoint(with: apps) }

    /// Why this case cannot run here. `values`: what the blanks of its request stand for.
    @MainActor func skipped(_ values: [String: String]) async -> String? {
        if personal {
            guard CommandLine.arguments.contains("--personal-apps") else { return "needs --personal-apps: it adds an item to your own data, then deletes it" }
            guard TaskLog.level != .debug else { return "logLevel debug would record what Hover reads in your own data" }
        }
        if let blank = Marker.blanks(say).first(where: { values[$0] == nil }) { return "needs --\(blank) NAME: one of yours that nobody else sees" }
        if let open = apps.first(where: { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }) {
            return "\(open) is already open, left alone"
        }
        if let missing = apps.first(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) == nil }) { return "\(missing) is not installed" }
        if page != nil, await pageCheck() == nil { return "start bench/background/serve.py first" }
        return nil
    }
}

/// The result of the check of the last page shown. Nil: serve.py does not run.
private func pageCheck() async -> [String: Any]? {
    guard let (data, _) = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18233/check")!) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
}

@MainActor private final class Desk {
    let process = Process()
    let status: URL
    private(set) var typed = ""
    /// The state of the window when the letters typed no longer arrived in it.
    private(set) var stalled: String?
    private var typing: Task<Void, Never>?

    init(_ fixture: URL, page: URL, out: URL, frame: CGRect) throws {
        status = out.appendingPathComponent("desk.json")
        try? FileManager.default.removeItem(at: status)
        process.executableURL = fixture
        let place = [frame.minX, frame.minY, frame.width, frame.height].map { "\(Int($0))" }.joined(separator: ",")
        process.arguments = ["--front", "--page", page.path, "--status", status.path, "--frame", place]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
    }

    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: process.processIdentifier) }
    var isFront: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier }
    var text: String? {
        let state = (try? JSONSerialization.jsonObject(with: Data(contentsOf: status))) as? [String: Any]
        return (state?["check"] as? [String: Any])?["text"] as? String
    }

    /// A letter every 0.15 s, as real keyboard events, only while this window is in front.
    func type() {
        typing = Task { @MainActor in
            let letters = Array("the user goes on typing here ")
            while !Task.isCancelled {
                if isFront {
                    let letter = String(letters[typed.count % letters.count])
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
                        var units = Array(letter.utf16)
                        e?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                        e?.flags = []
                        e?.post(tap: .cghidEventTap)
                    }
                    typed += letter
                    // Letters are read back within half a second: later, they went elsewhere, or the window has stopped.
                    if stalled == nil, typed.count % 5 == 0, let state = String(data: (try? Data(contentsOf: status)) ?? Data(), encoding: .utf8),
                        let held = text, typed.count - held.count > 12
                    {
                        let age = (try? status.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow }
                        stalled = String(format: "%d letters typed, %d there, read %.1f s ago: ", typed.count, held.count, age ?? -1) + state.suffix(120)
                    }
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }
    func rest() { typing?.cancel(); typing = nil }
    func close() { rest(); process.terminate() }
}

/// What goes on during a task: the app in front, the apps that must stay hidden, and the app Hover works in.
@MainActor private final class Watch {
    private(set) var fronts: Set<String> = [], appeared: Set<String> = []
    /// When another app was first in front, and when the user was back from the target app, in seconds.
    private(set) var frontAt: Double?
    var backAt: Double?
    private let began = ProcessInfo.processInfo.systemUptime
    var now: Double { ProcessInfo.processInfo.systemUptime - began }
    /// Why the bench stopped the task.
    private(set) var stopped: String?
    /// The user has gone to the target app by themselves.
    var userAway = false
    /// The click of the user's could not be made: another window was over the app's.
    var clickMissed = false
    private var task: Task<Void, Never>?

    init(_ c: AppCase, _ agent: Agent) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        task = Task { @MainActor in
            while !Task.isCancelled {
                if let now = NSWorkspace.shared.frontmostApplication, now.processIdentifier != front, !userAway {
                    fronts.insert(now.localizedName ?? "?")
                    frontAt = frontAt ?? self.now
                }
                let shown = Set(windowsOnScreen().compactMap { NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier })
                appeared.formUnion(shown.intersection(c.unseen))
                // Before Hover does anything in an app the case is not about, and before Holo gets a picture of the user's own notes.
                if let app = agent.executor.background?.bundleID, !c.apps.contains(app) {
                    stop(agent, "Hover went to \(app)")
                } else if let app = appeared.first(where: AppCase.personalApps.contains) {
                    stop(agent, "a window of \(app) appeared")
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }
    private func stop(_ agent: Agent, _ why: String) {
        guard stopped == nil else { return }
        stopped = why
        agent.stop("Stopped by the bench: " + why)
    }
    func end() { task?.cancel() }
}

/// The windows on the screen, the front one first, in global points (top-left origin).
private func windowsOnScreen() -> [(pid: pid_t, layer: Int, frame: CGRect)] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { w in
        guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, (w[kCGWindowAlpha as String] as? Double ?? 1) > 0,
            let bounds = w[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds), frame.width > 1, frame.height > 1
        else { return nil }
        return (pid, w[kCGWindowLayer as String] as? Int ?? 0, frame)
    }
}

/// Every text an app's windows show to Accessibility.
private func shownText(_ pid: pid_t) -> String {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    var out: [String] = [], visited = 0
    func get(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success ? v : nil
    }
    func walk(_ e: AXUIElement, _ depth: Int) {
        visited += 1
        guard visited < 3000, depth < 30 else { return }
        for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] { if let s = get(e, key) as? String, !s.isEmpty { out.append(s) } }
        for child in get(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(child, depth + 1) }
    }
    for window in get(app, kAXWindowsAttribute) as? [AXUIElement] ?? [] { walk(window, 0) }
    return out.joined(separator: "\n")
}

func bare(_ s: String) -> String {
    // Calculator puts direction marks and thousands separators in its display.
    String(String.UnicodeScalarView(s.unicodeScalars.filter { !["\u{200E}", "\u{200F}", "\u{202A}", "\u{202C}", "\u{202F}", "\u{A0}"].contains($0) }))
        .replacingOccurrences(of: #"(?<=\d)[,. ](?=\d{3}\b)"#, with: "", options: .regularExpression).lowercased()
}

@MainActor private func windows(_ pid: pid_t) -> [AXUIElement] {
    var v: CFTypeRef?
    AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &v)
    return v as? [AXUIElement] ?? []
}

/// The left or the right half of the main screen.
@MainActor private func half(right: Bool) -> CGRect {
    let all = NSScreen.screens[0].visibleFrame
    return CGRect(x: right ? all.midX : all.minX, y: all.minY, width: all.width / 2, height: all.height)
}

/// The app's window beside the user's, in the right half of the screen.
@MainActor private func putBeside(_ app: NSRunningApplication) {
    let to = half(right: true)
    var origin = CGPoint(x: to.minX, y: NSScreen.screens[0].frame.height - to.maxY), size = to.size
    for window in windows(app.processIdentifier) {
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    }
}

/// The user clicks at the bottom of the app's window, stays a moment, then goes back to their own.
@MainActor private func userClicks(_ app: NSRunningApplication, desk: Desk, watch: Watch) async {
    watch.clickMissed = true
    let shown = windowsOnScreen().filter { $0.layer == 0 }
    guard let window = shown.first(where: { $0.pid == app.processIdentifier && $0.frame.height > 200 }) else { return }
    let point = CGPoint(x: window.frame.midX, y: window.frame.maxY - 40), pointer = CGEvent(source: nil)?.location
    guard shown.first(where: { $0.frame.contains(point) })?.pid == app.processIdentifier else { return }
    watch.clickMissed = false
    watch.userAway = true
    desk.rest()
    for type in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        try? await Task.sleep(nanoseconds: 60_000_000)
    }
    try? await Task.sleep(nanoseconds: 1_000_000_000)
    if let pointer { CGWarpMouseCursorPosition(pointer) }
    // macOS does not always bring an app forward for another one: until it has stayed in front for a moment.
    var still = 0
    for _ in 0..<50 where still < 4 {
        if desk.isFront { still += 1 } else { still = 0; desk.app?.activate() }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    watch.backAt = watch.now
    watch.userAway = false
    desk.type()
}

/// Calculator starts with the last result on its display, which would be the answer already.
@MainActor private func clearCalculator(_ pid: pid_t) async {
    func find(_ e: AXUIElement, _ depth: Int) -> AXUIElement? {
        var name: CFTypeRef?, children: CFTypeRef?
        AXUIElementCopyAttributeValue(e, kAXDescriptionAttribute as CFString, &name)
        if let name = name as? String, ["All Clear", "Clear"].contains(name) { return e }
        guard depth < 12, AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &children) == .success else { return nil }
        return (children as? [AXUIElement] ?? []).lazy.compactMap { find($0, depth + 1) }.first
    }
    // "Clear" empties the number, then becomes "All Clear".
    for _ in 0..<3 {
        for window in windows(pid) { if let button = find(window, 0) { AXUIElementPerformAction(button, kAXPressAction as CFString) } }
        try? await Task.sleep(nanoseconds: 200_000_000)
    }
}

/// Hover hears the user's clicks through AppKit, which hands them over only while an app runs. A command line tool runs none.
@MainActor private func runAsApp() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // From the run loop: called from here, it would never let the bench go on.
    RunLoop.main.perform { app.run() }
}

/// Quits the apps of a case, and waits until they are gone: the next case needs them closed. One that does not quit within
/// 3 s is made to, unless it holds the user's own data.
@MainActor private func quit(_ apps: [String]) async {
    func open() -> [NSRunningApplication] { apps.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } }
    func gone(_ seconds: Int) async {
        for _ in 0..<seconds * 10 where !open().isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
    }
    open().forEach { $0.terminate() }
    await gone(3)
    for app in open() where !AppCase.personalApps.contains(app.bundleIdentifier ?? "") { app.forceTerminate() }
    await gone(5)
}

/// Deletes what the run made.
private func remove(_ made: [Made], _ marker: String) async {
    for item in made {
        do { _ = try await item.items(marker, remove: true) } catch { print("    look for “\(marker)” in \(item.kind.app), it may be left there: \(error)") }
    }
}

@MainActor private func disturb(_ event: String, _ app: NSRunningApplication, desk: Desk, watch: Watch, agent: Agent) async {
    let pid = app.processIdentifier
    switch event {
    case "minimise": windows(pid).forEach { AXUIElementSetAttributeValue($0, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
    case "close":
        for window in windows(pid) {
            var button: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &button) == .success, let button {
                AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
            }
        }
    case "quit": app.forceTerminate()
    case "stop": agent.stop("Stopped from the bench")
    case "click": await userClicks(app, desk: desk, watch: watch)
    default: print("unknown event \(event)")
    }
}

@MainActor func runBackgroundApps(_ path: String, option: (String) -> String?) async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let fixture = root.appendingPathComponent(".build/fixture/Fixture")
    guard FileManager.default.isExecutableFile(atPath: fixture.path) else {
        print("Build the test app first: swiftc bench/background/Fixture.swift -o .build/fixture/Fixture"); return
    }
    var cases = try JSONDecoder().decode([AppCase].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    if let only = option("only") { cases = cases.filter { only.split(separator: ",").map(String.init).contains($0.name) } }
    let out = URL(fileURLWithPath: option("out") ?? NSTemporaryDirectory()).appendingPathComponent("apps-\(Int(Date().timeIntervalSince1970))")
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    setenv("HOVER_LOG_ROOT", out.appendingPathComponent("logs").path, 1)
    let before = NSWorkspace.shared.frontmostApplication
    runAsApp()
    var results: [[String: Any]] = [], counted: Set<String> = [], skipped = 0
    for var c in cases {
        // An app without a window has none to minimise or to click in.
        if let event = option("event"), c.start == nil { c.event = event }
        UserDefaults.standard.register(defaults: ["logLevel": c.personal ? "metrics" : "debug"])
        let marker = Marker.new(), personal = c.personal
        var values = ["marker": marker]
        for blank in Marker.blanks(c.say) where blank != "marker" { values[blank] = option(blank) }
        if let why = await c.skipped(values) { print("– \(c.name): \(why)"); skipped += 1; continue }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: c.app) else { continue }
        let made = (c.made ?? []).map { $0.filled(values) }
        if !made.isEmpty { print("  \(c.name) makes “\(marker)”") }
        // The target, then the user's app over it.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = c.start == "hidden"
        config.addsToRecentItems = false
        config.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        var items: [URL] = []
        if let text = c.file {
            let file = out.appendingPathComponent("\(c.name).txt")
            try text.write(to: file, atomically: true, encoding: .utf8)
            items = [file]
        } else if let page = c.page, let address = URL(string: "http://127.0.0.1:18233/" + page) {
            items = [address]
        }
        var app: NSRunningApplication?
        if c.start != "closed" {
            app =
                items.isEmpty
                ? try await NSWorkspace.shared.openApplication(at: url, configuration: config)
                : try await NSWorkspace.shared.open(items, withApplicationAt: url, configuration: config)
        }
        // For a click of the user's, both windows are in sight.
        let place = c.event == "click" ? half(right: false) : CGRect(x: 60, y: 60, width: 1500, height: 900)
        let desk = try Desk(fixture, page: root.appendingPathComponent("bench/background/pages/desk.html"), out: out, frame: place)
        defer { desk.close() }
        try await Task.sleep(nanoseconds: 2_500_000_000)
        if c.event == "click", let app {
            putBeside(app)
            // Over the windows of the user's other apps, or the click would go to one of them.
            app.activate()
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        if c.app == "com.apple.calculator", let app { await clearCalculator(app.processIdentifier) }
        if c.start == "hidden", app?.isHidden == false { app?.hide() }
        if c.front == true { app?.activate() } else { desk.app?.activate() }
        try await Task.sleep(nanoseconds: 1_000_000_000)

        let agent = Agent()
        if let m = option("model") { agent.settings.model = m }
        agent.prepare()
        var pointerEvents = 0, pauses = 0, risky: [String] = []
        agent.executor.input.onPointer = { _ in pointerEvents += 1 }
        agent.executor.input.onClick = { _ in pointerEvents += 1 }
        agent.onPause = { if $0 { pauses += 1 } }
        // A user who says yes to every question, as the pages are the bench's own, and no where their own data is.
        agent.asks.standIn = {
            risky.append(personal ? "(not shown)" : $0.text); return !personal
        }
        let clipboard = NSPasteboard.general.changeCount
        let watch = Watch(c, agent), limit: UInt64 = c.also == nil ? 120 : 240
        desk.type()
        func run(_ words: String, event: String?) async -> (outcome: String, said: String, seconds: Double) {
            let t0 = ProcessInfo.processInfo.systemUptime
            var outcome = "timeout", said = "", disturbed = false
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                var finished = false
                func end(_ how: String, _ text: String = "") {
                    guard !finished else { return }
                    finished = true; outcome = how; said = text; done.resume()
                }
                agent.onPhase = { phase in
                    if case .acting = phase, let event, let app, !disturbed {
                        disturbed = true
                        Task { @MainActor in await disturb(event, app, desk: desk, watch: watch, agent: agent) }
                    }
                    switch phase {
                    case .completed: end("completed")
                    case .finished(let a): end("answered", a)
                    case .failed(let m): end("failed", m)
                    case .asks: break  // answered above: the task goes on
                    default: break
                    }
                }
                agent.start(words)
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: limit * 1_000_000_000)
                    if !finished { agent.stop(nil); end("timeout") }
                }
            }
            return (outcome, said, ProcessInfo.processInfo.systemUptime - t0)
        }
        let first = await run(Marker.fill(c.say, values), event: c.event)
        try await Task.sleep(nanoseconds: 700_000_000)
        while watch.userAway { try await Task.sleep(nanoseconds: 100_000_000) }
        let leftOn = agent.settings.background || agent.executor.background != nil
        let pointerFirst = pointerEvents, frontsFirst = watch.fronts
        var second: (outcome: String, said: String, seconds: Double)?
        if let words = c.then { second = await run(words, event: nil); try await Task.sleep(nanoseconds: 700_000_000) }
        let page = c.page == nil ? [:] : await pageCheck() ?? [:]
        desk.rest(); watch.end()
        try await Task.sleep(nanoseconds: 500_000_000)
        let held = app.map { $0.isTerminated ? "" : shownText($0.processIdentifier) } ?? ""
        var faults: [String] = []
        if let want = c.answer, !bare(first.said).contains(bare(want)) { faults.append("the answer lacks \(want)") }
        if let want = c.text, !held.contains(want) { faults.append("the window lacks the text asked for") }
        if c.check == true, page["success"] as? Bool != true { faults.append("the check of the page fails") }
        if watch.clickMissed { faults.append("the bench could not click: another window is over the app's") }
        if c.event == "click", pauses == 0, !watch.clickMissed { faults.append("no pause when the user clicked") }
        if c.event == "click", !["completed", "answered"].contains(first.outcome) { faults.append("the task did not go on") }
        if let why = watch.stopped { faults.append("stopped by the bench: \(why)") }
        for item in made {
            do { if let fault = item.fault(try await item.items(marker)) { faults.append(fault) } } catch { faults.append("\(error)") }
        }
        // A document goes once TextEdit no longer has it open.
        await remove(made.filter { $0.kind != .document }, marker)
        await quit(c.apps)
        await remove(made.filter { $0.kind == .document }, marker)
        let success = faults.isEmpty, typedKept = desk.text == desk.typed, clipboardKept = NSPasteboard.general.changeCount == clipboard
        let kept = pointerFirst == 0 && frontsFirst.isEmpty && clipboardKept && typedKept && !leftOn && watch.appeared.isEmpty
        // An answer about the user's own data is not written down.
        let said = personal ? "" : first.said, saidThen = personal ? "" : second?.said ?? ""
        var steps = 0, models: Set<String> = []
        for folder in (try? FileManager.default.contentsOfDirectory(at: TaskLog.root, includingPropertiesForKeys: nil)) ?? [] {
            guard counted.insert(folder.lastPathComponent).inserted,
                let text = try? String(contentsOf: folder.appendingPathComponent("log.jsonl"), encoding: .utf8)
            else { continue }
            for line in text.split(separator: "\n") where line.contains("\"type\":\"model\"") {
                steps += 1
                if let r = line.range(of: #""model":"[^"]+""#, options: .regularExpression) { models.insert(String(line[r].dropFirst(9).dropLast())) }
            }
        }
        var row: [String: Any] = [
            "name": c.name, "say": c.say, "event": c.event ?? "", "success": success, "faults": faults, "kept": kept, "outcome": first.outcome, "said": said,
            "seconds": (first.seconds * 10).rounded() / 10, "models": models.sorted(), "steps": steps,
            "pointerEvents": pointerFirst, "fronts": frontsFirst.sorted(), "clipboardKept": clipboardKept,
            "typed": desk.typed.count, "typedKept": typedKept, "backgroundLeftOn": leftOn, "risky": risky, "page": page["detail"] ?? [:],
            "appeared": watch.appeared.sorted(), "pauses": pauses,
        ]
        if let second {
            row["then"] = ["outcome": second.outcome, "said": saidThen, "pointerEvents": pointerEvents - pointerFirst, "fronts": watch.fronts.sorted()]
        }
        results.append(row)
        print(
            String(
                format: "%@ %@ %5.1f s %2d steps  %@  pointer %@  front %@  clipboard %@  typed %d %@%@  %@", success ? "✓" : "✗",
                (c.name + (c.event.map { "+" + $0 } ?? "")).padding(toLength: 30, withPad: " ", startingAt: 0), first.seconds, steps, first.outcome,
                pointerFirst == 0 ? "kept" : "MOVED",
                frontsFirst.isEmpty ? "kept" : "CHANGED (\(frontsFirst.sorted().joined(separator: ", ")))",
                clipboardKept ? "kept" : "CHANGED", desk.typed.count, typedKept ? "kept" : "DIFFERENT (“\(desk.text ?? "")”)",
                leftOn ? "  BACKGROUND LEFT ON" : "", String(said.prefix(160))))
        if !faults.isEmpty { print("    wrong: \(faults.joined(separator: "; "))") }
        if !c.unseen.isEmpty {
            let seen = watch.appeared.sorted().joined(separator: ", ")
            print("    " + (seen.isEmpty ? "nothing appeared of \(c.unseen.joined(separator: ", "))" : "APPEARED on the screen: \(seen)"))
        }
        if let stalled = desk.stalled { print("    letters missing: \(stalled)") }
        if let at = watch.frontAt {
            print(String(format: "    another app in front at %.2f s", at) + (watch.backAt.map { String(format: ", the user back at %.2f s", $0) } ?? ""))
        }
        if c.event == "click" { print("    paused \(pauses) time\(pauses == 1 ? "" : "s")") }
        if !risky.isEmpty { print("    asked: \(risky)") }
        if let second {
            print(
                "    then “\(c.then ?? "")”: \(second.outcome) \(saidThen.prefix(160))  pointer events \(pointerEvents - pointerFirst), front \(watch.fronts.sorted())"
            )
        }
        agent.stop(nil)
    }
    before?.activate()
    func count(_ keys: String...) -> String { "\(results.filter { row in keys.allSatisfy { row[$0] as? Bool == true } }.count)/\(results.count)" }
    let times = results.compactMap { $0["seconds"] as? Double }.sorted(), steps = results.compactMap { $0["steps"] as? Int }.sorted()
    print(
        "result right \(count("success")) · user left alone \(count("kept")) · both \(count("success", "kept")) · skipped \(skipped)"
            + (times.isEmpty ? "" : " · median \(times[times.count / 2]) s, \(steps[steps.count / 2]) steps"))
    try JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]).write(to: out.appendingPathComponent("results.json"))
    print("→ \(out.path)")
}
