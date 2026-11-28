import Foundation
import SwitchStationKit

public enum SocketError: Error, Equatable, Sendable {
    case pathTooLong
    case socketFailed(Int32)
    case connectFailed(Int32)
    case writeFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)
    case alreadyRunning
}

enum SocketAddress {
    static func make(_ path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw SocketError.pathTooLong }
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

/// Fire-and-forget sender used by the hook bridge. Fails fast when the app is not running.
public enum UnixSocketClient {
    public static func send(_ data: Data, to path: String, timeoutMs: Int = 300) -> Result<Void, SocketError> {
        let addrResult = Result { try SocketAddress.make(path) }
        guard case .success(var addr) = addrResult else { return .failure(.pathTooLong) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failure(.socketFailed(errno)) }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeoutMs / 1000, tv_usec: Int32((timeoutMs % 1000) * 1000))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard SocketAddress.connect(fd, &addr) == 0 else { return .failure(.connectFailed(errno)) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        return written == data.count ? .success(()) : .failure(.writeFailed(errno))
    }

    public static func isListening(at path: String) -> Bool {
        guard var addr = try? SocketAddress.make(path) else { return false }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return SocketAddress.connect(fd, &addr) == 0
    }
}

/// Listener owned by the app process (EVT-02). One newline-terminated packet per connection;
/// anything over `maxPacketBytes` is rejected. Socket file is user-only (0600) in a 0700 directory.
public final class UnixSocketServer: @unchecked Sendable {
    public typealias PacketHandler = @Sendable (Data) -> Void
    public typealias RejectHandler = @Sendable (String) -> Void

    public let path: String
    private let maxPacketBytes: Int
    private let onPacket: PacketHandler
    private let onReject: RejectHandler
    private let acceptQueue = DispatchQueue(label: "switchstation.socket.accept")
    private let readQueue = DispatchQueue(label: "switchstation.socket.read", attributes: .concurrent)
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?
    /// ADR-075 §4: held while listening; only the holder removes a stale socket file and binds.
    private var owner: SocketOwnerLock?

    public init(path: String, maxPacketBytes: Int = PacketCodec.maxPacketBytes,
                onPacket: @escaping PacketHandler, onReject: @escaping RejectHandler = { _ in }) {
        self.path = path
        self.maxPacketBytes = maxPacketBytes
        self.onPacket = onPacket
        self.onReject = onReject
    }

    public func start() throws {
        var addr = try SocketAddress.make(path)
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        chmod(dir, 0o700)  // also when the directory already existed
        // One owner (ADR-075 §4): the lock closes the gap between "nobody listens" and unlink + bind, where two
        // instances starting together could both pass. A live listener without the lock (an older build) still
        // means another instance owns the socket: do not steal it.
        guard let owner = SocketOwnerLock.acquire(socketPath: path) else { throw SocketError.alreadyRunning }
        if UnixSocketClient.isListening(at: path) { owner.release(); throw SocketError.alreadyRunning }
        unlink(path)  // stale socket from an unclean shutdown (nobody listens, we hold the lock)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { owner.release(); throw SocketError.socketFailed(errno) }
        // No umask change: it is process-wide and would race with files created on other threads.
        // The directory is 0700, so nobody else can reach the socket before the chmod below.
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { let e = errno; close(fd); owner.release(); throw SocketError.bindFailed(e) }
        chmod(path, 0o600)
        guard listen(fd, 32) == 0 else { let e = errno; close(fd); owner.release(); throw SocketError.listenFailed(e) }
        listenFD = fd
        self.owner = owner

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        src.setEventHandler { [weak self] in self?.acceptPending() }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    /// Removes the socket only when this server owns it (never another instance's live socket).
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
        readQueue.async { [maxPacketBytes, onPacket, onReject] in
            defer { close(client) }
            var tv = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            var buffer = Data()
            var chunk = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = read(client, &chunk, chunk.count)
                if n <= 0 { break }
                buffer.append(contentsOf: chunk[0..<n])
                if buffer.count > maxPacketBytes { onReject("oversized packet"); return }
                if chunk[0..<n].contains(0x0A) { break }
            }
            guard !buffer.isEmpty else { return }
            if let nl = buffer.firstIndex(of: 0x0A) { buffer = buffer[buffer.startIndex..<nl] }
            onPacket(buffer)
        }
    }
}
