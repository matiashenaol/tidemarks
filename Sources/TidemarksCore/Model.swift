import Foundation

/// A browser Tidemarks can synchronize.
public enum SourceID: String, Codable, CaseIterable, Sendable, Comparable {
    case safari, chrome, brave, firefox, edge, vivaldi, arc, opera, operaGX = "opera_gx"

    public var displayName: String {
        switch self {
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .brave: return "Brave"
        case .firefox: return "Firefox"
        case .edge: return "Edge"
        case .vivaldi: return "Vivaldi"
        case .arc: return "Arc"
        case .opera: return "Opera"
        case .operaGX: return "Opera GX"
        }
    }

    public var bundleIdentifier: String {
        switch self {
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .brave: return "com.brave.Browser"
        case .firefox: return "org.mozilla.firefox"
        case .edge: return "com.microsoft.edgemac"
        case .vivaldi: return "com.vivaldi.Vivaldi"
        case .arc: return "company.thebrowser.Browser"
        case .opera: return "com.operasoftware.Opera"
        case .operaGX: return "com.operasoftware.OperaGX"
        }
    }

    /// Core browsers always shown in the UI (even when not installed).
    public var isCoreBrowser: Bool {
        self == .safari || self == .chrome || self == .brave
    }

    /// Fixed processing order. Used wherever the engine needs a deterministic tie-break.
    var order: Int {
        switch self {
        case .safari: return 0
        case .chrome: return 1
        case .brave: return 2
        case .edge: return 3
        case .vivaldi: return 4
        case .arc: return 5
        case .opera: return 6
        case .operaGX: return 7
        case .firefox: return 8
        }
    }

    public static func < (a: SourceID, b: SourceID) -> Bool { a.order < b.order }
}

public enum NodeKind: String, Codable, Sendable {
    case folder, bookmark
}

/// The two top-level containers Tidemarks keeps in sync.
///
/// | Root     | Safari          | Chrome / Brave     |
/// |----------|-----------------|--------------------|
/// | toolbar  | `BookmarksBar`  | Bookmarks bar      |
/// | other    | `BookmarksMenu` | Other bookmarks    |
///
/// Everything else (Safari Reading List, Chrome "Mobile bookmarks", managed
/// bookmarks…) is never read or written.
public enum RootKind: String, Codable, CaseIterable, Sendable {
    case toolbar, other

    /// Stable identifier of the root inside a canonical tree.
    public var canonicalID: String { "root:\(rawValue)" }
}

// MARK: - Source trees (browser-native identifiers)

/// A node as read from a browser, identified by the browser's own ID
/// (`WebBookmarkUUID` in Safari, bookmark `id` in Chromium).
public struct SourceNode: Codable, Equatable, Sendable {
    public var nativeID: String
    public var kind: NodeKind
    public var title: String
    public var url: String?
    public var children: [SourceNode]

    public init(nativeID: String, kind: NodeKind, title: String, url: String? = nil, children: [SourceNode] = []) {
        self.nativeID = nativeID
        self.kind = kind
        self.title = title
        self.url = url
        self.children = children
    }

    public static func folder(_ id: String, _ title: String, _ children: [SourceNode] = []) -> SourceNode {
        SourceNode(nativeID: id, kind: .folder, title: title, url: nil, children: children)
    }

    public static func bookmark(_ id: String, _ title: String, _ url: String) -> SourceNode {
        SourceNode(nativeID: id, kind: .bookmark, title: title, url: url, children: [])
    }

    /// Number of nodes below (not including) this node.
    public var descendantCount: Int {
        children.reduce(0) { $0 + 1 + $1.descendantCount }
    }
}

/// A browser's managed bookmark roots.
public struct SourceTree: Codable, Equatable, Sendable {
    public var toolbar: SourceNode
    public var other: SourceNode

    public init(toolbar: SourceNode, other: SourceNode) {
        self.toolbar = toolbar
        self.other = other
    }

    public subscript(root: RootKind) -> SourceNode {
        get { root == .toolbar ? toolbar : other }
        set { if root == .toolbar { toolbar = newValue } else { other = newValue } }
    }

    /// Number of bookmarks and folders (roots excluded).
    public var nodeCount: Int { toolbar.descendantCount + other.descendantCount }

    public var bookmarkCount: Int {
        func count(_ n: SourceNode) -> Int {
            n.children.reduce(0) { $0 + ($1.kind == .bookmark ? 1 : 0) + count($1) }
        }
        return count(toolbar) + count(other)
    }

    /// Order-sensitive fingerprint of the tree. Used to detect that a browser
    /// changed between "plan" and "apply".
    public var fingerprint: String {
        var hasher = StableHasher()
        func visit(_ n: SourceNode) {
            hasher.add(n.nativeID); hasher.add(n.kind.rawValue); hasher.add(n.title); hasher.add(n.url ?? "\u{0}")
            hasher.add("(")
            n.children.forEach(visit)
            hasher.add(")")
        }
        visit(toolbar); visit(other)
        return hasher.hexDigest
    }
}

// MARK: - Canonical tree (Tidemarks identifiers)

/// One bookmark or folder in Tidemarks' own identity space.
public struct CanonItem: Codable, Equatable, Sendable {
    public var kind: NodeKind
    public var title: String
    public var url: String?
    /// Tidemarks ID of the parent, or a root's `canonicalID`.
    public var parent: String

    public init(kind: NodeKind, title: String, url: String?, parent: String) {
        self.kind = kind
        self.title = title
        self.url = url
        self.parent = parent
    }
}

/// A bookmark library expressed with Tidemarks IDs. Value type; cheap to copy.
public struct CanonTree: Codable, Equatable, Sendable {
    /// Every non-root node, keyed by Tidemarks ID.
    public var items: [String: CanonItem]
    /// Ordered child IDs for every folder, including the two roots.
    public var children: [String: [String]]

    public init() {
        items = [:]
        children = [:]
        for root in RootKind.allCases { children[root.canonicalID] = [] }
    }

    public static func isRoot(_ id: String) -> Bool { id.hasPrefix("root:") }

    public var count: Int { items.count }

    public func contains(_ id: String) -> Bool { CanonTree.isRoot(id) || items[id] != nil }

    public func childIDs(_ id: String) -> [String] { children[id] ?? [] }

    /// All descendants of `id` (excluding `id`), depth-first in order.
    public func descendants(of id: String) -> [String] {
        var out: [String] = []
        func walk(_ p: String) {
            for c in childIDs(p) {
                out.append(c)
                walk(c)
            }
        }
        walk(id)
        return out
    }

    /// Chain of ancestors from the direct parent up to the root.
    public func ancestors(of id: String) -> [String] {
        var out: [String] = []
        var current = items[id]?.parent
        var guardCount = 0
        while let p = current, guardCount < 10_000 {
            out.append(p)
            current = items[p]?.parent
            guardCount += 1
        }
        return out
    }

    public func isDescendant(_ id: String, of ancestor: String) -> Bool {
        ancestors(of: id).contains(ancestor)
    }

    /// Breadth-first list of folders (roots first) — the order the reconciler walks.
    public func foldersBreadthFirst() -> [String] {
        var queue = RootKind.allCases.map(\.canonicalID)
        var out: [String] = []
        var i = 0
        while i < queue.count {
            let f = queue[i]; i += 1
            out.append(f)
            for c in childIDs(f) where items[c]?.kind == .folder { queue.append(c) }
        }
        return out
    }

    // MARK: Mutation helpers

    public mutating func insert(_ id: String, _ item: CanonItem, at index: Int? = nil) {
        items[id] = item
        if item.kind == .folder, children[id] == nil { children[id] = [] }
        var list = children[item.parent] ?? []
        let i = min(max(index ?? list.count, 0), list.count)
        list.insert(id, at: i)
        children[item.parent] = list
    }

    /// Removes `id` and its whole subtree.
    public mutating func removeSubtree(_ id: String) {
        guard let item = items[id] else { return }
        for d in descendants(of: id) {
            items[d] = nil
            children[d] = nil
        }
        children[item.parent]?.removeAll { $0 == id }
        items[id] = nil
        children[id] = nil
    }

    public mutating func move(_ id: String, to parent: String, at index: Int? = nil) {
        guard var item = items[id] else { return }
        children[item.parent]?.removeAll { $0 == id }
        item.parent = parent
        items[id] = item
        var list = children[parent] ?? []
        let i = min(max(index ?? list.count, 0), list.count)
        list.insert(id, at: i)
        children[parent] = list
    }

    /// Structural integrity check. Returns a list of problems (empty == valid).
    public func validate() -> [String] {
        var problems: [String] = []
        var seen = Set<String>()
        for (parent, list) in children {
            if !CanonTree.isRoot(parent) {
                guard let p = items[parent] else { problems.append("children for unknown folder \(parent)"); continue }
                if p.kind != .folder { problems.append("bookmark \(parent) has children") }
            }
            for c in list {
                if !seen.insert(c).inserted { problems.append("\(c) listed twice") }
                guard let item = items[c] else { problems.append("unknown child \(c)"); continue }
                if item.parent != parent { problems.append("\(c) parent mismatch") }
            }
        }
        for (id, item) in items {
            if !seen.contains(id) { problems.append("\(id) not attached") }
            if item.kind == .bookmark, (item.url ?? "").isEmpty { problems.append("\(id) bookmark without URL") }
            if ancestors(of: id).count >= 10_000 { problems.append("\(id) cycle") }
        }
        return problems
    }
}

// MARK: - Stable hashing (no randomness, unlike Swift's Hasher)

struct StableHasher {
    private var state: UInt64 = 0xcbf29ce484222325 // FNV-1a 64

    mutating func add(_ s: String) {
        for b in s.utf8 {
            state ^= UInt64(b)
            state = state &* 0x100000001b3
        }
        state ^= 0xff
        state = state &* 0x100000001b3
    }

    var hexDigest: String { String(format: "%016llx", state) }
}
