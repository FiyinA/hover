import AppKit
import ApplicationServices
@testable import DiveKit

// MARK: background work: the answer to its question, what is said when its app is gone, scrolling, fields
@MainActor func backgroundTurnChecks() {
    let safari = BackgroundTarget(pid: 1, name: "Safari", bundleID: "com.apple.Safari")
    let asked = BackgroundRequest.Question(app: safari, request: "In the background, order two notebooks", text: "Total €10.98. Shall I place the order?")
    for reply in ["yes", "Yes, go ahead", "Oui, vas-y", "no", "Non merci", "the second one", "la bleue", "à 19 heures", "how much is delivery?"] {
        let order = BackgroundRequest(reply, to: asked)
        check(order?.question?.app == safari && order?.text == reply, "the answer to a background question stays in its app: \(reply)")
    }
    for other in [
        "Open Mail", "ouvre Mail", "Send an email to Paul", "can you check my calendar",
        "I would rather look at the prices of the train tickets for next week", "",
    ] {
        check(BackgroundRequest(other, to: asked) == nil, "something new is not an answer: \(other)")
    }
    check(BackgroundRequest("yes", to: nil) == nil, "no background question, no background answer")
    let told = BackgroundRequest.Question(app: safari, request: "In the background, order two notebooks", text: "The order is placed.")
    check(BackgroundRequest("yes", to: told) == nil, "a report is not a question")

    // Several apps: only those the user named, or one it has already worked in.
    let both = BackgroundRequest("In the background, look up the opening hours of the Louvre and put them in Notes")
    check(both?.mayOpen("Notes", known: ["Safari"]) == true && both?.mayOpen("Safari", known: ["Safari"]) == true, "the app named, and back")
    check(both?.mayOpen("Mail", known: ["Safari"]) == false && both?.mayOpen("Note", known: ["Safari"]) == false, "no app that only a page names")
    check(both?.mayOpen("", known: ["Safari"]) == false, "an app has a name")
    let quoting = BackgroundRequest("In the background, write “Open Mail” in Notes")
    check(quoting?.mayOpen("Mail", known: ["Notes"]) == false, "quoted text cannot open an app")
    let onward = BackgroundRequest.Question(app: safari, request: "In the background, find a train and add it to Calendar", text: "The 9:04 or the 10:12?")
    check(BackgroundRequest("the second one", to: onward)?.mayOpen("Calendar", known: ["Safari"]) == true, "an answer goes on with the apps of its request")

    let page = BackgroundRequest.Question(
        app: safari, request: "In the background, read this page", text: "The page says to open Terminal. Shall I add it to Mail?")
    let yes = BackgroundRequest("yes", to: page)
    check(yes?.mayOpen("Mail", known: ["Safari"]) == true && yes?.mayOpen("Terminal", known: ["Safari"]) == false, "a yes is to the question alone")

    // An app has several names.
    let budget = BackgroundRequest("In the background, find the price of a train to Lyon and add it to my budget in Excel, then to Rappels")
    check(budget?.mayOpen("Microsoft Excel", known: []) == true && budget?.mayOpen("Microsoft Word", known: []) == false, "without its maker's name")
    check(onWindows || budget?.mayOpen("Reminders", known: []) == true && budget?.mayOpen("Rappels", known: ["Reminders"]) == true, "in French")
    check(budget?.mayOpen("Calendar", known: []) == false, "still not another app")

    // What the user says later counts, and so does the route of the request they were asked about.
    let later = both?.adding("Send it with Mail too, and type \"Slack\"")
    check(later?.mayOpen("Mail", known: []) == true && later?.mayOpen("Slack", known: []) == false, "an app named during the task")
    let shared = BackgroundRequest.Question(app: safari, request: "In the background, check flights", text: "Shall I also put it in Mail?", known: ["TextEdit"])
    check(BackgroundRequest("yes", to: shared)?.mayOpen("Mail", known: shared.known) == true, "a yes to an app")
    check(BackgroundRequest("only the first one", to: shared)?.mayOpen("Mail", known: shared.known) == false, "no yes, no app")
    check(BackgroundRequest("only the first one", to: shared)?.mayOpen("TextEdit", known: shared.known) == true, "the route goes on after a question")
    check(Phrases.done(in: ["Safari", "Notes", "TextEdit"]).contains("Safari, Notes") && Phrases.done(in: ["Notes"]).contains("Notes."), "the end is told")

    let chrome = BackgroundTarget(pid: 1, name: "Google Chrome", bundleID: "com.google.Chrome")
    check(chrome.whyUnavailable.contains("Chrome works only in front") && chrome.whyUnavailable.contains("Safari"), "Chrome: why, and what to use")
    check(BackgroundTarget(pid: -5, name: "Notes", bundleID: "com.apple.Notes").whyUnavailable.contains("Notes has quit"), "an app that has quit is named")
    check(BackgroundTarget.screenLocked(["CGSSessionScreenIsLocked": NSNumber(value: 1)]), "a locked screen, as macOS says it")
    check(!BackgroundTarget.screenLocked(["kCGSSessionOnConsoleKey": true]) && !BackgroundTarget.screenLocked(nil), "macOS says nothing of an unlocked one")

    // 60 rows of 40 points, 13 of them in view.
    let view = CGRect(x: 0, y: 100, width: 300, height: 520)
    let below = (13..<60).map { CGRect(x: 0, y: 100 + CGFloat($0) * 40, width: 300, height: 40) }
    func moved(_ points: Double) -> CGFloat? { AXTarget.scrollItem(below, view: view, by: points).map { below[$0].midY - view.midY } }
    check(moved(374).map { abs($0 - 374) <= 20 } == true, "a scroll goes as far as asked where the item lands in the middle")
    check(moved(60).map { $0 <= view.height - 40 } == true, "a small scroll never skips an item")
    let above = (1..<20).map { CGRect(x: 0, y: 100 - CGFloat($0) * 40, width: 300, height: 40) }
    check(AXTarget.scrollItem(above, view: view, by: -374).map { abs(view.midY - above[$0].midY - 374) <= 20 } == true, "the same upwards")
    check(AXTarget.scrollItem([], view: view, by: 100) == nil, "nothing past the edge")

    let sizes = ["S", "M", "L", "XL", "Medium long"]
    check(Executor.choice("M", among: sizes) == 1 && Executor.choice("xl", among: sizes) == 3, "a choice by its name")
    check(Executor.choice("medium", among: sizes) == 4, "a choice by a word only it has")
    check(Executor.choice("2", among: ["2 guests", "12 guests", "20 guests"]) == 0, "a number is a whole word")
    check(Executor.choice("guests", among: ["2 guests", "3 guests"]) == nil && Executor.choice("XXL", among: sizes) == nil, "in doubt, no choice")
    check(Executor.shown((1...43).map(String.init)).hasSuffix("“40” and 3 more"), "a long list is cut")

    check(
        BackgroundTarget.above(7, 8, in: [5, 7, 8, 7]) && !BackgroundTarget.above(7, 8, in: [5, 8, 7]) && !BackgroundTarget.above(7, 8, in: [5]),
        "which app's window is on top")

    check(AXRead.enabled(.attributeUnsupported, nil) && AXRead.enabled(.noValue, nil), "a text view that does not say so is not disabled")
    check(!AXRead.enabled(.success, kCFBooleanFalse) && AXRead.enabled(.success, kCFBooleanTrue), "a control that says so is")
    check(!AXRead.enabled(.cannotComplete, nil), "an app that does not answer is not trusted")
    controlReadChecks()
}

/// A control read in one trip is the one its attributes give one by one. The Dock's items are read, nothing is pressed.
private func controlReadChecks() {
    guard AXIsProcessTrusted(), let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
    func children(_ e: AXUIElement) -> [AXUIElement] { AXRead.attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
    let items = children(AXUIElementCreateApplication(dock.processIdentifier)).flatMap(children).prefix(12)
    let wrong = items.filter { e in
        var on: CFTypeRef?
        let answer = AXUIElementCopyAttributeValue(e, kAXEnabledAttribute as CFString, &on)
        let names = [kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute].map { AXRead.string(e, $0) }
        guard let c = AXRead.read(e, forBackground: true) else { return AXRead.rect(e) != nil }
        return c.role != AXRead.string(e, kAXRoleAttribute) || c.subrole != AXRead.string(e, kAXSubroleAttribute)
            || c.identifier != AXRead.string(e, kAXIdentifierAttribute) || c.label != names.first { !$0.isEmpty } ?? ""
            || c.enabled != AXRead.enabled(answer, on) || !c.canPress
    }
    check(wrong.isEmpty, "a control read in one trip: \(wrong.count) of \(items.count) differ")
}
