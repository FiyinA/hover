import Foundation

/// "Dahlia Iversen" is not "Dalia Ivers". In the background the user does not see which one Holo takes for the other, and what follows
/// goes to the wrong person: a click on a name that is only close to the user's is held back once.
enum NearName {
    /// The full name in the request that this control's name comes close to without being it.
    static func missed(_ control: String, by request: String) -> String? {
        let shown = SpokenLanguage.words(in: Agent.normalize(control)).prefix(40)
        var near: String?
        for name in names(in: request) {
            let said = SpokenLanguage.words(in: Agent.normalize(name))
            guard said.count > 1, shown.count >= said.count else { continue }
            let runs = (0...(shown.count - said.count)).map { Array(shown[$0..<($0 + said.count)]) }
            if runs.contains(said) { return nil }  // the user may have named both
            if near == nil, runs.contains(where: { zip($0, said).allSatisfy(close) }) { near = name }
        }
        return near
    }

    /// `place`: where the page has the name, once brought into view.
    static func note(_ control: String, _ name: String, place: String? = nil) -> String {
        let wrong = "Not done: this is “\(control.prefix(80))”, and the user said “\(name)”. "
        if let place { return wrong + "I looked in the page: \(place). Take that one." }
        return wrong + "Look for that exact name first, to the end of the list: it can be "
            + "further on, in any order. If it is nowhere, ask the user which one they mean instead of choosing."
    }

    /// Two words or more with a capital: one alone is as often the start of a sentence, or an app.
    static func names(in request: String) -> [String] {
        let pattern = #"\p{Lu}[\p{L}'’-]+(?:\s\p{Lu}[\p{L}'’-]+)+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: request, range: NSRange(request.startIndex..., in: request)).flatMap { match -> [String] in
            guard let range = Range(match.range, in: request) else { return [] }
            let words = request[range].split(whereSeparator: \.isWhitespace)
            // "Message Dalia Ivers": the first of three can be the start of the sentence.
            return [words.joined(separator: " ")] + (words.count > 2 ? [words.dropFirst().joined(separator: " ")] : [])
        }
    }

    /// The same first letter, and at most one letter in three that differs.
    private static func close(_ a: String, _ b: String) -> Bool {
        a == b || a.first == b.first && distance(Array(a), Array(b)) <= max(1, max(a.count, b.count) / 3)
    }

    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var diagonal = row[0]
            row[0] = i
            for j in 1...max(1, b.count) where !b.isEmpty {
                let next = min(row[j] + 1, row[j - 1] + 1, diagonal + (a[i - 1] == b[j - 1] ? 0 : 1))
                diagonal = row[j]
                row[j] = next
            }
        }
        return row[b.count]
    }
}
