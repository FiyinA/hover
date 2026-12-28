import Foundation
@testable import DiveKit

/// The user's own server: Hover never calls H, and with a server on this Mac nothing Hover sends leaves it.
@MainActor func localOnlyChecks() async {
    for (typed, expected) in [
        ("localhost:1234", "http://localhost:1234/v1"), ("http://0.0.0.0:8000/v1/", "http://127.0.0.1:8000/v1"),
        (" http://127.0.0.1:8080/v1/chat/completions ", "http://127.0.0.1:8080/v1"), ("https://gpu.example.com/llm/v1", "https://gpu.example.com/llm/v1"),
        ("", nil), ("my server", nil), ("ftp://localhost/v1", nil), ("http://me:secret@localhost/v1", nil), ("https://api.hcompany.ai/v1", nil),
        ("api.eu.hcompany.ai", nil),
    ] as [(String, String?)] {
        let url = OwnServer.address(typed)?.absoluteString
        check(url == expected, "“\(typed)” is \(url ?? "no address")")
    }
    for (address, here) in [
        ("http://127.0.0.1:8000/v1", true), ("http://127.8.9.1/v1", true), ("http://localhost:1/v1", true),
        ("http://LOCALHOST/v1", true), ("http://[::1]:8000/v1", true),
        ("http://127.0.0.1.example.com/v1", false), ("http://localhost.example.com/v1", false), ("http://192.168.1.20/v1", false),
        ("http://mac.local/v1", false), ("http://128.0.0.1/v1", false), ("http://[fe80::1]/v1", false),
    ] { check(LocalOnly.isLoopback(URL(string: address)!) == here, "\(address) \(here ? "is" : "is not") this Mac") }
    everyConnectionAsks()
    await firstConnectionChecks()

    guard !HoloClient.isSelfHosted else { return }
    check(!LocalOnly.on && LocalOnly.allows(URL(string: HoloClient.defaultBaseURL)), "with H, everything works as before")
    let saved = (Preferences.model, Preferences.speechEngine)
    URLProtocol.registerClass(SimulatedServer.self)  // for the calls of the shared session
    defer {
        URLProtocol.unregisterClass(SimulatedServer.self)
        SimulatedServer.status = nil
        OwnServer.leave()
        Preferences.model = saved.0
        Preferences.speechEngine = saved.1
        check(!HoloClient.isSelfHosted && !LocalOnly.on, "back to H")
    }
    let client = HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self])
    func said(_ model: String) async -> String {
        do {
            let pool = ModelPool.standard(primary: model, fallback: "holo4-27b")
            for try await event in HedgedCall.stream(client: client, pool: pool, messages: [.user("Hello")], tools: [], options: .init()) {
                if case .fellBack = event { check(false, "never falls back to H") }
            }
            return "answered"
        } catch { return Agent.describe(error) }
    }
    for (server, host) in [("http://127.0.0.1:8000/v1", "127.0.0.1"), ("https://gpu.example.com/v1", "gpu.example.com")] {
        // A model of H's by name, too: it is the user's server that has it.
        for model in ["my-model", HoloModels.main] {
            check(OwnServer.use(URL(string: server)!, key: "", model: model) && Preferences.model == model, "the server and its model are kept")
            for (status, expected) in [
                (nil, "does not answer"), (503, "has a problem"), (404, "answered 404: simulated"), (401, "refused the key"), (200, "answered"),
            ] as [(Int?, String)] {
                SimulatedServer.status = status
                _ = SimulatedServer.asked()
                // Twice: a server that failed is asked again, not replaced.
                let first = await said(model), second = await said(model)
                let asked = SimulatedServer.asked()
                check(first.contains(expected) && first == second, "\(host), \(status ?? 0): “\(first)”")
                check(asked == [host, host], "\(host), \(status ?? 0): only the user's server is asked: \(asked)")
                check(status == 200 || status == 404 || Phrases.inFrench(first) != first, "said in French too: \(first)")
            }
            SimulatedServer.status = 200
            await HoloClient(apiKey: "hk-test", protocols: [SimulatedServer.self]).warmUp()
            _ = try? await Decide.yes("Ready?", client: client)
            _ = await HServer.choose(key: "hk-test")
            let around = Set(SimulatedServer.asked())
            check(around == [host], "nor is H for the warm-up, a judgment or its choice of server: \(around)")
        }
    }

    OwnServer.use(URL(string: "http://127.0.0.1:8000/v1")!, key: "", model: "my-model")
    check(LocalOnly.on && !LocalOnly.allows(URL(string: "https://api.elevenlabs.io")) && !LocalOnly.allows(nil), "a server on this Mac closes the rest")
    _ = SimulatedServer.asked()
    for item in Vault.items { if case .unreachable = await Vault.check(item.id, value: "k") {} else { check(false, "\(item.title) is not asked") } }
    await client.ramp(HoloClient.hEndpoint)
    check(SimulatedServer.asked().isEmpty, "no key is checked, nothing warms up")
    for engine in ["elevenlabs", "gradium", nil] as [String?] {
        Preferences.speechEngine = engine
        check(CloudSpeech.engine == "local" && CloudSpeech.session() == nil && !CloudSpeech.available, "\(engine ?? "default") voice: on this Mac")
    }
    check(ScribeSession(auth: .key("k")).isDead && GradiumSession(key: "k").isDead, "a cloud voice does not even connect")
    UserDefaults.standard.register(defaults: ["whisperURL": "https://gpu.example.com/v1"])
    Preferences.speechEngine = "whisper-gpu"
    check(WhisperGPU.remote == nil, "nor a Whisper that runs elsewhere")
    UserDefaults.standard.register(defaults: ["whisperURL": "http://127.0.0.1:18004/v1"])
    check(WhisperGPU.remote != nil, "a Whisper on this Mac stays")
    for (what, call) in [
        ("an address", { _ = try await WebFetch.get("https://example.com") }), ("the sign-in", { try await HSignIn.connect {} }),
    ] as [(String, () async throws -> Void)] {
        do { try await call(); check(false, "\(what) is refused") } catch { check(error is LocalOnly.Refused, "\(what) is refused: \(error)") }
    }
    #if os(Windows)
        do { _ = try await Release.fetch(Release.feed, most: 1, asked: false); check(false, "an update is refused") } catch {
            check(error is LocalOnly.Refused, "an update is refused: \(error)")
        }
    #endif
    check(SimulatedServer.asked().isEmpty, "nothing was asked")
}

/// What the user reads when they connect their server, from what it answered.
private func firstConnectionChecks() async {
    func connect(_ answer: Result<(Int, String), URLError>, key: String = "") async -> OwnServer.Answer {
        await OwnServer.models(at: URL(string: "https://gpu.local/v1")!, key: key) { request in
            let (status, body) = try answer.get()
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }
    for (code, expected) in [
        (.cannotConnectToHost, "No server answers at this address. Is it running?"), (.appTransportSecurityRequiresSecureConnection, OwnServer.blockedHTTP),
        (.serverCertificateUntrusted, OwnServer.untrusted), (.serverCertificateHasBadDate, OwnServer.untrusted), (.secureConnectionFailed, OwnServer.notSecure),
    ] as [(URLError.Code, String)] {
        let answer = await connect(.failure(URLError(code)))
        check(answer == .failed(expected), "error \(code.rawValue): \(answer)")
    }
    for (key, expected) in [("", "The server asks for a key."), ("k", "The server refused the key.")] {
        let answer = await connect(.success((401, "")), key: key)
        check(answer == .failed(expected), "refused with the key “\(key)”: \(answer)")
    }
    for (models, expected) in [
        (["text-embedding-nomic-embed-text-v1.5", "qwen3-vl-30b"], "qwen3-vl-30b"), (["qwen3-vl-30b", "Hcompany/Holo4-27B"], "Hcompany/Holo4-27B"),
        (["nomic-embed-text:latest"], "nomic-embed-text:latest"), ([], nil),
    ] as [([String], String?)] {
        let first = OwnServer.preferred(among: models)
        check(first == expected, "of \(models), Hover starts with \(first ?? "none")")
    }
    check(
        [OwnServer.blockedHTTP, OwnServer.untrusted, OwnServer.notSecure].allSatisfy { Phrases.inFrench($0) != $0 },
        "why nothing was sent is said in French too")
}

/// Any file that can open a connection asks `LocalOnly`, or is listed here with why it need not.
private func everyConnectionAsks() {
    let exempt = [
        "ParakeetDownload.swift": "a download the user starts",
        "Decide.swift": "refuses any server but H's",
        "HServer.swift": "refuses while Hover is not on H",
        "SignInCallback.swift": "listens on this Mac, for the sign-in",
        "Permissions.swift": "runs tccutil", "UninstallHover.swift": "runs tccutil", "SetupModel.swift": "opens Hover again",
        "ToolSandbox.swift": "a sandbox without network", "AppScript.swift": "drives an app of the user's",
    ]
    let root = URL(fileURLWithPath: #filePath).absoluteURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    var found = 0
    for folder in ["Sources/DiveKit", "Sources/Hover"] {
        for case let file as URL in FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)!
        where file.pathExtension == "swift" {
            guard let text = try? String(contentsOf: file, encoding: .utf8),
                text.range(of: #"URLSession\b|\bNW[A-Z]\w+\(|\bProcess\(\)|SPUStandardUpdaterController\(|\bCFStream|\bsocket\("#, options: .regularExpression)
                    != nil
            else { continue }
            found += 1
            check(text.contains("LocalOnly.") || exempt[file.lastPathComponent] != nil, "\(file.lastPathComponent) goes online without asking LocalOnly")
        }
    }
    check(found > 10, "the sources were read: \(found)")
}
