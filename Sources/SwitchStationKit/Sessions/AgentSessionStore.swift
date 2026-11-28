import Foundation

/// Durable storage of the registry: one JSON file (0600) next to `projects.json`.
/// Holds ids, provider ids, project UUIDs, timestamps and Mission ids only: no paths, no chat.
///
/// One process owns the registry (Control Core) and keeps it in memory, with its transient state;
/// it holds a `Writer` lease (`flock` on the lock file for its lifetime, released by the kernel on
/// crash). Other processes only `read`. Every save: temp file (O_EXCL, 0600) + F_FULLFSYNC → current
/// main renamed to `.bak` → temp renamed to main → directory fsync.
public enum AgentSessionStore {
    public static let version = 1

    public enum StoreError: Error, Equatable {
        case unsupportedVersion(Int)
        case ownedByAnotherProcess
        case io(String)
    }

    public enum LoadOutcome: Equatable, Sendable { case fresh, loaded, recoveredFromBackup, corrupt }

    struct File: Codable {
        var version: Int
        var sessions: [AgentSessionRecord]
        var resumeIntents: [String: ResumeIntent]
    }

    /// `~/Library/Application Support/SwitchStation/agent-sessions.json` (beside `projects.json`; dev builds:
    /// `SwitchStationDev`, ADR-075).
    public static func defaultURL() -> URL {
        SwitchStationPaths.supportDirectory.appendingPathComponent("agent-sessions.json")
    }

    static func backupURL(_ url: URL) -> URL { url.appendingPathExtension("bak") }
    static func lockURL(_ url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("lock") }

    // MARK: read-only (any process)

    /// Never mutates files. Main unreadable → `.bak`; neither → empty with `.corrupt`.
    public static func read(_ url: URL) throws -> (AgentSessionRegistry, LoadOutcome) {
        let fm = FileManager.default
        let mainExists = fm.fileExists(atPath: url.path)
        if mainExists, let reg = try decodeIfValid(url) { return (reg, .loaded) }
        if let reg = try decodeIfValid(backupURL(url)) { return (reg, .recoveredFromBackup) }
        if mainExists || fm.fileExists(atPath: backupURL(url).path) { return (AgentSessionRegistry(), .corrupt) }
        return (AgentSessionRegistry(), .fresh)
    }

    /// nil when missing or unreadable; throws only for a newer schema (never overwrite it).
    static func decodeIfValid(_ u: URL) throws -> AgentSessionRegistry? {
        guard let data = try? Data(contentsOf: u) else { return nil }
        if let probe = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let v = probe["version"] as? Int, v > version {
            throw StoreError.unsupportedVersion(v)
        }
        guard let file = try? decoder.decode(File.self, from: data), file.version == version else { return nil }
        var intents: [UUID: ResumeIntent] = [:]
        for (k, v) in file.resumeIntents { if let id = UUID(uuidString: k) { intents[id] = v } }
        return AgentSessionRegistry(records: file.sessions, resumeIntents: intents)
    }

    // MARK: writer (the owner process)

    public final class Writer: @unchecked Sendable {
        public let url: URL
        private var fd: Int32

        /// Takes the single-writer lease without waiting; another live owner → `.ownedByAnotherProcess`.
        public static func acquire(_ url: URL) throws -> Writer {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(AgentSessionStore.lockURL(url).path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw StoreError.io("lock open \(errno)") }
            var rc: Int32
            repeat { rc = flock(fd, LOCK_EX | LOCK_NB) } while rc != 0 && errno == EINTR
            guard rc == 0 else {
                let e = errno
                close(fd)
                throw e == EWOULDBLOCK ? StoreError.ownedByAnotherProcess : StoreError.io("flock \(e)")
            }
            return Writer(url: url, fd: fd)
        }

        private init(url: URL, fd: Int32) { self.url = url; self.fd = fd }
        deinit { release() }

        public func release() {
            guard fd >= 0 else { return }
            flock(fd, LOCK_UN); close(fd); fd = -1
        }

        /// Owner start-up: like `read`, but moves unreadable files aside so evidence is kept.
        public func load() throws -> (AgentSessionRegistry, LoadOutcome) {
            let (reg, outcome) = try AgentSessionStore.read(url)
            if outcome == .recoveredFromBackup || outcome == .corrupt {
                if FileManager.default.fileExists(atPath: url.path) { quarantine(url) }
                if outcome == .corrupt, FileManager.default.fileExists(atPath: backupURL.path) { quarantine(backupURL) }
            }
            return (reg, outcome)
        }

        public func save(_ registry: AgentSessionRegistry) throws {
            guard fd >= 0 else { throw StoreError.io("lease released") }
            let fm = FileManager.default
            // Never replace a newer schema; a valid current file becomes the backup.
            var mainIsValid = false
            if fm.fileExists(atPath: url.path) {
                mainIsValid = try AgentSessionStore.decodeIfValid(url) != nil
                if !mainIsValid { quarantine(url) }
            }
            let file = File(version: AgentSessionStore.version,
                            sessions: registry.records.values.sorted { ($0.createdAt, $0.id.description) < ($1.createdAt, $1.id.description) },
                            resumeIntents: Dictionary(uniqueKeysWithValues: registry.resumeIntents.map { ($0.key.uuidString, $0.value) }))
            let data = try AgentSessionStore.encoder.encode(file)
            let tmp = url.appendingPathExtension("tmp")
            unlink(tmp.path)
            let tfd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
            guard tfd >= 0 else { throw StoreError.io("tmp open \(errno)") }
            let ok = data.withUnsafeBytes { buf -> Bool in
                var off = 0
                while off < buf.count {
                    let n = write(tfd, buf.baseAddress! + off, buf.count - off)
                    if n < 0 { if errno == EINTR { continue }; return false }
                    off += n
                }
                return fcntl(tfd, F_FULLFSYNC) == 0 || fsync(tfd) == 0
            }
            close(tfd)
            guard ok else { unlink(tmp.path); throw StoreError.io("tmp write") }
            if mainIsValid { guard rename(url.path, backupURL.path) == 0 else { throw StoreError.io("bak rename \(errno)") } }
            guard rename(tmp.path, url.path) == 0 else { throw StoreError.io("rename \(errno)") }
            let dfd = open(url.deletingLastPathComponent().path, O_RDONLY)
            if dfd >= 0 { _ = fsync(dfd); close(dfd) }
        }

        var backupURL: URL { AgentSessionStore.backupURL(url) }

        private func quarantine(_ u: URL) {
            let stamp = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(8))"
            _ = rename(u.path, u.appendingPathExtension("corrupt-\(stamp)").path)
        }
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }
}
