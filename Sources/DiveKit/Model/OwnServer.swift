import Foundation

/// An OpenAI-compatible server the user runs Hover on instead of H's. Hover then never calls H, even when it fails.
/// On this Mac, it also turns `LocalOnly` on.
public enum OwnServer {
    public static let keyName = "HOLO_BASE_KEY"

    /// Where what Hover sends would go, told from the address alone.
    public enum Place: Equatable, Sendable {
        case thisMac
        case elsewhere(host: String, encrypted: Bool)
    }

    public static func place(_ url: URL) -> Place {
        LocalOnly.isLoopback(url) ? .thisMac : .elsewhere(host: url.host ?? "", encrypted: url.scheme?.lowercased() == "https")
    }

    /// The address as people type or copy it ("localhost:1234", "http://0.0.0.0:8000/v1/chat/completions") → the base URL
    /// of the server. Nil when it is no address, or one of H's.
    public static func address(_ text: String) -> URL? {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return nil }
        if !typed.contains("://") { typed = "http://" + typed }
        guard var parts = URLComponents(string: typed), ["http", "https"].contains(parts.scheme?.lowercased()), let host = parts.host, !host.isEmpty,
            parts.user == nil, parts.password == nil
        else { return nil }
        parts.query = nil
        parts.fragment = nil
        if host == "0.0.0.0" { parts.host = "127.0.0.1" }  // what a server that listens everywhere prints
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        for end in ["/chat/completions", "/models"] where path.hasSuffix(end) { path.removeLast(end.count) }
        parts.path = path.isEmpty ? "/v1" : path
        return parts.url.flatMap { HoloModels.url($0.absoluteString) }
    }

    /// The server in use; nil: H's.
    public static var current: URL? { HoloClient.isSelfHosted ? HoloClient.baseURL : nil }

    public enum Answer: Equatable, Sendable {
        case models([String])
        /// It has no list, and the user named no model.
        case unlisted
        case failed(String)
    }

    /// The key of a server, and of no other (HOLO_BASE_KEY). One in the Vault is for the address chosen there. One in the environment or in
    /// `.env.holo` is for the HOLO_BASE_URL named with it; with no address there, it is for the server Hover was told to use otherwise.
    public static func key(for url: URL) -> String? {
        key(for: url, chosen: Preferences.baseURL, inVault: Vault.get(keyName), places: Credentials.places())
    }

    static func key(for url: URL, chosen: String?, inVault: String?, places: [[String: String]]) -> String? {
        func isFor(_ address: String) -> Bool { HoloModels.url(address).map { same($0, url) } ?? false }
        if let inVault, let chosen, isFor(chosen) { return inVault }
        func address(_ place: [String: String]) -> String? { place["HOLO_BASE_URL"].flatMap { $0.isEmpty ? nil : $0 } }
        let elsewhere = places.lazy.compactMap(address).first
        return places.first { place in
            guard place[keyName]?.isEmpty == false else { return false }
            return (address(place) ?? elsewhere).map(isFor) ?? true
        }?[keyName]
    }

    /// The same server, whatever the path: scheme, host and port.
    private static func same(_ a: URL, _ b: URL) -> Bool {
        func server(_ url: URL) -> [String] {
            let scheme = url.scheme?.lowercased() ?? ""
            return [scheme, LocalOnly.isLoopback(url) ? "localhost" : url.host?.lowercased() ?? "", String(url.port ?? (scheme == "https" ? 443 : 80))]
        }
        return server(a) == server(b)
    }

    /// macOS refuses http to a domain name. An IP address, localhost and a `.local` name pass.
    static let blockedHTTP = "macOS blocks http to a domain name. Use https, or the server’s IP address."
    static let untrusted = "This Mac does not trust the server’s certificate, so nothing was sent to it."
    static let notSecure = "The secure connection to the server failed. Does it use https?"
    /// Why nothing was sent to a server that may well be running. Nil: it did not answer.
    static func refusal(_ error: Error) -> String? {
        switch (error as? URLError)?.code {
        case .appTransportSecurityRequiresSecureConnection: return blockedHTTP
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .serverCertificateHasBadDate, .serverCertificateNotYetValid: return untrusted
        case .secureConnectionFailed: return notSecure
        default: return nil
        }
    }

    /// What a server says of a request longer than its context, whatever the code.
    static func lacksRoom(_ words: String) -> Bool {
        words.range(of: #"context (size|length|window)|maximum model length|too long|too many tokens"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// What it says of a screenshot when its model reads only text. "At most 2 images" is another matter: Hover sends fewer.
    static func isBlind(_ words: String) -> Bool {
        let refusal =
            #"(images?|vision)\b[^.]*\bnot supported|(not|n.t) (support|a)\b[^.]*\b(images?|vision|multimodal)\b"#
            + #"|at most 0 image|only 'text' content|for image input"#
        return words.range(of: refusal, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let loading = "The server is still loading its model. Wait a moment, then connect again."

    /// Asks the server for its models. Nothing is sent but the key, if there is one. `named`: the model the user says it runs, for a server
    /// without a list.
    public static func models(at url: URL, key: String, named name: String = "") async -> Answer {
        let session = LocalOnly.session(.ephemeral, for: url)
        defer { session.finishTasksAndInvalidate() }
        return await models(at: url, key: key, named: name) { try await session.data(for: $0) }
    }

    static func models(at url: URL, key: String, named name: String = "", send: (URLRequest) async throws -> (Data, URLResponse)) async -> Answer {
        var request = URLRequest(url: url.appendingPathComponent("models"), timeoutInterval: 10)
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let data: Data, response: URLResponse
        do { (data, response) = try await send(request) } catch {
            return .failed(refusal(error) ?? "No server answers at this address. Is it running?")
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 404, 405, 501: return await tried(name, at: url, key: key, send: send)
        case 503: return .failed(loading)
        case 200..<300: break
        case 401, 403: return .failed(key.isEmpty ? "The server asks for a key." : "The server refused the key.")
        case let code: return .failed("The server answered \(code) instead of listing its models.")
        }
        let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]]
        let ids = (list ?? []).compactMap { $0["id"] as? String }.filter { !$0.isEmpty }
        return ids.isEmpty ? await tried(name, at: url, key: key, send: send) : .models(ids)
    }

    /// A few words asked of the model the user named: a wrong address, key or name shows there. Only the form of the answer counts, since a
    /// model that reasons says nothing in so few tokens.
    private static func tried(
        _ model: String, at url: URL, key: String, send: (URLRequest) async throws -> (Data, URLResponse)
    ) async -> Answer {
        guard !model.isEmpty else { return .unlisted }
        // The server may load the model first.
        var request = URLRequest(url: url.appendingPathComponent("chat/completions"), timeoutInterval: HoloClient.ownServerPatience)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let body: [String: Any] = ["model": model, "messages": [["role": "user", "content": "Hello"]], "max_tokens": 16]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, response) = try? await send(request) else { return .failed("The server did not answer with this model. Look at its log.") }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300:
            let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            return answer?["choices"] is [Any] ? .models([model]) : .failed("This is not the address of a model server.")
        case 401, 403: return .failed("The server refused the key.")
        case 503: return .failed(loading)
        default:
            let words = HoloClient.errorMessage(String(decoding: data, as: UTF8.self))
            return .failed("The server answered \(code)" + (words.isEmpty ? ". Check its address." : ": \(words)"))
        }
    }

    /// The model to start with: a Holo if the server has one, else one that can talk. LM Studio and Ollama also list the models
    /// that only turn text into numbers.
    public static func preferred(among models: [String]) -> String? {
        models.first { $0.lowercased().contains("holo") } ?? models.first { !$0.lowercased().contains("embed") } ?? models.first
    }

    /// From now on Hover runs on this server. A key of an earlier server never goes to this one. False when the key could not be saved.
    @discardableResult
    public static func use(_ url: URL, key: String, model: String) -> Bool {
        guard Vault.set(keyName, key) || key.isEmpty && !Vault.has(keyName) else { return false }
        Preferences.baseURL = url.absoluteString
        Preferences.model = model
        HoloClient.reloadServer()
        return true
    }

    /// Back to H.
    public static func leave() {
        Vault.set(keyName, nil)
        // An address in the environment or `.env.holo` would come back: one of H's own means H (`HoloModels.url`).
        Preferences.baseURL = Credentials.value("HOLO_BASE_URL") == nil ? nil : HServer.us.base
        Preferences.model = nil
        HoloClient.reloadServer()
    }
}

/// While Hover runs on a model server on this Mac, nothing it sends itself leaves the Mac: no call to H, no cloud voice, no address
/// read by a tool, no update check of its own. Everything that opens a connection asks here first (`Tests/SelfTest/LocalOnly.swift`
/// lists those files). It says nothing of the websites and apps Hover operates for the user, which stay online as usual,
/// nor of what the user's server does with a request.
public enum LocalOnly {
    public static var on: Bool { HoloClient.isSelfHosted && isLoopback(HoloClient.baseURL) }

    public struct Refused: LocalizedError {
        public var errorDescription: String? { "Not sent: Hover is set to keep everything on this Mac." }
    }

    /// Whether Hover may open a connection to this address now.
    public static func allows(_ url: URL?) -> Bool { !on || url.map(isLoopback) == true }

    public static func require(_ url: URL?) throws { if !allows(url) { throw Refused() } }

    /// This Mac and nothing else. A name that only looks like it ("127.0.0.1.example.com") is another machine.
    public static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) else { return false }
        if host == "localhost" || host == "::1" { return true }
        var address = in_addr()
        return inet_pton(AF_INET, host, &address) == 1 && UInt32(bigEndian: address.s_addr) >> 24 == 127
    }

    /// A session for this address. To this Mac, it goes straight there: neither a proxy of the network settings nor a
    /// redirection can take the request elsewhere.
    static func session(_ configuration: URLSessionConfiguration, for url: URL) -> URLSession {
        guard isLoopback(url) else { return URLSession(configuration: configuration) }
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration, delegate: StaysHere(), delegateQueue: nil)
    }

    private final class StaysHere: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(request.url.map(isLoopback) == true ? request : nil)
        }
    }
}
