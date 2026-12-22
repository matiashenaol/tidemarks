import Foundation

public enum ConflictSeverity: String, Codable, Sendable {
    /// Both sides made incompatible changes; neither was applied and the base version was kept.
    case unresolved
    /// Automatically resolved safely (e.g. modify vs delete -> kept modified) and recorded for transparency.
    case resolved
}

public enum ConflictKind: String, Codable, Sendable {
    case editEdit = "edit_edit"
    case moveMove = "move_move"
    case editDelete = "edit_delete"
    case moveCycle = "move_cycle"
}

public struct ConflictSide: Codable, Equatable, Sendable {
    public var source: SourceID
    public var summary: String
    /// Proposed item state (nil if this side deleted the node).
    public var item: CanonItem?

    public init(source: SourceID, summary: String, item: CanonItem?) {
        self.source = source
        self.summary = summary
        self.item = item
    }
}

public struct SyncConflict: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var tidemarksID: String
    public var kind: ConflictKind
    public var severity: ConflictSeverity
    public var sideA: ConflictSide
    public var sideB: ConflictSide
    public var baseItem: CanonItem?
    public var resolution: String?
    public var detectedAt: Date

    public init(
        id: String = UUID().uuidString,
        tidemarksID: String,
        kind: ConflictKind,
        severity: ConflictSeverity,
        sideA: ConflictSide,
        sideB: ConflictSide,
        baseItem: CanonItem?,
        resolution: String? = nil,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.tidemarksID = tidemarksID
        self.kind = kind
        self.severity = severity
        self.sideA = sideA
        self.sideB = sideB
        self.baseItem = baseItem
        self.resolution = resolution
        self.detectedAt = detectedAt
    }
}

public struct MergeOutput: Sendable {
    public var target: CanonTree
    /// Newly assigned Tidemarks IDs for provisional (`new:...`) nodes, per source:
    /// `assignedIDs[source][nativeID] = tidemarksID`.
    public var assignedIDs: [SourceID: [String: String]]
    public var conflicts: [SyncConflict]
}

/// Deterministic, pure 3-way merger & first-sync union engine.
public enum Merger {
    /// First-sync union: combines all participating browsers without deleting anything.
    ///
    /// Nodes are matched across browsers ONLY when they are siblings under an
    /// already-matched parent folder AND share the exact same `(kind, title, canonicalURL)`.
    /// If a folder contains multiple identical items (same MatchKey), they are paired
    /// deterministically by order of appearance and any extras are kept as distinct items.
    public static func firstSyncUnion(
        sources: [SourceID: MappedSource],
        idGenerator: () -> String = { UUID().uuidString }
    ) -> MergeOutput {
        let orderedSources = sources.keys.sorted()
        var target = CanonTree()
        var assigned: [SourceID: [String: String]] = [:]
        for s in orderedSources { assigned[s] = [:] }

        // Recursively merge children of a matched parent folder across all sources.
        // `sourceParentIDs[s]` is the node ID in `sources[s].tree` corresponding to `targetParent`.
        func mergeFolder(targetParent: String, sourceParentIDs: [SourceID: String]) {
            // Queue of target child IDs already placed under `targetParent`, grouped by MatchKey.
            // Each entry holds the target tid and which sources have already claimed it.
            var buckets: [MatchKey: [(tid: String, claimedBy: Set<SourceID>, nativeIn: [SourceID: String])]] = [:]

            for s in orderedSources {
                guard let mapped = sources[s], let sParent = sourceParentIDs[s] else { continue }
                for childID in mapped.tree.childIDs(sParent) {
                    guard let item = mapped.tree.items[childID], let nativeID = mapped.nativeOf[childID] else { continue }
                    let key = MatchKey(item)
                    var list = buckets[key] ?? []

                    // Pair with the earliest bucket entry not yet claimed by this source.
                    if let idx = list.firstIndex(where: { !$0.claimedBy.contains(s) }) {
                        let tid = list[idx].tid
                        list[idx].claimedBy.insert(s)
                        list[idx].nativeIn[s] = childID
                        buckets[key] = list
                        assigned[s]?[nativeID] = tid
                    } else {
                        let tid = MappedSource.isProvisional(childID) ? idGenerator() : childID
                        target.insert(tid, CanonItem(kind: item.kind, title: item.title, url: item.url, parent: targetParent))
                        list.append((tid: tid, claimedBy: [s], nativeIn: [s: childID]))
                        buckets[key] = list
                        assigned[s]?[nativeID] = tid
                    }
                }
            }

            // Recurse into matched folders in target order.
            for childTID in target.childIDs(targetParent) {
                guard let item = target.items[childTID], item.kind == .folder else { continue }
                let key = MatchKey(item)
                guard let entry = buckets[key]?.first(where: { $0.tid == childTID }) else { continue }
                mergeFolder(targetParent: childTID, sourceParentIDs: entry.nativeIn)
            }
        }

        for root in RootKind.allCases {
            var rootMap: [SourceID: String] = [:]
            for s in orderedSources { rootMap[s] = root.canonicalID }
            mergeFolder(targetParent: root.canonicalID, sourceParentIDs: rootMap)
        }

        return MergeOutput(target: target, assignedIDs: assigned, conflicts: [])
    }

    /// 3-way merge against the last synchronized `base` tree.
    public static func threeWayMerge(
        base: CanonTree,
        sources: [SourceID: MappedSource],
        idGenerator: () -> String = { UUID().uuidString }
    ) -> MergeOutput {
        let orderedSources = sources.keys.sorted()
        var assigned: [SourceID: [String: String]] = [:]
        for s in orderedSources { assigned[s] = [:] }
        var conflicts: [SyncConflict] = []

        // 1. Collect all known base IDs and decide survival / properties / parent.
        var surviving: [String: CanonItem] = [:]
        var deletedByAllOrOne: Set<String> = []

        for (tid, baseItem) in base.items {
            var deletions: [SourceID] = []
            var titleEdits: [(SourceID, String)] = []
            var urlEdits: [(SourceID, String?)] = []
            var parentMoves: [(SourceID, String)] = []

            for s in orderedSources {
                guard let mapped = sources[s] else { continue }
                if let cur = mapped.tree.items[tid] {
                    if cur.title != baseItem.title { titleEdits.append((s, cur.title)) }
                    if baseItem.kind == .bookmark && !URLCanon.equivalent(cur.url, baseItem.url) {
                        urlEdits.append((s, cur.url))
                    }
                    if cur.parent != baseItem.parent {
                        parentMoves.append((s, cur.parent))
                    }
                } else {
                    deletions.append(s)
                }
            }

            let hasModification = !titleEdits.isEmpty || !urlEdits.isEmpty || !parentMoves.isEmpty

            // Case A: Deletion without conflicting modifications
            if !deletions.isEmpty && !hasModification {
                deletedByAllOrOne.insert(tid)
                continue
            }

            // Case B: Delete vs Modify -> Keep modified version (data preservation), record RESOLVED conflict
            if !deletions.isEmpty && hasModification {
                let delSource = deletions[0]
                let modSource = titleEdits.first?.0 ?? urlEdits.first?.0 ?? parentMoves.first!.0
                var merged = baseItem
                if let t = titleEdits.first?.1 { merged.title = t }
                if let u = urlEdits.first?.1 { merged.url = u }
                if let p = parentMoves.first?.1, !MappedSource.isProvisional(p) { merged.parent = p }

                conflicts.append(SyncConflict(
                    tidemarksID: tid,
                    kind: .editDelete,
                    severity: .resolved,
                    sideA: ConflictSide(source: delSource, summary: "Deleted in \(delSource.displayName)", item: nil),
                    sideB: ConflictSide(source: modSource, summary: "Modified in \(modSource.displayName)", item: merged),
                    baseItem: baseItem,
                    resolution: "Kept modified version from \(modSource.displayName) to prevent data loss"
                ))
                surviving[tid] = merged
                continue
            }

            // Case C: Surviving node — merge title, URL, and parent independently
            var finalItem = baseItem

            // Title merge
            let distinctTitles = Set(titleEdits.map(\.1))
            if distinctTitles.count == 1, let newTitle = titleEdits.first?.1 {
                finalItem.title = newTitle
            } else if distinctTitles.count > 1 {
                let a = titleEdits[0]
                let b = titleEdits.first { $0.1 != a.1 }!
                var itemA = baseItem; itemA.title = a.1
                var itemB = baseItem; itemB.title = b.1
                conflicts.append(SyncConflict(
                    tidemarksID: tid,
                    kind: .editEdit,
                    severity: .unresolved,
                    sideA: ConflictSide(source: a.0, summary: "Renamed to \"\(a.1)\"", item: itemA),
                    sideB: ConflictSide(source: b.0, summary: "Renamed to \"\(b.1)\"", item: itemB),
                    baseItem: baseItem
                ))
                // Preserve base title
            }

            // URL merge
            let distinctCanonicalURLs = Set(urlEdits.map { URLCanon.canonical($0.1) })
            if distinctCanonicalURLs.count == 1, let newURL = urlEdits.first?.1 {
                finalItem.url = newURL
            } else if distinctCanonicalURLs.count > 1 {
                let a = urlEdits[0]
                let b = urlEdits.first { URLCanon.canonical($0.1) != URLCanon.canonical(a.1) }!
                var itemA = baseItem; itemA.url = a.1
                var itemB = baseItem; itemB.url = b.1
                conflicts.append(SyncConflict(
                    tidemarksID: tid,
                    kind: .editEdit,
                    severity: .unresolved,
                    sideA: ConflictSide(source: a.0, summary: "URL changed in \(a.0.displayName)", item: itemA),
                    sideB: ConflictSide(source: b.0, summary: "URL changed in \(b.0.displayName)", item: itemB),
                    baseItem: baseItem
                ))
                // Preserve base URL
            }

            // Parent move merge (only considering moves to non-provisional parents here; provisional parents resolved in step 2)
            let distinctParents = Set(parentMoves.map(\.1))
            if distinctParents.count == 1, let newParent = parentMoves.first?.1 {
                finalItem.parent = newParent
            } else if distinctParents.count > 1 {
                let a = parentMoves[0]
                let b = parentMoves.first { $0.1 != a.1 }!
                var itemA = baseItem; itemA.parent = a.1
                var itemB = baseItem; itemB.parent = b.1
                conflicts.append(SyncConflict(
                    tidemarksID: tid,
                    kind: .moveMove,
                    severity: .unresolved,
                    sideA: ConflictSide(source: a.0, summary: "Moved in \(a.0.displayName)", item: itemA),
                    sideB: ConflictSide(source: b.0, summary: "Moved in \(b.0.displayName)", item: itemB),
                    baseItem: baseItem
                ))
                // Preserve base parent
            }

            surviving[tid] = finalItem
        }

        // 2. Assign Tidemarks IDs to newly added (provisional) nodes in each browser.
        //    If two browsers added the exact same item under the same parent, pair them once.
        var provisionalToTID: [SourceID: [String: String]] = [:]
        for s in orderedSources { provisionalToTID[s] = [:] }

        var newItemsByParentAndKey: [String: [MatchKey: [(tid: String, claimedBy: Set<SourceID>)]]] = [:]
        var newItems: [String: CanonItem] = [:]

        // Process breadth-first per source so parent folders get TIDs before their children.
        for s in orderedSources {
            guard let mapped = sources[s] else { continue }
            var queue = RootKind.allCases.map(\.canonicalID)
            var qi = 0
            while qi < queue.count {
                let parentInSource = queue[qi]; qi += 1
                let resolvedParent: String
                if CanonTree.isRoot(parentInSource) {
                    resolvedParent = parentInSource
                } else if MappedSource.isProvisional(parentInSource) {
                    resolvedParent = provisionalToTID[s]?[parentInSource] ?? RootKind.other.canonicalID
                } else if surviving[parentInSource] != nil {
                    resolvedParent = parentInSource
                } else {
                    // Parent was deleted; if a browser added a new child inside it, rescue to Other
                    resolvedParent = RootKind.other.canonicalID
                }

                for childID in mapped.tree.childIDs(parentInSource) {
                    guard let item = mapped.tree.items[childID] else { continue }
                    if MappedSource.isProvisional(childID), let nativeID = mapped.nativeOf[childID] {
                        let key = MatchKey(item)
                        var bucket = newItemsByParentAndKey[resolvedParent]?[key] ?? []
                        if let idx = bucket.firstIndex(where: { !$0.claimedBy.contains(s) }) {
                            let tid = bucket[idx].tid
                            bucket[idx].claimedBy.insert(s)
                            newItemsByParentAndKey[resolvedParent, default: [:]][key] = bucket
                            provisionalToTID[s]?[childID] = tid
                            assigned[s]?[nativeID] = tid
                        } else {
                            let tid = idGenerator()
                            let newItem = CanonItem(kind: item.kind, title: item.title, url: item.url, parent: resolvedParent)
                            newItems[tid] = newItem
                            bucket.append((tid: tid, claimedBy: [s]))
                            newItemsByParentAndKey[resolvedParent, default: [:]][key] = bucket
                            provisionalToTID[s]?[childID] = tid
                            assigned[s]?[nativeID] = tid
                        }
                    }
                    if item.kind == .folder { queue.append(childID) }
                }
            }
        }

        // Resolve any surviving item that was moved into a newly created provisional folder.
        for (tid, item) in surviving {
            if MappedSource.isProvisional(item.parent) {
                var resolved: String? = nil
                for s in orderedSources {
                    if let mappedParent = provisionalToTID[s]?[item.parent] {
                        resolved = mappedParent
                        break
                    }
                }
                if let r = resolved {
                    var updated = item
                    updated.parent = r
                    surviving[tid] = updated
                } else if let baseItem = base.items[tid] {
                    var reverted = item
                    reverted.parent = baseItem.parent
                    surviving[tid] = reverted
                }
            }
        }

        // Combine surviving + new items.
        var combined = surviving
        for (tid, item) in newItems { combined[tid] = item }

        // 3. Rescue orphans whose parent was deleted (keep child in base's closest surviving ancestor or root:other).
        for tid in Array(combined.keys).sorted() {
            guard var item = combined[tid] else { continue }
            if !CanonTree.isRoot(item.parent) && combined[item.parent] == nil {
                var fallback = RootKind.other.canonicalID
                for anc in base.ancestors(of: tid) {
                    if CanonTree.isRoot(anc) || combined[anc] != nil {
                        fallback = anc
                        break
                    }
                }
                item.parent = fallback
                combined[tid] = item
            }
        }

        // 4. Cycle check: if concurrent folder moves created a cycle, revert those moves to base and record conflict.
        for tid in Array(combined.keys).sorted() {
            var visited = Set<String>()
            var cur: String? = tid
            var cycle = false
            while let c = cur, !CanonTree.isRoot(c) {
                if !visited.insert(c).inserted { cycle = true; break }
                cur = combined[c]?.parent
            }
            if cycle {
                for nodeID in visited.sorted() {
                    if let baseItem = base.items[nodeID], var curItem = combined[nodeID], curItem.parent != baseItem.parent {
                        curItem.parent = baseItem.parent
                        combined[nodeID] = curItem
                        conflicts.append(SyncConflict(
                            tidemarksID: nodeID,
                            kind: .moveCycle,
                            severity: .unresolved,
                            sideA: ConflictSide(source: orderedSources.first ?? .safari, summary: "Concurrent folder move would create a cycle", item: nil),
                            sideB: ConflictSide(source: orderedSources.last ?? .chrome, summary: "Reverted to previous folder location", item: baseItem),
                            baseItem: baseItem
                        ))
                    }
                }
            }
        }

        // 5. Reconstruct ordered CanonTree.
        //    For each folder, determine child order:
        //    - If exactly one source changed the relative order of surviving children vs base, adopt that source's order.
        //    - Otherwise keep base order, then append newly inserted/moved-in children deterministically.
        var target = CanonTree()
        for (tid, item) in combined {
            target.items[tid] = item
            if item.kind == .folder { target.children[tid] = [] }
        }

        // Group children by parent
        var byParent: [String: Set<String>] = [:]
        for root in RootKind.allCases { byParent[root.canonicalID] = [] }
        for (tid, item) in combined {
            byParent[item.parent, default: []].insert(tid)
        }

        for (parent, childSet) in byParent {
            let baseOrder = base.childIDs(parent).filter { childSet.contains($0) }

            // Check which sources reordered children within this parent
            var reorderedBy: [(SourceID, [String])] = []
            for s in orderedSources {
                guard let mapped = sources[s] else { continue }
                let sourceParent: String?
                if CanonTree.isRoot(parent) {
                    sourceParent = parent
                } else if mapped.tree.items[parent] != nil {
                    sourceParent = parent
                } else {
                    sourceParent = provisionalToTID[s]?.first(where: { $0.value == parent })?.key
                }
                guard let sp = sourceParent else { continue }
                let rawChildren = mapped.tree.childIDs(sp).compactMap { cid -> String? in
                    let resolved = MappedSource.isProvisional(cid) ? (provisionalToTID[s]?[cid] ?? "") : cid
                    return childSet.contains(resolved) ? resolved : nil
                }
                let rawSurviving = rawChildren.filter { baseOrder.contains($0) }
                if rawSurviving.count == baseOrder.count && rawSurviving != baseOrder {
                    reorderedBy.append((s, rawChildren))
                }
            }

            var ordered: [String] = []
            var placed = Set<String>()

            if reorderedBy.count == 1 {
                for id in reorderedBy[0].1 where placed.insert(id).inserted {
                    ordered.append(id)
                }
            } else {
                for id in baseOrder where placed.insert(id).inserted {
                    ordered.append(id)
                }
            }

            // Append any remaining (newly added or moved-in) children in source order
            for s in orderedSources {
                guard let mapped = sources[s] else { continue }
                let sourceParent: String?
                if CanonTree.isRoot(parent) {
                    sourceParent = parent
                } else if mapped.tree.items[parent] != nil {
                    sourceParent = parent
                } else {
                    sourceParent = provisionalToTID[s]?.first(where: { $0.value == parent })?.key
                }
                guard let sp = sourceParent else { continue }
                for cid in mapped.tree.childIDs(sp) {
                    let resolved = MappedSource.isProvisional(cid) ? (provisionalToTID[s]?[cid] ?? "") : cid
                    if childSet.contains(resolved) && placed.insert(resolved).inserted {
                        ordered.append(resolved)
                    }
                }
            }

            // Any leftovers (e.g. rescued orphans) sorted deterministically by title + id
            let leftovers = childSet.subtracting(placed).sorted { a, b in
                let ta = combined[a]?.title ?? ""
                let tb = combined[b]?.title ?? ""
                return ta == tb ? a < b : ta < tb
            }
            ordered.append(contentsOf: leftovers)
            target.children[parent] = ordered
        }

        return MergeOutput(target: target, assignedIDs: assigned, conflicts: conflicts)
    }
}
