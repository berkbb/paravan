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
        /// Kimlik sorunu (imzasız, geçersiz, kütüphaneyle geçersizleşmiş, geliştirici derlemesi).
        public var problem: SignatureProblem? = nil
        /// Kodun ana yürütülebilir dosyası (pakette `path` paketi gösterir; imzasız kodda da bilinir).
        public var mainExecutable: String? = nil
        /// Geliştiricinin adı (yaprak sertifikadaki kuruluş); yalnızca `developerName(organization:…)` koşullarında.
        /// Yalnızca gösterilir: kimliğe, kurallara, imza sorunlarına ve kayıtlara girmez.
        public var developerName: String? = nil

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

    /// Diskteki kodun doğrulama derinliği.
    public enum Validation: Sendable {
        /// Tam doğrulama: imza, sertifika zinciri, çalıştırılabilir ve paketteki her kaynak dosya özetlenir. Büyük
        /// paketlerde dakikalar sürebilir (Xcode); yalnızca ana iş parçacığının dışında ve kural oluştururken.
        case full
        /// Temel doğrulama: imza, sertifika zinciri ve imzaya bağlı Info.plist; çalıştırılabilir ve kaynaklar özetlenmez.
        /// Görüntü için (rozet, açıklama metni, kimlik uyuşmazlığı listesi): kaynakları sonradan değiştirilmiş paket
        /// geçerli görünür. Bağlantı kararları çalışan kodun (dinamik) doğrulamasıyla verilir, bununla değil.
        case basic
    }

    /// `includeDeveloper`: geliştirici adı da okunur (yalnızca gösterim için; süzgecin sıcak yolunda okunmaz).
    public static func info(path: String, validation: Validation = .full, includeDeveloper: Bool = false) -> Info? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }
        return info(staticCode: staticCode, dynamic: nil, validation: validation, includeDeveloper: includeDeveloper)
    }

    /// İmzalayan sertifika ya da onay iptal edilmiş mi? Ağ üzerinden (OCSP) denetlenir: yavaştır, arka planda ve
    /// program başına bir kez çağrılmalıdır. Denetlenemezse (ağ yok) false.
    public static func isRevoked(path: String) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        // Yalnızca imza ve sertifika zinciri doğrulanır (iptal denetimiyle); çalıştırılabilir ve kaynaklar özetlenmez.
        // Tam doğrulama büyük paketlerde (geliştirme araçları, tarayıcılar) saniyelerce işlemci yiyordu.
        let status = SecStaticCodeCheckValidity(staticCode, [Self.enforceRevocationChecks, Self.basicValidateOnly], nil)
        return isRevocation(status)
    }

    /// `kSecCSEnforceRevocationChecks` (Swift'e aktarılmıyor).
    static let enforceRevocationChecks = SecCSFlags(rawValue: 1 << 30)
    /// `kSecCSBasicValidateOnly` = `kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources`.
    static let basicValidateOnly = SecCSFlags(rawValue: (1 << 1) | (1 << 2))

    static func isRevocation(_ status: OSStatus) -> Bool {
        status == errSecCSRevokedNotarization || status == OSStatus(CSSMERR_TP_CERT_REVOKED)
    }

    /// Geliştirme sertifikası adları ("Apple Development: …", eski "Mac Developer: …").
    static func isDevelopmentCertificate(_ summary: String) -> Bool {
        summary.hasPrefix("Apple Development:") || summary.hasPrefix("Mac Developer:") || summary.hasPrefix("iPhone Developer:")
    }

    /// Sorun türü: imza bilgisi, diskteki ve çalışan kodun geçerliliği ile yaprak sertifikanın adından.
    static func problem(
        signed: Bool, staticValid: Bool, dynamicValid: Bool?, leafCertificate: String?, hasCertificates: Bool = true, appleAnchored: Bool = true
    ) -> SignatureProblem? {
        if !signed { return .unsigned }
        if let dynamicValid, !dynamicValid { return staticValid ? .libraryInvalidated : .invalid }
        if !staticValid { return .invalid }
        if !hasCertificates { return .adHoc }
        if !appleAnchored { return .notAppleRoot }
        if let leafCertificate, isDevelopmentCertificate(leafCertificate) { return .developerBuild }
        return nil
    }

    nonisolated(unsafe) private static let appleGenericAnchor: SecRequirement? = {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }()

    static func info(staticCode: SecStaticCode, dynamic: SecCode?, validation: Validation = .full, includeDeveloper: Bool = false) -> Info? {
        var pathRef: CFURL?
        guard SecCodeCopyPath(staticCode, [], &pathRef) == errSecSuccess, let url = pathRef as URL? else { return nil }
        let staticFlags: SecCSFlags = validation == .full ? [] : Self.basicValidateOnly
        let validity = dynamic.map { SecCodeCheckValidity($0, [], nil) } ?? SecStaticCodeCheckValidity(staticCode, staticFlags, nil)
        // Süreç denetim sürerken bittiyse çalışan kod artık yoktur: bu bir imza sorunu değildir, kimlik okunamamıştır
        // (çağıran "süreç bitti" diye işaretler ve imza kayıtlarına almaz).
        if dynamic != nil, Self.isProcessGone(validity) { return nil }
        let valid = validity == errSecSuccess
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &infoRef) == errSecSuccess, let dictionary = infoRef as? [String: Any] else {
            return Info(path: url.path, identifier: nil, teamIdentifier: nil, isApplePlatform: false, isValid: false)
        }
        let identifier = dictionary[kSecCodeInfoIdentifier as String] as? String
        let mainExecutable = (dictionary[kSecCodeInfoMainExecutable as String] as? URL)?.path
        // Apple kodu: imza Apple'ın kendi sertifika zincirine dayanmalı ("anchor apple"). Tanımlayıcının "com.apple."
        // ile başlaması yetmez; ad-hoc imzayla herkes böyle bir tanımlayıcı verebilir. İmzadaki bayraklara ("platform
        // ikilisi" biti dahil) da bakılmaz: onları imzalayan yazar, `codesign` seçeneğiyle herkes ayarlayabilir.
        var isPlatform = false
        if valid {
            guard let platform = requirementResult(appleAnchor, staticCode: staticCode, dynamic: dynamic) else { return nil }
            isPlatform = platform
        }
        let unique = (dictionary[kSecCodeInfoUnique as String] as? Data).map { $0.map { String(format: "%02x", $0) }.joined() }
        // Çalışan süreç geçersizse diskteki imzaya da bakılır: ikisi ayrışıyorsa sürece sonradan kod yüklenmiştir.
        let staticValid = dynamic == nil || valid ? valid : SecStaticCodeCheckValidity(staticCode, staticFlags, nil) == errSecSuccess
        let certificates = dictionary[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
        let leaf = certificates.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        // Sertifikalı geçerli imzada zincirin Apple'a dayanıp dayanmadığı ("anchor apple generic": Developer ID, App Store,
        // geliştirme sertifikaları). Geçerlilik (`valid`) zaten denetlendi; burada yalnızca zincir sınanır.
        var anchored = true
        if valid, !certificates.isEmpty, let requirement = appleGenericAnchor {
            guard let result = requirementResult(requirement, staticCode: staticCode, dynamic: dynamic) else { return nil }
            anchored = result
        }
        let team = Self.trustedTeam(
            dictionary[kSecCodeInfoTeamIdentifier as String] as? String, valid: valid, hasCertificates: !certificates.isEmpty, appleAnchored: anchored
        )
        let problem = isPlatform ? nil : Self.problem(
            signed: !(identifier ?? "").isEmpty, staticValid: staticValid, dynamicValid: dynamic == nil ? nil : valid, leafCertificate: leaf,
            hasCertificates: !certificates.isEmpty, appleAnchored: anchored
        )
        // Geliştirici adı: sertifikanın konu alanları yalnızca takımı olan (Apple'a dayanan geçerli) imzada okunur.
        let developer = !includeDeveloper || team == nil || isPlatform ? nil : certificates.first.flatMap { leafCertificate in
            let subject = Self.subjectNames(of: leafCertificate)
            return Self.developerName(
                organization: subject.organization, organizationalUnit: subject.unit, team: team, valid: valid, appleAnchored: anchored,
                isApplePlatform: isPlatform
            )
        }
        return Info(
            path: url.path, identifier: identifier, teamIdentifier: team, isApplePlatform: isPlatform, isValid: valid, codeHash: unique, problem: problem,
            mainExecutable: mainExecutable, developerName: developer
        )
    }

    /// Geliştirici adının en çok uzunluğu (karakter).
    static let maxDeveloperNameLength = 128

    /// Yaprak sertifikanın kuruluşu (`O`) geliştiricinin adı olarak yalnızca şu durumda gösterilir: imza geçerli, zincir
    /// Apple'a dayanıyor, imzanın takımı var ve sertifikanın kuruluş birimi (`OU`) bu takım. Developer ID ve geliştirme
    /// sertifikalarında böyledir. Mac App Store programları Apple'ın sertifikasıyla imzalanır (birim takım değildir),
    /// Apple'ın kendi programlarının takımı yoktur: ikisinde de ad gösterilmez; bu yoldan hiçbir zaman "Apple" adı
    /// çıkmaz. Ad dışarıdan gelen metindir: tek satıra indirilir ve `maxDeveloperNameLength` karakterde kesilir.
    static func developerName(
        organization: String?, organizationalUnit: String?, team: String?, valid: Bool, appleAnchored: Bool, isApplePlatform: Bool = false
    ) -> String? {
        guard valid, appleAnchored, !isApplePlatform, let team, !team.isEmpty, organizationalUnit == team, let organization else { return nil }
        let name = sanitizedText(organization, limit: maxDeveloperNameLength)
        guard !name.isEmpty, !isAppleName(name) else { return nil }
        return name
    }

    /// "Apple" ya da "Apple Inc." (büyük/küçük harf ve aksan gözetilmeden).
    private static func isAppleName(_ name: String) -> Bool {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded == "apple" || folded == "apple inc." || folded == "apple inc"
    }

    /// Sertifikanın konusundaki kuruluş (`O`) ve kuruluş birimi (`OU`); alan yoksa ya da birden çok kez geçiyorsa nil.
    /// Herkese açık Security arayüzüyle okunur (`SecCertificateCopyValues`); özet metni ya da DER elle ayrıştırılmaz.
    static func subjectNames(of certificate: SecCertificate) -> (organization: String?, unit: String?) {
        let keys = [kSecOIDX509V1SubjectName] as CFArray
        guard let values = SecCertificateCopyValues(certificate, keys, nil) as? [String: Any],
              let subject = values[kSecOIDX509V1SubjectName as String] as? [String: Any],
              let fields = subject[kSecPropertyKeyValue as String] as? [[String: Any]] else { return (nil, nil) }
        func single(_ oid: CFString) -> String? {
            let matching = fields.filter { $0[kSecPropertyKeyLabel as String] as? String == oid as String }
            guard matching.count == 1 else { return nil }
            return matching[0][kSecPropertyKeyValue as String] as? String
        }
        return (single(kSecOIDOrganizationName), single(kSecOIDOrganizationalUnitName))
    }

    /// `errSecCSNoSuchCode`: incelenen süreç artık yok (bitti ya da pid başka bir sürece geçti).
    static func isProcessGone(_ status: OSStatus) -> Bool {
        status == errSecCSNoSuchCode
    }

    /// İmzadaki takım kimliği yalnızca Apple'ın verdiği bir sertifika zinciriyle ("anchor apple generic") doğrulanan
    /// geçerli imzada kullanılır. Ad-hoc ya da kendinden imzalı kodda takım alanını imzalayan kendisi yazar; öyle bir
    /// imza takımsız (ad-hoc) sayılır ve kod sağlamasıyla tanınır.
    static func trustedTeam(_ team: String?, valid: Bool, hasCertificates: Bool, appleAnchored: Bool) -> String? {
        guard valid, hasCertificates, appleAnchored, let team, !team.isEmpty else { return nil }
        return team
    }

    nonisolated(unsafe) private static let appleAnchor: SecRequirement? = {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }()

    /// İmza Apple'ın kök sertifikasıyla (Apple yazılım imzası) doğrulanıyor mu?
    static func satisfiesAppleAnchor(staticCode: SecStaticCode, dynamic: SecCode?) -> Bool {
        requirementResult(appleAnchor, staticCode: staticCode, dynamic: dynamic) == true
    }

    /// İmza gereksinimi (sertifika zinciri) sağlanıyor mu? Çalışan süreçte çalışan kod sınanır: diskteki paket sonradan
    /// değişse de (ör. güncelleme sürerken) çalışan programın takımı ve Apple kimliği kaybolmaz. Yalnızca diskteki kodda
    /// imza, sertifika zinciri ve gereksinim sınanır; çalıştırılabilir ve kaynaklar yeniden özetlenmez (geçerliliği
    /// çağıran zaten tam doğrulamayla denetledi; tam doğrulama büyük paketlerde saniyelerce sürüyordu).
    static func satisfies(_ requirement: SecRequirement, staticCode: SecStaticCode, dynamic: SecCode?) -> Bool {
        requirementResult(requirement, staticCode: staticCode, dynamic: dynamic) == true
    }

    /// `satisfies` gibi; çalışan süreç denetim sırasında bittiyse nil (sonuç "gereksinim sağlanmadı" sayılmamalı).
    static func requirementResult(_ requirement: SecRequirement?, staticCode: SecStaticCode, dynamic: SecCode?) -> Bool? {
        guard let requirement else { return false }
        if let dynamic {
            let status = SecCodeCheckValidity(dynamic, [], requirement)
            return isProcessGone(status) ? nil : status == errSecSuccess
        }
        return SecStaticCodeCheckValidity(staticCode, Self.basicValidateOnly, requirement) == errSecSuccess
    }

    /// İmza bilgisi ve yoldan kural kimliği. Paket kimliği yürütülebilir dosyayı saran uygulamadan, görünen ad ise kodun
    /// kendi paketinden (ana yürütülebilir dosyası bu kod olan paket) okunur: dıştaki paketin Info.plist dosyası içteki
    /// kodun imzasına bağlı değildir; imzasız bir dış paket imzalı bir aracı "Software Update" diye gösteremesin.
    public static func identity(from info: Info?, fallbackPath: String, fallbackName: String? = nil) -> ProcessIdentity {
        let path = info?.path ?? fallbackPath
        let bundle = enclosingBundle(ofExecutable: path)
        let own = bundle.flatMap { $0.url.path == path ? $0 : nil } ?? ownBundle(of: path)
        let name = own?.name ?? displayName(fallbackName, fallback: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
        return ProcessIdentity(
            path: path, bundleIdentifier: bundle?.identifier, signingIdentifier: info?.isValid == true ? info?.identifier : nil,
            teamIdentifier: info?.isValid == true ? info?.teamIdentifier : nil, displayName: name, isAppleSystem: info?.isApplePlatform ?? false,
            // İmza geçersizse (imzasız dahil) sorunlu. İmza bilgisi hiç okunamadıysa (süreç bitti ya da dosyası silindi)
            // kimlik doğrulanamamıştır; o da sorunlu sayılır ki toplu "herhangi bir süreç" izinleri ona uygulanmasın.
            hasSignatureIssue: info.map { !$0.isValid && !$0.isApplePlatform } ?? true,
            codeHash: info?.isAdHoc == true ? info?.codeHash : nil,
            signatureProblem: info?.problem ?? Self.missingInfoProblem(path: path, infoMissing: info == nil),
            // Paketteki kodun yolu paketi (klasörü) gösterir; özet paketin ana yürütülebilir dosyasından alınır. Çalışan
            // süreçte de aynı dosyadır, kural ile süreç aynı değeri karşılaştırır.
            fileHash: info?.isValid == true ? nil : FileDigest.sha256(path: info?.mainExecutable ?? path)
        )
    }

    /// Kodun kendi paketi: yol bir paket klasörüyse kendisi, paketin ana yürütülebilir dosyasıysa (`Contents/MacOS/…`)
    /// o paket. Başka bir paketin içinde duran araç ya da yardımcı için nil (onu saran paket bu kodun beyanı değildir).
    public static func ownBundle(of path: String) -> (url: URL, identifier: String?, name: String)? {
        var isDirectory: ObjCBool = false
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return nil }
        let file = URL(fileURLWithPath: path)
        let bundleURL: URL
        if isDirectory.boolValue {
            bundleURL = file
        } else {
            let folder = file.deletingLastPathComponent()
            guard folder.lastPathComponent == "MacOS", folder.deletingLastPathComponent().lastPathComponent == "Contents" else { return nil }
            bundleURL = folder.deletingLastPathComponent().deletingLastPathComponent()
            guard let executable = Bundle(url: bundleURL)?.executableURL,
                  executable.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path else { return nil }
        }
        guard let bundle = Bundle(url: bundleURL) else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
        return (bundleURL, bundle.bundleIdentifier, displayName(name, fallback: bundleURL.deletingPathExtension().lastPathComponent))
    }

    /// İmza bilgisi okunamadıysa ve dosya da okunamıyorsa `unreadable`. (Okunabilen dosyada sebep bilinmez: gözlem
    /// kipinde başka kullanıcının süreci olabilir. Biten süreci yalnızca uzantı, denetim belirteciyle bildirir.)
    static func missingInfoProblem(path: String, infoMissing: Bool) -> SignatureProblem? {
        guard infoMissing, !path.isEmpty, !FileManager.default.isReadableFile(atPath: path) else { return nil }
        return .unreadable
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
        return (found, bundle.bundleIdentifier, displayName(name, fallback: found.deletingPathExtension().lastPathComponent))
    }

    /// Görünen adın en çok uzunluğu (karakter).
    static let maxNameLength = 64

    /// Görünen ad programın kendi beyanıdır (paket adı ya da dosya adı) ve uyarı cümlesinin içine yazılır. Tek satıra
    /// indirilir: denetim karakterleri, satır sonları, yazı yönünü değiştiren ve öteki görünmez biçim karakterleri atılır, boşluk
    /// dizileri tek boşluğa iner ve ad `maxNameLength` karakterde kesilir. Geriye bir şey kalmazsa `fallback` kullanılır.
    static func displayName(_ name: String?, fallback: String) -> String {
        for candidate in [name, fallback] {
            guard let candidate else { continue }
            let cleaned = sanitizedName(candidate)
            if !cleaned.isEmpty { return cleaned }
        }
        return ""
    }

    static func sanitizedName(_ name: String) -> String {
        sanitizedText(name, limit: maxNameLength)
    }

    /// `sanitizedName` kurallarıyla tek satıra indirilmiş, `limit` karakterde kesilmiş metin (ör. geliştirici açıklamaları).
    public static func sanitizedText(_ name: String, limit: Int) -> String {
        var scalars = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in name.unicodeScalars {
            if isDirectionControl(scalar) { continue }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .spaceSeparator:
                pendingSpace = !scalars.isEmpty
            case .format:
                // Görünmez biçim karakterleri (sıfır genişlikli boşluk, sözcük birleştirici, BOM, yumuşak tire, etiket
                // karakterleri …) atılır. Yalnızca ZWNJ ve ZWJ iki görünür karakterin arasında kalır: Farsça ve Hint
                // yazılarında harf biçimini, emoji dizilerinde birleşmeyi belirlerler.
                if isJoiner(scalar), !pendingSpace, let last = scalars.last, !isJoiner(last) { scalars.append(scalar) }
            default:
                if pendingSpace { scalars.append(" ") }
                pendingSpace = false
                scalars.append(scalar)
            }
        }
        while let last = scalars.last, isJoiner(last) { scalars.removeLast() }
        return String(String(scalars).prefix(limit))
    }

    /// Sıfır genişlikli birleştirmeyen (U+200C) ve birleştiren (U+200D) karakter.
    private static func isJoiner(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x200C || scalar.value == 0x200D
    }

    /// Yazı yönü imleri, gömme/geçersiz kılma ve yalıtım karakterleri (U+061C, U+200E–F, U+202A–E, U+2066–9).
    private static func isDirectionControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E...0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    /// Bir sürecin yürütülebilir dosya yolu (`proc_pidpath`).
    public static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(4 * 1024))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}
