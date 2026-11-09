// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// `audit_token_t` (8 × UInt32) alanları: 1. sözcük etkin kullanıcı kimliği (euid), 5. sözcük süreç kimliği (pid).
public enum AuditToken {
    public static func word(_ index: Int, in token: Data) -> UInt32? {
        guard token.count >= 8 * 4, (0..<8).contains(index) else { return nil }
        return token.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: index * 4, as: UInt32.self) }
    }

    public static func pid(_ token: Data?) -> Int32 {
        token.flatMap { word(5, in: $0) }.map { Int32(bitPattern: $0) } ?? 0
    }

    public static func userID(_ token: Data?) -> uid_t? {
        token.flatMap { word(1, in: $0) }
    }

    /// Kullanıcı kimliğinden kısa ad ("root", "berk"); dizinde yoksa sayı metni.
    public static func userName(_ uid: uid_t) -> String {
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 1024)
        guard getpwuid_r(uid, &record, &buffer, buffer.count, &result) == 0, let result, let name = result.pointee.pw_name else { return String(uid) }
        return String(cString: name)
    }
}
