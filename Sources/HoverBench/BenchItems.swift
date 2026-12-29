import AppKit

// What the cases of --background-apps make in real apps: a document, a note, a reminder, an event. Each run of a case has its
// own marker, which Hover is asked to put in the title. An item is looked up by that marker, and nothing else is read,
// printed or deleted: the rest of what these apps hold is the user's.

enum Marker {
    static func new() -> String { "Hover bench " + String((0..<6).map { _ in "0123456789ABCDEF".randomElement()! }) }
    static func isOne(_ text: String) -> Bool { text.range(of: "^Hover bench [0-9A-F]{6}$", options: .regularExpression) != nil }

    /// The names between braces in the words of a case: "{marker}", "{list}".
    static func blanks(_ text: String) -> [String] { text.matches(of: #/\{(\w+)\}/#).map { String($0.output.1) } }
    static func fill(_ text: String, _ values: [String: String]) -> String {
        values.reduce(text) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) }
    }
}

/// An item that must exist at the end, once, with the marker in its title.
struct Made: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case document, note, reminder, event

        var app: String {
            switch self {
            case .document: return "com.apple.TextEdit"
            case .note: return "com.apple.Notes"
            case .reminder: return "com.apple.reminders"
            case .event: return "com.apple.iCal"
            }
        }
    }
    var kind: Kind
    /// What its text holds.
    var holds: [String]?
    /// When a reminder is due or an event starts, and when it ends: "2031-01-15 14:30".
    var at, until: String?
    /// The list or the calendar it must be in, when the request names one.
    var inside: String?

    func filled(_ values: [String: String]) -> Made {
        var made = self
        made.inside = inside.map { Marker.fill($0, values) }
        return made
    }

    /// What is wrong with what was found. Nil: nothing.
    func fault(_ found: [Item]) -> String? {
        guard found.count == 1, let item = found.first else { return found.isEmpty ? "no \(kind.rawValue)" : "\(found.count) \(kind.rawValue)s" }
        let missing = (holds ?? []).filter { !bare(item.text).contains(bare($0)) }
        if !missing.isEmpty { return "the \(kind.rawValue) lacks \(missing.joined(separator: ", "))" }
        if item.elsewhere == true { return "the \(kind.rawValue) is not in the place asked for" }
        if let at, item.at != at { return "the \(kind.rawValue) is at \(item.at ?? "no time")" }
        if let until, item.until != until { return "the \(kind.rawValue) ends at \(item.until ?? "no time")" }
        return nil
    }
}

/// An item whose title holds the marker, alone or among other words.
struct Item: Codable, Sendable {
    var text: String
    var at, until: String?
    /// It is not in the list or the calendar asked for. Which one it is in stays unsaid: that name is the user's.
    var elsewhere: Bool?
}

extension Made {
    /// The items of this kind with this marker. `remove`: they are deleted too, and nothing else is.
    func items(_ marker: String, remove: Bool = false) async throws -> [Item] {
        guard Marker.isOne(marker) else { throw ItemScript.Failure(message: "not a marker") }
        guard kind == .document else {
            return try await ItemScript.run(["kind": kind.rawValue, "app": kind.app, "marker": marker, "inside": inside ?? ""], remove: remove)
        }
        return try Self.documents(marker).map { file in
            let item = Item(text: try NSAttributedString(url: file, options: [:], documentAttributes: nil).string)
            if remove { try FileManager.default.removeItem(at: file) }
            return item
        }
    }

    /// The files of ~/Documents, where Hover saves a new document, whose name holds the marker.
    static func documents(_ marker: String, in folder: URL = .documentsDirectory) throws -> [URL] {
        guard Marker.isOne(marker) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]).filter {
            $0.lastPathComponent.contains(marker) && (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
    }
}

/// The one script the bench runs in Notes, Reminders and Calendar. It never changes: the marker comes in as JSON on standard
/// input. It gives back only the items whose title holds the marker, and does not start an app that is not running.
enum ItemScript {
    struct Failure: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }

    static func run(_ query: [String: String], remove: Bool) async throws -> [Item] {
        let input = try JSONSerialization.data(withJSONObject: query.merging(["do": remove ? "remove" : "find"]) { $1 })
        let output = try await Task.detached { try osascript(input) }.value
        guard let items = try? JSONDecoder().decode([Item].self, from: output) else {
            throw Failure(message: "\(query["kind"] ?? "item"): no answer (is this terminal allowed to control the app?)")
        }
        return items
    }

    private static func osascript(_ input: Data) throws -> Data {
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", source]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        // A calendar of many years takes a while to look through.
        DispatchQueue.global().asyncAfter(deadline: .now() + 90) { if process.isRunning { process.terminate() } }
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return output
    }

    static let source = #"""
        ObjC.import('Foundation');
        const two = n => String(n).padStart(2, '0');
        const when = d => d ? d.getFullYear() + '-' + two(d.getMonth() + 1) + '-' + two(d.getDate()) + ' ' + two(d.getHours()) + ':' + two(d.getMinutes()) : null;
        const kinds = {
            note: { title: 'name', groups: app => [{ items: app.notes }], read: n => ({ text: n.plaintext() }) },
            reminder: {
                title: 'name', groups: app => app.lists().map(l => ({ name: l.name(), items: l.reminders })),
                read: r => ({ text: r.body() || '', at: when(r.dueDate()) }),
            },
            event: {
                title: 'summary', groups: app => app.calendars().map(c => ({ name: c.name(), items: c.events })),
                read: e => ({ text: e.description() || '', at: when(e.startDate()), until: when(e.endDate()) }),
            },
        };
        function run() {
            const data = $.NSFileHandle.fileHandleWithStandardInput.readDataToEndOfFile;
            const q = JSON.parse($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding).js);
            if (!/^Hover bench [0-9A-F]{6}$/.test(q.marker)) throw new Error('not a marker');
            const app = Application(q.app), kind = kinds[q.kind], items = [];
            if (!app.running()) return '[]';
            for (const group of kind.groups(app)) {
                for (const item of group.items.whose({ [kind.title]: { _contains: q.marker } })()) {
                    if (!item[kind.title]().includes(q.marker)) continue;
                    items.push({ ...kind.read(item), elsewhere: q.inside !== '' && group.name !== q.inside });
                    if (q.do === 'remove') app.delete(item);
                }
            }
            return JSON.stringify(items);
        }
        """#
}
