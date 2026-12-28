import Foundation
import Darwin

/// Framing helper shared by the Unix socket server and the Native Messaging host.
/// Uses the exact same 4-byte little-endian length prefix as Chrome Native Messaging.
enum FramedIO {
    static func writeFrame(fd: Int32, data: Data) -> Bool {
        var len = UInt32(data.count).littleEndian
        let header = withUnsafeBytes(of: &len) { Data($0) }
        return writeAll(fd: fd, data: header) && writeAll(fd: fd, data: data)
    }

    static func readFrame(fd: Int32, maxSize: Int = 32 * 1024 * 1024) -> Data? {
        guard let header = readExact(fd: fd, count: 4) else { return nil }
        let len = header.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
        guard len > 0 && Int(len) <= maxSize else { return nil }
        return readExact(fd: fd, count: Int(len))
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < data.count {
                let n = Darwin.write(fd, base.advanced(by: offset), data.count - offset)
                if n <= 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += n
            }
            return true
        }
    }

    private static func readExact(fd: Int32, count: Int) -> Data? {
        var buffer = Data(count: count)
        let ok = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return false }
            var offset = 0
            while offset < count {
                let n = Darwin.read(fd, base.advanced(by: offset), count - offset)
                if n == 0 { return false }
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += n
            }
            return true
        }
        return ok ? buffer : nil
    }
}

public struct ConnectedClientInfo: Sendable, Equatable {
    public var source: SourceID
    public var profileLabel: String
    public var extensionVersion: String
    public var connectedAt: Date
}

/// Local-only Unix domain socket server (`0600`) that talks to `tidemarks-bridge`
/// instances launched by the Chrome and Brave extensions.
public final class BridgeServer: @unchecked Sendable {
    public let socketURL: URL
    public var onConnectionChange: (@Sendable () -> Void)?
    public var onBookmarksChanged: (@Sendable (SourceID) -> Void)?
    public var onSyncRequested: (@Sendable (SourceID) -> Void)?

    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var clients: [SourceID: ClientSession] = [:]
    private var pending: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var running = false

    private final class ClientSession {
        let fd: Int32
        var info: ConnectedClientInfo
        let writeLock = NSLock()

        init(fd: Int32, info: ConnectedClientInfo) {
            self.fd = fd
            self.info = info
        }

        func send(_ jsonObject: [String: Any]) -> Bool {
            guard let data = try? JSONSerialization.data(withJSONObject: jsonObject) else { return false }
            writeLock.lock()
            defer { writeLock.unlock() }
            return FramedIO.writeFrame(fd: fd, data: data)
        }
    }

    public static func defaultSocketURL() -> URL {
        StateStore.defaultDirectory().appendingPathComponent("bridge.sock")
    }

    public init(socketURL: URL = BridgeServer.defaultSocketURL()) {
        self.socketURL = socketURL
    }

    deinit {
        stop()
    }

    public func start() throws {
        lock.lock()
        if running { lock.unlock(); return }
        lock.unlock()

        try FileManager.default.createDirectory(at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        unlink(socketURL.path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SyncError.sourceUnavailable(.chrome, "Could not create local Unix socket.") }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            throw SyncError.sourceUnavailable(.chrome, "Socket path too long.")
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: pathBytes.count + 1) { dst in
                for (i, b) in pathBytes.enumerated() { dst[i] = b }
                dst[pathBytes.count] = 0
            }
        }

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            throw SyncError.sourceUnavailable(.chrome, "Could not bind local bridge socket (errno \(errno)).")
        }

        // Restrict socket to current user only
        chmod(socketURL.path, 0o600)

        guard listen(fd, 8) == 0 else {
            close(fd)
            throw SyncError.sourceUnavailable(.chrome, "Could not listen on bridge socket.")
        }

        lock.lock()
        self.listenFD = fd
        self.running = true
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.acceptLoop(listenFD: fd)
        }
    }

    public func stop() {
        lock.lock()
        let wasRunning = running
        running = false
        let lfd = listenFD
        listenFD = -1
        let sessions = Array(clients.values)
        clients.removeAll()
        let waiting = pending
        pending.removeAll()
        lock.unlock()

        if lfd >= 0 { close(lfd) }
        for s in sessions { close(s.fd) }
        for (_, cont) in waiting {
            cont.resume(throwing: SyncError.sourceUnavailable(.chrome, "Bridge server stopped."))
        }
        if wasRunning { unlink(socketURL.path) }
    }

    public func clientInfo(for source: SourceID) -> ConnectedClientInfo? {
        lock.lock()
        defer { lock.unlock() }
        return clients[source]?.info
    }

    public func request(source: SourceID, payload: [String: Any], timeoutSeconds: Double = 15) async throws -> [String: Any] {
        let reqID = UUID().uuidString
        var message = payload
        message["id"] = reqID

        guard let session = lock.withLock({ clients[source] }) else {
            throw SyncError.sourceUnavailable(source, "\(source.displayName) extension is not connected.")
        }

        return try await withCheckedThrowingContinuation { cont in
            lock.lock()
            pending[reqID] = cont
            lock.unlock()

            if !session.send(message) {
                lock.lock()
                let c = pending.removeValue(forKey: reqID)
                lock.unlock()
                c?.resume(throwing: SyncError.sourceUnavailable(source, "Failed to send request to \(source.displayName) extension."))
                return
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeoutSeconds) { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let timedOut = self.pending.removeValue(forKey: reqID)
                self.lock.unlock()
                timedOut?.resume(throwing: SyncError.sourceUnavailable(source, "Timed out waiting for \(source.displayName) extension."))
            }
        }
    }

    private func acceptLoop(listenFD: Int32) {
        while true {
            let clientFD = accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            DispatchQueue.global(qos: .utility).async { [weak self] in
                self?.handleClient(fd: clientFD)
            }
        }
    }

    private func handleClient(fd: Int32) {
        defer { close(fd) }
        var registeredSource: SourceID? = nil

        while let frame = FramedIO.readFrame(fd: fd) {
            guard let obj = (try? JSONSerialization.jsonObject(with: frame)) as? [String: Any] else { continue }
            let type = obj["type"] as? String ?? ""

            if type == "hello" {
                let browserName = (obj["browser"] as? String ?? "chrome").lowercased()
                let source: SourceID = SourceID(rawValue: browserName) ?? .chrome
                let profile = (obj["profile"] as? String) ?? "Active Profile"
                let version = (obj["extensionVersion"] as? String) ?? "1.0.0"
                let session = ClientSession(
                    fd: fd,
                    info: ConnectedClientInfo(source: source, profileLabel: profile, extensionVersion: version, connectedAt: Date())
                )
                lock.lock()
                let old = clients[source]
                clients[source] = session
                lock.unlock()
                if let old, old.fd != fd { close(old.fd) }
                registeredSource = source
                _ = session.send(["type": "helloAck", "ok": true])
                onConnectionChange?()
                continue
            }

            if type == "ping" {
                lock.lock()
                let session = registeredSource.flatMap { clients[$0] }
                lock.unlock()
                _ = session?.send(["type": "pong"])
                continue
            }

            if type == "bookmarksChanged", let src = registeredSource {
                onBookmarksChanged?(src)
                continue
            }

            if type == "requestSync", let src = registeredSource {
                onSyncRequested?(src)
                continue
            }

            if let reqID = obj["id"] as? String {
                lock.lock()
                let cont = pending.removeValue(forKey: reqID)
                lock.unlock()
                if let cont {
                    if (obj["ok"] as? Bool) == true {
                        cont.resume(returning: obj)
                    } else {
                        let msg = (obj["error"] as? String) ?? "Extension returned an error."
                        cont.resume(throwing: SyncError.writeFailed(registeredSource ?? .chrome, msg))
                    }
                }
            }
        }

        if let src = registeredSource {
            lock.lock()
            if clients[src]?.fd == fd { clients.removeValue(forKey: src) }
            lock.unlock()
            onConnectionChange?()
        }
    }
}

/// `BookmarkSource` backed by the official `chrome.bookmarks` API via the Tidemarks extension.
public final class ChromiumBridgeSource: BookmarkSource {
    public let id: SourceID
    private let bridge: BridgeServer
    private let appPath: String

    public init(id: SourceID, bridge: BridgeServer) {
        self.id = id
        self.bridge = bridge
        switch id {
        case .brave: self.appPath = "/Applications/Brave Browser.app"
        case .firefox: self.appPath = "/Applications/Firefox.app"
        case .edge: self.appPath = "/Applications/Microsoft Edge.app"
        case .vivaldi: self.appPath = "/Applications/Vivaldi.app"
        case .arc: self.appPath = "/Applications/Arc.app"
        case .opera: self.appPath = "/Applications/Opera.app"
        case .operaGX: self.appPath = "/Applications/Opera GX.app"
        default: self.appPath = "/Applications/Google Chrome.app"
        }
    }

    public func isBrowserInstalled() -> Bool {
        FileManager.default.fileExists(atPath: appPath)
    }

    public func checkAvailability() async -> BrowserAvailability {
        guard isBrowserInstalled() else { return .notInstalled }
        guard let info = bridge.clientInfo(for: id) else {
            return .extensionNotConnected("Open \(id.displayName) with the Tidemarks extension installed.")
        }
        do {
            let tree = try await readTree(timeoutSeconds: 3)
            return .ready(bookmarkCount: tree.bookmarkCount, detail: info.profileLabel)
        } catch {
            return .extensionNotConnected("Waiting for \(id.displayName) extension to respond.")
        }
    }

    public func readTree() async throws -> SourceTree {
        try await readTree(timeoutSeconds: 15)
    }

    public func readTree(timeoutSeconds: Double) async throws -> SourceTree {
        let resp = try await bridge.request(source: id, payload: ["type": "getTree"], timeoutSeconds: timeoutSeconds)
        guard let treeDict = resp["tree"] as? [String: Any],
              let toolbarDict = treeDict["toolbar"] as? [String: Any],
              let otherDict = treeDict["other"] as? [String: Any] else {
            throw SyncError.sourceUnavailable(id, "Malformed bookmark tree returned by extension.")
        }
        return SourceTree(toolbar: parseNode(toolbarDict), other: parseNode(otherDict))
    }

    public func createBackup(in backupDirectory: URL, syncID: String) async throws -> BackupRecord {
        let tree = try await readTree()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(tree)
        let dir = backupDirectory.appendingPathComponent(id.rawValue, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = dir.appendingPathComponent("Bookmarks-\(stamp)-\(syncID.prefix(8)).json")
        try data.write(to: dest, options: .atomic)
        return BackupRecord(source: id, filePath: dest.path, bookmarkCount: tree.bookmarkCount, syncID: syncID)
    }

    public func apply(ops: [TreeOp]) async throws -> [String: String] {
        guard !ops.isEmpty else { return [:] }
        let resp = try await bridge.request(source: id, payload: [
            "type": "applyOps",
            "ops": ops.map(\.jsonObject),
        ], timeoutSeconds: 30)
        return (resp["created"] as? [String: String]) ?? [:]
    }

    public func restoreBackup(from fileURL: URL) async throws {
        let data = try Data(contentsOf: fileURL)
        let backupTree = try JSONDecoder().decode(SourceTree.self, from: data)
        let currentTree = try await readTree()

        // Project both using native IDs directly as identity to compute minimal restore ops
        var idMap = IdentityMap()
        func register(_ n: SourceNode) {
            idMap.link(tid: n.nativeID, native: n.nativeID)
            n.children.forEach(register)
        }
        currentTree.toolbar.children.forEach(register)
        currentTree.other.children.forEach(register)
        backupTree.toolbar.children.forEach(register)
        backupTree.other.children.forEach(register)

        let curMapped = try MappedSource.project(currentTree, map: idMap, sourceID: id)
        let targetMapped = try MappedSource.project(backupTree, map: idMap, sourceID: id)
        let rec = Reconciler.reconcile(
            current: curMapped.tree,
            nativeOf: curMapped.nativeOf,
            rootNative: curMapped.rootNative,
            target: targetMapped.tree
        )
        _ = try await apply(ops: rec.ops)
    }

    private func parseNode(_ dict: [String: Any]) -> SourceNode {
        let nativeID = (dict["nativeID"] as? String) ?? ""
        let kindStr = (dict["kind"] as? String) ?? "bookmark"
        let kind: NodeKind = (kindStr == "folder") ? .folder : .bookmark
        let title = (dict["title"] as? String) ?? ""
        let url = dict["url"] as? String
        let rawChildren = (dict["children"] as? [[String: Any]]) ?? []
        return SourceNode(
            nativeID: nativeID,
            kind: kind,
            title: title,
            url: url,
            children: rawChildren.map(parseNode)
        )
    }
}
