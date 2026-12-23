import Foundation
import Testing
@testable import TidemarksCore

@Suite("Tidemarks v1.3 Features (HTML Export, Duplicates, Master Sync)")
struct V13FeatureTests {
    private func makeEnv() throws -> (SyncEngine, StateStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidemarks-v13-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try StateStore(directory: dir)
        let engine = try SyncEngine(store: store, backupDirectory: dir.appendingPathComponent("backups", isDirectory: true))
        return (engine, store, dir)
    }

    @Test("HTML exporter outputs valid Netscape bookmark HTML with escaped characters")
    func htmlExportValid() {
        var tree = CanonTree()
        tree.insert("f1", CanonItem(kind: .folder, title: "Dev & Docs", url: nil, parent: RootKind.toolbar.canonicalID))
        tree.insert("b1", CanonItem(kind: .bookmark, title: "Example <1>", url: "https://example.test/?a=1&b=2", parent: "f1"))

        let html = HTMLExporter.export(tree: tree)
        #expect(html.contains("<!DOCTYPE NETSCAPE-Bookmark-file-1>"))
        #expect(html.contains("Dev &amp; Docs"))
        #expect(html.contains("Example &lt;1&gt;"))
        #expect(html.contains("https://example.test/?a=1&amp;b=2"))
    }

    @Test("Duplicate scanner finds canonical URL duplicates and manual cleanup removes chosen copy")
    func duplicateScanAndClean() async throws {
        let (engine, store, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Portal", "https://portal.example.test"),
            .folder("sf1", "Saved", [
                .bookmark("s2", "Portal Copy", "https://portal.example.test/"),
            ]),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [])

        _ = try await engine.syncNow(sources: [safari, chrome])
        let base = try #require(try store.loadBaseTree())
        let groups = DuplicateScanner.scan(tree: base)
        #expect(groups.count == 1)
        #expect(groups[0].entries.count == 2)

        // Remove the second copy via manual mutation
        let toRemove = groups[0].entries[1].tidemarksID
        _ = try await engine.applyManualMutation(sources: [safari, chrome]) { tree in
            tree.removeSubtree(toRemove)
        }

        let afterBase = try #require(try store.loadBaseTree())
        #expect(DuplicateScanner.scan(tree: afterBase).isEmpty)
        #expect(safari.tree.bookmarkCount == 1)
        #expect(chrome.tree.bookmarkCount == 1)
    }

    @Test("First-sync master strategy mirrors chosen browser to others")
    func firstSyncMasterStrategy() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Clean Only", "https://clean.example.test"),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [
            .bookmark("c1", "Old Clutter 1", "https://old1.example.test"),
            .bookmark("c2", "Old Clutter 2", "https://old2.example.test"),
        ])

        _ = try await engine.syncNow(sources: [safari, chrome], confirmMassDelete: true, firstSyncStrategy: .master(.safari))
        #expect(safari.tree.bookmarkCount == 1)
        #expect(chrome.tree.bookmarkCount == 1)
        #expect(chrome.tree.toolbar.children[0].title == "Clean Only")
    }

    @Test("Selective sync filter skips excluded folders and disabled roots")
    func selectiveSyncFilter() async throws {
        let (engine, _, dir) = try makeEnv()
        defer { try? FileManager.default.removeItem(at: dir) }

        let safari = InMemorySource(id: .safari, toolbar: [
            .bookmark("s1", "Public", "https://public.example.test"),
            .folder("sf-priv", "Private", [.bookmark("s2", "Secret", "https://secret.example.test")]),
        ], other: [
            .bookmark("s3", "Other Item", "https://other.example.test"),
        ])
        let chrome = InMemorySource(id: .chrome, toolbar: [])

        let filter = SyncFilter(syncToolbar: true, syncOther: false, excludedFolders: ["Private"])
        _ = try await engine.syncNow(sources: [safari, chrome], filter: filter)

        // Chrome should receive ONLY "Public" — NOT "Private" folder and NOT "Other Item"
        #expect(chrome.tree.bookmarkCount == 1)
        #expect(chrome.tree.toolbar.children[0].title == "Public")
        // Safari's excluded folder and other root remain untouched
        #expect(safari.tree.bookmarkCount == 3)
    }

    @Test("Global bookmark searcher filters by title, URL, and folder path")
    func bookmarkSearcherWorks() {
        var tree = CanonTree()
        tree.insert("f1", CanonItem(kind: .folder, title: "Design", url: nil, parent: RootKind.toolbar.canonicalID))
        tree.insert("b1", CanonItem(kind: .bookmark, title: "Apple HIG", url: "https://developer.apple.example.test/design", parent: "f1"))
        tree.insert("b2", CanonItem(kind: .bookmark, title: "Swift Docs", url: "https://swift.example.test", parent: RootKind.toolbar.canonicalID))

        let r1 = BookmarkSearcher.search(query: "design apple", in: tree)
        #expect(r1.count == 1)
        #expect(r1[0].title == "Apple HIG")
        let r2 = BookmarkSearcher.search(query: "swift.example", in: tree)
        #expect(r2.count == 1)
        #expect(r2[0].title == "Swift Docs")
    }
}
