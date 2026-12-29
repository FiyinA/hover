import ApplicationServices
import Foundation

/// cmd+f in a web page, in the background. The browser's own search bar does not open there, and Holo then scrolled up and down until its
/// time was over. So the words that follow are looked for in the page itself, and the first place that has them is brought into view.
struct PageSearch {
    var words = "", found: [PageElement] = [], at = 0
    /// Nothing but the words was sent yet: a first return stays at the first place, as "write, then submit" means that one.
    var isNew = true

    static let ready = "the search of the page is open: write the words to find"
    static let nowhere = "found nowhere: "
    /// Said when the whole page was read.
    static let whole = " is not in the page as it is loaded now"

    /// `names`: the places that have the words, in the order of the page.
    static func note(_ words: String, names: [String], at: Int, cut: Bool, seen: Bool = true, isOpen: Bool = true) -> String {
        func short(_ s: String) -> String { "“" + (s.count > 60 ? s.prefix(60) + "…" : s) + "”" }
        guard names.indices.contains(at) else {
            return nowhere + short(words) + (cut ? " is not in the part of the page that was read, which is too long" : whole)
                + ". Check the spelling. Some pages load more at their end."
        }
        let place = short(names[at]) + (seen ? " is now in view" : " is in the page, but did not come into view: scroll to it")
        guard names.count > 1 else { return "found: " + place + ", the only place with " + short(words) }
        let others = names.enumerated().filter { $0.offset != at }.prefix(5).map { short($0.element) }
        return "found: " + place + ", place \(at + 1) of \(names.count) with " + short(words) + ". Others: " + others.joined(separator: ", ")
            + (names.count > 6 ? "…" : "") + (isOpen ? ". Return goes to the next one" : "")
    }
}

extension Executor {
    /// Nil: this command is not for the search of a page.
    func searchInPage(_ command: Command, target: BackgroundTarget) async throws -> String? {
        switch command {
        case .press(let keys, _) where keys.count == 2 && keys[1] == "f" && KeyMap.modifier(keys[0])?.flag == .maskCommand:
            guard Browser.isBrowser(target.name) else { return nil }
            backgroundSearch = PageSearch()
            return PageSearch.ready
        case .type(let text), .typeReplacing(let text), .typeAppending(let text):
            guard backgroundSearch != nil else { return nil }
            let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return PageSearch.ready }
            let (found, cut) = try await places(of: words, target: target)
            backgroundSearch = PageSearch(words: words, found: found)
            return await showFound(cut: cut, target: target)
        case .press(let keys, let count):
            guard var search = backgroundSearch else { return nil }
            if keys == ["escape"] || keys == ["esc"] {
                backgroundSearch = nil
                return "the search is closed"
            }
            guard keys == ["return"] || keys == ["enter"] || (keys.count == 2 && keys[1] == "g") else {
                // cmd+l, then an address: these words are not for the search.
                backgroundSearch = nil
                return nil
            }
            guard !search.words.isEmpty else { return PageSearch.ready }
            if !search.found.isEmpty { search.at = (search.at + (search.isNew ? count - 1 : count)) % search.found.count }
            search.isNew = false
            backgroundSearch = search
            return await showFound(cut: false, target: target)
        default: return nil
        }
    }

    /// Where the page has these words. Never in a window hidden from Holo.
    private func places(of words: String, target: BackgroundTarget) async throws -> (found: [PageElement], cut: Bool) {
        let pid = target.pid
        let read = await Task.detached(priority: .userInitiated) { () -> (page: PageElements?, hidden: Bool) in
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            for attempt in 0..<4 {
                if attempt > 0 { Thread.sleep(forTimeInterval: 0.4) }  // a browser builds this view of a page when first asked
                // The window read is the one checked: it can be on another desktop than the one Holo sees.
                guard let window = AXRead.node(app, kAXFocusedWindowAttribute) else { continue }
                if HiddenWindows.hides(window) { return (nil, true) }
                guard let page = PageElements.read(window: window, seconds: 4), !page.elements.isEmpty else { continue }
                return HiddenWindows.hides(window) ? (nil, true) : (page, false)
            }
            return (nil, false)
        }.value
        try Task.checkCancellation()
        guard let page = read.page else {
            backgroundSearch = nil
            throw InputError(
                read.hidden
                    ? "\(target.name) shows a private or sensitive page, hidden from you: nothing was read."
                    : "This page cannot be searched in the background. Scroll to its end instead.")
        }
        // A link and the text inside it are one place.
        var found: [PageElement] = []
        for e in page.elements where e.says(words) && !(e.role == "text" && found.last?.name == e.name) { found.append(e) }
        return (found, page.cut)
    }

    /// A name of the user's that Holo took another for, or said is not there: brought into view when the page has it. Nil when it has not.
    func bringIntoView(_ names: [String]) async -> String? {
        guard let target = background, !target.windowless, Browser.isBrowser(target.name), !names.isEmpty else { return nil }
        for name in names {
            guard let (found, cut) = try? await places(of: name, target: target), !found.isEmpty else { continue }
            backgroundSearch = PageSearch(words: name, found: found)
            defer { backgroundSearch = nil }
            return await showFound(cut: cut, isOpen: false, target: target)
        }
        return nil
    }

    private func showFound(cut: Bool, isOpen: Bool = true, target: BackgroundTarget) async -> String? {
        guard let search = backgroundSearch else { return nil }
        var seen = true
        if search.found.indices.contains(search.at) {
            let place = await PageElements.reveal(search.found[search.at])
            let app = AXUIElementCreateApplication(target.pid)
            AXUIElementSetMessagingTimeout(app, AXTarget.timeout)
            if let window = AXRead.node(app, kAXFocusedWindowAttribute).flatMap(AXRead.rect) { seen = place.map { window.intersects($0) } ?? false }
        }
        log?.event("pageSearch", ["found": search.found.count, "at": search.at, "seen": seen])
        return PageSearch.note(
            search.words, names: search.found.map { $0.name.isEmpty ? $0.value ?? "" : $0.name }, at: search.at, cut: cut, seen: seen, isOpen: isOpen)
    }
}
