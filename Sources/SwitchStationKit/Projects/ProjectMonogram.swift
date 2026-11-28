import Foundation

/// Monogram rules shared by every Sidepulse surface (U09 R3), so a project looks the same on the Rail
/// (Sidepulse for Mac) and in Sidepulse Terminal.
public enum ProjectMonogram {
    /// Splits on `-`, `_`, `.`, whitespace and camelCase → first letters of the first two words,
    /// upper-cased; a single word gives its first two letters.
    public static func letters(for name: String) -> String {
        var words: [String] = []
        var current = ""
        var previous: Character?
        for ch in name {
            if ch == "-" || ch == "_" || ch == "." || ch.isWhitespace {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else {
                if ch.isUppercase, let p = previous, p.isLowercase, !current.isEmpty {
                    words.append(current)
                    current = ""
                }
                current.append(ch)
            }
            previous = ch
        }
        if !current.isEmpty { words.append(current) }
        let alnum = words.map { $0.filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
        let result: String
        switch alnum.count {
        case 0: result = "?"
        case 1: result = String(alnum[0].prefix(2))
        default: result = String(alnum[0].prefix(1)) + String(alnum[1].prefix(1))
        }
        return result.uppercased()
    }

    /// User text for an icon (ICON-03): trimmed, at most 2 characters (grapheme clusters, so an
    /// emoji or accented letter counts as one).
    public static let maxTextLength = 2

    public static func sanitizedText(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxTextLength))
    }

    /// `mono-1` … `mono-8`, stable for a given path (FNV-1a, not `hashValue`, which is seeded per launch).
    public static func colorIndex(for key: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return Int(hash % 8) + 1
    }
}
