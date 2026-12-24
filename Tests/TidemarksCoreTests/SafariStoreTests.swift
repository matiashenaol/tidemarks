import Foundation
import Testing
@testable import TidemarksCore

@Suite("Safari Plist Store")
struct SafariStoreTests {
    /// Creates a realistic binary Safari Bookmarks.plist fixture with fictional data,
    /// iCloud `Sync`/`ServerID` metadata, Reading List, and History proxy.
    private func writeRealisticFixture(to url: URL) throws {
        let plist: [String: Any] = [
            "WebBookmarkFileVersion": 1,
            "WebBookmarkType": "WebBookmarkTypeList",
            "WebBookmarkUUID": "ROOT-UUID-0000",
            "Sync": [
                "ServerData": Data([0x01, 0x02, 0x03]),
                "SyncGeneration": 42,
            ],
            "Children": [
                [
                    "WebBookmarkType": "WebBookmarkTypeProxy",
                    "WebBookmarkIdentifier": "History",
                    "WebBookmarkUUID": "HIST-UUID-0001",
                    "Title": "History",
                ],
                [
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "WebBookmarkUUID": "BAR-UUID-0002",
                    "Title": "BookmarksBar",
                    "Sync": ["ServerID": "srv-bar-01"],
                    "Children": [
                        [
                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                            "WebBookmarkUUID": "BM-UUID-1001",
                            "URLString": "https://portal.example.test/",
                            "URIDictionary": ["title": "Portal"],
                            "Sync": ["ServerID": "srv-bm-1001", "ExtraFlag": true],
                            "CustomUnknownKey": "preserve-me",
                        ],
                        [
                            "WebBookmarkType": "WebBookmarkTypeList",
                            "WebBookmarkUUID": "FOLD-UUID-2001",
                            "Title": "Reference",
                            "Sync": ["ServerID": "srv-fold-2001"],
                            "Children": [
                                [
                                    "WebBookmarkType": "WebBookmarkTypeLeaf",
                                    "WebBookmarkUUID": "BM-UUID-1002",
                                    "URLString": "https://docs.example.test/api",
                                    "URIDictionary": ["title": "API Docs"],
                                    "Sync": ["ServerID": "srv-bm-1002"],
                                ],
                            ],
                        ],
                    ],
                ],
                [
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "WebBookmarkUUID": "MENU-UUID-0003",
                    "Title": "BookmarksMenu",
                    "Children": [[String: Any]](),
                ],
                [
                    "WebBookmarkType": "WebBookmarkTypeList",
                    "WebBookmarkUUID": "RL-UUID-9999",
                    "Title": "com.apple.ReadingList",
                    "Children": [
                        [
                            "WebBookmarkType": "WebBookmarkTypeLeaf",
                            "WebBookmarkUUID": "RL-ITEM-1",
                            "URLString": "https://readinglist.example.test/essay",
                            "URIDictionary": ["title": "Saved Essay"],
                        ],
                    ],
                ],
            ],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: url, options: .atomic)
    }

    @Test("Preserves UUIDs, iCloud Sync/ServerID fields, and Reading List across full sync")
    func preservesMetadataAndReadingList() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-safari-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("Bookmarks.plist")
        try writeRealisticFixture(to: plistURL)

        let safari = SafariStore(plistURL: plistURL, isRunning: { false })
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Portal", "https://portal.example.test"),
            .bookmark("c2", "Chrome New", "https://new-from-chrome.example.test"),
        ])

        let store = try StateStore(directory: dir)
        let engine = try SyncEngine(store: store, backupDirectory: dir.appendingPathComponent("backups", isDirectory: true))

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome.historyEntry.success)
        #expect(outcome.backupsCreated.contains { $0.source == .safari })

        // Verify Safari now has 3 bookmarks (Portal, API Docs, Chrome New)
        let treeAfter = try await safari.readTree()
        #expect(treeAfter.bookmarkCount == 3)

        // Inspect raw plist on disk to confirm unknown fields & Reading List survived intact
        let rawData = try Data(contentsOf: plistURL)
        let rawObj = try PropertyListSerialization.propertyList(from: rawData, options: [], format: nil) as! [String: Any]
        #expect((rawObj["WebBookmarkFileVersion"] as? Int) == 1)
        let rootSync = rawObj["Sync"] as? [String: Any]
        #expect((rootSync?["SyncGeneration"] as? Int) == 42)

        let sections = rawObj["Children"] as! [[String: Any]]
        #expect(sections.contains { ($0["Title"] as? String) == "History" })
        let readingList = try #require(sections.first { ($0["Title"] as? String) == "com.apple.ReadingList" })
        let rlChildren = readingList["Children"] as! [[String: Any]]
        #expect(rlChildren.count == 1)
        #expect((rlChildren[0]["WebBookmarkUUID"] as? String) == "RL-ITEM-1")

        let bar = try #require(sections.first { ($0["Title"] as? String) == "BookmarksBar" })
        let barChildren = bar["Children"] as! [[String: Any]]
        let portal = try #require(barChildren.first { ($0["WebBookmarkUUID"] as? String) == "BM-UUID-1001" })
        #expect((portal["CustomUnknownKey"] as? String) == "preserve-me")
        let portalSync = portal["Sync"] as? [String: Any]
        #expect((portalSync?["ServerID"] as? String) == "srv-bm-1001")

        // Second sync must be 100% idempotent (0 ops)
        let outcome2 = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome2.historyEntry.totalOperations == 0)
    }

    @Test("Refuses to write when Safari is running")
    func refusesWriteWhenRunning() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-safari-run-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("Bookmarks.plist")
        try writeRealisticFixture(to: plistURL)

        let safari = SafariStore(plistURL: plistURL, isRunning: { true })
        let avail = await safari.checkAvailability()
        if case .browserMustClose = avail {
            // expected
        } else {
            Issue.record("Expected browserMustClose, got \(avail)")
        }

        await #expect(throws: SyncError.writeFailed(.safari, "Safari is currently running. Quit Safari and try again.")) {
            _ = try await safari.apply(ops: [
                .create(ref: "t1", parent: .native("BAR-UUID-0002"), index: 0, kind: .bookmark, title: "X", url: "https://x.example.test"),
            ])
        }
    }

    @Test("Backup and restore reverts Safari plist byte-for-byte")
    func safariBackupAndRestore() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-safari-bak-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("Bookmarks.plist")
        try writeRealisticFixture(to: plistURL)
        let originalBytes = try Data(contentsOf: plistURL)

        let safari = SafariStore(plistURL: plistURL, isRunning: { false })
        let backup = try await safari.createBackup(in: dir.appendingPathComponent("backups", isDirectory: true), syncID: "sync-1")

        _ = try await safari.apply(ops: [
            .create(ref: "t1", parent: .native("BAR-UUID-0002"), index: 0, kind: .bookmark, title: "Added", url: "https://added.example.test"),
        ])
        #expect((try await safari.readTree()).bookmarkCount == 3)

        try await safari.restoreBackup(from: URL(fileURLWithPath: backup.filePath))
        let restoredBytes = try Data(contentsOf: plistURL)
        #expect(restoredBytes == originalBytes)
        #expect((try await safari.readTree()).bookmarkCount == 2)
    }

    @Test("Records CloudKit Sync.Changes entries for Add, Modify, Move, Delete, and unsynced local catch-up")
    func recordsCloudKitSyncChanges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-safari-ck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("Bookmarks.plist")
        try writeRealisticFixture(to: plistURL)

        let safari = SafariStore(plistURL: plistURL, notifyCloudSyncAgent: false, isRunning: { false })
        let created = try await safari.apply(ops: [
            .create(ref: "new1", parent: .native("BAR-UUID-0002"), index: 0, kind: .bookmark, title: "iPhone Test", url: "https://iphone.example.test"),
            .update(target: .native("BM-UUID-1001"), title: "Portal Renamed", url: nil),
            .move(target: .native("BM-UUID-1001"), parent: .native("MENU-UUID-0003"), index: 0),
            .remove(target: .native("BM-UUID-1002")),
        ])
        let newUUID = try #require(created["new1"])

        let rawData = try Data(contentsOf: plistURL)
        let rawObj = try PropertyListSerialization.propertyList(from: rawData, options: [], format: nil) as! [String: Any]
        let rootSync = try #require(rawObj["Sync"] as? [String: Any])
        let changes = try #require(rootSync["Changes"] as? [[String: Any]])

        #expect(changes.contains { ($0["BookmarkUUID"] as? String) == newUUID && ($0["Type"] as? String) == "Add" && ($0["BookmarkType"] as? String) == "Leaf" })
        #expect(changes.contains { ($0["BookmarkUUID"] as? String) == "BM-UUID-1001" && ($0["Type"] as? String) == "Modify" && ($0["BookmarkServerID"] as? String) == "srv-bm-1001" })
        #expect(changes.contains { ($0["BookmarkUUID"] as? String) == "BM-UUID-1001" && ($0["IsMove"] as? Bool) == true })
        #expect(changes.contains { ($0["BookmarkUUID"] as? String) == "BM-UUID-1002" && ($0["Type"] as? String) == "Delete" && ($0["BookmarkServerID"] as? String) == "srv-bm-1002" })
    }

    @Test("Prunes previous Tidemarks sync ping items and stale Sync.Changes entries while preserving real Reading List")
    func prunesSyncPingsAndStaleChanges() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-safari-prune-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let plistURL = dir.appendingPathComponent("Bookmarks.plist")
        try writeRealisticFixture(to: plistURL)

        // Inject a previous Tidemarks Reading List sync ping (with ServerID) + a stale Add entry for a missing UUID
        let data = try Data(contentsOf: plistURL)
        var raw = try PropertyListSerialization.propertyList(from: data, options: [], format: nil) as! [String: Any]
        var sections = raw["Children"] as! [[String: Any]]
        if let rlIdx = sections.firstIndex(where: { ($0["Title"] as? String) == "com.apple.ReadingList" }) {
            var rlChildren = sections[rlIdx]["Children"] as! [[String: Any]]
            rlChildren.append([
                "WebBookmarkType": "WebBookmarkTypeLeaf",
                "WebBookmarkUUID": "PING-UUID-0001",
                "URLString": "\(SafariStore.syncPingURLPrefix)deadbeef",
                "URIDictionary": ["title": "Tidemarks"],
                "Sync": ["ServerID": "srv-ping-0001"],
            ])
            sections[rlIdx]["Children"] = rlChildren
        }
        raw["Children"] = sections
        var syncDict = raw["Sync"] as! [String: Any]
        syncDict["Changes"] = [
            [
                "BookmarkType": "Folder",
                "BookmarkUUID": "GHOST-UUID-MISSING",
                "Token": "TOK-STALE",
                "Type": "Add",
            ],
        ]
        raw["Sync"] = syncDict
        let modified = try PropertyListSerialization.data(fromPropertyList: raw, format: .binary, options: 0)
        try modified.write(to: plistURL, options: .atomic)

        let safari = SafariStore(plistURL: plistURL, notifyCloudSyncAgent: false, isRunning: { false })
        _ = try await safari.apply(ops: [
            .create(ref: "n1", parent: .native("BAR-UUID-0002"), index: 0, kind: .bookmark, title: "Clean", url: "https://clean.example.test"),
        ])

        let afterData = try Data(contentsOf: plistURL)
        let afterObj = try PropertyListSerialization.propertyList(from: afterData, options: [], format: nil) as! [String: Any]
        let afterSections = afterObj["Children"] as! [[String: Any]]
        let rl = try #require(afterSections.first { ($0["Title"] as? String) == "com.apple.ReadingList" })
        let rlItems = rl["Children"] as! [[String: Any]]
        // Real Reading List item kept, ping item removed
        #expect(rlItems.count == 1)
        #expect((rlItems[0]["WebBookmarkUUID"] as? String) == "RL-ITEM-1")

        let afterSync = try #require(afterObj["Sync"] as? [String: Any])
        let afterChanges = try #require(afterSync["Changes"] as? [[String: Any]])
        // Stale Add pruned
        #expect(!afterChanges.contains { ($0["BookmarkUUID"] as? String) == "GHOST-UUID-MISSING" })
        // Delete queued for synced ping item so iCloud deletes it on iPhone/iPad
        #expect(afterChanges.contains { ($0["BookmarkUUID"] as? String) == "PING-UUID-0001" && ($0["Type"] as? String) == "Delete" && ($0["BookmarkServerID"] as? String) == "srv-ping-0001" })
    }
}
