import Foundation
import Testing
@testable import SwitchStationKit

@Suite("Local Protocol v2 (ADR-073, Batch 122)")
struct LocalProtocolTests {
    let rail = LocalProtocol.Handshake(product: .rail, appVersion: "1.3.0")
    let workspace = LocalProtocol.Handshake(product: .workspace, appVersion: "1.0.0")

    @Test func bothV2AgreeOnTwo() {
        #expect(LocalProtocol.negotiate(local: workspace, peer: rail) == .compatible(version: 2))
    }

    @Test func peerWithoutHandshakeIsProtocolOne() {
        #expect(LocalProtocol.negotiate(local: workspace, peer: nil) == .compatible(version: 1))
        var strict = workspace
        strict.protocolMin = 2
        #expect(LocalProtocol.negotiate(local: strict, peer: nil) == .incompatible(peerOutdated: true))
    }

    @Test func noCommonVersionSaysWhoIsOutdated() {
        var old = rail
        old.protocolCurrent = 2; old.protocolMin = 1
        var new = workspace
        new.protocolCurrent = 4; new.protocolMin = 3
        #expect(LocalProtocol.negotiate(local: new, peer: old) == .incompatible(peerOutdated: true))
        #expect(LocalProtocol.negotiate(local: old, peer: new) == .incompatible(peerOutdated: false))
    }

    @Test func unknownRequiredCapabilityIsIncompatible() {
        var needy = rail
        needy.required = ["teleport.v9"]
        #expect(LocalProtocol.negotiate(local: workspace, peer: needy) == .incompatible(peerOutdated: false))
        var picky = workspace
        picky.required = ["teleport.v9"]
        #expect(LocalProtocol.negotiate(local: picky, peer: rail) == .incompatible(peerOutdated: true))
    }

    @Test func unknownOptionalCapabilitiesAreIgnored() {
        var extra = rail
        extra.capabilities += ["future.thing.v1"]
        #expect(LocalProtocol.negotiate(local: workspace, peer: extra) == .compatible(version: 2))
    }

    @Test func nonsenseRangeIsRefused() {
        var broken = rail
        broken.protocolMin = 5; broken.protocolCurrent = 2
        #expect(LocalProtocol.negotiate(local: workspace, peer: broken).isIncompatible)
    }

    @Test func handshakeTravelsBothWaysAndIsCapped() throws {
        let long = LocalProtocol.Handshake(product: .rail, appVersion: String(repeating: "9", count: 500),
                                           capabilities: (0..<200).map { "cap\($0)" })
        #expect(long.appVersion.count == 64 && long.capabilities.count == 64)
        let data = try IPCCodec.encode(CoreToTerminal.handshake(rail))
        #expect(try IPCCodec.decode(CoreToTerminal.self, from: data) == .handshake(rail))
        let back = try IPCCodec.encode(TerminalToCore.handshake(workspace))
        #expect(try IPCCodec.decode(TerminalToCore.self, from: back) == .handshake(workspace))
    }
}
