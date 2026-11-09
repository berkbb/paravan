// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Security

/// Süreçlerin kimliğini kod imzasından çıkarır. Uzantı akışın denetim belirtecini (audit token), uygulama ise süreç
/// kimliğini (pid) ya da yolu verir.
public enum CodeSignature {
    public struct Info: Hashable, Sendable {
        public var path: String
        public var identifier: String?
        public var teamIdentifier: String?
        public var isApplePlatform: Bool
        /// İmza geçerli mi (imzasız ya da bozuk ikili dosyalar false)?
        public var isValid: Bool
        /// Kod sağlaması (CDHash, onaltılık).
        public var codeHash: String? = nil

        /// Takımsız, Apple dışı, geçerli imza: ad-hoc (ya da kendinden imzalı) program.
        public var isAdHoc: Bool { isValid && teamIdentifier == nil && !isApplePlatform }
    }

    /// Denetim belirtecinden (NEFilterFlow.sourceAppAuditToken) süreç bilgisi.
    public static func info(auditToken: Data) -> Info? {
        let attributes: [CFString: Any] = [kSecGuestAttributeAudit: auditToken]
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return info(staticCode: staticCode, dynamic: code)
    }

    public static func info(pid: pid_t) -> Info? {
        let attributes: [CFString: Any] = [kSecGuestAttributePid: pid]
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes as CFDictionary, [], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        return info(staticCode: staticCode, dynamic: code)
    }

    public static func info(path: String) -> Info? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        return info(staticCode: staticCode, dynamic: nil)
    }

    static func info(staticCode: SecStaticCode, dynamic: SecCode?) -> Info? {
        var pathRef: CFURL?
        guard SecCodeCopyPath(staticCode, [], &pathRef) == errSecSuccess, let url = pathRef as URL? else { return nil }
        let valid: Bool
        if let dynamic {
            valid = SecCodeCheckValidity(dynamic, [], nil) == errSecSuccess
        } else {
            valid = SecStaticCodeCheckValidity(staticCode, [], nil) == errSecSuccess
        }
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &infoRef) == errSecSuccess, let dictionary = infoRef as? [String: Any] else {
            return Info(path: url.path, identifier: nil, teamIdentifier: nil, isApplePlatform: false, isValid: false)
        }
        let identifier = dictionary[kSecCodeInfoIdentifier as String] as? String
        let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String
        // Apple kodu: imza Apple'ın kendi sertifika zincirine dayanmalı ("anchor apple"). Tanımlayıcının "com.apple."
        // ile başlaması yetmez; ad-hoc imzayla herkes böyle bir tanımlayıcı verebilir.
        let codeFlags = (dictionary[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let isPlatform = valid && (codeFlags & 0x0400_0000 != 0 || satisfiesAppleAnchor(staticCode: staticCode, dynamic: dynamic))
        let unique = (dictionary[kSecCodeInfoUnique as String] as? Data).map { $0.map { String(format: "%02x", $0) }.joined() }
        return Info(path: url.path, identifier: identifier, teamIdentifier: team, isApplePlatform: isPlatform, isValid: valid, codeHash: unique)
    }

    nonisolated(unsafe) private static let appleAnchor: SecRequirement? = {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }()

    /// İmza Apple'ın kök sertifikasıyla (Apple yazılım imzası) doğrulanıyor mu?
    static func satisfiesAppleAnchor(staticCode: SecStaticCode, dynamic: SecCode?) -> Bool {
        guard let requirement = appleAnchor else { return false }
        if let dynamic { return SecCodeCheckValidity(dynamic, [], requirement) == errSecSuccess }
        return SecStaticCodeCheckValidity(staticCode, [], requirement) == errSecSuccess
    }

    /// İmza bilgisi ve yoldan kural kimliği. Paket içindeki ikili dosyanın uygulama adı ve paket kimliği bulunur.
    public static func identity(from info: Info?, fallbackPath: String, fallbackName: String? = nil) -> ProcessIdentity {
        let path = info?.path ?? fallbackPath
        let bundle = enclosingBundle(ofExecutable: path)
        let name = bundle?.name ?? fallbackName ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        return ProcessIdentity(
            path: path, bundleIdentifier: bundle?.identifier, signingIdentifier: info?.isValid == true ? info?.identifier : nil,
            teamIdentifier: info?.isValid == true ? info?.teamIdentifier : nil, displayName: name, isAppleSystem: info?.isApplePlatform ?? false,
            // İmza bilgisi okunabildiyse ama geçersizse (imzasız dahil) sorunlu; okunamadıysa (süreç bitti) bilinmez.
            hasSignatureIssue: info.map { !$0.isValid && !$0.isApplePlatform },
            codeHash: info?.isAdHoc == true ? info?.codeHash : nil
        )
    }

    /// Yürütülebilir dosyayı saran en dış `.app` paketi (yardımcı XPC hizmetleri için ana uygulama).
    public static func enclosingBundle(ofExecutable path: String) -> (url: URL, identifier: String?, name: String)? {
        var url = URL(fileURLWithPath: path)
        var found: URL?
        while url.pathComponents.count > 1 {
            if url.pathExtension == "app" { found = url }
            url.deleteLastPathComponent()
        }
        guard let found, let bundle = Bundle(url: found) else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? found.deletingPathExtension().lastPathComponent
        return (found, bundle.bundleIdentifier, name)
    }

    /// Bir sürecin yürütülebilir dosya yolu (`proc_pidpath`).
    public static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * 1024))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}
