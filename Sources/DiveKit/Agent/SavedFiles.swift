import Foundation

/// A file that a report says was saved: once the dialog is closed, no screen shows it, and the last picture of the dialog still has
/// the name it proposed. Only the entry of the folder is looked at, never what the file holds.
enum SavedFiles {
    /// The names in a text that have an extension, each with the words before it, the longest first: only the disk can tell where
    /// "I saved it as Lava field.kml" begins to be a name.
    static func names(in text: String) -> [[String]] {
        let pattern = #"[\p{L}\p{N}_(][\p{L}\p{N}_.()\-]*\.[A-Za-z][A-Za-z0-9]{1,4}(?![\p{L}\p{N}/])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var found: [[String]] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let before = text[..<range.lowerBound].split(omittingEmptySubsequences: false) { "\"“”«»*`:/\\\n".contains($0) }.last ?? ""
            var name = String(text[range]), names = [name]
            for word in before.split(separator: " ").suffix(7).reversed() {
                name = word + " " + name
                names.append(name)
            }
            if !found.contains(names.reversed()) { found.append(names.reversed()) }
        }
        return found
    }

    /// Where people save. The system says it: the folders have names of their own on a Linux in French, and OneDrive moves them on Windows.
    static var usual: [URL] { [.documentsDirectory, .downloadsDirectory, .desktopDirectory, FileManager.default.homeDirectoryForCurrentUser] }

    /// One line for each of them saved since the task began, in one of the `folders`.
    static func readings(_ text: String, since start: Date, in folders: [URL] = usual) -> [String] {
        var lines: [String] = []
        for names in names(in: text).prefix(5) {
            if let (name, place, size) = first(names, in: folders, since: start) {
                lines.append("The file \(name) is on the disk, in the folder \(place), saved during this task (\(size) bytes).")
            } else if let (bare, place, _) = first(names.map { ($0 as NSString).deletingPathExtension }, in: folders, since: start) {
                // Typed over the whole name a dialog proposed, a name loses its extension, and the file opens in nothing.
                lines.append("The file saved in the folder \(place) is named \(bare), without its extension.")
            }
        }
        return lines.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private static func first(_ names: [String], in folders: [URL], since start: Date) -> (String, String, Int)? {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        for name in names {
            for folder in folders {
                guard let size = size(folder.appendingPathComponent(name), since: start) else { continue }
                return (name, folder.standardizedFileURL.path == home ? "Home" : folder.lastPathComponent, size)
            }
        }
        return nil
    }

    /// Not `attributesOfItem`: it also reads the extended attributes, for which macOS can ask the user to let Hover into the folder.
    private static func size(_ file: URL, since start: Date) -> Int? {
        guard let found = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]), found.isRegularFile == true,
            let size = found.fileSize, size > 0, let saved = found.contentModificationDate, saved >= start
        else { return nil }
        return size
    }
}
