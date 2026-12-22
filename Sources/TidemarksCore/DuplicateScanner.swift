import Foundation

public struct DuplicateEntry: Identifiable, Equatable, Sendable {
    public var id: String { tidemarksID }
    public var tidemarksID: String
    public var title: String
    public var url: String
    public var folderPath: String
}

public struct DuplicateGroup: Identifiable, Equatable, Sendable {
    public var id: String { canonicalURL }
    public var canonicalURL: String
    public var entries: [DuplicateEntry]
}

/// Finds bookmarks sharing the same canonical URL across a `CanonTree`
/// so the user can review and optionally remove unwanted duplicates.
public enum DuplicateScanner {
    public static func scan(tree: CanonTree) -> [DuplicateGroup] {
        var grouped: [String: [DuplicateEntry]] = [:]

        func walk(parentID: String, path: String) {
            for childID in tree.childIDs(parentID) {
                guard let item = tree.items[childID] else { continue }
                if item.kind == .folder {
                    let nextPath = path.isEmpty ? item.title : "\(path) / \(item.title)"
                    walk(parentID: childID, path: nextPath)
                } else {
                    let canon = URLCanon.canonical(item.url)
                    guard !canon.isEmpty else { continue }
                    let entry = DuplicateEntry(
                        tidemarksID: childID,
                        title: item.title,
                        url: item.url ?? "",
                        folderPath: path
                    )
                    grouped[canon, default: []].append(entry)
                }
            }
        }

        walk(parentID: RootKind.toolbar.canonicalID, path: "Bookmarks Bar")
        walk(parentID: RootKind.other.canonicalID, path: "Other Bookmarks")

        return grouped
            .filter { $0.value.count > 1 }
            .map { DuplicateGroup(canonicalURL: $0.key, entries: $0.value) }
            .sorted { $0.entries.count == $1.entries.count ? $0.canonicalURL < $1.canonicalURL : $0.entries.count > $1.entries.count }
    }
}
