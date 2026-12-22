import Foundation

/// Strategy used on the very first sync when no baseline snapshot exists yet.
public enum FirstSyncStrategy: Hashable, Equatable, Sendable {
    /// Combines all browsers without deleting anything (default, safest).
    case safeUnion
    /// Mirrors the chosen master browser to all other ready browsers (backs up first).
    case master(SourceID)
}

/// Thresholds for the mass-deletion safety brake.
public struct SafetyLimits: Sendable {
    public var maxAbsoluteDeletes: Int
    public var maxFractionDeletes: Double

    public init(maxAbsoluteDeletes: Int = 10, maxFractionDeletes: Double = 0.10) {
        self.maxAbsoluteDeletes = maxAbsoluteDeletes
        self.maxFractionDeletes = maxFractionDeletes
    }

    public func triggersBrake(removed: Int, existingCount: Int) -> Bool {
        if removed == 0 { return false }
        if removed > maxAbsoluteDeletes { return true }
        if existingCount > 0 && (Double(removed) / Double(existingCount)) > maxFractionDeletes { return true }
        return false
    }
}

/// A dry-run plan computed before writing anything to any browser.
public struct SyncPlan: Sendable {
    public var id: String
    public var createdAt: Date
    public var isFirstSync: Bool
    public var sources: [SourceID]
    public var fingerprints: [SourceID: String]
    public var targetTree: CanonTree
    public var opsBySource: [SourceID: [TreeOp]]
    public var statsBySource: [SourceID: OpStats]
    public var assignedIDs: [SourceID: [String: String]]
    public var conflicts: [SyncConflict]
    public var requiresMassDeleteConfirmation: Bool
    public var massDeleteSummary: String?
    public var existingCounts: [SourceID: Int]

    public var hasChanges: Bool {
        statsBySource.values.contains { !$0.isEmpty }
    }

    public var totalOperations: Int {
        statsBySource.values.reduce(0) { $0 + $1.total }
    }
}

public struct SyncOutcome: Sendable {
    public var historyEntry: SyncHistoryEntry
    public var backupsCreated: [BackupRecord]
    public var conflicts: [SyncConflict]
}

/// Coordinates planning, backup, applying, verification, and state persistence.
public final class SyncEngine {
    public let store: StateStore
    public let backupDirectory: URL
    public let safetyLimits: SafetyLimits
    private var isRunning = false

    public init(
        store: StateStore,
        backupDirectory: URL? = nil,
        safetyLimits: SafetyLimits = SafetyLimits()
    ) throws {
        self.store = store
        self.safetyLimits = safetyLimits
        let dir = backupDirectory ?? store.databaseURL.deletingLastPathComponent().appendingPathComponent("backups", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.backupDirectory = dir
    }

    /// Computes a dry-run plan without modifying any browser or database state.
    public func plan(
        sources: [any BookmarkSource],
        firstSyncStrategy: FirstSyncStrategy = .safeUnion
    ) async throws -> SyncPlan {
        guard !isRunning else { throw SyncError.busy }
        let ordered = sources.sorted { $0.id < $1.id }
        guard ordered.count >= 2 else {
            throw SyncError.sourceUnavailable(ordered.first?.id ?? .safari, "At least two ready browsers are required to sync.")
        }

        var rawTrees: [SourceID: SourceTree] = [:]
        var fingerprints: [SourceID: String] = [:]
        var mapped: [SourceID: MappedSource] = [:]
        var existingCounts: [SourceID: Int] = [:]

        for src in ordered {
            let tree = try await src.readTree()
            rawTrees[src.id] = tree
            fingerprints[src.id] = tree.fingerprint
            existingCounts[src.id] = tree.nodeCount
            let idMap = try store.loadIdentityMap(for: src.id)
            mapped[src.id] = try MappedSource.project(tree, map: idMap, sourceID: src.id)
        }

        let baseTree = try store.loadBaseTree()
        let isFirst = (baseTree == nil)

        let mergeOutput: MergeOutput
        if let base = baseTree {
            mergeOutput = Merger.threeWayMerge(base: base, sources: mapped)
        } else {
            switch firstSyncStrategy {
            case .safeUnion:
                mergeOutput = Merger.firstSyncUnion(sources: mapped)
            case let .master(masterID):
                if let masterMapped = mapped[masterID] {
                    mergeOutput = Merger.firstSyncUnion(sources: [masterID: masterMapped])
                } else {
                    mergeOutput = Merger.firstSyncUnion(sources: mapped)
                }
            }
        }

        let problems = mergeOutput.target.validate()
        if !problems.isEmpty {
            throw SyncError.invalidMergeResult(problems.joined(separator: "; "))
        }

        // Project each source with the newly assigned TIDs so the reconciler knows which nodes already exist in each browser.
        var opsBySource: [SourceID: [TreeOp]] = [:]
        var statsBySource: [SourceID: OpStats] = [:]
        var brakeReasons: [String] = []

        for src in ordered {
            var idMap = try store.loadIdentityMap(for: src.id)
            if let newLinks = mergeOutput.assignedIDs[src.id] {
                for (nativeID, tid) in newLinks {
                    idMap.link(tid: tid, native: nativeID)
                }
            }
            let isMasterMirror = isFirst && (firstSyncStrategy != .safeUnion)
            let updatedMapped = try MappedSource.project(rawTrees[src.id]!, map: idMap, sourceID: src.id)
            let rec = Reconciler.reconcile(
                current: updatedMapped.tree,
                nativeOf: updatedMapped.nativeOf,
                rootNative: updatedMapped.rootNative,
                target: mergeOutput.target,
                removeProvisional: isMasterMirror
            )
            opsBySource[src.id] = rec.ops
            statsBySource[src.id] = rec.stats

            if (!isFirst || isMasterMirror) && safetyLimits.triggersBrake(removed: rec.stats.removedNodes, existingCount: rawTrees[src.id]!.nodeCount) {
                brakeReasons.append("\(src.id.displayName): \(rec.stats.removedNodes) removals out of \(rawTrees[src.id]!.nodeCount)")
            }
        }

        return SyncPlan(
            id: UUID().uuidString,
            createdAt: Date(),
            isFirstSync: isFirst,
            sources: ordered.map(\.id),
            fingerprints: fingerprints,
            targetTree: mergeOutput.target,
            opsBySource: opsBySource,
            statsBySource: statsBySource,
            assignedIDs: mergeOutput.assignedIDs,
            conflicts: mergeOutput.conflicts,
            requiresMassDeleteConfirmation: !brakeReasons.isEmpty,
            massDeleteSummary: brakeReasons.isEmpty ? nil : brakeReasons.joined(separator: "; "),
            existingCounts: existingCounts
        )
    }

    /// Executes a previously computed `SyncPlan`.
    public func apply(
        plan: SyncPlan,
        sources: [any BookmarkSource],
        confirmMassDelete: Bool = false
    ) async throws -> SyncOutcome {
        guard !isRunning else { throw SyncError.busy }
        if plan.requiresMassDeleteConfirmation && !confirmMassDelete {
            throw SyncError.confirmationRequired
        }

        isRunning = true
        defer { isRunning = false }

        let startedAt = Date()
        let sourceByID = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })

        // 1. Re-verify fingerprints to make sure nothing changed while the user reviewed the preview.
        var changedSources: [SourceID] = []
        for sid in plan.sources {
            guard let src = sourceByID[sid] else {
                throw SyncError.sourceUnavailable(sid, "Browser is no longer connected.")
            }
            let current = try await src.readTree()
            if current.fingerprint != plan.fingerprints[sid] {
                changedSources.append(sid)
            }
        }
        if !changedSources.isEmpty {
            throw SyncError.sourcesChangedSincePlan(changedSources)
        }

        var backups: [BackupRecord] = []
        var updatedMaps: [SourceID: IdentityMap] = [:]

        // 2. For each browser with operations: backup -> apply -> update map -> verify.
        for sid in plan.sources {
            guard let src = sourceByID[sid] else { continue }
            var idMap = try store.loadIdentityMap(for: sid)
            if let newLinks = plan.assignedIDs[sid] {
                for (nativeID, tid) in newLinks {
                    idMap.link(tid: tid, native: nativeID)
                }
            }

            let ops = plan.opsBySource[sid] ?? []
            if !ops.isEmpty {
                let backup = try await src.createBackup(in: backupDirectory, syncID: plan.id)
                try store.recordBackup(backup)
                backups.append(backup)

                let createdMap = try await src.apply(ops: ops)
                for (tid, nativeID) in createdMap {
                    idMap.link(tid: tid, native: nativeID)
                }

                // Post-write verification
                let afterTree = try await src.readTree()
                let afterMapped = try MappedSource.project(afterTree, map: idMap, sourceID: sid)
                let diffs = Reconciler.differences(expected: plan.targetTree, actual: afterMapped.tree)
                if !diffs.isEmpty {
                    throw SyncError.verificationFailed(sid, diffs.prefix(3).joined(separator: ", "))
                }
            }

            idMap.retain(only: Set(plan.targetTree.items.keys))
            updatedMaps[sid] = idMap
        }

        // 3. Persist updated maps, base snapshot, conflicts, and history.
        for (sid, map) in updatedMaps {
            try store.saveIdentityMap(map, for: sid)
        }
        try store.saveBaseTree(plan.targetTree)
        try store.recordConflicts(plan.conflicts)

        let unresolvedCount = plan.conflicts.filter { $0.severity == .unresolved }.count
        let resolvedCount = plan.conflicts.filter { $0.severity == .resolved }.count

        let entry = SyncHistoryEntry(
            id: plan.id,
            startedAt: startedAt,
            completedAt: Date(),
            sources: plan.sources,
            isFirstSync: plan.isFirstSync,
            statsBySource: plan.statsBySource,
            conflictsUnresolved: unresolvedCount,
            conflictsResolved: resolvedCount,
            success: true
        )
        try store.appendHistory(entry)

        return SyncOutcome(historyEntry: entry, backupsCreated: backups, conflicts: plan.conflicts)
    }

    /// Convenience: plans and applies in one step (used when no mass-delete confirmation is needed).
    public func syncNow(
        sources: [any BookmarkSource],
        confirmMassDelete: Bool = false,
        firstSyncStrategy: FirstSyncStrategy = .safeUnion
    ) async throws -> SyncOutcome {
        let p = try await plan(sources: sources, firstSyncStrategy: firstSyncStrategy)
        return try await apply(plan: p, sources: sources, confirmMassDelete: confirmMassDelete)
    }

    /// Applies an explicit user-approved tree mutation (e.g. removing chosen duplicates
    /// or resolving a conflict by picking Side A / Side B) across all ready browsers with backups.
    public func applyManualMutation(
        sources: [any BookmarkSource],
        mutate: (inout CanonTree) -> Void
    ) async throws -> SyncOutcome {
        guard !isRunning else { throw SyncError.busy }
        guard var target = try store.loadBaseTree() else {
            throw SyncError.invalidMergeResult("Run an initial sync before applying manual cleanups.")
        }
        mutate(&target)
        let problems = target.validate()
        if !problems.isEmpty {
            throw SyncError.invalidMergeResult(problems.joined(separator: "; "))
        }

        let ordered = sources.sorted { $0.id < $1.id }
        var fingerprints: [SourceID: String] = [:]
        var opsBySource: [SourceID: [TreeOp]] = [:]
        var statsBySource: [SourceID: OpStats] = [:]
        var existingCounts: [SourceID: Int] = [:]

        for src in ordered {
            let tree = try await src.readTree()
            fingerprints[src.id] = tree.fingerprint
            existingCounts[src.id] = tree.nodeCount
            let idMap = try store.loadIdentityMap(for: src.id)
            let mapped = try MappedSource.project(tree, map: idMap, sourceID: src.id)
            let rec = Reconciler.reconcile(
                current: mapped.tree,
                nativeOf: mapped.nativeOf,
                rootNative: mapped.rootNative,
                target: target
            )
            opsBySource[src.id] = rec.ops
            statsBySource[src.id] = rec.stats
        }

        let manualPlan = SyncPlan(
            id: UUID().uuidString,
            createdAt: Date(),
            isFirstSync: false,
            sources: ordered.map(\.id),
            fingerprints: fingerprints,
            targetTree: target,
            opsBySource: opsBySource,
            statsBySource: statsBySource,
            assignedIDs: [:],
            conflicts: [],
            requiresMassDeleteConfirmation: false,
            massDeleteSummary: nil,
            existingCounts: existingCounts
        )
        return try await apply(plan: manualPlan, sources: ordered, confirmMassDelete: true)
    }
}
