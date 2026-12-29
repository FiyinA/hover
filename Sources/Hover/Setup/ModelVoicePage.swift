import AppKit
import DiveKit
import SwiftUI

/// Settings › Model & Voice: what runs Hover, and what hears the user. One line each, with one thing to do; the rest is in its menu.
struct ModelVoicePage: View {
    @ObservedObject var model: SetupModel
    @State private var question: Question?

    var body: some View {
        Group {
            if SetupSnapshot.rendering {
                content  // ImageRenderer cannot draw a scroll view
            } else {
                // With many voices added, they no longer fit.
                ViewThatFits(in: .vertical) {
                    content
                    ScrollView { content.padding(.bottom, 16) }.scrollIndicators(.never)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { model.listOwnModels() }
        .onDisappear { model.leaveVault() }
        .alert(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), presenting: question) { asked in
            Button(asked.yes, role: .destructive, action: asked.action)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text($0.detail)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 24) {
            RowGroup(title: "Model") {
                HServerRow(model: model, ask: { question = $0 })
                RowLine()
                OwnServerRow(model: model)
            }
            RowGroup(title: "Voice") {
                ElevenLabsRow(model: model, ask: { question = $0 })
                RowLine()
                LocalVoiceRow(model: model, ask: { question = $0 })
                ForEach(model.addedVoices) { item in
                    RowLine()
                    AddedVoiceRow(model: model, item: item)
                }
                RowLine()
                ConnectionRow(
                    mark: .symbol("plus"), title: "Any other model",
                    detail: model.localOnly ? "A speech server on this Mac" : "Gradium, Mistral, OpenAI… or your own server"
                ) {
                    Button("Add") { model.addVoice() }.buttonStyle(QuietButton()).accessibilityLabel("Add a voice model")
                }
            }
        }
        .padding(.horizontal, 48).padding(.top, 12)
    }
}

/// Something to confirm before it is removed.
private struct Question {
    let title: String, detail: String, yes: String
    let action: () -> Void
}

// MARK: the lines

private struct HServerRow: View {
    @ObservedObject var model: SetupModel
    let ask: (Question) -> Void
    private let id = Vault.hModels.id

    var body: some View {
        ConnectionRow(mark: .logo("h"), title: "H’s servers", detail: detail.text, bad: detail.bad) {
            if model.signingIn {
                Waiting(text: model.signIn == .waiting ? "Waiting for your browser…" : "Connecting…") { model.cancelSignIn() }
            } else if model.ownServer != nil {
                Button("Use") { model.leaveOwnServer() }.buttonStyle(QuietButton())
                    .help("Your requests and screen images will go to H’s servers").accessibilityLabel("Use H’s servers")
            } else if model.hasHoloKey {
                InUse()
            } else {
                Button("Sign in") { model.connect() }.buttonStyle(QuietButton()).disabled(model.elevenWaiting)
            }
        } menu: {
            if model.hasHoloKey {
                Button("Check") { model.check(id) }
                Button("Replace key…") { model.enterKey(Vault.hModels) }
                if let link = Vault.hModels.link { Button("Manage keys") { NSWorkspace.shared.open(link) } }
                if model.inVault[id] == true {
                    Divider()
                    Button("Disconnect…") {
                        ask(
                            Question(
                                title: "Disconnect H on this Mac?",
                                detail: "This removes your key from this Mac. To revoke it on H Platform, use Manage keys.", yes: "Disconnect"
                            ) { model.remove(id) })
                    }
                }
            } else {
                Button("Use an API key…") { model.enterKey(Vault.hModels) }
            }
        }
    }

    private var detail: (text: String, bad: Bool) {
        if case .failed(let reason) = model.signIn { return (reason, true) }
        return model.status(id) ?? ("Holo, with your H account", false)
    }
}

private struct OwnServerRow: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        if let server = model.ownServer {
            ConnectionRow(mark: .symbol("laptopcomputer"), title: "Your own server", detail: "\(model.ownModel) · \(where: server)") {
                InUse()
            } menu: {
                if model.ownModels.count > 1 {
                    Picker("Model", selection: Binding(get: { model.ownModel }, set: { model.chooseOwnModel($0) })) {
                        ForEach(model.ownModels, id: \.self) { Text($0).tag($0) }
                    }
                }
                Button("Disconnect") { model.leaveOwnServer() }
            }
            .help(server.absoluteString)
        } else {
            ConnectionRow(mark: .symbol("laptopcomputer"), title: "Your own server", detail: "vLLM, Ollama, LM Studio…") {
                Button("Set up") { model.sheet = .server }.buttonStyle(QuietButton()).disabled(model.signingIn)
                    .accessibilityLabel("Set up your own server")
            }
        }
    }
}

extension String.StringInterpolation {
    fileprivate mutating func appendInterpolation(where server: URL) {
        appendLiteral(OwnServer.place(server) == .thisMac ? "nothing leaves this Mac" : "your data goes to \(server.host ?? "")")
    }
}

private struct ElevenLabsRow: View {
    @ObservedObject var model: SetupModel
    let ask: (Question) -> Void
    private let item = Vault.elevenLabs

    var body: some View {
        ConnectionRow(mark: .logo("elevenlabs"), title: item.title, detail: detail.text, bad: detail.bad, off: model.localOnly) {
            if model.elevenWaiting {
                Waiting(text: "Waiting for your browser…") { model.cancelSignIn() }
            } else if model.hasElevenLabs {
                UseButton(model: model, engine: "elevenlabs", title: item.title)
            } else {
                Button("Connect") {
                    if ElevenLabsConnection.supported { model.connectElevenLabs() } else { model.enterKey(item) }
                }
                .buttonStyle(QuietButton()).disabled(model.signingIn || model.localOnly).accessibilityLabel("Connect ElevenLabs")
            }
        } menu: {
            if model.hasElevenLabs {
                Button("Check") { model.check(item.id) }
                if model.elevenConnected {
                    Divider()
                    Button("Disconnect…") {
                        ask(
                            Question(
                                title: "Disconnect ElevenLabs?",
                                detail: "This removes Hover’s ElevenLabs session from this Mac. Other apps stay signed in.", yes: "Disconnect"
                            ) { model.remove(item.id) })
                    }
                } else {
                    KeyMenu(model: model, item: item)
                }
            } else {
                Button("Use an API key…") { model.enterKey(item) }
            }
        }
    }

    private var detail: (text: String, bad: Bool) {
        if model.localOnly { return ("Off, so that nothing leaves this Mac", false) }
        return model.status(item.id) ?? (
            model.elevenConnected || !model.hasElevenLabs ? "In the cloud, with your account" : "In the cloud, with your API key", false
        )
    }
}

/// Parakeet, its download and its removal.
private struct LocalVoiceRow: View {
    @ObservedObject var model: SetupModel
    let ask: (Question) -> Void
    @Environment(\.palette) private var p
    private var megabytes: Int { Int(ParakeetDownload.size / 1_000_000) }

    var body: some View {
        if model.localVoice == .ready {
            row {
                UseButton(model: model, engine: "local", title: "the voice model on this Mac")
            } menu: {
                Button("Remove from this Mac…") {
                    ask(
                        Question(
                            title: "Remove the voice model?", detail: "This frees \(megabytes) MB. You can download it again at any time.", yes: "Remove"
                        ) { model.removeVoice() })
                }
            }
        } else {
            row { action }
        }
    }

    private func row(@ViewBuilder action: () -> some View) -> some View { row(action: action) { EmptyView() } }
    private func row<M: View>(@ViewBuilder action: () -> some View, @ViewBuilder menu: () -> M) -> some View {
        ConnectionRow(mark: .logo("nvidia"), title: "On this Mac", detail: detail.text, bad: detail.bad, action: action, menu: menu)
    }

    private var detail: (text: String, bad: Bool) {
        switch model.localVoice {
        case .downloading(let share): return ("Downloading, \(Int(share * Double(megabytes))) of \(megabytes) MB", false)
        case .preparing: return ("Getting it ready. This takes up to a minute, once.", false)
        case .failed(let reason): return (reason, true)
        case .absent, .ready: return ("NVIDIA Parakeet. Free, your voice stays here", false)
        }
    }

    @ViewBuilder private var action: some View {
        switch model.localVoice {
        case .downloading(let share):
            Capsule().fill(p.hairline).frame(width: 90, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(p.accent).frame(width: max(4, 90 * share), height: 4) }
                .accessibilityElement().accessibilityLabel("Voice model download").accessibilityValue("\(Int(share * 100)) percent")
            Button("Cancel") { model.cancelVoice() }.buttonStyle(LinkButton())
        case .preparing: StatusMark(kind: .waiting, size: 16)
        case .failed: Button("Try again") { model.downloadVoice() }.buttonStyle(QuietButton())
        case .absent, .ready: Button("Download \(megabytes) MB") { model.downloadVoice() }.buttonStyle(QuietButton())
        }
    }
}

/// A voice the user added with the last line.
private struct AddedVoiceRow: View {
    @ObservedObject var model: SetupModel
    let item: Vault.Item

    var body: some View {
        let engine = CloudSpeech.engine(of: item.id) ?? "", own = item == Vault.ownVoice, off = !model.mayUse(item)
        let place = own ? model.ownVoice.map { "\($0.model) · \($0.base.host ?? "")" } ?? "" : "In the cloud, with your API key"
        let status = model.status(item.id)
        ConnectionRow(
            mark: RowMark.of(item), title: own ? "Your speech server" : item.title,
            detail: off ? "Off, so that nothing leaves this Mac" : status?.text ?? place, bad: !off && status?.bad == true, off: off
        ) {
            UseButton(model: model, engine: engine, title: item.title).disabled(off)
        } menu: {
            Button("Check") { model.check(item.id) }.disabled(off)
            if own {
                Button("Change…") { model.addVoice(item) }
                Divider()
                Button("Remove") { model.remove(item.id) }
            } else {
                KeyMenu(model: model, item: item)
            }
        }
    }
}

private struct KeyMenu: View {
    @ObservedObject var model: SetupModel
    let item: Vault.Item
    var body: some View {
        let saved = model.inVault[item.id] == true
        Button(saved ? "Replace key…" : "Save a key in Hover…") { model.enterKey(item) }
        if let link = item.link { Button("Manage keys") { NSWorkspace.shared.open(link) } }
        if saved {
            Divider()
            Button("Remove") { model.remove(item.id) }
        }
    }
}

// MARK: what a line is made of

private enum RowMark {
    case logo(String), symbol(String)

    static func of(_ item: Vault.Item) -> RowMark {
        switch item {
        case Vault.hModels: return .logo("h")
        case Vault.elevenLabs: return .logo("elevenlabs")
        case Vault.gradium: return .logo("gradium")
        case Vault.mistral: return .logo("mistral")
        case Vault.openAI: return .logo("openai")
        case Vault.groq: return .logo("groq")
        default: return .symbol("chevron.left.forwardslash.chevron.right")
        }
    }
}

private struct MarkTile: View {
    let mark: RowMark
    @Environment(\.palette) private var p
    var body: some View {
        Group {
            switch mark {
            case .logo(let name):
                if let logo = Self.logo(name) { Image(nsImage: logo).resizable().scaledToFit().frame(width: 22, height: 17) }
            case .symbol(let name): Image(systemName: name).font(.system(size: 14, weight: .medium))
            }
        }
        .foregroundStyle(p.ink)
        .frame(width: 34, height: 34)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.raised))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.hairline, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private static var logos: [String: NSImage] = [:]
    /// `Resources/Logos`, drawn in the ink of the page.
    private static func logo(_ name: String) -> NSImage? {
        if let known = logos[name] { return known }
        guard let url = Bundle.main.url(forResource: name, withExtension: "svg", subdirectory: "Logos"), let image = NSImage(contentsOf: url) else {
            return nil
        }
        image.isTemplate = true
        logos[name] = image
        return image
    }
}

private struct RowGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink).padding(.leading, 2).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }.panel()
        }
    }
}

private struct RowLine: View {
    @Environment(\.palette) private var p
    var body: some View { Rectangle().fill(p.hairline).frame(height: 1) }
}

private struct ConnectionRow<Action: View, Items: View>: View {
    let mark: RowMark
    let title: String
    let detail: String
    var bad = false
    var off = false
    @ViewBuilder let action: Action
    @ViewBuilder let menu: Items
    @Environment(\.palette) private var p

    init(
        mark: RowMark, title: String, detail: String, bad: Bool = false, off: Bool = false, @ViewBuilder action: () -> Action,
        @ViewBuilder menu: () -> Items = { EmptyView() }
    ) {
        self.mark = mark; self.title = title; self.detail = detail; self.bad = bad; self.off = off
        self.action = action(); self.menu = menu()
    }

    var body: some View {
        HStack(spacing: 13) {
            Group {
                MarkTile(mark: mark)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                    Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(bad ? p.bad : p.soft).lineLimit(2).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .opacity(off ? 0.5 : 1)
            Spacer(minLength: 0)
            HStack(spacing: 10) { action }.fixedSize()
            more.frame(width: 26, height: 26)
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8).frame(minHeight: 60)
    }

    @ViewBuilder private var more: some View {
        if Items.self == EmptyView.self {
            Color.clear
        } else if SetupSnapshot.rendering {
            dots  // ImageRenderer cannot draw a menu
        } else {
            Menu {
                menu
            } label: {
                dots
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).clickCursor()
            .accessibilityLabel("More for \(title)")
        }
    }

    private var dots: some View {
        Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(p.faint).frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }
}

private struct InUse: View {
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 7) {
            StatusMark(kind: .granted, size: 16)
            Text("In use").font(SetupTheme.sans(13, .medium)).foregroundStyle(p.ink)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct UseButton: View {
    @ObservedObject var model: SetupModel
    let engine: String
    let title: String
    var body: some View {
        if model.engineInUse == engine {
            InUse()
        } else {
            Button("Use") { model.use(engine) }.buttonStyle(QuietButton()).disabled(model.localOnly && engine == "elevenlabs")
                .accessibilityLabel("Use \(title)")
        }
    }
}

private struct Waiting: View {
    let text: String
    let cancel: () -> Void
    @Environment(\.palette) private var p
    var body: some View {
        StatusMark(kind: .waiting, size: 15)
        Text(text).font(SetupTheme.sans(13, .medium)).foregroundStyle(p.ink)
        Button("Cancel", action: cancel).buttonStyle(LinkButton()).keyboardShortcut(.cancelAction)
    }
}

// MARK: the sheet

/// What a line needs from the user, over the page: a key, or the address of a server.
struct ConnectSheet: View {
    @ObservedObject var model: SetupModel
    let sheet: SetupModel.Sheet
    @Environment(\.palette) private var p
    @FocusState private var focus: String?

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).contentShape(Rectangle()).onTapGesture {}
            VStack(alignment: .leading, spacing: 0) {
                switch sheet {
                case .server: server
                case .add: add
                case .key(let item): key(item)
                }
            }
            .padding(22).frame(width: 480)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.panel))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(p.hairline, lineWidth: 1))
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
        }
        .onAppear { focusFirst() }
        .onChange(of: model.adding) { _, _ in focusFirst() }
    }

    private func focusFirst() {
        switch sheet {
        case .server: focus = "address"
        case .add: focus = model.adding == Vault.ownVoice ? "address" : "key"
        case .key: focus = "key"
        }
    }

    private func heading(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(SetupTheme.sans(16, .semibold)).foregroundStyle(p.ink).accessibilityAddTraits(.isHeader)
            Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 16)
    }

    private func key(_ item: Vault.Item) -> some View {
        Group {
            heading(item == Vault.hModels ? "H’s servers" : item.title, item.detail)
            keyField(item)
            end(busy: model.saving(item.id), ready: !model.draft(item).isEmpty, error: model.refusal(item.id)) { model.save(item.id) }
        }
    }

    @ViewBuilder private var add: some View {
        let item = model.adding, own = item == Vault.ownVoice
        heading(
            own && model.ownVoice != nil ? "Your speech server" : "Any other model",
            own ? "Any server with OpenAI’s transcription API, on this Mac or elsewhere." : "What you say is sent to the service you pick.")
        HStack(spacing: 8) { ForEach(SetupModel.moreVoices) { tile($0) } }
            .padding(.bottom, 16).disabled(model.saving(item.id))
        if own {
            labelled("Address") {
                InputField(hint: model.ownVoiceAddress.isEmpty ? "http://127.0.0.1:8000/v1" : nil) {
                    TextField("Address", text: $model.ownVoiceAddress, prompt: Text(""))
                        .focused($focus, equals: "address").onSubmit(model.connectVoice)
                }
            }
            HStack(spacing: 10) {
                labelled("Model") {
                    InputField(hint: model.ownVoiceModel.isEmpty ? "whisper-large-v3" : nil) {
                        TextField("Model", text: $model.ownVoiceModel, prompt: Text(""))
                            .onSubmit(model.connectVoice)
                    }
                }
                labelled("API key") { secret(item, submit: model.connectVoice) }
            }
            if let url = VoiceServer.address(model.ownVoiceAddress), case .elsewhere(let host, let encrypted) = OwnServer.place(url) {
                note("Your voice will be sent to \(host)." + (encrypted ? "" : " The connection is not encrypted (http): use it only on a network you trust."))
            }
        } else {
            keyField(item)
        }
        end(busy: model.saving(item.id), ready: model.canConnectVoice, error: model.refusal(item.id), go: model.connectVoice)
    }

    @ViewBuilder private var server: some View {
        heading("Your own server", "Run vLLM, llama.cpp, LM Studio, MLX, Ollama… with a model that reads images and calls tools.")
        labelled("Address") {
            InputField(hint: model.ownAddress.isEmpty ? "http://127.0.0.1:8000/v1" : nil) {
                TextField("Address", text: $model.ownAddress, prompt: Text(""))
                    .focused($focus, equals: "address").onSubmit(model.connectOwnServer)
            }
        }
        labelled("API key") {
            InputField(hint: model.ownKey.isEmpty ? "Optional" : nil) {
                SecureField("API key", text: $model.ownKey, prompt: Text("")).onSubmit(model.connectOwnServer)
            }
        }
        if model.ownUnlisted {
            labelled("Model") {
                InputField(hint: model.ownName.isEmpty ? "Name of the model" : nil) {
                    TextField("Model", text: $model.ownName, prompt: Text("")).onSubmit(model.connectOwnServer)
                }
            }
        }
        if let url = OwnServer.address(model.ownAddress) { WhereDataGoes(place: OwnServer.place(url)).padding(.bottom, 4) }
        end(
            busy: model.ownState == .connecting, ready: !model.ownAddress.trimmingCharacters(in: .whitespaces).isEmpty,
            error: {
                if case .failed(let text) = model.ownState { return text }; return nil
            }(), go: model.connectOwnServer)
    }

    private func tile(_ item: Vault.Item) -> some View {
        let on = model.adding == item, off = !model.mayAdd(item)
        return Button {
            model.addVoice(item)
        } label: {
            VStack(spacing: 9) {
                MarkTile(mark: .of(item))
                Text(item.title).font(SetupTheme.sans(13, .medium)).foregroundStyle(p.ink)
            }
            .frame(maxWidth: .infinity).frame(height: 82)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.ground.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? p.accent : p.hairline, lineWidth: on ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).clickCursor().disabled(off).opacity(off ? 0.4 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func keyField(_ item: Vault.Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(item == Vault.hModels ? "H" : item.title) API key").font(SetupTheme.sans(12.5, .medium)).foregroundStyle(p.ink)
                Spacer()
                if let link = item.link { Button("Get a key") { NSWorkspace.shared.open(link) }.buttonStyle(LinkButton()) }
            }
            secret(item) { sheet == .add ? model.connectVoice() : model.save(item.id) }
        }
        .padding(.bottom, 12)
    }

    private func secret(_ item: Vault.Item, submit: @escaping () -> Void) -> some View {
        let hint = item != Vault.ownVoice ? "Paste your key" : model.keepsVoiceKey ? "Unchanged" : "Optional"
        return InputField(hint: (model.drafts[item.id] ?? "").isEmpty ? hint : nil) {
            SecureField(
                "\(item.title) API key", text: Binding(get: { model.drafts[item.id] ?? "" }, set: { model.drafts[item.id] = $0 }),
                prompt: Text("")
            )
            .focused($focus, equals: "key").onSubmit(submit)
        }
    }

    private func labelled(_ title: String, @ViewBuilder _ field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(SetupTheme.sans(12.5, .medium)).foregroundStyle(p.ink)
            field()
        }
        .padding(.bottom, 12)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
    }

    private func end(busy: Bool, ready: Bool, error: String?, go: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            if let error { Text(error).font(SetupTheme.sans(12.5)).foregroundStyle(p.bad).fixedSize(horizontal: false, vertical: true) }
            Spacer(minLength: 0)
            if busy { StatusMark(kind: .waiting, size: 15).accessibilityLabel("Checking connection") }
            Button("Cancel") { model.closeSheet() }.buttonStyle(LinkButton()).keyboardShortcut(.cancelAction)
            Button("Connect", action: go).buttonStyle(PrimaryButton()).disabled(busy || !ready)
        }
        .padding(.top, 4)
    }
}
