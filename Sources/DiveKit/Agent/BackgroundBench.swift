/// What hover-bench needs of a background request (`--background-routes`).
public enum BackgroundBench {
    public struct Route: Sendable, Equatable {
        /// A place, "app:" and the name the user gave, "current", or "unclear": the task does not start.
        public let start: String
        public let then: [String]
        public init(start: String, then: [String] = []) { self.start = start; self.then = then }
    }

    public static let places = BackgroundRequest.Place.allCases.map(\.rawValue)

    /// Whether these words ask for work in the background: the others never reach the routing step.
    public static func asks(_ words: String) -> Bool { BackgroundRequest(words) != nil }

    /// The app's own routing step, checks included. Throws when the server did not answer.
    public static func route(_ words: String, client: HoloClient, model: String) async throws -> Route {
        guard let request = BackgroundRequest(words) else { throw InputError("not a background request") }
        do {
            let route = try await request.route(client: client, model: model)
            return Route(start: name(route.destination), then: route.then.map(\.rawValue))
        } catch let error as InputError where error.message == BackgroundRequest.unclear.message {
            return Route(start: "unclear")
        }
    }

    private static func name(_ destination: BackgroundRequest.Destination) -> String {
        switch destination {
        case .place(let place): return place.rawValue
        case .app(let app): return "app:" + app
        case .current: return "current"
        }
    }
}
