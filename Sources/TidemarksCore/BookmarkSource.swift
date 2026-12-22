import Foundation

public enum BrowserAvailability: Equatable, Sendable {
    case ready(bookmarkCount: Int, detail: String?)
    case notInstalled
    case permissionRequired(String)
    case browserMustClose(String)
    case extensionNotConnected(String)
    case error(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .ready: return "Ready"
        case .notInstalled: return "Not Detected"
        case .permissionRequired: return "Permission Needed"
        case .browserMustClose: return "Close Browser"
        case .extensionNotConnected: return "Extension Disconnected"
        case .error: return "Error"
        }
    }
}

/// Abstraction over a browser's bookmark library (Safari plist, Chromium extension, or in-memory test mock).
public protocol BookmarkSource: AnyObject {
    var id: SourceID { get }

    /// Inspects whether the browser is installed, accessible, and ready to sync.
    func checkAvailability() async -> BrowserAvailability

    /// Reads the current managed bookmark tree from the browser.
    func readTree() async throws -> SourceTree

    /// Creates a recoverable backup of the browser's current bookmarks in `backupDirectory`
    /// and returns the created file URL.
    func createBackup(in backupDirectory: URL, syncID: String) async throws -> BackupRecord

    /// Applies minimal operations to the browser's bookmark tree.
    /// Returns a dictionary mapping every `create(ref:...)` Tidemarks ID to the
    /// native ID assigned by the browser.
    func apply(ops: [TreeOp]) async throws -> [String: String]

    /// Restores a previously created backup file.
    func restoreBackup(from fileURL: URL) async throws
}
