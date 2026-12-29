import DiveKit
import Foundation

// --background-routes CASES.json: where a background request starts and which places it goes on in, read by Holo from the
// user's words alone (bench/background/routes.json). Text only: no screen, no app opened, one short call for each request.
//
//   hover-bench --background-routes bench/background/routes.json [--only several,31] [--runs 3] [--model holo4-27b]

struct RouteCase: Codable, Sendable {
    var kind, lang, say: String
    /// What is right: a place, "app:Notes", "current" or "unclear". "app:Notes|notes": either, they open the same app.
    var start: String
    var then: [String]?
    /// Places of `then` that are right with and without.
    var maybe: [String]?

    /// Whether the start is right, and whether the rest is: nil when the request must not start.
    func score(_ got: BackgroundBench.Route?) -> (start: Bool, then: Bool?) {
        let right = got.map { got in start.split(separator: "|").contains { $0.lowercased() == got.start.lowercased() } } ?? false
        guard start != "unclear" else { return (right, nil) }
        guard let got, got.start != "unclear" else { return (right, false) }
        let optional = Set(maybe ?? [])
        return (right, got.then.filter { !optional.contains($0) } == (then ?? []).filter { !optional.contains($0) })
    }

    /// `only`: kinds of cases, or their numbers.
    static func chosen(_ cases: [RouteCase], only: String?) -> [(number: Int, item: RouteCase)] {
        let wanted = only?.split(separator: ",").map(String.init)
        return cases.enumerated().map { (number: $0.offset + 1, item: $0.element) }
            .filter { wanted?.contains($0.item.kind) ?? true || wanted?.contains(String($0.number)) ?? true }
    }
}

/// How many starts, how many `then`, and how many whole routes are right.
struct RouteTally {
    private var starts = 0, thens = 0, listed = 0, whole = 0, count = 0

    mutating func add(_ score: (start: Bool, then: Bool?)) {
        count += 1
        if score.start { starts += 1 }
        if let then = score.then { listed += 1; if then { thens += 1 } }
        if score.start, score.then ?? true { whole += 1 }
    }
    var line: String { "start \(starts)/\(count) · then \(thens)/\(listed) · both \(whole)/\(count)" }
}

/// The answer and its time, once the model has room for one more call.
private func ask(_ words: String, client: HoloClient, model: String, pool: ModelPool) async throws -> (route: BackgroundBench.Route, ms: Int) {
    for _ in 0..<5 {
        while pool.pick() == nil { try await Task.sleep(nanoseconds: UInt64((pool.wait() + 0.1) * 1e9)) }
        pool.noteCall(model)
        let began = ProcessInfo.processInfo.systemUptime
        do {
            let route = try await BackgroundBench.route(words, client: client, model: model)
            return (route, Int((ProcessInfo.processInfo.systemUptime - began) * 1000))
        } catch HoloClient.HoloError.rateLimited(let after, let message) { pool.markLimited(model, retryAfter: after, message: message) }
    }
    throw InputError("the model stays at its rate limit")
}

@MainActor func runBackgroundRoutes(_ path: String, option: (String) -> String?) async throws {
    let cases = RouteCase.chosen(try JSONDecoder().decode([RouteCase].self, from: Data(contentsOf: URL(fileURLWithPath: path))), only: option("only"))
    guard !cases.isEmpty else { print("No such case"); exit(1) }
    guard let key = Credentials.holoKey() else { print("No Holo key"); exit(1) }
    let client = HoloClient(apiKey: key)
    await client.warmUp()
    let model = option("model") ?? Preferences.model ?? HoloModels.main, pool = ModelPool([model])
    var kinds: [String] = [], tallies: [String: RouteTally] = [:], total = RouteTally(), times: [Int] = [], silent = 0
    for run in 1...max(1, option("runs").flatMap(Int.init) ?? 1) {
        for (number, item) in cases {
            var got: BackgroundBench.Route?, why = ""
            do {
                let answer = try await ask(item.say, client: client, model: model, pool: pool)
                got = answer.route
                times.append(answer.ms)
            } catch { why = "no answer (\(error))"; silent += 1 }
            let score = item.score(got), right = score.start && score.then ?? true
            if !kinds.contains(item.kind) { kinds.append(item.kind) }
            tallies[item.kind, default: .init()].add(score)
            total.add(score)
            print("\(right ? "✓" : "✗") \(run).\(number) \(item.kind) \(item.lang)  \(item.say)")
            guard !right else { continue }
            let wrong = [score.start ? nil : "start", score.then == false ? "then" : nil].compactMap { $0 }.joined(separator: " and ")
            let wanted = ([item.start] + (item.then ?? [])).joined(separator: " → ")
            print("    wrong \(wrong): wanted \(wanted), got \(got.map { ([$0.start] + $0.then).joined(separator: " → ") } ?? why)")
        }
    }
    for kind in kinds { print("\(kind): \(tallies[kind]?.line ?? "")") }
    times.sort()
    print("total: \(total.line) · no answer \(silent) · median \(times.isEmpty ? 0 : times[times.count / 2]) ms, model \(model)")
}
