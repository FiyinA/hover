import AppKit

/// An explicit instruction applies only to the current utterance. Keep the original
/// request in the plan so resuming a task can never lose the background constraint.
struct BackgroundRequest {
    /// Background work is for the Mac. Elsewhere a request for it is still heard, to say so: doing it in front would take the screen
    /// that the user wanted to keep.
    static let isAvailable: Bool = {
        #if os(macOS)
            return true
        #else
            return false
        #endif
    }()
    /// What to say where it is not.
    var macOnly: String {
        text.localizedCaseInsensitiveContains("arrière") || SpokenLanguage.of(text) == "fr"
            ? "Le travail en arrière-plan n’existe que sur Mac. Redemande-le sans « en arrière-plan », et j’utiliserai l’écran."
            : "Working in the background is only on the Mac. Ask again without “in the background”, and I will use the screen."
    }

    private(set) var text: String
    private var unquoted: String

    init?(_ request: String) {
        let current = request.components(separatedBy: "\n(Before this").first ?? request
        // Most voice partials need no parsing at all.
        let lower = current.lowercased()
        let english = ["background", "while", "without", "fond", "plan", "sans", "pendant"].contains(where: lower.contains)
        let others = BackgroundWords.rows(for: BackgroundWords.fold(current))
        guard english || !others.isEmpty else { return nil }
        let plain = Self.unquoted(current)
        let asked = english ? Self.asked(in: plain, quoting: plain != current) : nil
        let words = others.isEmpty ? "" : BackgroundWords.words(plain)
        // "In background" is Italian too, and "en background" Spanish: then the rest of the sentence tells whose "not" and "put" count.
        let other = others.lazy.compactMap { row in
            row.asked(in: words, quoting: plain != current).flatMap { asked == nil || SpokenLanguage.of(plain) == row.code ? $0 : nil }
        }.first
        guard other ?? asked ?? false else { return nil }
        text = current
        unquoted = plain
    }

    /// The quotes of every language: „…“, ”…”, »…« and 「…」 beside those of English and French.
    private static func unquoted(_ text: String) -> String {
        ReplyPolicy.unquoted(text.replacingOccurrences(of: "„[^“”]*[“”]|「[^」]*」|『[^』]*』", with: " ", options: .regularExpression))
            .replacingOccurrences(of: #"”[^”]*”|»[^«]*«|‚[^‘’]*[‘’]|(?<!\w)['‘][^'’]+['’](?!\w)"#, with: " ", options: .regularExpression)
    }

    /// Whether English or French words ask for work in the background; nil when there are none.
    private static func asked(in plain: String, quoting: Bool) -> Bool? {
        let said = Agent.intentKey(plain).folding(options: .diacriticInsensitive, locale: nil)
        let words = placed.reduce(said) { $0.replacingOccurrences(of: $1, with: " ", options: .regularExpression) }
        func matches(_ pattern: String) -> Bool { words.range(of: pattern, options: .regularExpression) != nil }

        guard asks(said) else { return nil }
        // Mentions of a background, quoted content, and negative instructions
        // are not permission to launch an app.
        guard asks(words),
            !matches(#"\b(?:don t|dont|never|not|pas|jamais) (?:\w+ ){0,6}(?:background|arriere ?plan|fond|while i|without|sans)\b"#),
            !matches(#"\b(?:in (?:the )?background of|en fond d ecran)\b"#),
            !matches(
                #"^(?:what s|what is|who is|what is running|what s running|qu est ce qui (?:est|tourne)) (?:in (?:the )?background|en (?:arriere plan|fond))\b"#
            ),
            !matches(#"^(?:play|put on|keep playing|joue|mets (?:du|de la)) .*\b(?:in (?:the )?background|en (?:fond|arriere ?plan))$"#),
            quoting
                || !matches(
                    #"^(?:type|write|dictate|say|translate|ecris|tape|traduis) (?:the words |the phrase |les mots )?(?:in (?:the )?background|en (?:arriere plan|fond))$"#
                )
        else { return false }
        return true
    }

    private static func asks(_ words: String) -> Bool {
        [
            #"\b(?:in (?:the )?background|as a background task|en (?:arriere ?plan|background|(?:tache de )?fond))\b"#,
            #"^(?:background task|tache de fond)\b"#,
            #"\b(?:while i (?:keep |continue )?work(?:ing)?|pendant que je (?:continue de )?travaille)\b"#,
            #"\bwithout (?:taking (?:over |control of )?|using |moving )my (?:screen|mouse|cursor|pointer)\b"#,
            #"\bsans (?:prendre|utiliser|bouger) (?:ma|la) souris\b"#,
        ].contains { words.range(of: $0, options: .regularExpression) != nil }
    }

    /// "Put this picture in the background" is about what is behind the rest of a page. What is placed tells, when nothing else says where it
    /// goes: "put my notes in order in the background" is work. In doubt it is work too, and the user keeps the mouse.
    private static let placed = [
        #"\b(?:put|place|move|insert|add|paste)(?: (?!(?:and|then|of|for|about|in|on|to|with|from|together|back|up|away)\b)\w+){0,4}"#
            + #" (?:images?|pictures?|pics?|photos?|photographs?|videos?|logos?|icons?|drawings?|illustrations?|screenshots?|shapes?|rectangles?|squares?"#
            + #"|circles?|ovals?|triangles?|stars?|layers?|colou?rs?|gradients?|patterns?|textures?|watermarks?|windows?|music)"#
            + #"(?: (?:of|from|with|that|which|i|we|you)(?: (?!(?:and|then|in|on|into|onto|to|under|inside|at)\b)\w+)+)?"#
            + #" in (?:the )?background(?= (?:and|then)\b|$)"#,
        #"\b(?:met(?:s|tre|tez)|(?:de)?place[rz]?|passe[rz]?|insere[rz]?|ajoute[rz]?|colle[rz]?)(?: (?!(?:et|puis|de|du|des|d|en|dans|sur|a|au|aux)\b)\w+){0,3}"#
            + #" (?:images?|photos?|videos?|logos?|icones?|dessins?|illustrations?|captures?|formes?|rectangles?|carres?|cercles?|ovales?|triangles?"#
            + #"|etoiles?|calques?|couleurs?|degrades?|motifs?|textures?|filigranes?|fenetres?|musique)"#
            + #"(?: (?!(?:et|puis|en|dans|sur|sous|a|au|aux|chez|ensemble)\b)\w+)*"#
            + #" en (?:fond|arriere ?plan|background)(?= (?:et|puis)\b|$)"#,
    ]

    /// What a background task ended with: the answer is for its app, not for the one the user is in by then.
    struct Question {
        let app: BackgroundTarget
        let request: String
        let text: String
        /// The apps that request goes through, by name.
        var known: [String] = []
    }

    /// The request with what the user said since.
    func adding(_ words: String) -> BackgroundRequest {
        var more = self
        more.text += "\nThe user then said: " + words
        more.unquoted += " " + ReplyPolicy.unquoted(words)
        return more
    }
    private(set) var question: Question?

    init?(_ reply: String, to question: Question?) {
        guard let question, ReplyPolicy.asksBack(question.text), Self.answers(reply) else { return nil }
        text = reply
        unquoted = reply
        self.question = question
    }

    /// A yes, or a few words that start nothing new.
    static func answers(_ reply: String) -> Bool {
        let said = Agent.ownWords(reply)
        if OrderGate.approves(said) { return true }
        let words = Agent.normalize(said).folding(options: .diacriticInsensitive, locale: nil).split(separator: " ").map(String.init)
        let starts = ["ouvre", "ouvrez", "lance", "lancez", "cherche", "cherchez", "envoie", "envoyez", "joue", "jouez"]
        return (1...8).contains(words.count) && !Agent.isNewTask(said) && !starts.contains(words[0])
    }

    /// What a task needs when the user names no app ("check flights and write a summary"). Holo chooses these from the user's
    /// words alone, before it sees any page, and the app of each is chosen here: nothing it reads later can add one.
    enum Place: String, CaseIterable {
        case web, document, notes, calendar, reminders, mail, spreadsheet, files, contacts, photos, shortcuts, music

        var bundleIDs: [String] {
            switch self {
            case .web: return ["com.apple.Safari"]
            case .document: return ["com.apple.TextEdit"]
            case .notes: return ["com.apple.Notes"]
            case .calendar: return ["com.apple.iCal"]
            case .reminders: return ["com.apple.reminders"]
            case .mail: return ["com.apple.mail"]
            case .spreadsheet: return ["com.apple.Numbers", "com.apple.iWork.Numbers", "com.microsoft.Excel"]
            case .files: return ["com.apple.finder"]
            case .contacts: return ["com.apple.AddressBook"]
            case .photos: return ["com.apple.Photos"]
            case .shortcuts: return ["com.apple.shortcuts"]
            case .music: return ["com.spotify.client", "com.apple.Music"]
            }
        }
        /// The first one installed. Mail only for those who use it: another mail app has no account there.
        var url: URL? {
            if self == .mail, let used = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "mailto:")!),
                AppLauncher.identifier(used) != bundleIDs[0]
            {
                return nil
            }
            return bundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        }
        var app: String? { url?.deletingPathExtension().lastPathComponent }
        /// Of several apps for one place, the one whose name is no common word: "in Excel" is not any spreadsheet. "Numbers" and
        /// "Music" can be. Nil when it is not here and another one is.
        var brand: String? {
            guard let name = self == .spreadsheet ? "Excel" : self == .music ? "Spotify" : nil else { return nil }
            return AppLauncher.resolveExact(name) != nil || url == nil ? name : nil
        }
        func isApp(_ name: String) -> Bool { app.map { AppLauncher.names(of: name).contains(Agent.normalize($0)) } ?? false }
        /// The app and the tools it has, for Holo.
        var told: String? {
            guard let url, let app else { return nil }
            let tools = AppScript.hiddenTools(of: AppLauncher.identifier(url)).sorted()
            return "\(app) for the \(rawValue)" + (tools.isEmpty ? "" : " (there you get \(tools.joined(separator: ", ")))")
        }
    }

    enum Destination: Equatable { case place(Place), app(String), current }
    struct Route: Equatable {
        let destination: Destination
        let report: Bool
        /// Where the task goes on, in order.
        var then: [Place] = []
    }

    static let unclear = InputError("I couldn't select a background app. Name one supported app or ask for a web search.")
    static let tools = [
        HoloTools.tool(
            "background_target", "Choose one target for this background task.",
            [
                "target": ["type": "string", "enum": ["app", "current", "unclear"] + Place.allCases.map(\.rawValue)],
                "app": ["type": "string", "description": "Exact app name from the request for app, empty otherwise."],
                "report": ["type": "boolean", "description": "True for research or a requested answer, false for a simple action."],
                "then": [
                    "type": "array", "items": ["type": "string", "enum": Place.allCases.map(\.rawValue)],
                    "description":
                        "The other places where you must work now, in order. Empty when one is enough, and for what a reminder, an event or a note is about.",
                ],
            ], ["target", "app", "report", "then"])
    ]

    // Only the utterance goes to the router. No desktop frame, installed apps,
    // previous turns, or window titles. Ordinary requests skip this call entirely.
    func route(client: HoloClient, model: String) async throws -> Route {
        let instructions = """
            Select where the user's background request starts, and where it goes on. Call background_target once. \
            Use app when the user explicitly names the application to operate, including a named browser. \
            Copy its name verbatim. Use current only for an explicit reference to the current app or window. \
            Without a named application, choose the kind of place: web for online research, searches, prices and websites, \
            document for a text to write, notes, calendar, reminders, mail, spreadsheet, files, contacts, photos, \
            shortcuts (the user's own automations) or music. \
            When the task goes through several places, choose the one to start in, and list the others in then. \
            "Check flights and write a summary document" starts in web, then document. An answer to give the user needs no place. \
            Only list what the request needs, and leave out applications that the user names. \
            Never list what the user will do later: in "Remind me to pay the rent online" or "Add an event to fix the slides", the \
            words after "to" are the text of the reminder or the event, so then is empty. \
            A text to write is only document, unless the user asks to send it. \
            Use unclear for ambiguous or unsupported tasks, and for mere discussion of background work. \
            Set report for information the user wants back, including research. Never infer app names from topics.
            """
        var options = HoloClient.Options()
        options.model = model
        options.tag = "background-target"
        options.maxTokens = 256
        var calls: [HoloClient.ToolCall] = []
        var complete = false
        for try await event in client.stream(
            messages: [.system(instructions), .user(text)], tools: Self.tools, options: options)
        {
            switch event {
            case .toolCall(let call): calls.append(call)
            case .done(let finish, _): complete = finish == "tool_calls" || finish == "stop"
            default: break
            }
        }
        try Task.checkCancellation()
        guard complete, calls.count == 1 else { throw Self.unclear }
        return try parse(calls[0])
    }

    func parse(_ call: HoloClient.ToolCall) throws -> Route {
        let args = call.args
        guard call.name == "background_target", Set(args.keys).isSubset(of: ["target", "app", "report", "then"]),
            // Holo sometimes writes an empty list as "".
            let then = (args["then"] as? String == "" ? [String]() : args["then"] ?? [String]()) as? [String], then.allSatisfy({ Place(rawValue: $0) != nil }),
            let name = args["app"] as? String, let report = args["report"] as? NSNumber,
            CFGetTypeID(report) == CFBooleanGetTypeID()
        else { throw Self.unclear }
        let destination: Destination
        switch args["target"] as? String {
        case "current" where name.isEmpty:
            // A mistaken current-app prediction must not expose an unrelated foreground window.
            let words = Agent.normalize(unquoted)
            guard
                words.range(
                    of: #"\b(?:current|this|here|visible|active|frontmost|cet|cette|ici|actuel|actuelle|ouvert|ouverte)\b"#,
                    options: .regularExpression) != nil || BackgroundWords.pointsHere(unquoted)
            else { throw Self.unclear }
            destination = .current
        case "app":
            guard Self.names(name, in: unquoted) else { throw Self.unclear }
            destination = .app(name)
        case let kind?:
            guard let place = Place(rawValue: kind) else { throw Self.unclear }
            // A place with an app's name too: the app if the user named it, unless it is the app of another place.
            if name.isEmpty, let brand = place.brand, Self.names(brand, in: unquoted) {
                destination = .app(brand)
            } else if name.isEmpty || place.app == name && !Self.names(name, in: unquoted) {
                destination = .place(place)
            } else if Self.names(name, in: unquoted), !Place.allCases.contains(where: { $0 != place && $0.isApp(name) }) {
                destination = .app(name)
            } else {
                throw Self.unclear
            }
        case nil: throw Self.unclear
        }
        var places: [Place] = []
        for place in then.compactMap(Place.init) where !places.contains(place) && destination != .place(place) { places.append(place) }
        return Route(destination: destination, report: report.boolValue, then: places)
    }

    /// Another app the task may go on in: one the user named, or one that is `known`, from the route or already worked in.
    /// What a page or a message says cannot open one.
    func mayOpen(_ name: String, known: [String]) -> Bool {
        if !AppLauncher.names(of: name).isDisjoint(with: known.map(Agent.normalize)) { return true }
        // The answer to a question goes on with the request it was asked about.
        var asked = unquoted + " " + ReplyPolicy.unquoted(question?.request ?? "")
        // A yes to "Shall I add it to Mail?" is a yes to Mail.
        if let question, OrderGate.approves(text) { asked += " " + Self.asked(in: question.text) }
        return Self.names(name, in: asked)
    }

    /// The last question of an answer, in Hover's own words: what it says before may come from a page.
    static func asked(in answer: String) -> String {
        guard let end = answer.lastIndex(where: { $0 == "?" || $0 == "？" }) else { return "" }
        let before = answer[..<end], start = before.lastIndex(where: { ".!?\n".contains($0) }).map { answer.index(after: $0) } ?? answer.startIndex
        return ReplyPolicy.unquoted(String(answer[start...end]))
    }

    /// Whether these words name the app, as its user may call it: "Excel" for Microsoft Excel, "Rappels" for Reminders.
    /// The letters of another script end its name, "Safariで" and "Safari에서", and so do the cases of Finnish, "Excelissä".
    private static func names(_ app: String, in words: String) -> Bool {
        let words = Agent.normalize(words)
        return AppLauncher.names(of: app).contains { name in
            let own = NSRegularExpression.escapedPattern(for: name), latin = name.unicodeScalars.allSatisfy { $0.value < 0x250 }
            let ends = latin ? #"(?=$|[^\u0000-\u024F]| |i?(?:ss[aä]|st[aä]|ll[aä]|lt[aä]|lle|iin)(?: |$))"# : "(?= |$)"
            return words.range(of: (latin ? #"(?<=^|[^\u0000-\u024F]| )"# : "(?<=^| )") + own + ends, options: .regularExpression) != nil
        }
    }

    // Apply the same restrictions to advertised tools and actual model calls. `app`: the bundle ID of the app worked in.
    static func permits(_ name: String, browser: Bool, app: String? = nil) -> Bool {
        if name == Spreadsheet.new || Spreadsheet.tools.contains(name) { return app.map { Spreadsheet.apps[$0] != nil } ?? false }
        if FinderFiles.tools.contains(name) { return app.map { FinderFiles.apps[$0] != nil } ?? false }
        if AppEvents.tools.contains(name) { return AppEvents.tools(of: app).contains(name) }
        switch name {
        case "go_to_url": return browser
        case "open_app": return true  // which one: `mayOpen`
        case "click", "double_click", "right_click", "write", "hotkey", "press_keys",
            "scroll", "center", "zoom", "wait", "answer":
            return true
        default: return false
        }
    }

    @MainActor static func open(_ destination: Destination, current: BackgroundTarget?) async throws -> BackgroundTarget {
        try Task.checkCancellation()
        guard !BackgroundTarget.screenLocked() else { throw InputError(BackgroundTarget.locked) }
        let url: URL?
        switch destination {
        case .current:
            guard let current, current.available else { throw Self.unclear }
            return current
        case .place(let place):
            url = place.url
            if url == nil { throw InputError("I have no app for \(place.rawValue) that works in the background. Name the one to use.") }
        case .app(let name): url = AppLauncher.resolveExact(name)
        }
        guard let url, let id = AppLauncher.identifier(url),
            id != Bundle.main.bundleIdentifier, !BackgroundTarget.chromium.contains(id)
        else {
            throw InputError("That app is unavailable in the background. For web tasks, try Safari.")
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
            let target = BackgroundTarget(app), target.available
        {
            return target
        }
        guard let target = try await BackgroundTarget.open(url), target.bundleID == id else { throw Self.unclear }
        if target.available { return target }
        throw InputError("Open a visible, non-minimized window in \(target.name) and try again.")
    }
}
