import Foundation
import AppKit
import ObjectiveC

/// Reads and updates Safari's `Bookmarks.plist` with strict safety invariants
/// and native macOS iCloud (`SafariBookmarksSyncAgent`) change tracking:
/// - Only touches `BookmarksBar` (toolbar) and `BookmarksMenu` (other).
/// - Leaves Reading List, History, and all unknown top-level and per-node keys
///   (including iCloud `Sync` / `ServerID` metadata) intact.
/// - Records exact `Sync.Changes` delta entries (`Add`, `Modify`, `Move`, `Delete`)
///   expected by `CloudBookmarkChangeProcessor` when iCloud CloudKit sync is active,
///   prunes stale `Sync.Changes` entries and previous Tidemarks Reading List sync pings,
///   and triggers Safari's own entitled `userDidUpdateBookmarkDatabase` via AppKit's
///   `NSSharingService(named: .addToSafariReadingList)`.
/// - Refuses to write while Safari is running.
/// - Always creates a verified backup, writes to a temporary file, re-parses to
///   validate, and swaps atomically.
public final class SafariStore: BookmarkSource {
    public static let syncPingURLPrefix = "https://tidemarks.app/#icloud-sync-"

    public let id: SourceID = .safari
    public let plistURL: URL
    public var notifyCloudSyncAgent: Bool
    public var reopenHandledByCaller: Bool = false
    /// Invoked after `Bookmarks.plist` is written with iCloud `Sync.Changes` so the host app
    /// can trigger Safari's entitled CloudKit upload (`triggerICloudSyncViaReadingList`).
    public var onCloudChangesWritten: (() -> Void)?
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
            return .ready(bookmarkCount: tree.bookmarkCount, detail: "iCloud Ready · Safari closed")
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
        let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        guard parsed is [String: Any] else {
            throw SyncError.writeFailed(.safari, "Backup file is not a valid Safari bookmarks plist.")
        }
        try atomicWrite(data: data, to: plistURL)
        if notifyCloudSyncAgent && plistURL == SafariStore.defaultPlistURL() {
            notifySafariCloudSyncAgent()
        }
    }

    public func apply(ops: [TreeOp]) async throws -> [String: String] {
        guard !ops.isEmpty else { return [:] }
        if runningCheck() {
            throw SyncError.writeFailed(.safari, "Safari is currently running. Quit Safari and try again.")
        }

        var rootDict = try loadRootPlist()
        var rootChildren = (rootDict["Children"] as? [[String: Any]]) ?? []
        var createdMap: [String: String] = [:]

        // Check whether iCloud / CloudKit sync metadata exists at the root of Bookmarks.plist
        let isCloudSyncEnabled = (rootDict["Sync"] as? [String: Any]) != nil
        var cloudChanges: [[String: Any]] = ((rootDict["Sync"] as? [String: Any])?["Changes"] as? [[String: Any]]) ?? []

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
                if isCloudSyncEnabled {
                    cloudChanges.append([
                        "BookmarkType": (kind == .folder) ? "Folder" : "Leaf",
                        "BookmarkUUID": newUUID,
                        "Token": UUID().uuidString.uppercased(),
                        "Type": "Add",
                    ])
                }

            case let .update(target, title, url):
                let targetUUID = resolve(target)
                guard let updatedInfo = updateNode(uuid: targetUUID, title: title, url: url, in: &rootChildren) else {
                    throw SyncError.writeFailed(.safari, "Target bookmark not found while updating.")
                }
                if isCloudSyncEnabled {
                    var changedAttrs: [String] = []
                    if title != nil { changedAttrs.append("Title") }
                    if url != nil && !updatedInfo.isFolder { changedAttrs.append("URL") }
                    var entry: [String: Any] = [
                        "BookmarkType": updatedInfo.isFolder ? "Folder" : "Leaf",
                        "BookmarkUUID": targetUUID,
                        "Token": UUID().uuidString.uppercased(),
                        "Type": "Modify",
                    ]
                    if !changedAttrs.isEmpty { entry["ChangedAttributes"] = changedAttrs }
                    if let srv = updatedInfo.serverID { entry["BookmarkServerID"] = srv }
                    cloudChanges.append(entry)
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
                if isCloudSyncEnabled {
                    let isFolder = (extracted["WebBookmarkType"] as? String) == "WebBookmarkTypeList"
                    var entry: [String: Any] = [
                        "BookmarkType": isFolder ? "Folder" : "Leaf",
                        "BookmarkUUID": targetUUID,
                        "IsMove": true,
                        "Token": UUID().uuidString.uppercased(),
                        "Type": "Modify",
                    ]
                    if let srv = (extracted["Sync"] as? [String: Any])?["ServerID"] as? String {
                        entry["BookmarkServerID"] = srv
                    }
                    cloudChanges.append(entry)
                }

            case let .remove(target):
                let targetUUID = resolve(target)
                if let removed = extractNode(uuid: targetUUID, from: &rootChildren), isCloudSyncEnabled {
                    appendDeleteChanges(for: removed, into: &cloudChanges)
                }
            }
        }

        if isCloudSyncEnabled {
            // Remove any previous temporary Tidemarks sync ping from Reading List
            pruneTidemarksSyncPingItems(in: &rootChildren, changes: &cloudChanges)
            // Also catch up any previously added bookmarks/folders in BookmarksBar/BookmarksMenu
            // that still lack a CloudKit ServerID and aren't queued in Changes yet.
            enqueueUnsyncedLocalNodes(in: rootChildren, into: &cloudChanges)
            // Drop any stale Add/Modify entries whose BookmarkUUID no longer exists in the tree
            // so SafariBookmarksSyncAgent never logs BAChangeCopyChangedItem faults.
            pruneStaleCloudChanges(in: rootChildren, changes: &cloudChanges)
            var syncDict = (rootDict["Sync"] as? [String: Any]) ?? [:]
            syncDict["Changes"] = cloudChanges
            rootDict["Sync"] = syncDict
        }

        rootDict["Children"] = rootChildren

        try writeValidatedPlist(rootDict)
        if notifyCloudSyncAgent && plistURL == SafariStore.defaultPlistURL() {
            notifySafariCloudSyncAgent()
        }
        return createdMap
    }

    /// Scans `BookmarksBar` and `BookmarksMenu` for any local bookmarks/folders that have not yet
    /// been uploaded to iCloud (missing `Sync.ServerID` and not in `Sync.Changes`), queues `Add`
    /// records for them, prunes stale entries/pings, and notifies the host app to trigger sync.
    /// Returns the number of newly queued items.
    @discardableResult
    public func enqueuePendingICloudUploadsIfNeeded() throws -> Int {
        if runningCheck() { return 0 }
        var rootDict = try loadRootPlist()
        guard var syncDict = rootDict["Sync"] as? [String: Any] else { return 0 }
        var rootChildren = (rootDict["Children"] as? [[String: Any]]) ?? []
        var cloudChanges = (syncDict["Changes"] as? [[String: Any]]) ?? []
        let beforeCount = cloudChanges.count
        let removedPings = pruneTidemarksSyncPingItems(in: &rootChildren, changes: &cloudChanges)
        enqueueUnsyncedLocalNodes(in: rootChildren, into: &cloudChanges)
        let prunedStale = pruneStaleCloudChanges(in: rootChildren, changes: &cloudChanges)
        let addedCount = max(0, cloudChanges.count - beforeCount)
        if addedCount > 0 || removedPings > 0 || prunedStale > 0 {
            rootDict["Children"] = rootChildren
            syncDict["Changes"] = cloudChanges
            rootDict["Sync"] = syncDict
            try writeValidatedPlist(rootDict)
            if addedCount > 0 && notifyCloudSyncAgent && plistURL == SafariStore.defaultPlistURL() {
                notifySafariCloudSyncAgent()
            }
        }
        return addedCount
    }

    /// Signals that `Bookmarks.plist` has persisted `Sync.Changes` ready to be pushed to iCloud.
    public func notifySafariCloudSyncAgent() {
        onCloudChangesWritten?()
    }

    /// Triggers Safari's own entitled `userDidUpdateBookmarkDatabase` XPC call via AppKit's
    /// official `NSSharingService(named: .addToSafariReadingList)` (Apple-signed
    /// `SystemAddToReadingList.appex`, requiring zero private entitlements and zero Automation prompts).
    /// Safari then saves `Bookmarks.plist` preserving all queued `Sync.Changes` and starts
    /// `SafariBookmarksSyncAgent` CloudKit upload (`User Did Update Database`).
    @MainActor
    public static func triggerICloudSyncViaReadingList(completion: (@Sendable (Bool) -> Void)? = nil) {
        guard let service = NSSharingService(named: .addToSafariReadingList) else {
            completion?(false)
            return
        }
        let token = UUID().uuidString.prefix(8).lowercased()
        guard let pingURL = URL(string: "\(syncPingURLPrefix)\(token)"),
              service.canPerform(withItems: [pingURL]) else {
            completion?(false)
            return
        }
        let delegate = ReadingListPingDelegate(completion: completion)
        ReadingListPingDelegate.retain(delegate)
        service.delegate = delegate
        service.perform(withItems: [pingURL])
    }

    // MARK: - Plist & iCloud Change Helpers

    private func enqueueUnsyncedLocalNodes(in rootChildren: [[String: Any]], into changes: inout [[String: Any]]) {
        var alreadyQueued = Set<String>(changes.compactMap { $0["BookmarkUUID"] as? String })

        func walkChildren(_ children: [[String: Any]]) {
            for child in children {
                let bmType = (child["WebBookmarkType"] as? String) ?? ""
                guard bmType == "WebBookmarkTypeList" || bmType == "WebBookmarkTypeLeaf" else { continue }
                guard let uuid = child["WebBookmarkUUID"] as? String, !uuid.isEmpty else { continue }
                let syncInfo = child["Sync"] as? [String: Any]
                let serverID = syncInfo?["ServerID"] as? String
                let hasSyncData = (syncInfo?["Data"] as? Data) != nil

                if (serverID == nil || serverID?.isEmpty == true) && !hasSyncData && !alreadyQueued.contains(uuid) {
                    changes.append([
                        "BookmarkType": (bmType == "WebBookmarkTypeList") ? "Folder" : "Leaf",
                        "BookmarkUUID": uuid,
                        "Token": UUID().uuidString.uppercased(),
                        "Type": "Add",
                    ])
                    alreadyQueued.insert(uuid)
                }

                if bmType == "WebBookmarkTypeList", let nested = child["Children"] as? [[String: Any]] {
                    walkChildren(nested)
                }
            }
        }

        for section in rootChildren {
            let title = (section["Title"] as? String) ?? ""
            guard title == "BookmarksBar" || title == "BookmarksMenu" else { continue }
            if let children = section["Children"] as? [[String: Any]] {
                walkChildren(children)
            }
        }
    }

    private func appendDeleteChanges(for removedNode: [String: Any], into changes: inout [[String: Any]]) {
        let bmType = (removedNode["WebBookmarkType"] as? String) ?? ""
        let isFolder = (bmType == "WebBookmarkTypeList")
        if isFolder, let children = removedNode["Children"] as? [[String: Any]] {
            for c in children { appendDeleteChanges(for: c, into: &changes) }
        }
        guard let uuid = removedNode["WebBookmarkUUID"] as? String, !uuid.isEmpty else { return }
        let syncDict = removedNode["Sync"] as? [String: Any]
        let serverID = syncDict?["ServerID"] as? String
        let syncData = syncDict?["Data"] as? Data
        // Only emit a CloudKit Delete if the item was actually synced to iCloud before.
        // Local-only items never uploaded simply have their pending Add/Modify pruned.
        guard (serverID != nil && serverID?.isEmpty == false) || syncData != nil else { return }
        var entry: [String: Any] = [
            "BookmarkType": isFolder ? "Folder" : "Leaf",
            "BookmarkUUID": uuid,
            "Token": UUID().uuidString.uppercased(),
            "Type": "Delete",
        ]
        if let serverID, !serverID.isEmpty {
            entry["BookmarkServerID"] = serverID
        }
        if let syncData {
            entry["DeletedBookmarkSyncData"] = syncData
        }
        changes.append(entry)
    }

    /// Removes any previous temporary Tidemarks sync ping items from `com.apple.ReadingList`
    /// and queues their iCloud `Delete` delta if they were already synced to CloudKit.
    @discardableResult
    private func pruneTidemarksSyncPingItems(in rootChildren: inout [[String: Any]], changes: inout [[String: Any]]) -> Int {
        var removedCount = 0
        for i in rootChildren.indices {
            guard (rootChildren[i]["Title"] as? String) == "com.apple.ReadingList",
                  let items = rootChildren[i]["Children"] as? [[String: Any]] else { continue }
            var kept: [[String: Any]] = []
            kept.reserveCapacity(items.count)
            for item in items {
                let url = (item["URLString"] as? String) ?? ""
                if url.hasPrefix(Self.syncPingURLPrefix) {
                    appendDeleteChanges(for: item, into: &changes)
                    removedCount += 1
                } else {
                    kept.append(item)
                }
            }
            if removedCount > 0 {
                rootChildren[i]["Children"] = kept
            }
        }
        return removedCount
    }

    /// Drops `Add` / `Modify` entries in `Sync.Changes` whose `BookmarkUUID` no longer exists
    /// anywhere in `Bookmarks.plist`, preventing `BAChangeCopyChangedItem` errors in
    /// `SafariBookmarksSyncAgent`. `Delete` entries are always retained.
    @discardableResult
    private func pruneStaleCloudChanges(in rootChildren: [[String: Any]], changes: inout [[String: Any]]) -> Int {
        var existingUUIDs = Set<String>()
        func collect(_ nodes: [[String: Any]]) {
            for node in nodes {
                if let uuid = node["WebBookmarkUUID"] as? String, !uuid.isEmpty {
                    existingUUIDs.insert(uuid)
                }
                if let nested = node["Children"] as? [[String: Any]] {
                    collect(nested)
                }
            }
        }
        collect(rootChildren)

        let before = changes.count
        changes.removeAll { entry in
            let changeType = (entry["Type"] as? String) ?? ""
            if changeType == "Delete" { return false }
            guard let uuid = entry["BookmarkUUID"] as? String, !uuid.isEmpty else { return true }
            return !existingUUIDs.contains(uuid)
        }
        return before - changes.count
    }

    private func writeValidatedPlist(_ rootDict: [String: Any]) throws {
        let outData = try PropertyListSerialization.data(fromPropertyList: rootDict, format: .binary, options: 0)
        let check = try PropertyListSerialization.propertyList(from: outData, options: [], format: nil)
        guard let checkDict = check as? [String: Any], checkDict["Children"] is [[String: Any]] else {
            throw SyncError.writeFailed(.safari, "Validation of serialized Safari plist failed.")
        }
        try atomicWrite(data: outData, to: plistURL)
    }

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

    private func updateNode(uuid: String, title: String?, url: String?, in list: inout [[String: Any]]) -> (isFolder: Bool, serverID: String?)? {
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
                let serverID = (list[i]["Sync"] as? [String: Any])?["ServerID"] as? String
                return (isFolder, serverID)
            }
            if var children = list[i]["Children"] as? [[String: Any]] {
                if let found = updateNode(uuid: uuid, title: title, url: url, in: &children) {
                    list[i]["Children"] = children
                    return found
                }
            }
        }
        return nil
    }

    private func extractNode(uuid: String, from list: inout [[String: Any]]) -> [String: Any]? {
        for i in list.indices {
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

@MainActor
private final class ReadingListPingDelegate: NSObject, NSSharingServiceDelegate {
    private static var active: [ObjectIdentifier: ReadingListPingDelegate] = [:]
    private let completion: (@Sendable (Bool) -> Void)?

    init(completion: (@Sendable (Bool) -> Void)?) {
        self.completion = completion
        super.init()
    }

    static func retain(_ delegate: ReadingListPingDelegate) {
        active[ObjectIdentifier(delegate)] = delegate
        // Safety release in case AppKit never invokes a delegate callback
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) {
            if let removed = active.removeValue(forKey: ObjectIdentifier(delegate)) {
                removed.completion?(false)
            }
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        let removed = Self.active.removeValue(forKey: ObjectIdentifier(self))
        removed?.completion?(true)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        let removed = Self.active.removeValue(forKey: ObjectIdentifier(self))
        removed?.completion?(false)
    }
}
