import DiveKit
import SwiftUI

/// H's servers, or a server of the user's own. Looking at a side changes nothing: only its button does.
struct ServerChoice: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        HStack(spacing: 12) {
            card(.h, "cloud", "H’s servers", "Holo models, with your H account. Your words and screen images are sent to H.")
            card(.own, "lock.laptopcomputer", "Your own server", "Any OpenAI-compatible server. If it is on this Mac, nothing leaves it.")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ source: SetupModel.Source, _ symbol: String, _ title: String, _ detail: String) -> some View {
        ChoiceCard(
            symbol: symbol, title: title, detail: detail, selected: model.source == source, inUse: model.sourceInUse == source
        ) { model.select(source) }
    }
}

private struct ChoiceCard: View {
    let symbol: String
    let title: String
    let detail: String
    let selected: Bool
    let inUse: Bool
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(selected ? p.accent : p.soft).frame(width: 20)
                    Text(title).font(SetupTheme.sans(14, .semibold)).foregroundStyle(p.ink)
                    Spacer(minLength: 0)
                    if inUse { Text("In use").font(SetupTheme.sans(12, .medium)).foregroundStyle(p.good) }
                }
                Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.panel))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? p.accent : p.hairline, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .clickCursor()
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The address of the user's server, then its model once it answers, with where their data goes in both cases.
struct OwnServerPanel: View {
    @ObservedObject var model: SetupModel
    @Environment(\.palette) private var p

    var body: some View {
        VStack(spacing: 12) {
            Group {
                if let server = model.ownServer { connected(server) } else { form }
            }
            .padding(16).panel()
            if let url = model.ownServer ?? OwnServer.address(model.ownAddress) { WhereDataGoes(place: OwnServer.place(url)) }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Run vLLM, llama.cpp, LM Studio, MLX, Ollama… with a model that reads images and calls tools.")
                .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                InputField {
                    TextField("Address", text: $model.ownAddress, prompt: Text(verbatim: "http://127.0.0.1:8000/v1").foregroundStyle(p.faint))
                        .onSubmit(model.connectOwnServer)
                }
                InputField {
                    SecureField("Key", text: $model.ownKey, prompt: Text("Key (optional)").foregroundStyle(p.faint)).onSubmit(model.connectOwnServer)
                }
                .frame(width: 150)
                if model.ownState == .connecting {
                    StatusMark(kind: .waiting, size: 15).accessibilityLabel("Connecting")
                    Button("Cancel") { model.cancelOwnServer() }.buttonStyle(LinkButton())
                } else {
                    Button("Connect") { model.connectOwnServer() }.buttonStyle(QuietButton())
                        .disabled(model.ownAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .disabled(model.signingIn)
            if model.ownUnlisted {
                InputField(hint: model.ownName.isEmpty ? "Name of the model" : nil) {
                    TextField("Model", text: $model.ownName, prompt: Text("")).onSubmit(model.connectOwnServer)
                }
            }
            if case .failed(let text) = model.ownState {
                Text(text + (model.hasHoloKey ? " Hover still uses H." : "")).font(SetupTheme.sans(12.5)).foregroundStyle(p.bad).fixedSize(
                    horizontal: false, vertical: true)
            } else if model.hasHoloKey {
                Text("Not connected yet: until then, Hover goes on using H.").font(SetupTheme.sans(12.5)).foregroundStyle(p.soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func connected(_ server: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                StatusMark(kind: .granted, size: 16)
                Text(server.absoluteString).font(SetupTheme.mono(13)).foregroundStyle(p.ink).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Disconnect") { model.leaveOwnServer() }.buttonStyle(LinkButton())
            }
            HStack(spacing: 10) {
                Text("Model").font(SetupTheme.sans(13)).foregroundStyle(p.soft)
                if model.ownModels.count > 1 {
                    Picker("Model", selection: Binding(get: { model.ownModel }, set: { model.chooseOwnModel($0) })) {
                        ForEach(model.ownModels, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                } else {
                    Text(model.ownModel).font(SetupTheme.mono(13)).foregroundStyle(p.ink).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InputField<Content: View>: View {
    /// An example, while the field is empty. The prompt of a text field takes the ink of what is typed.
    var hint: String?
    @ViewBuilder let content: Content
    @Environment(\.palette) private var p
    var body: some View {
        content
            .overlay(alignment: .leading) {
                if let hint { Text(verbatim: hint).foregroundStyle(p.faint).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .textFieldStyle(.plain).font(SetupTheme.mono(13)).foregroundStyle(p.ink).autocorrectionDisabled()
            .padding(.horizontal, 10).frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.raised))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.hairline, lineWidth: 1))
    }
}

/// Said from the address alone, as it is typed. `LocalOnly` holds the first case: keep the two in step.
struct WhereDataGoes: View {
    let place: OwnServer.Place
    @Environment(\.palette) private var p

    private var title: String {
        switch place {
        case .thisMac: return "Nothing leaves this Mac"
        case .elsewhere(let host, _): return "Your data goes to \(host)"
        }
    }
    private var detail: String {
        switch place {
        case .thisMac:
            return "Your words, your voice and your screen stay here. Hover does not contact H, a voice service or GitHub. "
                + "If your server stops, Hover tells you and sends nothing elsewhere."
        case .elsewhere(_, let encrypted):
            return "Your words, screen images and screen text are sent to that server, and never to H."
                + (encrypted ? "" : " The connection is not encrypted (http): use it only on a network you trust.")
                + " For nothing to leave this Mac, run the server here and use an address that starts with http://127.0.0.1."
        }
    }

    var body: some View {
        let here = place == .thisMac
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: here ? "lock.shield.fill" : "arrow.up.right.circle.fill")
                .font(.system(size: 20)).foregroundStyle(here ? p.good : p.soft).frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(SetupTheme.sans(15, .semibold)).foregroundStyle(p.ink)
                Text(detail).font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                if here {
                    Text(
                        "Websites and apps that Hover uses for you still go online, and your server must run the model itself, "
                            + "not pass requests on to a cloud."
                    )
                    .font(SetupTheme.sans(12.5)).foregroundStyle(p.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(here ? p.good.opacity(0.12) : p.panel))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(here ? p.good : p.hairline, lineWidth: here ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }
}
