import AppKit
import DiveKit
import SwiftUI

/// State behind the setup and settings window: permissions (polled while the window is open),
/// the Vault's keys and the speech engine.
@MainActor final class SetupModel: ObservableObject {
    enum Page: Int, CaseIterable { case welcome, terms, permissions, vault, speech, ready }
    enum Mode { case onboarding, settings }
    enum Tab: String, CaseIterable { case permissions = "Permissions", vault = "Model & Voice", shortcuts = "Shortcuts", advanced = "Advanced" }

    @Published var mode: Mode = .onboarding
    @Published var page: Page = .welcome
    @Published var tab: Tab = .permissions
    /// The lines of the Hover menu, given each time it is built.
    @Published var menu: [NSMenuItem] = []
    @Published var agrees = Terms.accepted
    @Published var states: [PermissionKind: PermissionKind.State] = [:]
    /// Permissions the user went to allow: shown as waiting until macOS says yes.
    @Published var asked: Set<PermissionKind> = []
    @Published var drafts: [String: String] = [:]
    @Published var inVault: [String: Bool] = [:]
    /// A key found outside the Vault (environment, .env.holo).
    @Published var elsewhere: [String: Bool] = [:]
    @Published var checks: [String: Vault.Check] = [:]
    @Published var checking: Set<String> = []
    @Published var replacing: Set<String> = []
    @Published private var speechSaves: [String: Task<Void, Never>] = [:]
    @Published var useElevenLabs: Bool = CloudSpeech.engine == "elevenlabs"
    /// What hears the user now: `speechEngine`, or this Mac when the service chosen is not connected.
    @Published var engineInUse = AppDelegate.speechEngineInUse
    @Published var ownVoice = VoiceServer.connected(VoiceServer.own)
    /// What Settings asks for, over the page.
    enum Sheet: Equatable { case server, add, key(Vault.Item) }
    @Published var sheet: Sheet?
    /// The voices of the `add` sheet, and the one it shows.
    static let moreVoices = [Vault.gradium] + VoiceServer.services.map(\.item) + [Vault.ownVoice]
    @Published private(set) var adding = Vault.gradium
    @Published var ownVoiceAddress = ""
    @Published var ownVoiceModel = ""
    @Published private(set) var checksForUpdates = Preferences.checkForUpdates
    /// The version that is downloaded and waits for a restart.
    @Published var updateReady: String?
    enum SignInState: Equatable { case idle, waiting, finishing, failed(String) }
    @Published private(set) var signIn: SignInState = .idle
    @Published var elevenConnected = false
    @Published private(set) var elevenWaiting = false
    /// The voice model on this Mac (Parakeet). `preparing`: macOS compiles it once, which takes a while.
    enum LocalVoice: Equatable { case absent, downloading(Double), preparing, ready, failed(String) }
    @Published var localVoice: LocalVoice = Parakeet.installed ? .ready : .absent
    private var voiceTask: Task<Void, Never>?
    private var loginTask: Task<Void, Never>?
    var signingIn: Bool { signIn == .waiting || signIn == .finishing }

    enum Source { case h, own }
    enum OwnState: Equatable { case idle, connecting, failed(String) }
    /// The side the Account page shows. `sourceInUse` is the one Hover works with.
    @Published private(set) var source: Source = OwnServer.current == nil ? .h : .own
    @Published var ownServer = OwnServer.current
    @Published var ownAddress = ""
    @Published var ownKey = ""
    /// The model of a server that lists none: asked for once the server has shown it.
    @Published var ownName = ""
    @Published private(set) var ownUnlisted = false
    @Published var ownState: OwnState = .idle
    @Published var ownModels: [String] = []
    @Published var ownModel = Preferences.model ?? ""
    private var ownTask: Task<Void, Never>?

    var onFinish: (() -> Void)?
    var onTermsAccepted: (() -> Void)?
    var onKeysChanged: (() -> Void)?
    /// H accepted the key that was just saved.
    var onKeyWorks: (() -> Void)?
    var onServerChanged: (() -> Void)?
    var onSpeechChanged: (() -> Void)?
    /// The voice model is ready, or will not be: the download failed or was cancelled.
    var onVoiceSettled: (() -> Void)?
    var onUpdateChecksChanged: (() -> Void)?
    var onRestartToUpdate: (() -> Void)?
    private var timer: Timer?

    init() {
        refreshPermissions()
        refreshKeys()
    }

    // MARK: permissions

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }
    func stopPolling() { timer?.invalidate(); timer = nil }

    func refreshPermissions() {
        var next: [PermissionKind: PermissionKind.State] = [:]
        for k in PermissionKind.allCases { next[k] = k.state }
        if next != states { withAnimation(SetupTheme.ease) { states = next } }
        for k in asked where next[k] == .granted { asked.remove(k) }
        if next[.screen] == .granted { primeScreenCapture() }
    }

    /// The first real capture after Screen Recording is granted makes macOS ask once more ("requesting to bypass the
    /// system private window picker"; it asks again about once a month). One tiny screenshot, once per launch, as soon as
    /// setup sees the permission, puts that question here rather than in the user's first task.
    private static var primed = false
    func primeScreenCapture() {
        guard !Self.primed, Terms.accepted else { return }
        Self.primed = true
        Task { _ = try? await ScreenCapture.capture(display: CGMainDisplayID(), maxWidth: 64) }
    }

    func allow(_ kind: PermissionKind) {
        asked.insert(kind)
        kind.request()
    }

    func granted(_ kind: PermissionKind) -> Bool { states[kind] == .granted }
    /// The last page's button opens the microphone.
    var startsTalking: Bool { page == .ready && granted(.microphone) && hasModel && Ears.available && !voiceComing }
    /// Screen Recording counts once the user went to allow it: macOS applies it when Hover reopens.
    var permissionsReady: Bool { granted(.accessibility) && granted(.microphone) && (granted(.screen) || asked.contains(.screen)) }

    /// Reopens Hover (Screen Recording only applies to a fresh process). Setup comes back to the page it was on.
    func relaunch() {
        #if os(macOS)
            let path = Bundle.main.bundleURL.path
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", "sleep 0.6; /usr/bin/open \"\(path)\""]
            try? task.run()
            NSApp.terminate(nil)
        #endif
    }

    // MARK: the model's server

    var sourceInUse: Source? { ownServer != nil ? .own : hasHoloKey ? .h : nil }
    /// Setup may go on: the side the user looks at is the one Hover works with. Leaving with the other one shown would let
    /// them believe that their data stays here.
    var hasModel: Bool { sourceInUse == source }
    /// Nothing Hover sends leaves this Mac (`LocalOnly`).
    var localOnly: Bool { ownServer.map(LocalOnly.isLoopback) == true }

    func select(_ side: Source) {
        guard side != source else { return }
        cancelSignIn()
        cancelOwnServer()
        withAnimation(SetupTheme.ease) { source = side }
    }

    func connectOwnServer() {
        guard ownTask == nil, ownServer == nil, !ownAddress.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        guard let url = OwnServer.address(ownAddress) else {
            ownState = .failed("This is not the address of a server of yours. Example: http://127.0.0.1:8000/v1")
            return
        }
        let key = ownKey.trimmingCharacters(in: .whitespacesAndNewlines), name = ownName.trimmingCharacters(in: .whitespacesAndNewlines)
        ownState = .connecting
        ownTask = Task {
            let answer = await OwnServer.models(at: url, key: key, named: name)
            guard !Task.isCancelled else { return }
            ownTask = nil
            switch answer {
            case .failed(let reason): ownState = .failed(reason)
            case .unlisted:
                ownUnlisted = true
                ownState = .failed("This server does not list its models. Check the address, or type the name of the model it runs.")
            case .models(let ids):
                guard let id = OwnServer.preferred(among: ids), OwnServer.use(url, key: key, model: id) else {
                    ownState = .failed("Hover couldn’t save the key on this Mac")
                    return
                }
                ownState = .idle
                (ownKey, ownName, ownUnlisted) = ("", "", false)
                ownModels = ids
                sheet = nil
                serverChanged()
            }
        }
    }

    func cancelOwnServer() {
        ownTask?.cancel()
        ownTask = nil
        ownState = .idle
    }

    func chooseOwnModel(_ id: String) {
        guard ownServer != nil, id != ownModel else { return }
        Preferences.model = id
        serverChanged()
    }

    func leaveOwnServer() {
        ownAddress = ownServer?.absoluteString ?? ""
        OwnServer.leave()
        serverChanged()
    }

    private func serverChanged() {
        refreshKeys()
        onServerChanged?()
    }

    /// The models of a server connected before this launch, for the menu of the models.
    func listOwnModels() {
        guard let server = ownServer, ownModels.isEmpty else { return }
        Task {
            guard case .models(let ids) = await OwnServer.models(at: server, key: OwnServer.key(for: server) ?? ""), server == ownServer
            else { return }
            ownModels = ids.contains(ownModel) ? ids : [ownModel] + ids
        }
    }

    // MARK: H account

    func connect() {
        guard loginTask == nil, !hasHoloKey, ownServer == nil else { return }
        let id = "HOLO_API_KEY"
        checks[id] = nil
        drafts[id] = nil
        signIn = .waiting
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await HSignIn.connect { [weak self] in
                    self?.signIn = .finishing
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
                guard !Task.isCancelled else { return }
                signIn = .idle
                refreshKeys()
                onKeysChanged?()
                check(id, isNew: true)
            } catch {
                guard !Task.isCancelled else { return }
                if error as? HSignIn.Failure == .denied { NSApplication.shared.activate(ignoringOtherApps: true) }
                signIn = .failed((error as? HSignIn.Failure)?.errorDescription ?? "Sign-in failed. Please try again.")
            }
            loginTask = nil
        }
    }

    func cancelSignIn() {
        loginTask?.cancel()
        loginTask = nil
        signIn = .idle
        elevenWaiting = false
    }

    func leaveVault() {
        cancelSignIn()
        cancelOwnServer()
        ownKey = ""
        closeSheet()
        source = ownServer == nil ? .h : .own  // a choice that was not completed changes nothing
        for id in replacing { cancelEdit(id) }
        drafts.removeAll()
    }

    func connectElevenLabs() {
        let id = Vault.elevenLabs.id
        guard loginTask == nil, !elevenConnected, currentKey(id) == nil else { return }
        checks[id] = nil
        elevenWaiting = true
        loginTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await ElevenLabsConnection.connect()
                guard !Task.isCancelled else { return }
                checks[id] = .ok("Scribe is available")
                speechConnected(id, isNew: true)
            } catch {
                guard !Task.isCancelled else { return }
                checks[id] = .refused((error as? ElevenLabsConnection.Failure)?.errorDescription ?? "Sign-in failed. Try again or use Advanced.")
            }
            elevenWaiting = false
            loginTask = nil
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    // MARK: voice on this Mac

    /// Goes on when the user moves to another page or closes the window.
    func downloadVoice() {
        guard Terms.accepted else { return SetupWindowController.shared.showOnboarding(page: .terms) }
        guard voiceTask == nil, localVoice != .ready else { return }
        localVoice = .downloading(0)
        voiceTask = Task { [weak self] in
            defer { self?.onVoiceSettled?() }
            do {
                // Installed but it did not start last time: only try again to start it.
                if !Parakeet.installed {
                    try await ParakeetDownload.install { share in
                        Task { @MainActor in self?.showDownload(share) }
                    }
                }
                guard let self else { return }
                localVoice = .preparing
                let ok = await Parakeet.shared.start()
                voiceTask = nil
                guard ok else { localVoice = .failed("The voice model did not start on this Mac. Try again."); return }
                localVoice = .ready
                // A connected service stays the user's choice.
                if engineInUse == "local" { use("local") } else { onSpeechChanged?() }
            } catch {
                guard let self else { return }
                voiceTask = nil
                localVoice = Task.isCancelled ? .absent : .failed((error as? LocalizedError)?.errorDescription ?? "The download failed. Try again.")
            }
        }
    }

    /// Progress arrives from another thread, sometimes after the download ended.
    private func showDownload(_ share: Double) {
        if case .downloading(let shown) = localVoice, share > shown { localVoice = .downloading(share) }
    }

    func cancelVoice() { voiceTask?.cancel() }

    func removeVoice() {
        guard voiceTask == nil else { return }
        do {
            try Parakeet.shared.remove()
            localVoice = .absent
            refreshKeys()
        } catch { localVoice = .failed("Hover couldn’t remove the voice model from this Mac.") }
        onSpeechChanged?()
    }

    /// The voice model is on its way, and nothing else hears the user meanwhile.
    var voiceComing: Bool {
        guard !ScribeLink.enabled, !FinalWords.ready else { return false }
        if case .downloading = localVoice { return true }
        return localVoice == .preparing
    }

    /// Something can hear the user, or is about to: setup may go on.
    var hasVoice: Bool {
        switch localVoice {
        case .ready, .downloading, .preparing: return true
        case .absent, .failed: return hasElevenLabs && !localOnly
        }
    }

    // MARK: keys

    private func currentKey(_ id: String) -> String? {
        if id == Vault.hModels.id { return Credentials.holoKey() }
        if id == Vault.elevenLabs.id { return Credentials.elevenLabsKey() }
        return Credentials.value(id)
    }

    func refreshKeys() {
        ownServer = OwnServer.current
        ownModel = Preferences.model ?? HoloModels.main
        elevenConnected = ElevenLabsConnection.connected
        for item in Vault.items {
            inVault[item.id] = Vault.has(item.id)
            // The keys of the other voices are often there for another program.
            elsewhere[item.id] = inVault[item.id] != true && Self.foundElsewhere.contains(item) && currentKey(item.id) != nil
        }
        useElevenLabs = CloudSpeech.engine == "elevenlabs"
        engineInUse = AppDelegate.speechEngineInUse
        ownVoice = VoiceServer.connected(VoiceServer.own)
    }
    private static let foundElsewhere = [Vault.hModels, Vault.elevenLabs, Vault.gradium]

    var hasHoloKey: Bool { inVault["HOLO_API_KEY"] == true || elsewhere["HOLO_API_KEY"] == true }

    var hasElevenLabs: Bool {
        let id = Vault.elevenLabs.id
        return (elevenConnected && ElevenLabsConnection.supported) || inVault[id] == true || elsewhere[id] == true
    }

    func saving(_ id: String) -> Bool { speechSaves[id] != nil }

    func cancelEdit(_ id: String) {
        speechSaves.removeValue(forKey: id)?.cancel()
        drafts[id] = nil
        replacing.remove(id)
        checks[id] = nil
    }

    func save(_ id: String) {
        guard let value = drafts[id]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, !saving(id) else { return }
        if id == Vault.hModels.id {
            if signingIn { cancelSignIn() }
            store(id, value: value)
            return
        }
        // A bad replacement must leave the working speech key intact.
        checks[id] = nil
        speechSaves[id] = Task {
            let result = await Vault.check(id, value: value)
            guard !Task.isCancelled else { return }
            speechSaves[id] = nil
            switch result {
            case .ok: store(id, value: value, verified: result)
            case .refused(let text), .unreachable(let text): checks[id] = .refused(text)
            }
        }
    }

    private func store(_ id: String, value: String, verified: Vault.Check? = nil) {
        let isNew = inVault[id] != true && elsewhere[id] != true
        let ok = Vault.set(id, value)
        guard ok else {
            checks[id] = .refused("Hover couldn’t save it on this Mac")
            return
        }
        drafts[id] = ""
        replacing.remove(id)
        checking.remove(id)
        sheet = nil
        refreshKeys()
        checks[id] = verified
        if id == Vault.hModels.id {
            onKeysChanged?()
            check(id, isNew: true)
        } else {
            speechConnected(id, isNew: isNew)
        }
    }

    /// Connecting a voice also selects it. A new key for one that was there leaves the choice as it is.
    private func speechConnected(_ id: String, isNew: Bool) {
        refreshKeys()
        if isNew, let engine = CloudSpeech.engine(of: id) { use(engine) } else { onSpeechChanged?() }
    }

    func use(_ engine: String) {
        Preferences.speechEngine = engine
        refreshKeys()
        onSpeechChanged?()
    }

    // MARK: the lines and the sheet of Settings

    /// The voices the user added.
    var addedVoices: [Vault.Item] {
        Self.moreVoices.filter { $0 == Vault.ownVoice ? ownVoice != nil : inVault[$0.id] == true || elsewhere[$0.id] == true }
    }

    /// With nothing leaving this Mac, only a speech server that is on it.
    func mayUse(_ item: Vault.Item) -> Bool { !localOnly || item == Vault.ownVoice && ownVoice.map { LocalOnly.isLoopback($0.base) } == true }
    func mayAdd(_ item: Vault.Item) -> Bool { !localOnly || item == Vault.ownVoice }

    /// What a line says of its connection, when there is something to say.
    func status(_ id: String) -> (text: String, bad: Bool)? {
        if checking.contains(id) { return ("Checking…", false) }
        switch checks[id] {
        case .ok(let text): return (text, false)
        case .refused(let text), .unreachable(let text): return (text, true)
        case nil: return nil
        }
    }

    func refusal(_ id: String) -> String? {
        guard !saving(id), let status = status(id), status.bad else { return nil }
        return status.text
    }

    func draft(_ item: Vault.Item) -> String { (drafts[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func enterKey(_ item: Vault.Item) {
        checks[item.id] = nil
        sheet = .key(item)
    }

    /// Opens the sheet of the other voices on `item`, by default the first that is not connected.
    func addVoice(_ item: Vault.Item? = nil) {
        let item = item ?? Self.moreVoices.first { mayAdd($0) && !addedVoices.contains($0) } ?? Vault.ownVoice
        if sheet == .add { cancelEdit(adding.id) }
        checks[item.id] = nil
        if item == Vault.ownVoice, let ownVoice, sheet != .add || adding != item {
            ownVoiceAddress = ownVoice.base.absoluteString
            ownVoiceModel = ownVoice.model
        }
        adding = item
        sheet = .add
    }

    func closeSheet() {
        guard let sheet else { return }
        switch sheet {
        case .server:
            cancelOwnServer()
            ownKey = ""
        case .add: cancelEdit(adding.id)
        case .key(let item): cancelEdit(item.id)
        }
        self.sheet = nil
    }

    var canConnectVoice: Bool {
        guard adding == Vault.ownVoice else { return !draft(adding).isEmpty }
        return ![ownVoiceAddress, ownVoiceModel].contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Another model on the same server, with the key it already has.
    var keepsVoiceKey: Bool {
        draft(Vault.ownVoice).isEmpty && inVault[Vault.ownVoice.id] == true && ownVoice?.base == VoiceServer.address(ownVoiceAddress)
    }

    func connectVoice() {
        guard canConnectVoice else { return }
        let id = adding.id
        guard adding == Vault.ownVoice else { return save(id) }
        guard !saving(id) else { return }
        guard let url = VoiceServer.address(ownVoiceAddress) else {
            checks[id] = .refused("This is not the address of a server. Example: http://127.0.0.1:8000/v1")
            return
        }
        let key = keepsVoiceKey ? Vault.get(id) ?? "" : draft(adding), name = ownVoiceModel.trimmingCharacters(in: .whitespaces)
        checks[id] = nil
        speechSaves[id] = Task {
            let result = await VoiceServer.check(url, key: key, model: name)
            guard !Task.isCancelled else { return }
            speechSaves[id] = nil
            guard case .ok = result else { checks[id] = result; return }
            guard VoiceServer.use(url, key: key, model: name) else {
                checks[id] = .refused("Hover couldn’t save the key on this Mac")
                return
            }
            drafts[id] = nil
            sheet = nil
            speechConnected(id, isNew: true)
        }
    }

    /// `isNew`: it was just saved, and Hover is ready if it works.
    func check(_ id: String, isNew: Bool = false) {
        if id == Vault.elevenLabs.id && elevenConnected {
            checking.insert(id)
            Task {
                let result = await ElevenLabsConnection.check()
                checking.remove(id)
                if elevenConnected { checks[id] = result }
            }
            return
        }
        if id == Vault.ownVoice.id, let ownVoice {
            checking.insert(id)
            Task {
                let result = await ownVoice.check()
                checking.remove(id)
                if ownVoice == self.ownVoice { checks[id] = result }
            }
            return
        }
        guard let key = currentKey(id) else { return }
        checking.insert(id)
        Task {
            let result = await Vault.check(id, value: key)
            guard key == currentKey(id) else { return }
            checking.remove(id)
            withAnimation(SetupTheme.ease) { checks[id] = result }
            if isNew, case .ok = result { onKeyWorks?() }
        }
    }

    func remove(_ id: String) {
        if id == Vault.ownVoice.id { VoiceServer.forget() }
        let disconnect = id == Vault.elevenLabs.id && elevenConnected
        let removed = disconnect ? ElevenLabsConnection.disconnect() : Vault.set(id, nil)
        guard removed else {
            checks[id] = .refused("Hover couldn’t remove it from this Mac")
            return
        }
        checking.remove(id)
        checks[id] = nil
        Preferences.speechEngine = CloudSpeech.setting(afterRemoving: id, current: Preferences.speechEngine)
        refreshKeys()
        if id == Vault.hModels.id { onKeysChanged?() } else { onSpeechChanged?() }
    }

    func setElevenLabs(_ on: Bool) {
        Preferences.speechEngine = CloudSpeech.setting(elevenLabs: on, hasGradiumKey: Credentials.gradiumKey() != nil)
        refreshKeys()
        onSpeechChanged?()
    }

    func setUpdateChecks(_ on: Bool) {
        Preferences.checkForUpdates = on
        checksForUpdates = on
        onUpdateChecksChanged?()
    }

    // MARK: flow

    func acceptTerms() {
        guard agrees else { return }
        if !Terms.accepted {
            Terms.accept()
            onTermsAccepted?()
            // Someone who finished setup before there were terms to accept is done here.
            if !Self.needsSetup { finish(); return }
        }
        next()
    }

    func next() {
        guard let i = Page.allCases.firstIndex(of: page), i + 1 < Page.allCases.count else { finish(); return }
        show(Page.allCases[i + 1])
    }
    func back() {
        guard let i = Page.allCases.firstIndex(of: page), i > 0 else { return }
        show(Page.allCases[i - 1])
    }
    /// Remembers the page right away: macOS quits and reopens Hover by itself when Screen Recording is
    /// switched on, and setup has to come back here rather than to the welcome page.
    private func show(_ next: Page) {
        withAnimation(SetupTheme.ease) { page = next }
        Preferences.setupResumePage = next.rawValue
    }
    func finish() {
        Preferences.setupDone = true
        Preferences.setupResumePage = nil
        onFinish?()
        // If a key or a permission goes missing later, setup starts over instead of saying that all is set.
        page = .welcome
    }

    /// The first launch, or a required piece missing.
    static var needsSetup: Bool {
        !Preferences.setupDone
            || !Terms.accepted
            || Credentials.modelKey() == nil
            || !AXIsProcessTrusted()
    }
}
