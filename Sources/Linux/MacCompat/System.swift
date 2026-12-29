import CHoverWin
import Foundation

public final class OSAllocatedUnfairLock<State>: @unchecked Sendable {
    private var state: State
    private let place: UnsafeMutablePointer<pthread_mutex_t>
    public init(initialState: State) {
        state = initialState
        place = .allocate(capacity: 1)
        pthread_mutex_init(place, nil)
    }
    deinit {
        pthread_mutex_destroy(place)
        place.deallocate()
    }
    public func withLock<R>(_ body: (inout State) throws -> R) rethrows -> R {
        pthread_mutex_lock(place)
        defer { pthread_mutex_unlock(place) }
        return try body(&state)
    }
}

private func folder(_ which: FileManager.SearchPathDirectory, _ fallback: String) -> URL {
    FileManager.default.urls(for: which, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback)
}
extension URL {
    /// ~/.local/share, or where the user has put it.
    public static var applicationSupportDirectory: URL {
        if let set = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], set.hasPrefix("/") { return URL(fileURLWithPath: set, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)
    }
    public static var libraryDirectory: URL { applicationSupportDirectory }
    public static var downloadsDirectory: URL { folder(.downloadsDirectory, "Downloads") }
    public static var documentsDirectory: URL { folder(.documentDirectory, "Documents") }
    public static var desktopDirectory: URL { folder(.desktopDirectory, "Desktop") }
}

/// Whether the user's desktop gets the input: it does not behind the lock screen.
public func CGSessionCopyCurrentDictionary() -> CFDictionary? { ["CGSSessionScreenIsLocked": !hv_desktop() || hv_locked()] }
