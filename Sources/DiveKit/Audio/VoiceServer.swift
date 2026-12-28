import Foundation

/// A speech-to-text server that takes a whole recording and answers with its words (`POST …/audio/transcriptions`, OpenAI's
/// format): Mistral, OpenAI or Groq with the user's key, or any server of their own, this Mac included. Parakeet, when it is
/// on this Mac, shows the words as they come and takes over when the server does not answer.
public struct VoiceServer: Sendable, Equatable {
    public let base: URL
    public let model: String
    let key: String?

    /// A service known by name: only its key is missing.
    public struct Service: Sendable, Equatable {
        /// `speechEngine`.
        public let engine: String
        public let item: Vault.Item
        let base: URL
        let model: String
    }

    public static let services = [
        Service(engine: "mistral", item: Vault.mistral, base: URL(string: "https://api.mistral.ai/v1")!, model: "voxtral-mini-transcribe-3"),
        Service(engine: "openai", item: Vault.openAI, base: URL(string: "https://api.openai.com/v1")!, model: "gpt-transcribe"),
        Service(engine: "groq", item: Vault.groq, base: URL(string: "https://api.groq.com/openai/v1")!, model: "whisper-large-v3-turbo"),
    ]
    /// `speechEngine` for the user's own server (`voiceURL`, `voiceModel`).
    public static let own = "other"

    /// The server of an engine once it is connected, wherever it is; nil for the engines that are not one of these.
    public static func connected(_ engine: String?) -> VoiceServer? {
        if engine == own {
            guard let base = Preferences.voiceURL.flatMap(URL.init(string:)), let model = Preferences.voiceModel else { return nil }
            return VoiceServer(base: base, model: model, key: Vault.get(Vault.ownVoice.id))
        }
        guard let service = services.first(where: { $0.engine == engine }), let key = Vault.get(service.item.id) else { return nil }
        return VoiceServer(base: service.base, model: service.model, key: key)
    }

    /// The one that listens now.
    public static var current: VoiceServer? { connected(Preferences.speechEngine).flatMap { LocalOnly.allows($0.base) ? $0 : nil } }

    /// The address as people type or copy it → the base URL. Nil when it is no address.
    public static func address(_ text: String) -> URL? {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while typed.hasSuffix("/") { typed.removeLast() }
        if typed.hasSuffix("/audio/transcriptions") { typed.removeLast("/audio/transcriptions".count) }
        return OwnServer.address(typed)
    }

    /// From now on Hover hears with this server. A key of an earlier server never goes to this one. False when the key could not be saved.
    public static func use(_ url: URL, key: String, model: String) -> Bool {
        guard Vault.set(Vault.ownVoice.id, key) || key.isEmpty && !Vault.has(Vault.ownVoice.id) else { return false }
        Preferences.voiceURL = url.absoluteString
        Preferences.voiceModel = model
        return true
    }

    public static func forget() {
        Vault.set(Vault.ownVoice.id, nil)
        Preferences.voiceURL = nil
        Preferences.voiceModel = nil
    }

    // MARK: asking it

    struct Refused: Error { let status: Int }

    /// 16 kHz mono 16-bit PCM → text, empty when nothing was heard.
    func transcribe(pcm: Data, prompt: String) async throws -> String {
        try LocalOnly.require(base)
        let session = WhisperGPU.session(for: base)
        return try Self.words(await session.data(for: request(pcm: pcm, prompt: prompt)))
    }

    static func words(_ answer: (Data, URLResponse)) throws -> String {
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status), let json = try? JSONSerialization.jsonObject(with: answer.0) as? [String: Any],
            let text = json["text"] as? String
        else { throw Refused(status: status) }
        return WhisperGPU.clean(text)
    }

    func request(pcm: Data, prompt: String) -> URLRequest {
        var fields = [("model", model)]
        let language = SpokenLanguage.chosen
        switch base.host {
        case "api.mistral.ai":
            // It documents neither a prompt nor a response format.
            if let language { fields.append(("language", language)) }
        case "api.openai.com" where model.hasPrefix("gpt-transcribe"):
            fields.append(("response_format", "json"))
            if let language { fields.append(("languages[]", language)) }
            if !prompt.isEmpty { fields.append(("prompt", prompt)) }
        default:
            fields += [("response_format", "json"), ("temperature", "0")]
            if let language { fields.append(("language", language)) }
            // Whisper reads the end of 224 tokens, and Groq refuses more.
            if !prompt.isEmpty { fields.append(("prompt", String(prompt.suffix(400)))) }
        }
        var request = WhisperGPU.upload(to: base, fields: fields, pcm: pcm)
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }

    /// Has it transcribe half a second of silence: the address, the key and the model are right, and nothing of the user's is sent.
    public static func check(_ url: URL, key: String, model: String) async -> Vault.Check {
        guard LocalOnly.allows(url) else { return .unreachable("Not checked: everything stays on this Mac") }
        let session = WhisperGPU.session(for: url)
        return await check(url, key: key, model: model) { try await session.data(for: $0) }
    }

    public func check() async -> Vault.Check { await Self.check(base, key: key ?? "", model: model) }

    static func check(_ url: URL, key: String, model: String, send: (URLRequest) async throws -> (Data, URLResponse)) async -> Vault.Check {
        let server = VoiceServer(base: url, model: model, key: key.isEmpty ? nil : key)
        do {
            _ = try words(await send(server.request(pcm: Data(count: 16_000), prompt: "")))
            return .ok("Connected")
        } catch let error as Refused {
            switch error.status {
            case 200..<300: return .unreachable("This server does not transcribe audio the way OpenAI’s does")
            case 401, 403: return .refused("The service refused this key")
            case 402, 429: return .unreachable("The key works, but its account is out of credit or over its limit")
            case 404: return .unreachable("Nothing transcribes here: check the address and the model")
            default: return .unreachable("The service answered \(error.status)")
            }
        } catch {
            return .unreachable(OwnServer.isBlockedHTTP(error) ? OwnServer.blockedHTTP : "No answer: check the address and your connection")
        }
    }
}
