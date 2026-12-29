import Foundation
@testable import DiveKit

/// A sound output that is not the Mac's.
@MainActor private final class FakeOutput: SoundOutput {
    var level: Int?, muted: Bool?
    /// The levels it can take: one in `step`; 0 takes none.
    let step: Int
    init(level: Int?, muted: Bool? = false, step: Int = 1) { self.level = level; self.muted = muted; self.step = step }
    func set(level: Int) { if step > 0 { self.level = Int((Double(level) / Double(step)).rounded()) * step } }
    func set(muted: Bool) { if step > 0 { self.muted = muted } }
}

// MARK: the Mac's volume, on an output of our own
@MainActor func volumeChecks() async {
    func parsed(_ line: String) -> VolumeChange? {
        if case .success(.volume(let change))? = CommandParser.parse(line) { return change } else { return nil }
    }
    check(parsed("volume 0") == .level(0) && parsed("volume 100") == .level(100), "a level")
    check(parsed("volume +10") == .by(10) && parsed("volume -100") == .by(-100), "a change")
    check(parsed("volume mute") == .muted(true) && parsed("volume Unmute") == .muted(false), "mute and unmute")
    for bad in ["", "101", "+101", "-0", "+0", "30.5", "loud", "30 40", "\(Int.min)"] { check(parsed("volume " + bad) == nil, "no volume “\(bad)”") }

    func step(_ value: Any?) -> HoloTools.Step { HoloTools.translate(name: "set_volume", args: value.map { ["volume": $0] } ?? [:]) }
    check(step("30%").lines == ["volume 30"] && step(30).lines == ["volume 30"] && step(-10).lines == ["volume -10"], "a percentage or a number is read too")
    check(step("+10").caption == "Volume · +10", "caption")
    for bad: Any? in [nil, "", "150", "loud", "30\nopen Notes"] {
        check(step(bad).lines.isEmpty && step(bad).error?.contains("0 to 100") == true, "Holo is told what set_volume takes")
    }
    for request in ["mets le son à 30 %", "把音量调低一点", "Open Safari"] {
        let names = HoloTools.schemas(for: request).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        check(names.contains("set_volume"), "offered in any language")
    }

    func apply(_ change: VolumeChange, _ output: FakeOutput) async -> String {
        do { return try await output.apply(change) } catch { return "✗ \(error)" }
    }
    let output = FakeOutput(level: 50)
    check(await apply(.level(30), output).hasPrefix("The volume is now 30% (it was 50%)."), "the level read back is said")
    _ = await apply(.by(-10), output)
    check(output.level == 20, "a step down")
    _ = await apply(.by(-60), output)
    check(output.level == 0, "never under 0")
    output.level = 95
    _ = await apply(.by(10), output)
    check(output.level == 100, "never over 100")
    check(await apply(.muted(true), output).hasPrefix("The sound is now muted, with the volume at 100%"), "mute")
    check(await apply(.muted(true), output).hasPrefix("The sound was already muted"), "nothing changed, and Holo is told")
    let lower = await apply(.by(-10), output)
    check(output.muted == true && lower.contains("still muted"), "turning it down does not unmute")
    _ = await apply(.by(5), output)
    check(output.muted == false, "turning it up does")
    output.muted = true
    _ = await apply(.level(20), output)
    check(output.muted == false && output.level == 20, "so does a level")

    let steps = FakeOutput(level: 48, step: 6)
    check(await apply(.level(50), steps).hasPrefix("✗ Not done"), "a level the output does not move to is not a success")
    check(await apply(.level(40), steps).hasPrefix("The volume is now 42%"), "the real level is said, not the one asked for")
    check(await apply(.level(10), FakeOutput(level: 50, step: 0)).hasPrefix("✗ Not done"), "an output that ignores it")
    check(await apply(.muted(true), FakeOutput(level: 50, step: 0)).hasPrefix("✗ Not done"), "or ignores mute")
    let screen = FakeOutput(level: nil, muted: nil)
    for change in [VolumeChange.level(30), .by(10), .muted(true)] {
        check(
            await apply(change, screen).hasPrefix(localWords("✗ This sound output has no volume the Mac can set")), "a screen with its own buttons: \(change)")
    }
    check(await apply(.muted(true), FakeOutput(level: 50, muted: nil)).contains("set to 0 instead"), "a volume without a mute")

    // Through the executor. Nothing here is an input event: only the output is replaced.
    InputDriver.reached = nil
    defer { InputDriver.reached = onlyHere }
    let executor = Executor(), frame = Frame(jpeg: Data(), pixelSize: .zero, bounds: .zero, displayID: 0)
    let mine = FakeOutput(level: 50)
    executor.soundOutput = { mine }
    let done = await executor.run(["volume 30"], on: frame, step: 0)
    check(!done.failed && mine.level == 30 && done.report.contains("now 30%"), "Holo gets the level: \(done.report)")
    check(!done.touchedDesktop, "the screen is not expected to change, so an unchanged one is no failure")
    executor.soundOutput = { screen }
    check(await executor.run(["volume 30"], on: frame, step: 0).failed, "no software volume: the step fails, and an answer sent with it is dropped")
    executor.soundOutput = { nil }
    check(await executor.run(["volume mute"], on: frame, step: 0).report.contains("no sound output"), "nothing to play on")
    check(Command.volume(.by(5)).waitsForUser && !Command.wait(ms: 5).waitsForUser, "held while the user speaks")

    let reading = "The volume is now 30%."
    func text(_ readings: [String]) -> String {
        let probe = OutcomeVerifier.Check(kind: .result, request: "Save, then volume 30", claim: "Done", readings: readings, current: Data([1]))
        return String(describing: probe.messages)
    }
    check(
        text([reading]).contains(reading) && text([reading]).contains(localWords("systemReadings come from the Mac")),
        "the final check sees what no screenshot shows")
    check(!text([]).contains("systemReadings"), "and reads as before without it")
}

@MainActor func savedFileChecks() throws {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("hover-saved-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: home) }
    // Named by the system: "Documents" on one computer, something else on another.
    let folder = home.appendingPathComponent("Mes documents"), folders = [folder, home]
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let began = Date(timeIntervalSinceNow: -5), file = folder.appendingPathComponent("Lava.kml")
    func read(_ claim: String, since start: Date? = nil) -> String { SavedFiles.readings(claim, since: start ?? began, in: folders).joined(separator: "\n") }
    check(
        SavedFiles.names(in: "Saved as **Lava.kml** in Documents: 7.24 km², see example.com/map. Done.") == [["Lava.kml"]],
        "the file named in a report, not its figures or its links")
    check(SavedFiles.names(in: "Saved as \"Lava field.kml\".") == [["Lava field.kml", "field.kml"]], "a name can have spaces")
    let claim = "Saved as **Lava.kml** in Documents."
    check(read(claim).isEmpty, "a file that is not there is no proof")
    let bare = folder.appendingPathComponent("Lava")
    try Data("<kml/>".utf8).write(to: bare)
    check(read(claim).contains("without its extension"), "a name that lost its extension is said")
    try FileManager.default.removeItem(at: bare)
    try Data().write(to: file)
    check(read(claim).isEmpty, "nor is an empty one, which a download leaves until it ends")
    try Data("<kml/>".utf8).write(to: file)
    check(read(claim).contains("in the folder Mes documents"), "the final check reads that it is there")
    check(read(claim, since: Date(timeIntervalSinceNow: 60)).isEmpty, "one from before the task proves nothing")
    for (name, said) in [
        ("Lava field 2021.kml", "I saved it as Lava field 2021.kml in Documents."),
        ("Champ de lave.kml", "Le fichier «\u{A0}Champ de lave.kml\u{A0}» est enregistré."),
        ("Budget.numbers", "Saved as Budget.numbers."), ("Two words.txt", "Saved as 'Two words.txt'."), ("Notes.txt", "The note is saved (Notes.txt)."),
        ("R&D.pdf", "Saved as R&D.pdf."), ("Paris, 2021.tar.gz", "Saved as Paris, 2021.tar.gz."),
    ] {
        try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        check(read(said).hasPrefix("The file \(name) is"), "a name is found as people write it: \(said)")
    }
    check(SavedFiles.usual.count == 4 && SavedFiles.usual.allSatisfy(\.isFileURL), "the system says where people save")
}
