import AppKit

/// An explicit instruction applies only to the current utterance. Keep the original
/// request in the plan so resuming a task can never lose the background constraint.
struct BackgroundRequest {
    let text: String
    private let unquoted: String

    init?(_ request: String) {
        let current = request.components(separatedBy: "\n(Before this").first ?? request
        // Most voice partials need no parsing at all.
        let lower = current.lowercased()
        guard ["background", "while", "without", "fond", "plan", "sans", "pendant"].contains(where: lower.contains)
        else { return nil }
        let plain = ReplyPolicy.unquoted(current)
            .replacingOccurrences(of: #"(?<!\w)['‘][^'’]+['’](?!\w)"#, with: " ", options: .regularExpression)
        let words = Self.placed.reduce(Agent.intentKey(plain).folding(options: .diacriticInsensitive, locale: nil)) {
            $0.replacingOccurrences(of: $1, with: " ", options: .regularExpression)
        }
        func matches(_ pattern: String) -> Bool { words.range(of: pattern, options: .regularExpression) != nil }

        guard
            matches(#"\b(?:in (?:the )?background|as a background task|en (?:arriere ?plan|background|(?:tache de )?fond))\b"#)
                || matches(#"^(?:background task|tache de fond)\b"#)
                || matches(#"\b(?:while i (?:keep |continue )?work(?:ing)?|pendant que je (?:continue de )?travaille)\b"#)
                || matches(#"\bwithout (?:taking (?:over |control of )?|using |moving )my (?:screen|mouse|cursor|pointer)\b"#)
                || matches(#"\bsans (?:prendre|utiliser|bouger) (?:ma|la) souris\b"#)
        else { return nil }

        // Mentions of a background, quoted content, and negative instructions
        // are not permission to launch an app.
        guard !matches(#"\b(?:don t|dont|never|not|pas|jamais) (?:\w+ ){0,6}(?:background|arriere ?plan|fond|while i|without|sans)\b"#),
            !matches(#"\b(?:in (?:the )?background of|en fond d ecran)\b"#),
            !matches(
                #"^(?:what s|what is|who is|what is running|what s running|qu est ce qui (?:est|tourne)) (?:in (?:the )?background|en (?:arriere plan|fond))\b"#
            ),
            !matches(#"^(?:play|put on|keep playing|joue|mets (?:du|de la)) .*\b(?:in (?:the )?background|en (?:fond|arriere ?plan))$"#),
            plain != current
                || !matches(
                    #"^(?:type|write|dictate|say|translate|ecris|tape|traduis) (?:the words |the phrase |les mots )?(?:in (?:the )?background|en (?:arriere plan|fond))$"#
                )
        else { return nil }
        text = current
        unquoted = plain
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

    enum Destination: Equatable { case web, app(String), current }
    struct Route: Equatable {
        let destination: Destination
        let report: Bool
    }

    static let unclear = InputError("I couldn't select a background app. Name one supported app or ask for a web search.")
    static let tools = [
        HoloTools.tool(
            "background_target", "Choose one target for this background task.",
            [
                "target": ["type": "string", "enum": ["web", "app", "current", "unclear"]],
                "app": ["type": "string", "description": "Exact app name from the request for app, empty otherwise."],
                "report": ["type": "boolean", "description": "True for research or a requested answer, false for a simple action."],
            ], ["target", "app", "report"])
    ]

    // Only the utterance goes to the router. No desktop frame, installed apps,
    // previous turns, or window titles. Ordinary requests skip this call entirely.
    func route(client: HoloClient, model: String) async throws -> Route {
        let instructions = """
            Select a single background destination for the user's request. Call background_target once. \
            Use app when the user explicitly names the application to operate, including a named browser. \
            Copy its name verbatim. Use web for online research, searches and websites without a named browser. \
            Use current only for an explicit reference to the current app or window. \
            Use unclear for ambiguous, multi-app or unsupported tasks, and for mere discussion of background work. \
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
        guard call.name == "background_target", args.count == 3,
            let name = args["app"] as? String, let report = args["report"] as? NSNumber,
            CFGetTypeID(report) == CFBooleanGetTypeID()
        else { throw Self.unclear }
        let destination: Destination
        switch args["target"] as? String {
        case "web" where name.isEmpty: destination = .web
        case "current" where name.isEmpty:
            // A mistaken current-app prediction must not expose an unrelated foreground window.
            let words = Agent.normalize(unquoted)
            guard
                words.range(
                    of: #"\b(?:current|this|here|visible|active|frontmost|cet|cette|ici|actuel|actuelle|ouvert|ouverte)\b"#,
                    options: .regularExpression) != nil
            else { throw Self.unclear }
            destination = .current
        case "app":
            let plain = " " + Agent.normalize(unquoted) + " "
            guard !Agent.normalize(name).isEmpty, plain.contains(" " + Agent.normalize(name) + " ") else { throw Self.unclear }
            destination = .app(name)
        default: throw Self.unclear
        }
        return Route(destination: destination, report: report.boolValue)
    }

    // Apply the same restrictions to advertised tools and actual model calls.
    static func permits(_ name: String, browser: Bool) -> Bool {
        switch name {
        case "go_to_url": return browser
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
        case .web: url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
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
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        guard let target = BackgroundTarget(app), target.bundleID == id else { throw Self.unclear }
        for _ in 0..<30 {
            try Task.checkCancellation()
            if target.available { return target }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw InputError("Open a visible, non-minimized window in \(target.name) and try again.")
    }
}
