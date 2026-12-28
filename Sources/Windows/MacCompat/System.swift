import Foundation
import WinSDK

public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    private let place: UnsafeMutablePointer<SRWLOCK>
    public init(initialState: State) {
        state = initialState
        place = .allocate(capacity: 1)
        place.initialize(to: SRWLOCK())
    }
    deinit { place.deallocate() }
    public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        AcquireSRWLockExclusive(place)
        defer { ReleaseSRWLockExclusive(place) }
        return try body(&state)
    }
}

private func folder(_ id: KNOWNFOLDERID, _ fallback: String) -> URL {
    var id = id, path: PWSTR?
    defer { CoTaskMemFree(path) }
    guard SHGetKnownFolderPath(&id, 0, nil, &path) >= 0, let path else {
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback)
    }
    return URL(fileURLWithPath: String(decodingCString: path, as: UTF16.self), isDirectory: true)
}
extension URL {
    /// The user's own data on this PC (AppData\Local): it does not follow them to another one, as keys and recordings must not.
    public static var applicationSupportDirectory: URL { folder(FOLDERID_LocalAppData, "AppData/Local") }
    public static var libraryDirectory: URL { applicationSupportDirectory }
    public static var downloadsDirectory: URL { folder(FOLDERID_Downloads, "Downloads") }
    public static var documentsDirectory: URL { folder(FOLDERID_Documents, "Documents") }
    public static var desktopDirectory: URL { folder(FOLDERID_Desktop, "Desktop") }
}

/// Whether the user's desktop gets the input: it does not behind the lock screen or a question of Windows' own (UAC).
public func CGSessionCopyCurrentDictionary() -> CFDictionary? {
    guard let desk = OpenInputDesktop(0, false, ACCESS_MASK(DESKTOP_READOBJECTS)) else { return ["CGSSessionScreenIsLocked": true] }
    defer { CloseDesktop(desk) }
    var name = [WCHAR](repeating: 0, count: 64), size: DWORD = 0
    let told = GetUserObjectInformationW(desk, UOI_NAME, &name, DWORD(name.count * 2), &size)
    return ["CGSSessionScreenIsLocked": !told || String(decodingCString: name, as: UTF16.self).lowercased() != "default"]
}

public func usleep(_ microseconds: UInt32) { Sleep((microseconds + 999) / 1000) }

/// Replaces `new` in one step, as POSIX does and Windows' own `rename` does not; and any letter is allowed in the paths.
public func rename(_ old: String, _ new: String) -> Int32 {
    let flags = DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
    func native(_ p: String) -> String {
        (p.hasPrefix("/") && p.dropFirst(2).hasPrefix(":") ? String(p.dropFirst()) : p).replacingOccurrences(of: "/", with: "\\")
    }
    return native(old).withCString(encodedAs: UTF16.self) { from in
        native(new).withCString(encodedAs: UTF16.self) { to in MoveFileExW(from, to, flags) ? 0 : -1 }
    }
}
public func getpid() -> pid_t { pid_t(GetCurrentProcessId()) }

@discardableResult public func setenv(_ name: String, _ value: String, _ overwrite: Int32) -> Int32 {
    if overwrite == 0, ProcessInfo.processInfo.environment[name] != nil { return 0 }
    return _putenv_s(name, value)
}
@discardableResult public func unsetenv(_ name: String) -> Int32 { _putenv_s(name, "") }
