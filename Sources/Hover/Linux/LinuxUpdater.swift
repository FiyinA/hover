#if os(Linux)
    import AppKit
    import DiveKit

    /// Hover comes as a package of the system's own on Linux, which keeps it up to date: it never replaces itself.
    @MainActor final class Updater {
        static let available = false
        var ready: String? { nil }
        var onChange: (() -> Void)?
        func start() {}
        func refresh() {}
        func check() {}
        func restart() {}
        func finish() {}
    }

    extension AppDelegate {
        func uninstallHover() {
            Task {
                let answer = await Dialog.ask(
                    "Delete what Hover keeps?",
                    "This deletes your keys, settings, app preferences, logs and the voice model from this PC, then Hover quits. The deleted data can’t be recovered. The app itself is removed like any other of your system.\n\nYour H account stays. To revoke the key Hover used, go to platform.hcompany.ai.",
                    choices: [Dialog.Choice(title: "Delete", look: .quiet), .no()])
                guard answer == 0 else { return }
                stopTask()
                guard Self.erase() == 0 else { return await Dialog.tell("Some files are left", "Delete the folder ~/.local/share/Hover yourself.") }
                exit(0)
            }
        }
        /// `Hover --erase`: everything Hover keeps on this PC.
        static func erase() -> Int32 {
            OneAtATime.end()
            return Uninstall.erase(bundle: "io.holodive.agent").isEmpty ? 0 : 1
        }
    }
#endif
