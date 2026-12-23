import Foundation
import AppKit

// MARK: - Global Quick Search

public struct BookmarkSearchResult: Identifiable, Equatable, Sendable {
    public var id: String { tidemarksID }
    public var tidemarksID: String
    public var title: String
    public var url: String
    public var folderPath: String
}

public enum BookmarkSearcher {
    public static func allBookmarks(in tree: CanonTree) -> [BookmarkSearchResult] {
        var results: [BookmarkSearchResult] = []
        func walk(parentID: String, path: String) {
            for childID in tree.childIDs(parentID) {
                guard let item = tree.items[childID] else { continue }
                if item.kind == .folder {
                    let next = path.isEmpty ? item.title : "\(path) / \(item.title)"
                    walk(parentID: childID, path: next)
                } else if let url = item.url, !url.isEmpty {
                    results.append(BookmarkSearchResult(
                        tidemarksID: childID,
                        title: item.title,
                        url: url,
                        folderPath: path
                    ))
                }
            }
        }
        walk(parentID: RootKind.toolbar.canonicalID, path: "Bookmarks Bar")
        walk(parentID: RootKind.other.canonicalID, path: "Other Bookmarks")
        return results
    }

    public static func search(query: String, in tree: CanonTree, limit: Int = 60) -> [BookmarkSearchResult] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = allBookmarks(in: tree)
        guard !q.isEmpty else { return Array(all.prefix(limit)) }
        let terms = q.split(separator: " ").map(String.init)
        return Array(all.filter { item in
            let hay = "\(item.title) \(item.url) \(item.folderPath)".lowercased()
            return terms.allSatisfy { hay.contains($0) }
        }.prefix(limit))
    }
}

// MARK: - Tab Handoff & Tab Groups

public struct BrowserTab: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var url: String
    public var source: SourceID

    public init(id: String = UUID().uuidString, title: String, url: String, source: SourceID) {
        self.id = id
        self.title = title
        self.url = url
        self.source = source
    }
}

public struct SavedTabGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date
    public var tabs: [BrowserTab]

    public init(id: String = UUID().uuidString, name: String, createdAt: Date = Date(), tabs: [BrowserTab]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.tabs = tabs
    }
}

public enum BrowserLauncher {
    /// Opens one or more URLs directly in the chosen browser app on macOS.
    public static func open(urls: [URL], in source: SourceID) {
        guard !urls.isEmpty else { return }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: source.bundleIdentifier) else {
            for u in urls { NSWorkspace.shared.open(u) }
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config)
    }

    /// Reads open tabs from Safari via AppleScript (only when Safari is running).
    public static func readSafariOpenTabs() -> [BrowserTab] {
        guard SafariStore.isSafariRunning() else { return [] }
        let script = """
        tell application "Safari"
            set outList to ""
            repeat with w in windows
                repeat with t in tabs of w
                    try
                        set u to URL of t
                        set n to name of t
                        if u is not missing value then
                            set outList to outList & n & tab & u & linefeed
                        end if
                    end try
                end repeat
            end repeat
            return outList
        end tell
        """
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", script]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return []
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        guard let str = String(data: data, encoding: .utf8) else { return [] }
        var tabs: [BrowserTab] = []
        for line in str.split(separator: "\n") {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let url = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard url.hasPrefix("http://") || url.hasPrefix("https://") else { continue }
            tabs.append(BrowserTab(title: String(parts[0]), url: url, source: .safari))
        }
        return tabs
    }
}

// MARK: - Chromium Extension Inventory & Sync Comparison

public struct ChromiumExtensionInfo: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var version: String
    public var enabled: Bool
    public var installType: String
    public var source: SourceID

    public var chromeWebStoreURL: URL? {
        URL(string: "https://chromewebstore.google.com/detail/\(id)")
    }
}

public extension BridgeServer {
    func getTabs(source: SourceID) async throws -> [BrowserTab] {
        let resp = try await request(source: source, payload: ["type": "getTabs"], timeoutSeconds: 5)
        let raw = (resp["tabs"] as? [[String: Any]]) ?? []
        return raw.compactMap { item in
            guard let url = item["url"] as? String,
                  url.hasPrefix("http://") || url.hasPrefix("https://") else { return nil }
            let title = (item["title"] as? String) ?? url
            return BrowserTab(title: title, url: url, source: source)
        }
    }

    func openTabs(source: SourceID, urls: [String]) async throws {
        _ = try await request(source: source, payload: ["type": "openTabs", "urls": urls], timeoutSeconds: 10)
    }

    func getExtensions(source: SourceID) async throws -> [ChromiumExtensionInfo] {
        let resp = try await request(source: source, payload: ["type": "getExtensions"], timeoutSeconds: 5)
        let raw = (resp["extensions"] as? [[String: Any]]) ?? []
        return raw.compactMap { item in
            guard let id = item["id"] as? String,
                  let name = item["name"] as? String else { return nil }
            return ChromiumExtensionInfo(
                id: id,
                name: name,
                version: (item["version"] as? String) ?? "",
                enabled: (item["enabled"] as? Bool) ?? true,
                installType: (item["installType"] as? String) ?? "normal",
                source: source
            )
        }
    }
}
