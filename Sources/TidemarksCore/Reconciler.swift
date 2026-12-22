import Foundation

/// Reference to a node inside a browser while a batch of operations runs.
public enum NodeRef: Equatable, Sendable, Codable {
    /// A node that already exists, by browser-native ID.
    case native(String)
    /// A node created earlier in the same batch, by its Tidemarks ID.
    case created(String)

    var jsonObject: [String: Any] {
        switch self {
        case let .native(id): return ["native": id]
        case let .created(tid): return ["created": tid]
        }
    }
}

/// A minimal edit to a browser's bookmark tree.
///
/// Indices are positions among the parent's (managed) children *at the moment
/// the operation runs*. The reconciler only emits moves towards lower or equal
/// indices within the same parent, so Chromium's and Safari's index semantics
/// agree.
public enum TreeOp: Equatable, Sendable {
    case create(ref: String, parent: NodeRef, index: Int, kind: NodeKind, title: String, url: String?)
    case update(target: NodeRef, title: String?, url: String?)
    case move(target: NodeRef, parent: NodeRef, index: Int)
    case remove(target: NodeRef)

    public var jsonObject: [String: Any] {
        switch self {
        case let .create(ref, parent, index, kind, title, url):
            var o: [String: Any] = ["op": "create", "ref": ref, "parent": parent.jsonObject, "index": index, "kind": kind.rawValue, "title": title]
            if let url { o["url"] = url }
            return o
        case let .update(target, title, url):
            var o: [String: Any] = ["op": "update", "target": target.jsonObject]
            if let title { o["title"] = title }
            if let url { o["url"] = url }
            return o
        case let .move(target, parent, index):
            return ["op": "move", "target": target.jsonObject, "parent": parent.jsonObject, "index": index]
        case let .remove(target):
            return ["op": "remove", "target": target.jsonObject]
        }
    }
}

public struct OpStats: Codable, Equatable, Sendable {
    public var creates = 0
    public var updates = 0
    public var moves = 0
    /// Nodes removed, counting every node inside removed folders.
    public var removedNodes = 0

    public init() {}
    public var isEmpty: Bool { creates + updates + moves + removedNodes == 0 }
    public var total: Int { creates + updates + moves + removedNodes }
}

public struct ReconcileResult {
    public var ops: [TreeOp]
    public var stats: OpStats
    /// Folders that should have been removed but were kept because they still
    /// contain bookmarks Tidemarks has never seen (never delete unknown data).
    public var keptUnknown: Int
}

/// Computes the operations that turn a browser's current tree into a target tree.
public enum Reconciler {
    /// - Parameters:
    ///   - current: the browser tree in Tidemarks IDs. May contain provisional
    ///     (`new:`) nodes; those are never removed.
    ///   - nativeOf: current ID → native ID.
    ///   - rootNative: native IDs of the browser's roots.
    ///   - target: desired tree.
    public static func reconcile(
        current: CanonTree,
        nativeOf: [String: String],
        rootNative: [RootKind: String],
        target: CanonTree,
        removeProvisional: Bool = false
    ) -> ReconcileResult {
        var sim = current
        var created = Set<String>()
        var ops: [TreeOp] = []
        var stats = OpStats()

        func ref(_ id: String) -> NodeRef {
            if let root = RootKind.allCases.first(where: { $0.canonicalID == id }) { return .native(rootNative[root] ?? "") }
            if created.contains(id) { return .created(id) }
            return .native(nativeOf[id] ?? "")
        }

        for folder in target.foldersBreadthFirst() {
            for (i, child) in target.childIDs(folder).enumerated() {
                guard let want = target.items[child] else { continue }
                if let have = sim.items[child] {
                    let currentIndex = sim.childIDs(folder).firstIndex(of: child)
                    if have.parent != folder || currentIndex != i {
                        ops.append(.move(target: ref(child), parent: ref(folder), index: i))
                        sim.move(child, to: folder, at: i)
                        stats.moves += 1
                    }
                    let newTitle = have.title != want.title ? want.title : nil
                    let newURL = (want.kind == .bookmark && !URLCanon.equivalent(have.url, want.url)) ? want.url : nil
                    if newTitle != nil || newURL != nil {
                        ops.append(.update(target: ref(child), title: newTitle, url: newURL))
                        sim.items[child]?.title = want.title
                        if newURL != nil { sim.items[child]?.url = want.url }
                        stats.updates += 1
                    }
                } else {
                    ops.append(.create(ref: child, parent: ref(folder), index: i, kind: want.kind, title: want.title, url: want.kind == .bookmark ? want.url : nil))
                    sim.insert(child, CanonItem(kind: want.kind, title: want.title, url: want.url, parent: folder), at: i)
                    created.insert(child)
                    stats.creates += 1
                }
            }
        }

        // Removals: nodes Tidemarks knows about that are absent from the target
        // (or also provisional nodes when explicitly running in Master mirror mode).
        var keptUnknown = 0
        let targetIDs = Set(target.items.keys)
        let doomed = Set(sim.items.keys.filter { !targetIDs.contains($0) && (removeProvisional || !MappedSource.isProvisional($0)) })
        // Walk in tree order so output is deterministic; only emit top-most nodes.
        var ordered: [String] = []
        for root in RootKind.allCases { ordered.append(contentsOf: sim.descendants(of: root.canonicalID)) }
        for id in ordered where doomed.contains(id) {
            guard let item = sim.items[id] else { continue } // already gone with an ancestor
            if doomed.contains(item.parent) { continue }
            let subtree = sim.descendants(of: id)
            if !removeProvisional && subtree.contains(where: { MappedSource.isProvisional($0) }) {
                keptUnknown += 1
                continue
            }
            ops.append(.remove(target: ref(id)))
            stats.removedNodes += 1 + subtree.count
            sim.removeSubtree(id)
        }
        return ReconcileResult(ops: ops, stats: stats, keptUnknown: keptUnknown)
    }

    /// Differences between what we expected a browser to contain and what it
    /// actually contains after writing. Provisional nodes in `actual` are ignored.
    public static func differences(expected: CanonTree, actual: CanonTree) -> [String] {
        var problems: [String] = []
        for (id, e) in expected.items {
            guard let a = actual.items[id] else { problems.append("missing \(id.prefix(8))"); continue }
            if a.kind != e.kind { problems.append("kind \(id.prefix(8))") }
            if a.title != e.title { problems.append("title \(id.prefix(8))") }
            if e.kind == .bookmark, !URLCanon.equivalent(a.url, e.url) { problems.append("url \(id.prefix(8))") }
            if a.parent != e.parent { problems.append("parent \(id.prefix(8))") }
        }
        for id in actual.items.keys where expected.items[id] == nil && !MappedSource.isProvisional(id) {
            problems.append("unexpected \(id.prefix(8))")
        }
        for (folder, list) in expected.children {
            let got = actual.childIDs(folder).filter { !MappedSource.isProvisional($0) }
            if got != list { problems.append("order \(folder.prefix(12))") }
        }
        return problems
    }
}
