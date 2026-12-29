import CHoverWin
import Foundation
import WinSDK

/// Programs that run, by process.
enum RunningPrograms {
    static func path(_ pid: pid_t) -> String? {
        let path = DesktopWindow.text { hv_process_path(pid, $0, $1) }
        // Replaced while it runs, by an update.
        return path.isEmpty ? nil : path.hasSuffix(" (deleted)") ? String(path.dropLast(10)) : path
    }
    /// When it started: with the pid, it names a process for good, since a pid is given again.
    static func started(_ pid: pid_t) -> UInt64? {
        let at = hv_process_started(pid)
        return at == 0 ? nil : at
    }
    static func name(_ pid: pid_t) -> String { path(pid).map { ProgramIdentity.of($0).name } ?? "pid \(pid)" }
}

/// What the shared code calls a bundle: an app's identifier and the name people give it. Apps that also exist on the Mac keep
/// their identifier there, so that every list of the shared code (browsers, password managers, terminals, chats) holds here.
struct ProgramIdentity: Equatable {
    let id: String
    let name: String

    private static let known: [String: (String, String)] = {
        var m: [String: (String, String)] = [
            "chrome": ("com.google.Chrome", "Google Chrome"), "msedge": ("com.microsoft.edgemac", "Microsoft Edge"),
            "firefox": ("org.mozilla.firefox", "Firefox"), "firefox-esr": ("org.mozilla.firefox", "Firefox"), "firefox-bin": ("org.mozilla.firefox", "Firefox"),
            "brave": ("com.brave.Browser", "Brave Browser"), "opera": ("com.operasoftware.Opera", "Opera"), "vivaldi-bin": ("com.vivaldi.Vivaldi", "Vivaldi"),
            "chromium": ("org.chromium.Chromium", "Chromium"), "chromium-browser": ("org.chromium.Chromium", "Chromium"), "zen": ("app.zen-browser.zen", "Zen"),
            "1password": ("com.1password.1password", "1Password"), "bitwarden": ("com.bitwarden.desktop", "Bitwarden"),
            "bitwarden-app": ("com.bitwarden.desktop", "Bitwarden"), "keepassxc": ("org.keepassxc.keepassxc", "KeePassXC"),
            "enpass": ("in.sinew.Enpass-Desktop", "Enpass"), "proton-pass": ("me.proton.pass.electron", "Proton Pass"),
            "nordpass": ("com.nordsec.nordpass", "NordPass"), "seahorse": ("com.apple.keychainaccess", "Passwords and Keys"),
            "kwalletmanager5": ("com.apple.keychainaccess", "KWalletManager"), "kwalletmanager": ("com.apple.keychainaccess", "KWalletManager"),
            "nautilus": ("com.apple.finder", "Files"), "nemo": ("com.apple.finder", "Files"), "thunar": ("com.apple.finder", "Thunar"),
            "dolphin": ("com.apple.finder", "Dolphin"), "pcmanfm": ("com.apple.finder", "PCManFM"), "pcmanfm-qt": ("com.apple.finder", "PCManFM"),
            "caja": ("com.apple.finder", "Caja"),
            "gnome-control-center": ("com.apple.systempreferences", "Settings"), "systemsettings": ("com.apple.systempreferences", "System Settings"),
            "xfce4-settings-manager": ("com.apple.systempreferences", "Settings"),
            "thunderbird": ("org.mozilla.thunderbird", "Thunderbird"), "thunderbird-bin": ("org.mozilla.thunderbird", "Thunderbird"),
            "slack": ("com.tinyspeck.slackmacgap", "Slack"), "discord": ("com.hnc.Discord", "Discord"),
            "teams-for-linux": ("com.microsoft.teams2", "Microsoft Teams"),
            "telegram-desktop": ("org.telegram.desktop", "Telegram"), "telegram": ("org.telegram.desktop", "Telegram"),
            "signal-desktop": ("org.whispersystems.signal-desktop", "Signal"), "code": ("com.microsoft.VSCode", "Visual Studio Code"),
            "gnome-text-editor": ("com.apple.TextEdit", "Text Editor"), "gedit": ("com.apple.TextEdit", "Text Editor"), "kate": ("com.apple.TextEdit", "Kate"),
            "mousepad": ("com.apple.TextEdit", "Mousepad"), "obsidian": ("md.obsidian", "Obsidian"), "soffice.bin": ("org.libreoffice.script", "LibreOffice"),
            "alacritty": ("org.alacritty", "Alacritty"), "wezterm-gui": ("com.github.wez.wezterm", "WezTerm"), "warp": ("dev.warp.Warp", "Warp"),
        ]
        // They ask for a password of the system's.
        for prompt in [
            "gcr-prompter", "gcr4-ssh-askpass", "polkit-gnome-authentication-agent-1", "polkit-kde-authentication-agent-1",
            "polkit-mate-authentication-agent-1",
            "lxqt-policykit-agent", "xfce-polkit", "ksecretd", "kwalletd5", "kwalletd6", "pinentry-gnome3", "pinentry-gtk-2", "pinentry-qt", "ssh-askpass",
            "ksshaskpass",
        ] { m[prompt] = ("com.apple.Passwords", "Password prompt") }
        for (file, name) in [
            "gnome-terminal-server": "Terminal", "ptyxis": "Terminal", "ptyxis-agent": "Terminal", "kgx": "Console", "konsole": "Konsole", "xterm": "XTerm",
            "uxterm": "XTerm", "urxvt": "URxvt", "xfce4-terminal": "Terminal", "mate-terminal": "Terminal", "lxterminal": "Terminal", "qterminal": "Terminal",
            "terminator": "Terminator", "tilix": "Tilix", "kitty": "kitty", "foot": "foot", "st": "st", "ghostty": "Ghostty", "x-terminal-emulator": "Terminal",
            "guake": "Guake", "yakuake": "Yakuake",
        ] { m[file] = ("com.apple.Terminal", name) }
        return m
    }()

    private static let seen = OSAllocatedUnfairLock(initialState: [String: ProgramIdentity]())

    static func of(_ path: String) -> ProgramIdentity {
        if let found = seen.withLock({ $0[path] }) { return found }
        let file = path.split(separator: "/").last.map(String.init) ?? path
        let made: ProgramIdentity
        if let (id, name) = known[file.lowercased()] {
            made = .init(id: id, name: name)
        } else {
            made = .init(id: "linux." + file.lowercased(), name: described(path) ?? file)
        }
        seen.withLock { $0[path] = made }
        return made
    }

    /// The name of the installed app it belongs to, unless several share the program (Python, a runtime).
    private static func described(_ path: String) -> String? {
        guard let raw = hv_apps() else { return nil }
        defer { free(raw) }
        let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let names = String(decodingCString: raw, as: UTF16.self).split(separator: "\n").compactMap { line -> String? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[2].isEmpty, URL(fileURLWithPath: String(parts[2])).resolvingSymlinksInPath().path == real else { return nil }
            return String(parts[0])
        }
        return names.count == 1 ? names[0] : nil
    }

    static func files(of id: String) -> [String] {
        if id.hasPrefix("linux.") { return [String(id.dropFirst(6))] }
        return known.filter { $0.value.0.caseInsensitiveCompare(id) == .orderedSame }.map(\.key).sorted()
    }
}

/// What is installed.
enum InstalledPrograms {
    static func url(id: String) -> URL? {
        let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/local/bin:/usr/bin:/bin").split(separator: ":").filter { $0.hasPrefix("/") }
        // Some are started by a script of another name.
        let scripts = ["chrome": "google-chrome", "msedge": "microsoft-edge", "vivaldi-bin": "vivaldi", "brave": "brave-browser", "soffice.bin": "soffice"]
        for file in ProgramIdentity.files(of: id) {
            for name in [file, scripts[file]].compactMap({ $0 }) {
                for folder in folders where FileManager.default.isExecutableFile(atPath: folder + "/" + name) {
                    return URL(fileURLWithPath: folder + "/" + name)
                }
            }
        }
        return nil
    }
}

public struct NSApplicationActivationOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let activateAllWindows = Self(rawValue: 1)
}

public final class NSRunningApplication: Equatable, @unchecked Sendable {
    public let processIdentifier: pid_t
    private let started: UInt64
    private let path: String?
    private let identity: ProgramIdentity?

    public init?(processIdentifier pid: pid_t) {
        guard pid > 0, let started = RunningPrograms.started(pid) else { return nil }
        processIdentifier = pid
        self.started = started
        path = RunningPrograms.path(pid)
        identity = path.map(ProgramIdentity.of)
    }

    public static let current = NSRunningApplication(processIdentifier: getpid())!
    public static func == (a: NSRunningApplication, b: NSRunningApplication) -> Bool {
        a.processIdentifier == b.processIdentifier && a.started == b.started
    }

    public var bundleIdentifier: String? { identity?.id }
    public var localizedName: String? { identity?.name }
    public var executableURL: URL? { path.map { URL(fileURLWithPath: $0) } }
    public var bundleURL: URL? { executableURL }
    public var isTerminated: Bool { RunningPrograms.started(processIdentifier) != started }
    public var isActive: Bool { NSWorkspace.frontPID() == processIdentifier }
    public var isFinishedLaunching: Bool { !isTerminated }
    /// Nothing hides a program on Linux.
    @discardableResult public func unhide() -> Bool { !isTerminated }
    /// Every window minimized or none at all.
    public var isHidden: Bool { windows(DesktopWindow.onScreen()).isEmpty }
    private func windows(_ all: [HWND]) -> [HWND] {
        all.filter { DesktopWindow.owner($0) == processIdentifier && DesktopWindow.layer($0) == 0 && !DesktopWindow.isDesktop($0) }
    }

    /// Brings its frontmost window forward. False when it has none, or when the desktop refuses.
    @discardableResult public func activate(options: NSApplicationActivationOptions = []) -> Bool {
        windows(DesktopWindow.all()).first.map(NSWorkspace.bringForward) ?? false
    }

    public static func runningApplications(withBundleIdentifier id: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier?.caseInsensitiveCompare(id) == .orderedSame }
    }

    public enum ActivationPolicy: Sendable { case regular, accessory }
    /// Regular: it has a window that Alt+Tab shows.
    public var activationPolicy: ActivationPolicy { windows(DesktopWindow.all()).contains { !DesktopWindow.title($0).isEmpty } ? .regular : .accessory }

    /// The program of an installed app that has a window now, by the name of that app.
    public static func running(app id: String) -> NSRunningApplication? {
        let name = Array(id.utf16) + [0]
        return DesktopWindow.all().first { hwnd in
            DesktopWindow.layer(hwnd) == 0 && !DesktopWindow.title(hwnd).isEmpty && hv_app_is(0, Int64(hwnd.id), name)
        }.flatMap { NSRunningApplication(processIdentifier: DesktopWindow.owner($0)) }
    }

    /// It runs as another user, such as root: Hover leaves it alone.
    public var outranksHover: Bool {
        var about = stat()
        return stat("/proc/\(processIdentifier)", &about) != 0 || about.st_uid != getuid()
    }
}

public final class NSWorkspace: @unchecked Sendable {
    public static let shared = NSWorkspace()
    public static let didActivateApplicationNotification = Notification.Name("NSWorkspaceDidActivateApplicationNotification")
    public static let applicationUserInfoKey = "NSWorkspaceApplicationKey"
    public let notificationCenter = NotificationCenter()

    public final class OpenConfiguration: @unchecked Sendable {
        public var activates = true
        /// For the shared code: Linux starts no program hidden.
        public var hides = false
        public var arguments: [String] = []
        public init() {}
    }

    static func frontPID() -> pid_t? {
        guard let front = GetForegroundWindow() else { return nil }
        let pid = DesktopWindow.owner(front)
        return pid > 0 ? pid : nil
    }

    public var frontmostApplication: NSRunningApplication? { Self.frontPID().flatMap(NSRunningApplication.init(processIdentifier:)) }

    /// The apps that have a window; services and helpers are not apps.
    public var runningApplications: [NSRunningApplication] {
        var seen = Set<pid_t>()
        return DesktopWindow.all().map(DesktopWindow.owner).filter { seen.insert($0).inserted }.compactMap(NSRunningApplication.init(processIdentifier:))
    }

    @discardableResult static func bringForward(_ hwnd: HWND) -> Bool {
        hv_window_activate(hwnd.id)
        for _ in 0..<40 {
            if GetForegroundWindow() == hwnd { return true }
            Sleep(10)
        }
        return false
    }

    // MARK: following the app in front

    private let follows = OSAllocatedUnfairLock(initialState: false)
    /// Call it once.
    public func followFront() {
        guard
            follows.withLock({ on in
                defer { on = true }; return !on
            })
        else { return }
        let thread = Thread {
            var last: HWND?
            while true {
                Sleep(150)
                guard let front = GetForegroundWindow(), front != last else { continue }
                last = front
                guard let app = NSRunningApplication(processIdentifier: DesktopWindow.owner(front)) else { continue }
                DispatchQueue.main.async {
                    NSWorkspace.shared.notificationCenter.post(
                        name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared, userInfo: [NSWorkspace.applicationUserInfoKey: app])
                }
            }
        }
        thread.name = "hover.front"
        thread.start()
    }

    // MARK: opening

    /// The program that opens this address, or nil when none does.
    public func urlForApplication(toOpen url: URL) -> URL? {
        let path = DesktopWindow.text { hv_opener(url.absoluteString, $0, $1) }
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }
    /// An installed program by the identifier the shared code knows it by.
    public func urlForApplication(withBundleIdentifier id: String) -> URL? { InstalledPrograms.url(id: id) }

    /// Only for an address the caller has already judged: the desktop runs what a scheme or a file type says. A program is started.
    @discardableResult public func open(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        if url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue,
            FileManager.default.isExecutableFile(atPath: url.path)
        {
            return Self.execute([url.path])
        }
        return hv_open(url.absoluteString)
    }

    @discardableResult public func open(_ urls: [URL], withApplicationAt app: URL, configuration: OpenConfiguration) async throws -> NSRunningApplication {
        configuration.arguments = urls.map { $0.isFileURL ? $0.path : $0.absoluteString }
        return try await openApplication(at: app, configuration: configuration)
    }

    public struct OpenError: Error, LocalizedError { public var errorDescription: String? { "The app could not be opened." } }

    /// What the shared code knows a program by, from its path.
    public static func identifier(ofProgram path: String) -> String { ProgramIdentity.of(path).id }
    public static func name(ofProgram path: String) -> String { ProgramIdentity.of(path).name }

    @discardableResult public func openApplication(at url: URL, configuration: OpenConfiguration) async throws -> NSRunningApplication {
        let id = ProgramIdentity.of(url.path).id
        func running() -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
        if configuration.arguments.isEmpty, let open = running() {
            if configuration.activates { open.activate() }
            return open
        }
        let before = frontmostApplication
        guard Self.execute([url.path] + configuration.arguments) else { throw OpenError() }
        // A launcher hands over to another process: the one that comes to the front is the app.
        for _ in 0..<50 {
            if let app = running() { return app }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        if let front = frontmostApplication, front != .current, front != before { return front }
        throw OpenError()
    }

    fileprivate static func execute(_ words: [String]) -> Bool {
        var list = words.map { strdup($0) } + [nil]
        defer { for word in list { free(word) } }
        return hv_spawn(&list)
    }

    // MARK: the files app

    /// The one the user has chosen for folders.
    public static let explorer: String = {
        let path = DesktopWindow.text { hv_opener("file:///", $0, $1) }
        return path.isEmpty ? "/usr/bin/nautilus" : path
    }()
    private static func isFolder(_ hwnd: HWND) -> Bool {
        !DesktopWindow.isDesktop(hwnd) && DesktopWindow.layer(hwnd) == 0
            && RunningPrograms.path(DesktopWindow.owner(hwnd)).map { ProgramIdentity.of($0).id } == "com.apple.finder"
    }
    public var showsFolder: Bool { GetForegroundWindow().map(Self.isFolder) ?? false }
    /// What the files app shows in front: a window, by its number, or the desktop, as 0. Nil for anything else.
    public var folderInFront: UInt64? {
        guard let front = GetForegroundWindow() else { return nil }
        if Self.isFolder(front) { return UInt64(front.id) }
        return DesktopWindow.isDesktop(front) ? 0 : nil
    }
    /// Brings the last one used forward, or opens one.
    public func showFolder() {
        if let open = DesktopWindow.all().first(where: Self.isFolder) { Self.bringForward(open) } else { hv_open(URL.homeDirectory.absoluteString) }
    }
}

/// The app a window says it belongs to, as the desktop's bar groups it.
public func appOfWindow(_ id: CGWindowID) -> String? {
    var name = [UInt16](repeating: 0, count: 512)
    return hv_window_app(Int64(id), &name, Int32(name.count)) ? String(decodingCString: name, as: UTF16.self) : nil
}
