import Foundation
import AppKit

/// Reads and updates Safari's `Bookmarks.plist` with strict safety invariants:
/// - Only touches `BookmarksBar` (toolbar) and `BookmarksMenu` (other).
/// - Leaves Reading List, History, and all unknown top-level and per-node keys
///   (including iCloud `Sync` / `ServerID` metadata) intact.
/// - Refuses to write while Safari is running.
/// - Always creates a verified backup, writes to a temporary file, re-parses to
///   validate, and swaps atomically.
public final class SafariStore: BookmarkSource {
    public let id: SourceID = .safari
    public let plistURL: URL
    public var notifyCloudSyncAgent: Bool
    private let runningCheck: () -> Bool

    public static func defaultPlistURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Safari/Bookmarks.plist")
    }

    public static func isSafariRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: SourceID.safari.bundleIdentifier).isEmpty
    }

    public init(
        plistURL: URL = SafariStore.defaultPlistURL(),
        notifyCloudSyncAgent: Bool = true,
        isRunning: @escaping () -> Bool = SafariStore.isSafariRunning
    ) {
        self.plistURL = plistURL
        self.notifyCloudSyncAgent = notifyCloudSyncAgent
        self.runningCheck = isRunning
    }

    public func checkAvailability() async -> BrowserAvailability {
        guard FileManager.default.fileExists(atPath: plistURL.path) else {
            return .notInstalled
        }
        do {
            let tree = try await readTree()
            if runningCheck() {
                return .browserMustClose("Quit Safari before syncing so iCloud and Safari do not overwrite changes.")
            }
            return .ready(bookmarkCount: tree.bookmarkCount, detail: "Experimental · Safari closed")
        } catch let err as NSError {
            if err.domain == NSCocoaErrorDomain && (err.code == NSFileReadNoPermissionError || err.code == 257) {
                return .permissionRequired("Grant Full Disk Access to Tidemarks in System Settings → Privacy & Security → Full Disk Access.")
            }
            if err.domain == NSPOSIXErrorDomain && (err.code == Int(EPERM) || err.code == Int(EACCES)) {
                return .permissionRequired("Grant Full Disk Access to Tidemarks in System Settings → Privacy & Security → Full Disk Access.")
            }
            return .error(err.localizedDescription)
        }
    }

    public func readTree() async throws -> SourceTree {
        let rootDict = try loadRootPlist()
        let children = (rootDict["Children"] as? [[String: Any]]) ?? []

        guard let barDict = children.first(where: { ($0["Title"] as? String) == "BookmarksBar" }),
              let menuDict = children.first(where: { ($0["Title"] as? String) == "BookmarksMenu" }) else {
            throw SyncError.sourceUnavailable(.safari, "BookmarksBar or BookmarksMenu section missing in Safari plist.")
        }

        return SourceTree(
            toolbar: parseNode(barDict),
            other: parseNode(menuDict)
        )
    }

    public func createBackup(in backupDirectory: URL, syncID: String) async throws -> BackupRecord {
        let tree = try await readTree()
        let dir = backupDirectory.appendingPathComponent("safari", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = dir.appendingPathComponent("Bookmarks-\(stamp)-\(syncID.prefix(8)).plist")
        try FileManager.default.copyItem(at: plistURL, to: dest)
        return BackupRecord(
            source: .safari,
            filePath: dest.path,
            bookmarkCount: tree.bookmarkCount,
            syncID: syncID
        )
    }

    public func restoreBackup(from fileURL: URL) async throws {
        if runningCheck() {
            throw SyncError.writeFailed(.safari, "Please quit Safari before restoring a backup.")
        }
        let data = try Data(contentsOf: fileURL)
        // Validate it is a real plist dictionary before touching Safari's file
        let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard parsed is [String: Any] else {
            throw SyncError.writeFailed(.safari, "Backup file is not a valid Safari bookmarks plist.")
        }
        try atomicWrite(data: data, to: plistURL)
    }

    public func apply(ops: [TreeOp]) async throws -> [String: String] {
        guard !ops.isEmpty else { return [:] }
        if runningCheck() {
            throw SyncError.writeFailed(.safari, "Safari is currently running. Quit Safari and try again.")
        }

        var rootDict = try loadRootPlist()
        var rootChildren = (rootDict["Children"] as? [[String: Any]]) ?? []
        var createdMap: [String: String] = [:]

        func resolve(_ ref: NodeRef) -> String {
            switch ref {
            case let .native(id): return id
            case let .created(tid): return createdMap[tid] ?? tid
            }
        }

        for op in ops {
            switch op {
            case let .create(ref, parent, index, kind, title, url):
                let newUUID = UUID().uuidString.uppercased()
                createdMap[ref] = newUUID
                let newNode = makePlistNode(uuid: newUUID, kind: kind, title: title, url: url)
                let parentUUID = resolve(parent)
                guard insertNode(newNode, under: parentUUID, at: index, in: &rootChildren) else {
                    throw SyncError.writeFailed(.safari, "Parent folder not found while creating bookmark.")
                }

            case let .update(target, title, url):
                let targetUUID = resolve(target)
                guard updateNode(uuid: targetUUID, title: title, url: url, in: &rootChildren) else {
                    throw SyncError.writeFailed(.safari, "Target bookmark not found while updating.")
                }

            case let .move(target, parent, index):
                let targetUUID = resolve(target)
                let parentUUID = resolve(parent)
                guard let extracted = extractNode(uuid: targetUUID, from: &rootChildren) else {
                    throw SyncError.writeFailed(.safari, "Target bookmark not found while moving.")
                }
                guard insertNode(extracted, under: parentUUID, at: index, in: &rootChildren) else {
                    throw SyncError.writeFailed(.safari, "Destination folder not found while moving.")
                }

            case let .remove(target):
                let targetUUID = resolve(target)
                _ = extractNode(uuid: targetUUID, from: &rootChildren)
            }
        }

        rootDict["Children"] = rootChildren

        // Serialize to binary plist, re-parse to validate, then swap atomically
        let outData = try PropertyListSerialization.data(fromPropertyList: rootDict, format: .binary, options: 0)
        let check = try PropertyListSerialization.propertyList(from: outData, options: [], format: nil)
        guard let checkDict = check as? [String: Any], checkDict["Children"] is [[String: Any]] else {
            throw SyncError.writeFailed(.safari, "Validation of serialized Safari plist failed.")
        }
        try atomicWrite(data: outData, to: plistURL)
        if notifyCloudSyncAgent && plistURL == SafariStore.defaultPlistURL() {
            kickSafariCloudSyncAgent()
        }
        return createdMap
    }

    /// Gently restarts macOS's `SafariBookmarksSyncAgent` so launchd relaunches it
    /// and re-scans `Bookmarks.plist` for newly added nodes to push to iCloud.
    public func kickSafariCloudSyncAgent() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        proc.arguments = ["SafariBookmarksSyncAgent"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        try? proc.run()
        proc.waitUntilExit()
    }

    // MARK: - Plist Helpers

    private func loadRootPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: plistURL)
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard let dict = obj as? [String: Any] else {
            throw SyncError.sourceUnavailable(.safari, "Bookmarks.plist root is not a dictionary.")
        }
        return dict
    }

    private func parseNode(_ dict: [String: Any]) -> SourceNode {
        let uuid = (dict["WebBookmarkUUID"] as? String) ?? ""
        let bmType = (dict["WebBookmarkType"] as? String) ?? ""
        if bmType == "WebBookmarkTypeList" {
            let title = (dict["Title"] as? String) ?? ""
            let rawChildren = (dict["Children"] as? [[String: Any]]) ?? []
            // Only include normal bookmarks and folders (ignore proxies like History/ReadingList if nested)
            let parsedChildren = rawChildren.compactMap { child -> SourceNode? in
                let t = (child["WebBookmarkType"] as? String) ?? ""
                guard t == "WebBookmarkTypeList" || t == "WebBookmarkTypeLeaf" else { return nil }
                return parseNode(child)
            }
            return SourceNode(nativeID: uuid, kind: .folder, title: title, url: nil, children: parsedChildren)
        } else {
            let uriDict = dict["URIDictionary"] as? [String: Any]
            let title = (uriDict?["title"] as? String) ?? (dict["Title"] as? String) ?? ""
            let url = dict["URLString"] as? String
            return SourceNode(nativeID: uuid, kind: .bookmark, title: title, url: url, children: [])
        }
    }

    private func makePlistNode(uuid: String, kind: NodeKind, title: String, url: String?) -> [String: Any] {
        switch kind {
        case .folder:
            return [
                "WebBookmarkType": "WebBookmarkTypeList",
                "WebBookmarkUUID": uuid,
                "Title": title,
                "Children": [[String: Any]](),
            ]
        case .bookmark:
            return [
                "WebBookmarkType": "WebBookmarkTypeLeaf",
                "WebBookmarkUUID": uuid,
                "URLString": url ?? "",
                "URIDictionary": ["title": title],
            ]
        }
    }

    private func insertNode(_ node: [String: Any], under parentUUID: String, at index: Int, in list: inout [[String: Any]]) -> Bool {
        for i in list.indices {
            if (list[i]["WebBookmarkUUID"] as? String) == parentUUID {
                var children = (list[i]["Children"] as? [[String: Any]]) ?? []
                let clamped = min(max(index, 0), children.count)
                children.insert(node, at: clamped)
                list[i]["Children"] = children
                return true
            }
            if var children = list[i]["Children"] as? [[String: Any]] {
                if insertNode(node, under: parentUUID, at: index, in: &children) {
                    list[i]["Children"] = children
                    return true
                }
            }
        }
        return false
    }

    private func updateNode(uuid: String, title: String?, url: String?, in list: inout [[String: Any]]) -> Bool {
        for i in list.indices {
            if (list[i]["WebBookmarkUUID"] as? String) == uuid {
                let isFolder = (list[i]["WebBookmarkType"] as? String) == "WebBookmarkTypeList"
                if let title {
                    if isFolder {
                        list[i]["Title"] = title
                    } else {
                        var uri = (list[i]["URIDictionary"] as? [String: Any]) ?? [:]
                        uri["title"] = title
                        list[i]["URIDictionary"] = uri
                    }
                }
                if let url, !isFolder {
                    list[i]["URLString"] = url
                }
                return true
            }
            if var children = list[i]["Children"] as? [[String: Any]] {
                if updateNode(uuid: uuid, title: title, url: url, in: &children) {
                    list[i]["Children"] = children
                    return true
                }
            }
        }
        return false
    }

    private func extractNode(uuid: String, from list: inout [[String: Any]]) -> [String: Any]? {
        for i in list.indices {
            // Never extract top-level BookmarksBar / BookmarksMenu itself, only children
            if var children = list[i]["Children"] as? [[String: Any]] {
                if let idx = children.firstIndex(where: { ($0["WebBookmarkUUID"] as? String) == uuid }) {
                    let removed = children.remove(at: idx)
                    list[i]["Children"] = children
                    return removed
                }
                if let found = extractNode(uuid: uuid, from: &children) {
                    list[i]["Children"] = children
                    return found
                }
            }
        }
        return nil
    }

    private func atomicWrite(data: Data, to destination: URL) throws {
        let dir = destination.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".tidemarks-tmp-\(UUID().uuidString).plist")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}
