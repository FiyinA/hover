#if os(Linux)
    import AppKit
    import CHoverWin
    import Foundation

    /// The files app, worked through the file system instead of the screen: what `AppScript.swift` does with Finder on a Mac, with the
    /// same questions and answers. No spreadsheet here.
    enum AppScript {
        struct Target: Sendable, Equatable { let bundleID: String, name: String, pid: pid_t }

        /// Hidden apps are worked on the Mac only, as is everything in the background.
        static let apps: [String: String] = [:]
        static func hiddenTools(of bundleID: String?) -> Set<String> { [] }
        @MainActor static func behind(_ apps: [String: String], _ target: BackgroundTarget) -> Target? { nil }

        /// The app in front if it is one of these, unless its window or the app is hidden from Holo.
        static func inFront(_ apps: [String: String]) -> Target? {
            guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier, let name = apps[id],
                !HiddenApps.hides(id), HiddenWindows.front == nil, name != "Finder" || tellsFolder
            else { return nil }
            return Target(bundleID: id, name: name == "Finder" ? app.localizedName ?? "Files" : name, pid: app.processIdentifier)
        }

        /// Whether the folder in front is known. Only GNOME's files app tells it: with Thunar or Nemo every file tool would fail, and Holo
        /// works the window instead.
        private static var tellsFolder: Bool {
            var path: UnsafeMutablePointer<UInt16>?, chosen: UnsafeMutablePointer<UInt16>?
            guard let shown = NSWorkspace.shared.folderInFront, hv_folder_shown(shown, &path, &chosen) else { return false }
            hv_free(path); hv_free(chosen)
            return true
        }

        /// `slow`: what Holo is told when the app does not answer.
        static func run(
            _ source: String, _ query: [String: Any], in target: Target, slow: String, explain: (String) -> String
        ) async throws -> [String: Any] {
            if let reached = await InputDriver.reached { reached("script"); throw InputError("a self-test") }
            guard source != SpreadsheetScript.source else { throw InputError("This app is worked with the screen here.") }
            let shown = NSWorkspace.shared.folderInFront
            nonisolated(unsafe) let query = query
            let answer = Answer()
            Thread.detachNewThread {
                do { answer.give(try FilesFolder(query, shown: shown).run()) } catch let failure as Failed {
                    answer.give(["error": failure.what])
                } catch { answer.give(["error": error.localizedDescription]) }
            }
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            while true {
                if let out = answer.taken {
                    if let error = out["error"] as? String { throw InputError(explain(error)) }
                    return out
                }
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw InputError(slow) }
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        private final class Answer: @unchecked Sendable {
            private let lock = NSLock()
            private var out: [String: Any]?
            func give(_ value: [String: Any]) { lock.withLock { out = value } }
            var taken: [String: Any]? { lock.withLock { out } }
        }

        struct Failed: Error { let what: String; init(_ what: String) { self.what = what } }

        static func text(_ p: UnsafeMutablePointer<UInt16>?) -> String {
            guard let p else { return "" }
            defer { hv_free(p) }
            return String(decodingCString: p, as: UTF16.self)
        }
        static func wide(_ s: String) -> [UInt16] { Array(s.utf16) + [0] }
    }

    /// The folder of the window in front.
    struct FilesFolder {
        typealias Failed = AppScript.Failed
        private let q: [String: Any], start: String, selected: [String], home = NSHomeDirectory()

        /// `shown`: the window in front, 0 for the desktop. Never another folder than the one the user sees.
        init(_ query: [String: Any], shown: UInt64?) throws {
            var path: UnsafeMutablePointer<UInt16>?, chosen: UnsafeMutablePointer<UInt16>?
            guard let shown, hv_folder_shown(shown, &path, &chosen) else { throw Failed("place") }
            self.init(query, at: AppScript.text(path), selected: AppScript.text(chosen).split(separator: "\n").map(String.init))
        }
        init(_ query: [String: Any], at start: String, selected: [String] = []) { (q, self.start, self.selected) = (query, start, selected) }

        func run() throws -> [String: Any] {
            if let at = q["at"] as? String, at != start { throw Failed("changed") }
            switch q["do"] as? String {
            case "list": return try list()
            case "check":
                try mine(start)
                return ["at": start, "names": try find(names(start))]
            case "move": return try move()
            case "rename": return try rename()
            case "folder": return try folder()
            case "trash": return try trash()
            default: throw Failed("unknown")
            }
        }

        /// As a person hears it. Two names that differ by a capital are two files here: `find` asks for the very name then.
        private static func plain(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        private func join(_ folder: String, _ name: String) -> String { folder.hasSuffix("/") ? folder + name : folder + "/" + name }

        private struct Entry { let name: String, folder: Bool, size: Int64, date: Double }
        /// What the files app shows there: hidden files are left alone.
        private func entries(_ folder: String) throws -> [Entry] {
            guard let all = try? FileManager.default.contentsOfDirectory(atPath: folder) else { throw Failed("place") }
            return all.compactMap { name in
                guard !name.hasPrefix("."), !name.hasSuffix("~") else { return nil }
                var about = stat()
                guard stat(join(folder, name), &about) == 0 || lstat(join(folder, name), &about) == 0 else { return nil }
                let isFolder = about.st_mode & S_IFMT == S_IFDIR
                return Entry(name: name, folder: isFolder, size: isFolder ? 0 : Int64(about.st_size), date: Double(about.st_mtim.tv_sec) * 1000)
            }
        }
        private func names(_ folder: String) throws -> [String] { try entries(folder).map(\.name) }

        /// "Photos/2024", "..", "~/Documents": every part must exist.
        private func walk(_ to: String) throws -> String {
            var at = start
            for part in to.split(separator: "/").map(String.init) where part != "." {
                if part == "~" {
                    at = home
                } else if part == ".." {
                    guard at != "/" else { throw Failed("folder:..") }
                    at = (at as NSString).deletingLastPathComponent
                } else {
                    let folders = try entries(at).filter { $0.folder && Self.plain($0.name) == Self.plain(part) }
                    guard let found = folders.first(where: { $0.name == part }) ?? (folders.count == 1 ? folders[0] : nil) else {
                        throw Failed("folder:" + part)
                    }
                    at = join(at, found.name)
                }
            }
            return at
        }

        /// The system's and the apps' own folders are not for Holo to change.
        @discardableResult private func mine(_ folder: String) throws -> String {
            guard let raw = realpath(folder, nil) else { throw Failed("place") }
            defer { free(raw) }
            for path in [folder, String(cString: raw)] where Self.protected(path, home: home) { throw Failed("system:" + folder) }
            return folder
        }
        /// Only the user's home, less what is hidden in it, and the disks they plug in.
        static func protected(_ path: String, home: String) -> Bool {
            if path == home { return false }
            if path.hasPrefix(home + "/") { return path.dropFirst(home.count + 1).split(separator: "/").contains { $0.hasPrefix(".") } }
            return !["/media/", "/run/media/", "/mnt/"].contains { path.hasPrefix($0) }
        }

        /// What is really there under the names Holo gave: it may leave out the extension.
        private func find(_ all: [String]) throws -> [String] {
            var gone: [String] = []
            let found = (q["names"] as? [String] ?? []).compactMap { asked -> String? in
                if all.contains(asked) { return asked }
                let same = all.filter { Self.plain($0) == Self.plain(asked) }
                let close = same.isEmpty ? all.filter { Self.plain(($0 as NSString).deletingPathExtension) == Self.plain(asked) } : same
                if close.count != 1 { gone.append(asked) }
                return close.count == 1 ? close[0] : nil
            }
            guard gone.isEmpty else { throw Failed("missing:" + gone.joined(separator: ", ")) }
            guard Set(found).count == found.count else { throw Failed("twice") }
            return found
        }

        private func act(_ what: Int, _ name: String, _ to: String) -> String? {
            let status = hv_file_do(Int32(what), AppScript.wide(join(start, name)), AppScript.wide(to))
            guard status < 0 else { return nil }
            switch UInt32(bitPattern: status) {
            case 0x8007_0005: return "\(name): the user has no right to change it"
            case 0x8007_00B7: return "\(name): that name is taken"
            case 0x8007_0032: return "\(name): this disk has no Trash, so it would be lost for good"
            default: return "\(name): the system refused"
            }
        }

        private func list() throws -> [String: Any] {
            let folder = try (q["folder"] as? String).map(walk) ?? start, match = (q["match"] as? String).map(Self.plain)
            var items = try entries(folder).filter { e in match.map { Self.plain(e.name).contains($0) } ?? true }
            let total = items.count
            switch q["sort"] as? String {
            case "date": items.sort { $0.date > $1.date }
            case "size": items.sort { $0.size > $1.size }
            default: items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            }
            let shown = items.prefix(q["max"] as? Int ?? 200).map { e -> [String: Any] in
                ["name": e.name, "kind": AppScript.text(hv_file_kind(AppScript.wide(e.name), e.folder)), "folder": e.folder, "size": e.size, "date": e.date]
            }
            return ["at": folder, "total": total, "items": shown, "selected": folder == start ? selected : []]
        }

        private func move() throws -> [String: Any] {
            try mine(start)
            let to = try mine(walk(q["to"] as? String ?? "")), found = try find(names(start))
            guard to != start else { throw Failed("same") }
            let taken = Set(try names(to)), clash = found.filter(taken.contains)
            guard clash.isEmpty else { throw Failed("taken:" + clash.joined(separator: ", ")) }
            let failed = found.compactMap { act(HV_FILE_MOVE, $0, to) }
            let there = Set(try names(to)), left = Set(try names(start)), moved = found.filter(there.contains)
            return ["at": start, "to": to, "failed": failed, "moved": moved, "left": moved.filter(left.contains)]
        }

        private static func allowed(_ name: String) throws {
            guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix("."), !name.contains("/"), !name.contains("\0"), name.utf8.count <= 255 else {
                throw Failed("“\(name)” cannot be a name here")
            }
        }

        private func rename() throws -> [String: Any] {
            try mine(start)
            let all = try entries(start), found = try find(all.map(\.name)), asked = q["to"] as? [String] ?? []
            let files = Set(all.filter { !$0.folder }.map(\.name)), names = Set(all.map(\.name))
            let list = zip(found, asked).map { from, to -> (from: String, to: String) in
                let old = (from as NSString).pathExtension, bare = to.range(of: #"\.[A-Za-z][A-Za-z0-9]{0,7}$"#, options: .regularExpression) == nil
                return (from, to + (bare && files.contains(from) && !old.isEmpty ? "." + old : ""))
            }
            for x in list { try Self.allowed(x.to) }
            let wanted = list.map(\.to)
            let clash = list.enumerated().filter { i, x in wanted.firstIndex(of: x.to) != i || (x.to != x.from && names.contains(x.to)) }
            guard clash.isEmpty else { throw Failed("taken:" + clash.map(\.element.to).joined(separator: ", ")) }
            let failed = list.compactMap { act(HV_FILE_RENAME, $0.from, $0.to) }
            let now = Set(try self.names(start))
            return ["at": start, "failed": failed, "renamed": list.filter { now.contains($0.to) }.map { ["from": $0.from, "to": $0.to] }]
        }

        private func folder() throws -> [String: Any] {
            try mine(start)
            let name = q["name"] as? String ?? ""
            try Self.allowed(name)
            guard try !names(start).contains(name) else { throw Failed("taken:" + name) }
            mkdir(join(start, name), 0o755)
            return ["at": start, "made": try names(start).contains(name)]
        }

        private func trash() throws -> [String: Any] {
            try mine(start)
            let found = try find(names(start)), failed = found.compactMap { act(HV_FILE_RECYCLE, $0, "") }, left = Set(try names(start))
            return ["at": start, "failed": failed, "gone": found.filter { !left.contains($0) }]
        }
    }
#endif
