import Foundation

/// A file that a report says was saved: once the dialog is closed, no screen shows it, and the last picture of the dialog still has
/// the name it proposed. Only the entry of the folder is looked at, never what the file holds.
enum SavedFiles {
    /// The names in a text that have an extension, without what surrounds them in Markdown.
    static func names(in text: String) -> [String] {
        let pattern = #"[\p{L}\p{N}_][\p{L}\p{N}_.\-]*\.[A-Za-z][A-Za-z0-9]{1,4}(?![\p{L}\p{N}/])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var names: [String] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text), !names.contains(String(text[range])) else { continue }
            names.append(String(text[range]))
        }
        return names
    }

    /// One line for each of them saved since the task began, where people save.
    static func readings(_ text: String, since start: Date, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        names(in: text).prefix(5).flatMap { name in
            ["Documents", "Downloads", "Desktop", ""].compactMap { folder -> String? in
                let place = folder.isEmpty ? "Home" : folder, path = home.appendingPathComponent(folder)
                if let size = size(path.appendingPathComponent(name), since: start) {
                    return "The file \(name) is on the disk, in the folder \(place), saved during this task (\(size) bytes)."
                }
                // Typed over the whole name a dialog proposed, a name loses its extension, and the file opens in nothing.
                let bare = (name as NSString).deletingPathExtension
                guard size(path.appendingPathComponent(bare), since: start) != nil else { return nil }
                return "The file saved in the folder \(place) is named \(bare), without its extension: \(name) is not there."
            }
        }
    }

    private static func size(_ file: URL, since start: Date) -> Int? {
        guard let found = try? FileManager.default.attributesOfItem(atPath: file.path), found[.type] as? FileAttributeType == .typeRegular,
            let size = (found[.size] as? NSNumber)?.intValue, size > 0, let saved = found[.modificationDate] as? Date, saved >= start
        else { return nil }
        return size
    }
}
