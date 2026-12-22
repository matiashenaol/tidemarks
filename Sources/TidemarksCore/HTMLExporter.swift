import Foundation

/// Exports a `CanonTree` or `SourceTree` to standard Netscape Bookmark HTML format,
/// importable by Safari, Chrome, Brave, Firefox, Edge, and Arc.
public enum HTMLExporter {
    public static func export(tree: CanonTree) -> String {
        var lines: [String] = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- Exported by Tidemarks (100% local backup) -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Tidemarks Bookmarks</TITLE>",
            "<H1>Tidemarks Bookmarks</H1>",
            "<DL><p>",
        ]

        func emitFolder(id: String, title: String, indent: String, isToolbar: Bool) {
            let attr = isToolbar ? " PERSONAL_TOOLBAR_FOLDER=\"true\"" : ""
            lines.append("\(indent)<DT><H3\(attr)>\(escape(title))</H3>")
            lines.append("\(indent)<DL><p>")
            for childID in tree.childIDs(id) {
                guard let item = tree.items[childID] else { continue }
                if item.kind == .folder {
                    emitFolder(id: childID, title: item.title, indent: indent + "    ", isToolbar: false)
                } else {
                    let href = escape(item.url ?? "")
                    lines.append("\(indent)    <DT><A HREF=\"\(href)\">\(escape(item.title))</A>")
                }
            }
            lines.append("\(indent)</DL><p>")
        }

        emitFolder(id: RootKind.toolbar.canonicalID, title: "Bookmarks Bar", indent: "    ", isToolbar: true)
        emitFolder(id: RootKind.other.canonicalID, title: "Other Bookmarks", indent: "    ", isToolbar: false)
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func export(sourceTree: SourceTree) -> String {
        var lines: [String] = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- Exported by Tidemarks (100% local backup) -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Tidemarks Bookmarks</TITLE>",
            "<H1>Tidemarks Bookmarks</H1>",
            "<DL><p>",
        ]

        func emitNode(_ node: SourceNode, indent: String, isToolbar: Bool) {
            if node.kind == .folder {
                let attr = isToolbar ? " PERSONAL_TOOLBAR_FOLDER=\"true\"" : ""
                lines.append("\(indent)<DT><H3\(attr)>\(escape(node.title))</H3>")
                lines.append("\(indent)<DL><p>")
                for child in node.children {
                    emitNode(child, indent: indent + "    ", isToolbar: false)
                }
                lines.append("\(indent)</DL><p>")
            } else {
                lines.append("\(indent)<DT><A HREF=\"\(escape(node.url ?? ""))\">\(escape(node.title))</A>")
            }
        }

        emitNode(sourceTree.toolbar, indent: "    ", isToolbar: true)
        emitNode(sourceTree.other, indent: "    ", isToolbar: false)
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
