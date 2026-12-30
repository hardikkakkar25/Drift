import CryptoKit
import Foundation

/// The pairing code is the only secret. It is typed by hand and never sent over the network;
/// both sides derive an AES-256-GCM key from it. 16 base32 characters carry 80 random bits.
public enum Pairing {
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    public static func newCode() -> String {
        String((0..<16).map { _ in alphabet[Int.random(in: 0..<32)] })
    }

    public static func pretty(_ code: String) -> String {
        stride(from: 0, to: code.count, by: 4).map { i in
            let s = code.index(code.startIndex, offsetBy: i)
            return String(code[s..<(code.index(s, offsetBy: 4, limitedBy: code.endIndex) ?? code.endIndex)])
        }.joined(separator: "-")
    }

    static func key(_ code: String) -> SymmetricKey {
        let clean = code.uppercased().filter { $0.isLetter || $0.isNumber }
        return SymmetricKey(data: SHA256.hash(data: Data("drift-v1:\(clean)".utf8)))
    }

    /// `role` is "req" or "res", so a captured request can't be played back as a response.
    public static func seal(_ data: Data, code: String, role: String) throws -> Data {
        try AES.GCM.seal(data, using: key(code), authenticating: Data(role.utf8)).combined!
    }

    public static func open(_ data: Data, code: String, role: String) throws -> Data {
        try AES.GCM.open(.init(combined: data), using: key(code), authenticating: Data(role.utf8))
    }
}
