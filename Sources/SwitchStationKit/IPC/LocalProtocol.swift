import Foundation

/// Local Protocol v2 between the Rail and Workspace (ADR-073, `technical.md` TT21.3, Batch 122). The envelope `v`
/// stays 1 so older apps keep decoding everything they understand; v2 adds a handshake both apps send once they see
/// the other. A peer that never sends one is protocol 1 (every Rail / Workspace before Batch 122).
public enum LocalProtocol {
    /// Newest version this build speaks.
    public static let current = 2
    /// Oldest version this build still serves (1 = no handshake).
    public static let minimum = 1

    /// Capabilities this build offers. Unknown optional ones from a peer are ignored.
    public static let capabilities: [String] = [
        "attention.session.v1", "project.registry.v1", "mission.badge.v1", "control.session.v1", "hub.v1",
        // ADR-085 (Batch 136): Workspace tells the Rail about a newer Rail and installs it when the Rail asks.
        // Sent only to a peer that lists it: an older peer would reject the new messages as malformed.
        "app.update.v1",
        // R-APP-035: `ControlAction.stillWorking` / `ControlOutcome.applied`, sent only to a peer that lists it.
        "control.stillWorking.v1",
        // R-APP-035b: `ControlAction.notWorking` and `ControlSession.markedStillWorking`.
        "control.notWorking.v1",
        // Batch 149 (R-MOB-69): `ControlAction.reviewed` (Mark Reviewed from a phone), sent only to a peer that lists it.
        "control.reviewed.v1",
    ]

    public enum Product: String, Codable, Sendable { case rail, workspace }

    public struct Handshake: Codable, Hashable, Sendable {
        public var product: Product
        public var appVersion: String
        public var protocolCurrent: Int
        public var protocolMin: Int
        public var capabilities: [String]
        /// Capabilities the sender cannot work without; one the receiver does not know makes them incompatible.
        public var required: [String]

        public init(product: Product, appVersion: String, protocolCurrent: Int = LocalProtocol.current,
                    protocolMin: Int = LocalProtocol.minimum, capabilities: [String] = LocalProtocol.capabilities,
                    required: [String] = []) {
            self.product = product
            self.appVersion = String(appVersion.prefix(64))
            self.protocolCurrent = protocolCurrent
            self.protocolMin = protocolMin
            self.capabilities = Array(capabilities.prefix(64)).map { String($0.prefix(64)) }
            self.required = Array(required.prefix(64)).map { String($0.prefix(64)) }
        }
    }

    public enum Status: Equatable, Sendable {
        /// Nothing heard from the other app yet.
        case unknown
        /// Agreed on `version` (1 = a peer without handshake).
        case compatible(version: Int)
        /// No common version or a required capability is missing. `peerOutdated`: the other app needs the update.
        case incompatible(peerOutdated: Bool)

        public var isIncompatible: Bool { if case .incompatible = self { return true }; return false }
    }

    /// Highest version both speak, else incompatible. `peer == nil`: a protocol 1 app (no handshake).
    public static func negotiate(local: Handshake, peer: Handshake?) -> Status {
        guard let peer else {
            return local.protocolMin <= 1 ? .compatible(version: 1) : .incompatible(peerOutdated: true)
        }
        guard peer.protocolMin <= peer.protocolCurrent, peer.protocolMin >= 1 else { return .incompatible(peerOutdated: true) }
        let high = min(local.protocolCurrent, peer.protocolCurrent)
        let low = max(local.protocolMin, peer.protocolMin)
        guard high >= low else { return .incompatible(peerOutdated: peer.protocolCurrent < local.protocolMin) }
        let known = Set(local.capabilities)
        if peer.required.contains(where: { !known.contains($0) }) { return .incompatible(peerOutdated: false) }
        let offered = Set(peer.capabilities)
        if local.required.contains(where: { !offered.contains($0) }) { return .incompatible(peerOutdated: true) }
        return .compatible(version: high)
    }
}
