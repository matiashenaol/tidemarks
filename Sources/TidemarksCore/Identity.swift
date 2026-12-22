import Foundation

/// Bidirectional mapping between Tidemarks IDs and one browser's native IDs.
public struct IdentityMap: Codable, Equatable, Sendable {
    public private(set) var tidToNative: [String: String] = [:]
    public private(set) var nativeToTid: [String: String] = [:]

    public init() {}

    public func native(for tid: String) -> String? { tidToNative[tid] }
    public func tid(for native: String) -> String? { nativeToTid[native] }
    public var count: Int { tidToNative.count }

    public mutating func link(tid: String, native: String) {
        if let oldNative = tidToNative[tid] { nativeToTid[oldNative] = nil }
        if let oldTid = nativeToTid[native] { tidToNative[oldTid] = nil }
        tidToNative[tid] = native
        nativeToTid[native] = tid
    }

    public mutating func unlink(tid: String) {
        if let n = tidToNative.removeValue(forKey: tid) { nativeToTid[n] = nil }
    }

    /// Drops links for Tidemarks IDs that no longer exist.
    public mutating func retain(only tids: Set<String>) {
        for tid in Array(tidToNative.keys) where !tids.contains(tid) { unlink(tid: tid) }
    }
}

public enum SyncError: LocalizedError, Equatable {
    case duplicateNativeID(SourceID, String)
    case missingNativeID(SourceID)
    case sourceUnavailable(SourceID, String)
    case sourcesChangedSincePlan([SourceID])
    case verificationFailed(SourceID, String)
    case writeFailed(SourceID, String)
    case invalidMergeResult(String)
    case confirmationRequired
    case busy

    public var errorDescription: String? {
        switch self {
        case let .duplicateNativeID(s, _):
            return "\(s.displayName) has two bookmarks with the same internal identifier. Tidemarks will not modify it to avoid damaging data."
        case let .missingNativeID(s):
            return "\(s.displayName) has bookmarks without an internal identifier. Open \(s.displayName) once so it can repair its library, then try again."
        case let .sourceUnavailable(s, why):
            return "\(s.displayName) is unavailable: \(why)"
        case let .sourcesChangedSincePlan(s):
            return "Bookmarks changed in \(s.map(\.displayName).joined(separator: ", ")) while reviewing. Tidemarks re-analyzed them."
        case let .verificationFailed(s, why):
            return "\(s.displayName) did not end up in the expected state (\(why)). Its backup was kept."
        case let .writeFailed(s, why):
            return "Could not write to \(s.displayName): \(why)"
        case let .invalidMergeResult(why):
            return "Internal safety check failed (\(why)). Nothing was written."
        case .confirmationRequired:
            return "This sync needs your confirmation."
        case .busy:
            return "A sync is already running."
        }
    }
}

/// A browser tree projected into Tidemarks' identity space.
///
/// Nodes that have no known mapping keep a provisional ID `new:<nativeID>`.
public struct MappedSource {
    public var tree: CanonTree
    /// ID used in `tree` → browser native ID.
    public var nativeOf: [String: String]
    public var rootNative: [RootKind: String]

    public static let provisionalPrefix = "new:"

    public static func isProvisional(_ id: String) -> Bool { id.hasPrefix(provisionalPrefix) }

    public static func project(_ source: SourceTree, map: IdentityMap, sourceID: SourceID) throws -> MappedSource {
        var tree = CanonTree()
        var nativeOf: [String: String] = [:]
        var seen = Set<String>()
        var rootNative: [RootKind: String] = [:]

        func visit(_ node: SourceNode, parent: String) throws {
            guard !node.nativeID.isEmpty else { throw SyncError.missingNativeID(sourceID) }
            guard seen.insert(node.nativeID).inserted else { throw SyncError.duplicateNativeID(sourceID, node.nativeID) }
            let id = map.tid(for: node.nativeID) ?? (provisionalPrefix + node.nativeID)
            tree.insert(id, CanonItem(kind: node.kind, title: node.title, url: node.kind == .bookmark ? node.url : nil, parent: parent))
            nativeOf[id] = node.nativeID
            for c in node.children { try visit(c, parent: id) }
        }

        for root in RootKind.allCases {
            let r = source[root]
            guard !r.nativeID.isEmpty else { throw SyncError.missingNativeID(sourceID) }
            guard seen.insert(r.nativeID).inserted else { throw SyncError.duplicateNativeID(sourceID, r.nativeID) }
            rootNative[root] = r.nativeID
            for c in r.children { try visit(c, parent: root.canonicalID) }
        }
        return MappedSource(tree: tree, nativeOf: nativeOf, rootNative: rootNative)
    }
}

/// Key used to decide that two nodes "look like the same thing". Never used as
/// an identity on its own: it is only compared between siblings of an
/// already-matched parent.
struct MatchKey: Hashable {
    let kind: NodeKind
    let title: String
    let url: String

    init(_ item: CanonItem) {
        kind = item.kind
        title = item.title
        url = item.kind == .bookmark ? URLCanon.canonical(item.url) : ""
    }

    init(_ node: SourceNode) {
        kind = node.kind
        title = node.title
        url = node.kind == .bookmark ? URLCanon.canonical(node.url) : ""
    }
}
