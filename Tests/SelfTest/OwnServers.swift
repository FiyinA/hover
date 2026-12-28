import Foundation
@testable import DiveKit

/// Streams `replies`, one for each call, and notes which key came to which server.
private final class StreamingServer: URLProtocol {
    nonisolated(unsafe) static var replies: [String] = []
    nonisolated(unsafe) private static var seen: [String] = []
    private static let lock = NSLock()
    /// "host key" of each request since the last call.
    static func asked() -> [String] {
        lock.withLock {
            defer { seen = [] }
            return seen
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "Authorization")?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
        let reply = Self.lock.withLock {
            Self.seen.append("\(request.url!.host!) \(key)")
            // The warm-up only lists the models.
            return request.httpMethod == "POST" && !Self.replies.isEmpty ? Self.replies.removeFirst() : #"{"data":[{"id":"my-model"}]}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func stream(_ chunks: String...) -> String { chunks.map { "data: \($0)\n\n" }.joined() + "data: [DONE]\n\n" }
private func called(_ name: String, _ content: String) -> String {
    #"{"choices":[{"delta":{"tool_calls":[{"index":0,"id":"a","function":{"name":"\#(name)","arguments":"{\"content\":\"\#(content)\"}"}}]}}]}"#
}

// MARK: one's own server: its key
@MainActor func ownServerChecks() async {
    keyChecks()
    guard !HoloClient.isSelfHosted, Credentials.value(OwnServer.keyName) == nil, Credentials.value("HOLO_BASE_URL") == nil else { return }
    let model = Preferences.model
    defer {
        OwnServer.leave()
        Preferences.model = model
        StreamingServer.replies = []
    }
    OwnServer.use(URL(string: "http://127.0.0.1:8000/v1")!, key: "", model: "my-model")
    await sentKeyChecks()
}

/// Which key a server gets, from what the Vault, the environment and `.env.holo` hold.
private func keyChecks() {
    let a = "http://127.0.0.1:8000/v1", b = "https://gpu.example.com/v1"
    func place(_ key: String?, _ address: String? = nil) -> [String: String] {
        var values: [String: String] = [:]
        values["HOLO_BASE_KEY"] = key
        values["HOLO_BASE_URL"] = address
        return values
    }
    for (what, server, chosen, vault, places, expected) in [
        ("baseURL, and a key alone in the file", a, a, nil, [place("file")], "file"),
        ("a file with its address", a, nil, nil, [place("file", a)], "file"),
        ("the same address, written another way", a, "http://localhost:8000/v1/", nil, [place("file", "http://LOCALHOST:8000")], "file"),
        ("a file for another server", a, a, nil, [place("file", b)], nil),
        ("the same host on another port", a, a, nil, [place("file", "http://127.0.0.1:9000/v1")], nil),
        ("the same host without encryption", b, b, nil, [place("file", "http://gpu.example.com/v1")], nil),
        ("the key of the Vault first", a, a, "vault", [place("file")], "vault"),
        ("the Vault’s key is for its address only", b, a, "vault", [place(nil)], nil),
        ("an old key of the Vault, with the address of the file", b, nil, "vault", [place("file", b)], "file"),
        ("a key in the environment, its address in the file", b, nil, nil, [place("shell"), place(nil, b)], "shell"),
        ("the same, on another server", a, a, nil, [place("shell"), place(nil, b)], nil),
        ("another address in the environment", a, nil, nil, [place(nil, a), place("file", b)], nil),
        ("each file has its own", b, b, nil, [place("shell", a), place("file", b)], "file"),
        ("an empty key", a, a, nil, [place(""), place("file")], "file"),
        ("a file that means H", a, a, nil, [place("file", "https://api.hcompany.ai/v1")], nil),
        ("no key", a, a, nil, [[:]], nil),
    ] as [(String, String, String?, String?, [[String: String]], String?)] {
        let key = OwnServer.key(for: URL(string: server)!, chosen: chosen, inVault: vault, places: places)
        check(key == expected, "\(what): \(key ?? "no key")")
    }
}

/// The same, as the server sees it: a decision, the warm-up, and the list of models in the Settings.
@MainActor private func sentKeyChecks() async {
    defer { unsetenv(OwnServer.keyName); unsetenv("HOLO_BASE_URL") }
    let client = HoloClient(apiKey: "hk-test", protocols: [StreamingServer.self])
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StreamingServer.self]
    let session = URLSession(configuration: config)
    for (address, key) in [(nil, "server-key"), ("http://127.0.0.1:8000/v1", "server-key"), ("https://gpu.example.com/v1", nil)] as [(String?, String?)] {
        setenv(OwnServer.keyName, "server-key", 1)
        if let address { setenv("HOLO_BASE_URL", address, 1) } else { unsetenv("HOLO_BASE_URL") }
        // `defaults write io.holodive.agent baseURL …`
        Preferences.baseURL = "http://127.0.0.1:8000/v1"
        HoloClient.reloadServer()
        _ = StreamingServer.asked()
        StreamingServer.replies = [stream(called("answer", "Hello"))]
        do { for try await _ in client.stream(messages: [.user("Hello")], tools: [], options: .init()) {} } catch { check(false, "it answers: \(error)") }
        await client.warmUp(connections: 1)
        let sent = StreamingServer.asked()
        check(
            sent == Array(repeating: "127.0.0.1 \(key ?? "none")", count: 2),
            "a key \(address.map { "for \($0)" } ?? "without an address"), Hover on 127.0.0.1: \(sent)")
        let server = OwnServer.current!
        let listed = await OwnServer.models(at: server, key: OwnServer.key(for: server) ?? "") { try await session.data(for: $0) }
        let shown = StreamingServer.asked()
        check(listed == .models(["my-model"]) && shown == ["127.0.0.1 \(key ?? "")"], "and the Settings ask with the same: \(shown)")
    }
}
