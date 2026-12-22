import Foundation
import Darwin

/// `tidemarks-bridge`: Chrome/Brave Native Messaging host.
///
/// Chrome/Brave launches this binary when the Tidemarks extension calls
/// `chrome.runtime.connectNative("app.tidemarks.bridge")`. It connects to the
/// running Tidemarks app's local Unix socket and relays 4-byte-length-prefixed
/// JSON messages in both directions.
func defaultSocketPath() -> String {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    return appSupport.appendingPathComponent("Tidemarks/bridge.sock").path
}

func readExact(fd: Int32, count: Int) -> Data? {
    var buf = Data(count: count)
    let ok = buf.withUnsafeMutableBytes { raw -> Bool in
        guard let base = raw.baseAddress else { return false }
        var off = 0
        while off < count {
            let n = Darwin.read(fd, base.advanced(by: off), count - off)
            if n == 0 { return false }
            if n < 0 {
                if errno == EINTR { continue }
                return false
            }
            off += n
        }
        return true
    }
    return ok ? buf : nil
}

func writeAll(fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return true }
        var off = 0
        while off < data.count {
            let n = Darwin.write(fd, base.advanced(by: off), data.count - off)
            if n <= 0 {
                if errno == EINTR { continue }
                return false
            }
            off += n
        }
        return true
    }
}

func readFrame(fd: Int32) -> Data? {
    guard let hdr = readExact(fd: fd, count: 4) else { return nil }
    let len = hdr.withUnsafeBytes { $0.load(as: UInt32.self).littleEndian }
    guard len > 0 && len <= 32 * 1024 * 1024 else { return nil }
    return readExact(fd: fd, count: Int(len))
}

func writeFrame(fd: Int32, data: Data) -> Bool {
    var len = UInt32(data.count).littleEndian
    let hdr = withUnsafeBytes(of: &len) { Data($0) }
    return writeAll(fd: fd, data: hdr) && writeAll(fd: fd, data: data)
}

func connectSocket(path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
        close(fd)
        return -1
    }
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: UInt8.self, capacity: bytes.count + 1) { dst in
            for (i, b) in bytes.enumerated() { dst[i] = b }
            dst[bytes.count] = 0
        }
    }

    let rc = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
    if rc != 0 {
        close(fd)
        return -1
    }
    return fd
}

// Ignore SIGPIPE so closed sockets exit gracefully
signal(SIGPIPE, SIG_IGN)

let sockPath = ProcessInfo.processInfo.environment["TIDEMARKS_SOCKET"] ?? defaultSocketPath()
let sockFD = connectSocket(path: sockPath)
if sockFD < 0 {
    // App is not running yet; exit cleanly so extension can retry later.
    exit(1)
}

let group = DispatchGroup()

// Socket -> stdout (app to browser extension)
group.enter()
DispatchQueue.global(qos: .userInitiated).async {
    defer { group.leave() }
    while let frame = readFrame(fd: sockFD) {
        if !writeFrame(fd: STDOUT_FILENO, data: frame) { break }
    }
    Darwin.shutdown(sockFD, SHUT_RDWR)
    exit(0)
}

// stdin -> Socket (browser extension to app)
while let frame = readFrame(fd: STDIN_FILENO) {
    if !writeFrame(fd: sockFD, data: frame) { break }
}

close(sockFD)
exit(0)
