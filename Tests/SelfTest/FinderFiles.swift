import Foundation
@testable import DiveKit
#if !os(Windows)
    import JavaScriptCore

    /// What one of the fixed scripts answers in front of a made-up app. `app` is JavaScript that returns a function to it.
    func answer(of source: String, app: String, _ work: String) -> String {
        guard let context = JSContext() else { return "no engine" }
        var wrong: String?
        context.exceptionHandler = { wrong = wrong ?? $1?.toString() }
        context.evaluateScript("const ObjC = { import() {} }; const Application = (() => { \(app) })();")
        context.evaluateScript(source)
        let out = context.evaluateScript(work)?.toString()
        return wrong ?? out ?? "nothing"
    }
#endif

// MARK: Finder's files through its scripting interface
@MainActor func finderChecks() {
    typealias F = FinderFiles
    func query(_ name: String, _ args: [String: Any]) -> [String: Any]? { try? F.query(name, args) }
    check(query("list_files", [:])?["sort"] as? String == "name" && query("list_files", ["sort": "color"]) == nil, "a list and its order")
    check(query("list_files", ["folder": "~/Documents/"])?["folder"] as? String == "~/Documents", "a folder from home")
    for bad in ["/etc", "a/~/b", ".ssh", "~/.ssh", "/"] { check(query("move_files", ["names": ["a"], "to": bad]) == nil, "not a destination: \(bad)") }
    check(query("move_files", ["names": ["a"], "to": "../Photos"])?["to"] as? String == "../Photos", "the folder next to it")
    check(query("move_files", ["names": [String](), "to": "a"]) == nil && query("trash_files", ["names": [".zshrc"]]) == nil, "names to act on")
    check(query("trash_files", ["names": Array(repeating: "a", count: 201)]) == nil, "too many")
    for bad in ["", "  ", "a/b", "a:b", ".hidden", "a\nb", String(repeating: "é", count: 130)] {
        check(
            query("rename_files", ["renames": [["from": "a", "to": bad]]]) == nil && query("new_folder", ["name": bad]) == nil, "not a name: \(bad.prefix(10))")
    }
    check(query("rename_files", ["renames": [["to": "b"]]]) == nil, "a rename has two ends")

    // A dot does not make an extension.
    var renames = [
        ("scan.pdf", "Invoice 2026", "Invoice 2026.pdf"), ("scan.pdf", "Invoice.PDF", "Invoice.PDF"),
        ("scan.pdf", "Backup 2024.12.03", "Backup 2024.12.03.pdf"),
        ("Backup 2024.12.03", "Old backup", "Old backup"), ("Lettre M. Dupont", "Lettre", "Lettre"), ("Makefile", "Makefile.old", "Makefile.old"),
        ("plan.excalidraw", "Kitchen", "Kitchen.excalidraw"), ("plan.excalidraw", "Kitchen.excalidraw", "Kitchen.excalidraw"),
        ("b.txt", "notes.md", "notes.md"), ("export.txt", "export.sql", "export.sql"), ("notes.txt", "Report 2.5", "Report 2.5.txt"),
        ("notes.txt", "v1.2 final", "v1.2 final.txt"), ("report.pdf", "report.pdf.bak", "report.pdf.bak"), ("report.pdf", "report.old", "report.old"),
    ]
    // One that macOS does not know, for a file that holds text.
    for name in ["server.toml", "config.ini", "App.vue", "prod.env", "main.rs", "main.go", "yarn.lock", "notes 2.bak"] {
        renames += [("notes.txt", name, name), ("settings.conf", name, name)]
    }
    #if !os(Windows)
        renames += [
            ("scan.pdf", "Facture M.Dupont", "Facture M.Dupont.pdf"), ("scan.pdf", "Invoice Amazon.fr", "Invoice Amazon.fr.pdf"),
            ("scan.pdf", "Contract J.R", "Contract J.R.pdf"), ("notes.txt", "Facture M.Dupont", "Facture M.Dupont.txt"),
            ("notes.txt", "app.properties", "app.properties"),
            ("clip.ts", "App.vue", "App.vue.ts"), ("App.vue.ts", "App.vue", "App.vue"),
        ]
    #endif
    for (old, new, whole) in renames { check(F.renamed(old, to: new) == whole, "\(old) renamed \(new): \(F.renamed(old, to: new))") }
    check(F.completed(["Trip", "Trip 2"], for: ["a.b", "a.png"], files: ["a.png"]) == ["Trip", "Trip 2.png"], "a folder has no extension")

    #if !os(Windows)
        /// The names left after a call, or its refusal, in a folder of a disk that tells README.md from readme.md.
        func left(_ names: [String], _ call: String) -> String {
            let finder = """
                const all = \(names), place = (path, more) => Object.assign({ url: () => 'file://' + path }, more), at = n => all.indexOf(n);
                const item = n => ({ n, set name(to) { all[at(n)] = to; } }), folder = n => place('/Work/' + n + '/', { n, items: { name: () => [] } });
                const list = byName => ({ name: () => [...all], byName }), front = place('/Work/', { items: list(item), files: list(), folders: list(folder) });
                const app = {
                    home: () => place('/Users/me/'), finderWindows: { id: () => [1], byId: () => ({ target: () => front }) },
                    delete: x => all.splice(at(x.n), 1), move: (x, o) => { all[at(x.n)] = o.to.n + '/' + x.n; }, left: () => all.join(', '),
                };
                return () => app;
                """
            return answer(of: FinderScript.source, app: finder, "(work({ windows: [1], \(call) }), Application().left())")
        }
        let both = ["README.md", "readme.md", "Notes", "notes"]
        for (names, call, after, what) in [
            (both, "do: 'trash', names: ['readme.md']", "README.md, Notes, notes", "the name spelled exactly so is the one meant"),
            (["README.md", "a"], "do: 'trash', names: ['readme.md']", "a", "alone, it is found whatever its case"),
            (both, "do: 'trash', names: ['Readme.md']", "Error: missing:Readme.md", "between two, neither is taken"),
            (["\u{E9}t\u{E9}.txt", "\u{C9}T\u{C9}.txt"], "do: 'trash', names: ['e\u{301}te\u{301}.txt']", "\u{C9}T\u{C9}.txt", "accents spelled another way"),
            (both, "do: 'move', names: ['readme.md'], to: 'notes'", "README.md, notes/readme.md, Notes, notes", "the folder spelled exactly so"),
            (both, "do: 'rename', names: ['readme.md'], to: ['README.md']", "Error: taken:README.md", "a name that another file has is taken"),
            (["readme.md"], "do: 'rename', names: ['readme.md'], to: ['README.md']", "README.md", "only the case changes"),
        ] {
            let now = left(names, call)
            check(now == after, "\(what): \(now)")
        }
    #endif

    func asks(_ name: String, _ count: Int) -> String? { F.question(name, ["names": Array(repeating: "a", count: count), "to": "~/Documents/Bills"]) }
    check(asks("trash_files", 1) == "Move 1 item to the Trash", "a deletion is asked")
    let many = F.which(["at": NSHomeDirectory() + "/Desktop/", "names": ["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"]])
    check(many == " in ~/Desktop: a.txt, b.txt, c.txt and 2 more", "which files, when the user does not see them:\(many)")
    check(
        asks("move_files", 5) == nil && asks("move_files", 6) == "Move 6 items to Bills" && asks("rename_files", 6) == "Rename 6 items", "so are many changes")

    check(F.short("/Users/me/Documents/", home: "/Users/me") == "~/Documents" && F.short("/Users/meme/", home: "/Users/me") == "/Users/meme", "short paths")
    let long = F.told(
        "list_files",
        [
            "at": "/tmp/", "total": 200,
            "items": (1...200).map { ["name": "\($0)\n" + String(repeating: "x", count: 200), "kind": "PDF", "size": 1000, "date": 0.0] },
        ])
    check(long.count < F.maxText + 200 && long.contains("more: use match") && long.contains("\n1 xxx"), "a long list is cut between two files, and says so")
    let partly = F.told("trash_files", ["at": "/tmp/", "gone": ["a"], "failed": ["b: locked"]])
    check(partly.contains("Moved 1 item") && partly.contains("Not done: b: locked"), "what failed is told")
    let renamed = [["from": "clip.ts", "to": "App.vue.ts"], ["from": "a.pdf", "to": "M.Dupont.pdf"], ["from": "b.gz", "to": "b.tar.gz"]]
    let told = F.told("rename_files", ["at": "/tmp/", "renamed": renamed], asked: ["App.vue", "M.Dupont", "b.tar.gz"])
    check(told.contains("clip.ts → App.vue.ts") && told.contains("kept after App.vue."), "Holo is told the name really written: \(told)")
    check(!F.told("rename_files", ["at": "/tmp/", "renamed": renamed], asked: ["App.vue.ts", "M.Dupont", "b.tar.gz"]).contains("kept"), "and no more")
    check(F.explain("taken:a.txt").contains("a.txt") && F.explain("odd").contains("refused"), "refusals in words")

    func tools(_ finder: Bool) -> Set<String> {
        Set(HoloTools.schemas(for: "Tidy this", finder: finder).compactMap { ($0["function"] as? [String: Any])?["name"] as? String })
    }
    check(F.tools.isSubset(of: tools(true)) && F.tools.isDisjoint(with: tools(false)), "offered only with Finder in front")
    check(!OutcomeVerifier.mayChangeState("list_files") && F.tools.filter { OutcomeVerifier.mayChangeState($0) }.count == 4, "only listing changes nothing")
    check(
        F.tools.allSatisfy {
            BackgroundRequest.permits($0, browser: false, app: "com.apple.finder") && !BackgroundRequest.permits($0, browser: false, app: "com.apple.Notes")
        },
        "in the background, only while it works in Finder")
}
