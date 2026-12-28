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

// Ignore SIGPIPE so closed sockets don't terminate the bridge
signal(SIGPIPE, SIG_IGN)

final class BridgeRelayState: @unchecked Sendable {
    private let lock = NSLock()
    private let sockWriteLock = NSLock()
    private let stdoutLock = NSLock()
    private var sockFD: Int32 = -1
    private var cachedHello: Data?

    func setHello(_ data: Data) {
        lock.lock()
        cachedHello = data
        lock.unlock()
    }

    func getHello() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return cachedHello
    }

    func setSocket(_ fd: Int32) {
        lock.lock()
        sockFD = fd
        lock.unlock()
    }

    func clearSocket(_ expectedFD: Int32) {
        lock.lock()
        if sockFD == expectedFD { sockFD = -1 }
        lock.unlock()
    }

    @discardableResult
    func writeToApp(_ frame: Data, on explicitFD: Int32? = nil) -> Bool {
        let fd: Int32
        if let explicitFD {
            fd = explicitFD
        } else {
            lock.lock()
            fd = sockFD
            lock.unlock()
        }
        guard fd >= 0 else { return false }
        sockWriteLock.lock()
        let ok = writeFrame(fd: fd, data: frame)
        sockWriteLock.unlock()
        if !ok {
            Darwin.shutdown(fd, SHUT_RDWR)
        }
        return ok
    }

    func writeToBrowser(_ frame: Data) -> Bool {
        stdoutLock.lock()
        defer { stdoutLock.unlock() }
        return writeFrame(fd: STDOUT_FILENO, data: frame)
    }

    func shutdownCurrentSocket() {
        lock.lock()
        let fd = sockFD
        sockFD = -1
        lock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }
}

func isHelloFrame(_ data: Data) -> Bool {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
    return (obj["type"] as? String) == "hello"
}

let sockPath = ProcessInfo.processInfo.environment["TIDEMARKS_SOCKET"] ?? defaultSocketPath()
let state = BridgeRelayState()

// Background socket supervisor: automatically connects and reconnects to the
// Tidemarks app whenever it launches or restarts, without dropping the browser's
// Native Messaging port. Exits cleanly when stdin closes (browser quits).
DispatchQueue.global(qos: .userInitiated).async {
    while true {
        let fd = connectSocket(path: sockPath)
        if fd < 0 {
            usleep(1_500_000) // Retry every 1.5s while Tidemarks app is closed
            continue
        }
        state.setSocket(fd)
        // Re-send cached hello so Tidemarks registers this browser immediately on reconnect
        if let hello = state.getHello() {
            if !state.writeToApp(hello, on: fd) {
                state.clearSocket(fd)
                close(fd)
                usleep(1_500_000)
                continue
            }
        }
        while let frame = readFrame(fd: fd) {
            if !state.writeToBrowser(frame) {
                state.clearSocket(fd)
                close(fd)
                exit(0)
            }
        }
        state.clearSocket(fd)
        close(fd)
        usleep(1_500_000)
    }
}

// Main thread: stdin -> Socket (browser extension to app).
// When the browser quits or disconnects the port, stdin hits EOF and we exit cleanly.
while let frame = readFrame(fd: STDIN_FILENO) {
    if isHelloFrame(frame) {
        state.setHello(frame)
    }
    state.writeToApp(frame)
}

state.shutdownCurrentSocket()
exit(0)
