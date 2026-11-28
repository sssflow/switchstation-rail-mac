import Foundation

/// Where each side listens. Both live in a 0700 directory; sockets are 0600 (same rules as the hook socket).
/// Per channel (ADR-075): a dev Rail and a dev Workspace find each other, never the installed (stable) pair.
public enum IPCPaths {
    public static var directory: String { directory(for: SwitchStationPaths.channel) }
    public static var core: String { core(for: SwitchStationPaths.channel) }
    public static var terminal: String { terminal(for: SwitchStationPaths.channel) }

    public static func directory(for channel: SwitchStationChannel) -> String {
        SwitchStationPaths.supportDirectory(for: channel).appendingPathComponent("ipc", isDirectory: true).path
    }
    public static func core(for channel: SwitchStationChannel) -> String { directory(for: channel) + "/core.sock" }
    public static func terminal(for channel: SwitchStationChannel) -> String { directory(for: channel) + "/terminal.sock" }
}

/// One owner per socket (ADR-075 §4): an exclusive `flock` on `<socket>.lock`, held while listening and released
/// by the kernel when the process ends. Only the holder may remove a stale socket file and bind, so two instances
/// starting together can no longer both see "nobody listens", and the second unlink the first one's live socket.
/// The lock file itself is never removed (removing it would reopen the race).
public final class SocketOwnerLock: @unchecked Sendable {
    public let path: String
    private var fd: Int32

    private init(path: String, fd: Int32) {
        self.path = path
        self.fd = fd
    }

    /// `<socketPath>.lock`.
    public static func lockPath(forSocket socketPath: String) -> String { socketPath + ".lock" }

    /// Nil when another process holds it (or the file cannot be opened). Never blocks.
    public static func acquire(socketPath: String) -> SocketOwnerLock? {
        let path = lockPath(forSocket: socketPath)
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        return SocketOwnerLock(path: path, fd: fd)
    }

    public func release() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
        close(fd)
        fd = -1
    }

    deinit { release() }
}

public enum IPCSocketError: Error, Equatable, Sendable {
    case pathTooLong
    case socketFailed(Int32)
    case connectFailed(Int32)
    case writeFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case alreadyRunning
}

enum IPCAddress {
    static func make(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw IPCSocketError.pathTooLong }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return addr
    }

    static func connect(_ fd: Int32, _ addr: inout sockaddr_un) -> Int32 {
        withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// Fire-and-forget sender. Fails fast when the peer is not running, so a dead Terminal never blocks Core.
public enum IPCSender {
    public static func send<M: Codable & Sendable>(_ message: M, to path: String,
                                                   timeoutMs: Int = 300) -> Result<Void, IPCSocketError> {
        guard let data = try? IPCCodec.encode(message) else { return .failure(.writeFailed(EMSGSIZE)) }
        guard var addr = try? IPCAddress.make(path) else { return .failure(.pathTooLong) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.socketFailed(errno)) }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard IPCAddress.connect(fd, &addr) == 0 else { return .failure(.connectFailed(errno)) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        return written == data.count ? .success(()) : .failure(.writeFailed(errno))
    }

    public static func isListening(at path: String) -> Bool {
        guard var addr = try? IPCAddress.make(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return IPCAddress.connect(fd, &addr) == 0
    }
}

/// Listener for one side. Decodes each connection's single message as `Message`; bad input is dropped
/// through `onReject` (never crashes the listener).
public final class IPCListener<Message: Codable & Sendable>: @unchecked Sendable {
    public let path: String
    private let onMessage: @Sendable (Message) -> Void
    private let onReject: @Sendable (String) -> Void
    private let acceptQueue = DispatchQueue(label: "switchstation.ipc.accept")
    private let readQueue = DispatchQueue(label: "switchstation.ipc.read", attributes: .concurrent)
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    private var owner: SocketOwnerLock?

    public init(path: String, onMessage: @escaping @Sendable (Message) -> Void,
                onReject: @escaping @Sendable (String) -> Void = { _ in }) {
        self.path = path
        self.onMessage = onMessage
        self.onReject = onReject
    }

    public func start() throws {
        var addr = try IPCAddress.make(path)
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        chmod(dir, 0o700)
        // ADR-075: the lock decides the owner; the probe still catches an older build that holds no lock.
        guard let owner = SocketOwnerLock.acquire(socketPath: path) else { throw IPCSocketError.alreadyRunning }
        if IPCSender.isListening(at: path) { owner.release(); throw IPCSocketError.alreadyRunning }
        unlink(path)  // only a dead socket gets here: nobody listens and we hold the lock

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { owner.release(); throw IPCSocketError.socketFailed(errno) }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { let e = errno; close(fd); owner.release(); throw IPCSocketError.bindFailed(e) }
        chmod(path, 0o600)
        guard listen(fd, 32) == 0 else { let e = errno; close(fd); owner.release(); throw IPCSocketError.listenFailed(e) }
        listenFD = fd
        self.owner = owner

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptPending() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    /// Removes the socket only when this listener owns it: a listener that never started (another instance owns
    /// the path) leaves the live socket alone.
    public func stop() {
        guard let owner else { return }
        source?.cancel()
        source = nil
        listenFD = -1
        unlink(path)
        owner.release()
        self.owner = nil
    }

    private func acceptPending() {
        let client = accept(listenFD, nil, nil)
        guard client >= 0 else { return }
        readQueue.async { [onMessage, onReject] in
            defer { close(client) }
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(client, &chunk, chunk.count)
                if n <= 0 { break }
                buffer.append(contentsOf: chunk[0..<n])
                if buffer.count > IPCProtocol.maxMessageBytes { onReject("oversized"); return }
                if chunk[0..<n].contains(0x0A) { break }
            }
            guard !buffer.isEmpty else { return }
            if let nl = buffer.firstIndex(of: 0x0A) { buffer = buffer[buffer.startIndex..<nl] }
            do { onMessage(try IPCCodec.decode(Message.self, from: buffer)) } catch { onReject("\(error)") }
        }
    }
}
