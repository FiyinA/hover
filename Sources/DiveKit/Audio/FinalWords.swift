import Foundation

/// The final words of an utterance, once it is over: a server that takes whole recordings (`VoiceServer`, or Whisper on a
/// GPU pod with `speechEngine whisper-gpu`), else Parakeet on the Mac.
public enum FinalWords {
    /// Whether the model knows `language` (nil: automatic). Parakeet writes other words for one it does not know.
    public static func knows(_ language: String?) -> Bool { remote || language.map(SpokenLanguage.onThisMac) ?? true }
    private static var usable: Bool { SpokenLanguage.chosen.map(SpokenLanguage.onThisMac) ?? true }
    /// A server has the final words.
    static var remote: Bool { WhisperGPU.remote != nil || VoiceServer.current != nil }

    public static var available: Bool { remote || Parakeet.installed && usable }
    /// The model answers: words can come from it now.
    public static var ready: Bool { remote || onThisMac }
    /// Parakeet can read what the user says.
    static var onThisMac: Bool { Parakeet.shared.ready && usable }

    /// Loads the model, or waits for the pod. Returns whether it answers.
    public static func start() async -> Bool {
        // A service is not asked before there is something to transcribe: each utterance tells whether it answers.
        if VoiceServer.current != nil { return true }
        return WhisperGPU.remote != nil ? await WhisperGPU.start() : await Parakeet.shared.start()
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var failed = false
    /// The server did not answer the last time.
    static var unanswered: Bool { remote && lock.withLock { failed } }

    /// 16 kHz mono 16-bit PCM → text, empty when nothing was heard. `prompt` biases the vocabulary, where the model takes one.
    public static func transcribe(pcm: Data, prompt: String) async -> String {
        if remote {
            let text: String?
            if let server = VoiceServer.current {
                text = try? await server.transcribe(pcm: pcm, prompt: prompt)
            } else {
                text = try? await WhisperGPU.transcribe(pcm: pcm, prompt: prompt)
            }
            lock.withLock { failed = text == nil }
            if let text { return text }
            guard onThisMac else { return "" }
        }
        guard usable else { return "" }
        return await Task.detached { Parakeet.shared.transcribe(pcm: pcm) ?? "" }.value
    }
}
