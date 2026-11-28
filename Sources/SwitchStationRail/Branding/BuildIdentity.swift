import Foundation
import Security
import SwitchStationCore

/// Facts for the ABOUT origin row (Batch 124): the bundled `OSS_SOURCE.json` and the Team ID of this app's own
/// signature. Local only: the signature is checked with `kSecCSNoNetworkAccess` (no revocation lookup). Display
/// only, never used to decide anything else (ADR-073).
enum BuildIdentity {
    static var origin: BuildOrigin {
        BuildOrigin.resolve(channel: SwitchStationPaths.channel, ossSource: ossSource, signingTeamID: signingTeamID,
                            officialTeamID: RailBranding.officialTeamID)
    }

    static var ossSource: Data? {
        Bundle.main.url(forResource: "OSS_SOURCE", withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }

    /// The Team ID of a valid signature on the running app; nil when unsigned, ad-hoc, self-signed or invalid.
    static var signingTeamID: String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        let noNetwork = SecCSFlags(rawValue: 1 << 29)  // kSecCSNoNetworkAccess (CSCommon.h), not imported into Swift
        guard SecStaticCodeCheckValidity(staticCode, noNetwork, nil) == errSecSuccess else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }
}
