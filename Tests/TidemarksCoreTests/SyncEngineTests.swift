import Foundation
import Testing
@testable import TidemarksCore

@Suite("Tidemarks Sync Engine")
struct SyncEngineTests {
    private func makeEnv() throws -> (SyncEngine, StateStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try StateStore(directory: dir)
        let engine = try SyncEngine(store: store, backupDirectory: dir.appendingPathComponent("backups", isDirectory: true))
        return (engine, store, dir)
    }

    @Test("First sync unions libraries without deleting and matches by title + URL + path")
    func firstSyncUnionAndDuplicates() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Intentional duplicate URL in two different folders!
        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Docs", "https://docs.example.test/guide"),
            .folder("s-f1", "Work", [
                .bookmark("s2", "Docs", "https://docs.example.test/guide"),
                .bookmark("s3", "Safari Only", "https://safari-only.example.test"),
            ]),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Docs", "https://docs.example.test/guide"),
            .folder("c-f1", "Work", [
                .bookmark("c2", "Docs", "https://docs.example.test/guide"),
                .bookmark("c3", "Chrome Only", "https://chrome-only.example.test"),
            ]),
        ])

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome.historyEntry.isFirstSync == true)
        #expect(outcome.conflicts.isEmpty)

        // Both browsers now have: Docs (root) + Work/[Docs, Safari Only, Chrome Only] = 4 bookmarks + 1 folder = 5 nodes
        #expect(safari.tree.bookmarkCount == 4)
        #expect(chrome.tree.bookmarkCount == 4)
        #expect(safari.tree.toolbar.children.count == 2)
        #expect(chrome.tree.toolbar.children.count == 2)
    }

    @Test("Idempotency: 5 consecutive syncs with no changes produce 0 operations and 0 writes")
    func idempotencyFiveRuns() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Portal", "https://portal.example.test"),
            .folder("sf1", "Reading", [.bookmark("s2", "Article", "https://news.example.test/1")]),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Portal", "https://portal.example.test/"), // trailing slash normalization test!
        ])

        _ = try await engine.syncNow(sources: [safari, chrome])
        let safariWritesAfterFirst = safari.writeCount
        let chromeWritesAfterFirst = chrome.writeCount
        let initialCount = safari.tree.bookmarkCount

        for _ in 1...5 {
            let outcome = try await engine.syncNow(sources: [safari, chrome])
            #expect(outcome.historyEntry.totalOperations == 0)
            #expect(outcome.backupsCreated.isEmpty)
        }

        #expect(safari.writeCount == safariWritesAfterFirst)
        #expect(chrome.writeCount == chromeWritesAfterFirst)
        #expect(safari.tree.bookmarkCount == initialCount)
        #expect(chrome.tree.bookmarkCount == initialCount)
    }

    @Test("Incremental add, modify, move, and delete propagate cleanly")
    func incrementalChanges() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Alpha", "https://alpha.example.test"),
            .bookmark("s2", "Beta", "https://beta.example.test"),
            .folder("sf1", "Archive", []),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Alpha", "https://alpha.example.test"),
        ])

        _ = try await engine.syncNow(sources: [safari, chrome])
        #expect(chrome.tree.bookmarkCount == 2)

        // 1. Add in Chrome
        chrome.tree.toolbar.children.append(.bookmark("c-new", "Gamma", "https://gamma.example.test"))
        _ = try await engine.syncNow(sources: [safari, chrome])
        #expect(safari.tree.bookmarkCount == 3)
        #expect(safari.tree.toolbar.children.contains { $0.title == "Gamma" })

        // 2. Modify in Safari (rename Alpha -> Alpha Renamed)
        if let idx = safari.tree.toolbar.children.firstIndex(where: { $0.title == "Alpha" }) {
            safari.tree.toolbar.children[idx].title = "Alpha Renamed"
        }
        _ = try await engine.syncNow(sources: [safari, chrome])
        #expect(chrome.tree.toolbar.children.contains { $0.title == "Alpha Renamed" })

        // 3. Move Beta into Archive in Safari
        if let betaIdx = safari.tree.toolbar.children.firstIndex(where: { $0.title == "Beta" }),
           let archIdx = safari.tree.toolbar.children.firstIndex(where: { $0.title == "Archive" }) {
            let beta = safari.tree.toolbar.children.remove(at: betaIdx)
            let newArchIdx = archIdx > betaIdx ? archIdx - 1 : archIdx
            safari.tree.toolbar.children[newArchIdx].children.append(beta)
        }
        _ = try await engine.syncNow(sources: [safari, chrome])
        let chromeArchive = chrome.tree.toolbar.children.first { $0.title == "Archive" }
        #expect(chromeArchive?.children.contains { $0.title == "Beta" } == true)

        // 4. Delete Gamma in Chrome (1 of 4 nodes = 25% > 10% so confirm mass delete for small test library)
        chrome.tree.toolbar.children.removeAll { $0.title == "Gamma" }
        _ = try await engine.syncNow(sources: [safari, chrome], confirmMassDelete: true)
        #expect(!safari.tree.toolbar.children.contains { $0.title == "Gamma" })
        #expect(safari.tree.bookmarkCount == 2)
    }

    @Test("Conflict: edit vs edit is recorded UNRESOLVED and preserves base without overwriting")
    func conflictEditVsEditPreservesBase() async throws {
        let (engine, store, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Original Title", "https://item.example.test"),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Original Title", "https://item.example.test"),
        ])

        _ = try await engine.syncNow(sources: [safari, chrome])

        // Both sides rename differently
        safari.tree.toolbar.children[0].title = "Safari Title"
        chrome.tree.toolbar.children[0].title = "Chrome Title"

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome.conflicts.count == 1)
        #expect(outcome.conflicts[0].severity == .unresolved)
        #expect(outcome.conflicts[0].kind == .editEdit)

        // Both browsers preserve the base title instead of silently picking a winner
        #expect(safari.tree.toolbar.children[0].title == "Original Title")
        #expect(chrome.tree.toolbar.children[0].title == "Original Title")

        let stored = try store.loadConflicts(includeResolved: false)
        #expect(stored.count == 1)
    }

    @Test("Conflict: delete vs modify keeps the modified version and records it")
    func conflictDeleteVsModifyKeepsModified() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Important", "https://important.example.test"),
            .bookmark("s2", "Other", "https://other.example.test"),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Important", "https://important.example.test"),
            .bookmark("c2", "Other", "https://other.example.test"),
        ])

        _ = try await engine.syncNow(sources: [safari, chrome])

        // Chrome deletes Important; Safari edits Important
        chrome.tree.toolbar.children.removeAll { $0.title == "Important" }
        safari.tree.toolbar.children[0].title = "Important Updated"

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome.conflicts.count == 1)
        #expect(outcome.conflicts[0].severity == .resolved)
        #expect(outcome.conflicts[0].kind == .editDelete)

        // Modified version survives in both browsers
        #expect(chrome.tree.toolbar.children.contains { $0.title == "Important Updated" })
        #expect(safari.tree.toolbar.children.contains { $0.title == "Important Updated" })
    }

    @Test("Same edit on both sides produces 0 conflicts")
    func identicalConcurrentEditNoConflict() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [.bookmark("s1", "Old", "https://same.example.test")])
        let chrome = InMemorySource(id: .chrome, toolbar: [.bookmark("c1", "Old", "https://same.example.test")])
        _ = try await engine.syncNow(sources: [safari, chrome])

        safari.tree.toolbar.children[0].title = "New"
        chrome.tree.toolbar.children[0].title = "New"

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(outcome.conflicts.isEmpty)
        #expect(safari.tree.toolbar.children[0].title == "New")
        #expect(chrome.tree.toolbar.children[0].title == "New")
    }

    @Test("Mass-deletion brake pauses sync until explicitly confirmed")
    func massDeletionBrake() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let items = (1...20).map { SourceNode.bookmark("s\($0)", "Item \($0)", "https://item\($0).example.test") }
        let safari = InMemorySource(id: .safari, toolbar: items)
        let chrome = InMemorySource(id: .chrome, toolbar: [])

        _ = try await engine.syncNow(sources: [safari, chrome])
        #expect(chrome.tree.bookmarkCount == 20)

        // Delete 12 bookmarks from Safari (>10 and >10%)
        safari.tree.toolbar.children.removeFirst(12)

        let plan = try await engine.plan(sources: [safari, chrome])
        #expect(plan.requiresMassDeleteConfirmation == true)

        await #expect(throws: SyncError.confirmationRequired) {
            _ = try await engine.apply(plan: plan, sources: [safari, chrome], confirmMassDelete: false)
        }
        // Chrome was untouched!
        #expect(chrome.tree.bookmarkCount == 20)

        // Confirming applies it
        _ = try await engine.apply(plan: plan, sources: [safari, chrome], confirmMassDelete: true)
        #expect(chrome.tree.bookmarkCount == 8)
    }

    @Test("Backup and restore recovers previous bookmark state")
    func backupAndRestore() async throws {
        let (engine, store, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [.bookmark("s1", "Keep Me", "https://keep.example.test")])
        let chrome = InMemorySource(id: .chrome, toolbar: [.bookmark("c1", "Chrome Original", "https://orig.example.test")])

        let outcome = try await engine.syncNow(sources: [safari, chrome])
        #expect(!outcome.backupsCreated.isEmpty)
        #expect(chrome.tree.bookmarkCount == 2)

        let chromeBackup = try #require(try store.loadBackups().first { $0.source == .chrome })
        try await chrome.restoreBackup(from: URL(fileURLWithPath: chromeBackup.filePath))
        #expect(chrome.tree.bookmarkCount == 1)
        #expect(chrome.tree.toolbar.children[0].title == "Chrome Original")
    }

    @Test("Fingerprint guard rejects apply if a browser changed after planning")
    func fingerprintGuard() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [.bookmark("s1", "One", "https://one.example.test")])
        let chrome = InMemorySource(id: .chrome, toolbar: [])

        let plan = try await engine.plan(sources: [safari, chrome])
        // Mutate Chrome before apply
        chrome.tree.toolbar.children.append(.bookmark("c-late", "Late", "https://late.example.test"))

        await #expect(throws: SyncError.sourcesChangedSincePlan([.chrome])) {
            _ = try await engine.apply(plan: plan, sources: [safari, chrome])
        }
    }
}
