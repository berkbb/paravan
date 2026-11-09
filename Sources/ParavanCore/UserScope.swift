// SPDX-License-Identifier: GPL-3.0-only
import Darwin
import Foundation

/// Kuralın kimin süreçlerine uygulandığı: herkes (koşul yok), belirli bir kullanıcı ya da sistem hesapları. Sistem
/// hesapları `Rule.user` alanında ayrılmış `@system` değeriyle tutulur (yeni alan yok; eski dosyalar aynen okunur).
public enum UserScope {
    public static let systemToken = "@system"

    /// Sistem hesabı: kullanıcı kimliği 500'ün altında (root, `_` ile başlayan hizmet hesapları).
    public static func isSystemAccount(_ name: String) -> Bool {
        if name == "root" || name.hasPrefix("_") { return true }
        if let uid = uid_t(name) { return uid < 500 }
        var record = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 1024)
        guard getpwnam_r(name, &record, &buffer, buffer.count, &result) == 0, result != nil else { return false }
        return record.pw_uid < 500
    }

    public static func matches(_ ruleUser: String, flowUser: String?) -> Bool {
        guard let flowUser else { return false }
        if ruleUser == systemToken { return isSystemAccount(flowUser) }
        return ruleUser == flowUser
    }

    /// Herkesi ya da sistemi etkileyen kural (çok kullanıcılı Mac'te "genel" kural).
    public static func isGlobal(_ ruleUser: String?) -> Bool {
        ruleUser == nil || ruleUser == systemToken
    }
}
