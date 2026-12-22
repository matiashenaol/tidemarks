import Foundation
import TidemarksCore

/// Deterministic in-memory `BookmarkSource` for testing sync semantics, idempotency,
/// conflicts, mass-deletion brakes, and backup/restore without touching real browsers.
final class InMemorySource: BookmarkSource {
    let id: SourceID
    var tree: SourceTree
    var writeCount = 0
    private var nextID = 1000

    init(id: SourceID, toolbar: [SourceNode] = [], other: [SourceNode] = []) {
        self.id = id
        self.tree = SourceTree(
            toolbar: .folder("\(id.rawValue)-bar", "Toolbar", toolbar),
            other: .folder("\(id.rawValue)-other", "Other", other)
        )
    }

    func checkAvailability() async -> BrowserAvailability {
        .ready(bookmarkCount: tree.bookmarkCount, detail: "In-Memory")
    }

    func readTree() async throws -> SourceTree {
        tree
    }

    func createBackup(in backupDirectory: URL, syncID: String) async throws -> BackupRecord {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(tree)
        let dir = backupDirectory.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("backup-\(syncID)-\(UUID().uuidString.prefix(6)).json")
        try data.write(to: url, options: .atomic)
        return BackupRecord(
            source: id,
            filePath: url.path,
            bookmarkCount: tree.bookmarkCount,
            syncID: syncID
        )
    }

    func restoreBackup(from fileURL: URL) async throws {
        let data = try Data(contentsOf: fileURL)
        self.tree = try JSONDecoder().decode(SourceTree.self, from: data)
    }

    func apply(ops: [TreeOp]) async throws -> [String: String] {
        writeCount += 1
        var created: [String: String] = [:]

        func resolve(_ ref: NodeRef) -> String {
            switch ref {
            case let .native(n): return n
            case let .created(tid): return created[tid] ?? tid
            }
        }

        for op in ops {
            switch op {
            case let .create(ref, parent, index, kind, title, url):
                nextID += 1
                let nativeID = "\(id.rawValue)-n\(nextID)"
                created[ref] = nativeID
                let node = SourceNode(nativeID: nativeID, kind: kind, title: title, url: url, children: [])
                let parentID = resolve(parent)
                guard insert(node, under: parentID, at: index) else {
                    throw SyncError.writeFailed(id, "parent \(parentID) not found")
                }

            case let .update(target, title, url):
                let targetID = resolve(target)
                guard update(id: targetID, title: title, url: url) else {
                    throw SyncError.writeFailed(id, "target \(targetID) not found")
                }

            case let .move(target, parent, index):
                let targetID = resolve(target)
                let parentID = resolve(parent)
                guard let extracted = extract(id: targetID) else {
                    throw SyncError.writeFailed(id, "move target \(targetID) not found")
                }
                guard insert(extracted, under: parentID, at: index) else {
                    throw SyncError.writeFailed(id, "move parent \(parentID) not found")
                }

            case let .remove(target):
                let targetID = resolve(target)
                _ = extract(id: targetID)
            }
        }

        return created
    }

    // MARK: - Tree mutation helpers

    private func insert(_ node: SourceNode, under parentID: String, at index: Int) -> Bool {
        func walk(_ cur: inout SourceNode) -> Bool {
            if cur.nativeID == parentID {
                let i = min(max(index, 0), cur.children.count)
                cur.children.insert(node, at: i)
                return true
            }
            for idx in cur.children.indices {
                if walk(&cur.children[idx]) { return true }
            }
            return false
        }
        return walk(&tree.toolbar) || walk(&tree.other)
    }

    private func update(id targetID: String, title: String?, url: String?) -> Bool {
        func walk(_ cur: inout SourceNode) -> Bool {
            if cur.nativeID == targetID {
                if let title { cur.title = title }
                if let url { cur.url = url }
                return true
            }
            for idx in cur.children.indices {
                if walk(&cur.children[idx]) { return true }
            }
            return false
        }
        return walk(&tree.toolbar) || walk(&tree.other)
    }

    private func extract(id targetID: String) -> SourceNode? {
        func walk(_ cur: inout SourceNode) -> SourceNode? {
            if let idx = cur.children.firstIndex(where: { $0.nativeID == targetID }) {
                return cur.children.remove(at: idx)
            }
            for idx in cur.children.indices {
                if let found = walk(&cur.children[idx]) { return found }
            }
            return nil
        }
        return walk(&tree.toolbar) ?? walk(&tree.other)
    }
}
