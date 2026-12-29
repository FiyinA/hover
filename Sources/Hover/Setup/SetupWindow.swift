import AppKit
import DiveKit
import SwiftUI

/// Owns the setup / settings window (one window, two modes).
@MainActor final class SetupWindowController: NSObject, NSWindowDelegate {
    static let shared = SetupWindowController()
    let model = SetupModel()
    private var window: NSWindow?

    func showOnboarding(page: SetupModel.Page? = nil) {
        model.mode = .onboarding
        if let page { model.page = page }
        present()
    }

    func showSettings(tab: SetupModel.Tab = .permissions) {
        model.mode = .settings
        model.tab = tab
        present()
    }

    func close() { window?.close() }

    /// Hover was opened while it runs: the setup comes back where it was left. False when nothing is missing.
    func resume() -> Bool {
        guard SetupModel.needsSetup else { return false }
        if window?.isVisible == true { present() } else { showOnboarding() }
        return true
    }

    private func present() {
        model.refreshPermissions()
        model.refreshKeys()
        model.startPolling()
        let window = self.window ?? makeWindow()
        self.window = window
        window.title = model.mode == .settings ? "Hover Settings" : "Welcome to Hover"
        if !window.isVisible { window.center() }
        // macOS can refuse to bring an app forward: with Terminal's Secure Keyboard Entry on, Hover opened from Terminal
        // stayed behind it. The window goes above the others by itself, and is a normal one once Hover is active.
        if !NSApp.isActive { window.level = .floating }
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func becameActive() { window?.level = .normal }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SetupRoot.size),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        let host = NSHostingView(rootView: Themed { SetupRoot(model: self.model) })
        host.safeAreaRegions = []  // the page draws under the transparent title bar, as in the snapshots
        host.frame = NSRect(origin: .zero, size: SetupRoot.size)
        window.contentView = host
        return window
    }

    func windowWillClose(_ notification: Notification) {
        model.leaveVault()
        model.stopPolling()
        DragHelper.shared.close()
    }
}

/// Renders every page to PNG (light and dark) for design review, without showing anything on screen:
/// `Hover --snapshot-setup DIR`.
@MainActor enum SetupSnapshot {
    private(set) static var rendering = false

    static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        rendering = true
        let model = SetupModel()
        model.states = [.accessibility: .granted, .screen: .notAsked, .microphone: .notAsked]
        model.asked = [.screen]
        model.stopPolling()
        var shots: [(String, () -> Void)] = []
        for page in SetupModel.Page.allCases {
            shots.append(
                (
                    "onboarding-\(page)",
                    {
                        model.mode = .onboarding; model.page = page
                    }
                ))
        }
        for (name, state) in [("absent", .absent), ("downloading", .downloading(0.42)), ("preparing", .preparing), ("ready", .ready)]
            as [(String, SetupModel.LocalVoice)]
        {
            shots.append(
                (
                    "onboarding-speech-\(name)",
                    {
                        model.mode = .onboarding; model.page = .speech; model.localVoice = state
                    }
                ))
        }
        let servers: [(String, String, URL?, [String])] = [
            ("empty", "", nil, []), ("mac", "http://127.0.0.1:8000/v1", nil, []), ("remote", "http://192.168.1.20:8000/v1", nil, []),
            ("connected", "", URL(string: "http://127.0.0.1:8000/v1"), ["Holo4-35B-A3B-4bit"]),
            ("connected-remote", "", URL(string: "http://192.168.1.20:8000/v1"), ["Holo4-35B-A3B-4bit"]),
        ]
        for mode in [SetupModel.Mode.onboarding] {
            for (name, address, server, models) in servers {
                shots.append(
                    (
                        "\(mode)-own-server-\(name)",
                        {
                            model.mode = mode; model.page = .vault; model.tab = .vault; model.select(.own)
                            model.ownAddress = address; model.ownServer = server; model.ownModels = models; model.ownModel = models.first ?? ""
                        }
                    ))
            }
        }
        shots.append(
            (
                "onboarding-speech-local-only",
                {
                    model.mode = .onboarding; model.page = .speech; model.localVoice = .absent
                }
            ))
        shots.append(
            (
                "onboarding-own-server-in-use-h-shown",
                {
                    model.page = .vault; model.select(.h)
                }
            ))
        shots.append(
            (
                "onboarding-h-signed-out",
                {
                    model.ownServer = nil; model.inVault = [:]; model.elsewhere = [:]
                }
            ))
        let key = [Vault.hModels.id: true]
        let voices: [(String, () -> Void)] = [
            (
                "signed-out",
                {
                    model.inVault = [:]; model.localVoice = .absent; model.engineInUse = "local"
                }
            ),
            (
                "local",
                {
                    model.inVault = key; model.localVoice = .ready; model.engineInUse = "local"
                }
            ),
            (
                "elevenlabs",
                {
                    model.inVault = key.merging([Vault.elevenLabs.id: true]) { $1 }; model.localVoice = .ready; model.engineInUse = "elevenlabs"
                }
            ),
            (
                "many",
                {
                    for item in [Vault.elevenLabs, Vault.gradium, Vault.mistral] { model.inVault[item.id] = true }
                    model.localVoice = .downloading(0.42); model.engineInUse = "mistral"
                }
            ),
            ("add", { model.addVoice(Vault.mistral) }),
            (
                "add-other",
                {
                    model.addVoice(Vault.ownVoice); model.ownVoiceAddress = "http://192.168.1.20:8000/v1"
                }
            ),
            (
                "key-refused",
                {
                    model.enterKey(Vault.elevenLabs); model.checks[Vault.elevenLabs.id] = .refused("The service refused this key")
                }
            ),
            (
                "server",
                {
                    model.sheet = .server; model.ownAddress = "http://127.0.0.1:8000/v1"
                }
            ),
            (
                "local-only",
                {
                    model.inVault = key.merging([Vault.mistral.id: true]) { $1 }; model.localVoice = .ready; model.engineInUse = "local"
                    model.ownServer = URL(string: "http://127.0.0.1:8000/v1"); model.ownModel = "Holo4-35B-A3B-4bit"
                }
            ),
        ]
        for (name, setup) in voices {
            shots.append(
                (
                    "settings-voice-\(name)",
                    {
                        model.mode = .settings; model.tab = .vault; model.sheet = nil; model.checks = [:]; model.elsewhere = [:]
                        model.elevenConnected = false; model.ownServer = nil
                        setup()
                    }
                ))
        }
        shots.append(
            (
                "reset",
                {
                    model.ownServer = nil; model.sheet = nil; model.tab = .permissions
                }
            ))
        for tab in SetupModel.Tab.allCases where tab != .advanced {  // it shows the menu of a running Hover
            shots.append(
                (
                    "settings-\(tab)",
                    {
                        model.mode = .settings; model.tab = tab
                    }
                ))
        }
        // The agent's pointer at four moments of its loop (drifting, gliding, pressing, leaving).
        for t in [1.0, 3.7, 4.4, 5.3] {
            shots.append(
                (
                    "welcome-cursor-\(t)",
                    {
                        model.mode = .onboarding; model.page = .welcome; WelcomePage.cursorTime = t
                    }
                ))
        }
        for (name, setup) in shots {
            for (scheme, palette) in [("light", SetupTheme.light), ("dark", SetupTheme.dark)] {
                setup()
                let view = SetupRoot(model: model).environment(\.palette, palette)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                    let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:])
                else { continue }
                try? png.write(to: dir.appendingPathComponent("\(name)-\(scheme).png"))
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))  // the page that goes away resets its choices: not those of the next shot
            }
        }
        // The drag helper on its own (the first render of it can miss its images: rendered twice).
        for (scheme, palette) in [("light", SetupTheme.light), ("dark", SetupTheme.dark), ("light", SetupTheme.light)] {
            let renderer = ImageRenderer(content: DragHelperView(kind: .accessibility, close: {}, snapshot: true).environment(\.palette, palette))
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                let png = rep.representation(using: .png, properties: [:])
            {
                try? png.write(to: dir.appendingPathComponent("drag-helper-\(scheme).png"))
            }
        }
    }
}
