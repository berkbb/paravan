// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Bir kuralın hangi sürece uygulandığı. Kimlik önce kod imzasıyla (imza kimliği ve takım),
/// o yoksa paket kimliğiyle, o da yoksa yürütülebilir dosyanın yoluyla eşlenir: uygulama güncellenince yolu değişmez,
/// kötü niyetli bir kopya ise imzayı taklit edemez.
public struct ProcessIdentity: Codable, Hashable, Sendable {
    /// Yürütülebilir dosyanın tam yolu; "Herhangi bir süreç" için boş.
    public var path: String
    public var bundleIdentifier: String?
    /// Kod imzasındaki tanımlayıcı (`SecCodeCopySigningInformation` → `identifier`).
    public var signingIdentifier: String?
    /// Geliştirici takımı (Developer ID / App Store) ya da Apple sistem bileşenleri için nil.
    public var teamIdentifier: String?
    /// Kullanıcıya gösterilen ad (uygulama adı ya da dosya adı).
    public var displayName: String
    /// Apple'ın macOS bileşeni mi (platform ikili dosyası)?
    public var isAppleSystem: Bool
    /// Görülen süreçte kod imzası yok ya da geçersiz mi? "Herhangi bir süreç" kuralları böyle süreçlere uygulanmaz
    /// (fabrika kuralları hariç). Kural kimliklerinde nil.
    public var hasSignatureIssue: Bool?
    /// Ad-hoc imzalı programların kod sağlaması (CDHash, onaltılık); yeniden derlenen program bununla fark edilir.
    /// Eşleştirmede kullanılmaz.
    public var codeHash: String?
    /// Görülen süreçteki kimlik sorununun türü (uyarıda ve imza listesinde açıklanır). Kural kimliklerinde nil.
    public var signatureProblem: SignatureProblem?
    /// İmzasız programın yürütülebilir dosyasının SHA-256 özeti (onaltılık). Kuralda varsa imzasız program yalnızca
    /// aynı dosyaya uyar (yerine konan ya da değiştirilen dosya uymaz). Eski kurallarda yok.
    public var fileHash: String?

    public init(
        path: String, bundleIdentifier: String? = nil, signingIdentifier: String? = nil, teamIdentifier: String? = nil,
        displayName: String? = nil, isAppleSystem: Bool = false, hasSignatureIssue: Bool? = nil, codeHash: String? = nil,
        signatureProblem: SignatureProblem? = nil, fileHash: String? = nil
    ) {
        self.fileHash = fileHash
        self.signatureProblem = signatureProblem
        self.path = path
        self.bundleIdentifier = bundleIdentifier
        self.signingIdentifier = signingIdentifier
        self.teamIdentifier = teamIdentifier
        self.displayName = displayName ?? URL(fileURLWithPath: path).lastPathComponent
        self.isAppleSystem = isAppleSystem
        self.hasSignatureIssue = hasSignatureIssue
        self.codeHash = codeHash
    }

    /// Her sürece uyan kimlik.
    public static let anyProcess = ProcessIdentity(path: "", displayName: "")
    /// Apple'ın tüm macOS bileşenlerine uyan kimlik.
    public static let anyAppleProcess = ProcessIdentity(path: "", displayName: "macOS", isAppleSystem: true)

    /// Kullanıcıya gösterilen kod kimliği: "TAKIM/tanımlayıcı", takımsızsa tanımlayıcı, imzasızsa SHA-256 özeti; yoksa nil.
    public var codeID: String? {
        if let signingIdentifier, !signingIdentifier.isEmpty {
            return teamIdentifier.map { $0 + "/" + signingIdentifier } ?? signingIdentifier
        }
        return fileHash.map { "sha256:" + $0 }
    }

    /// Takımsız, Apple dışı imza (ad-hoc ya da kendinden imzalı).
    public var isAdHocSigned: Bool { !(signingIdentifier ?? "").isEmpty && teamIdentifier == nil && !isAppleSystem }

    /// Ağ sistem uzantısı (VPN, içerik süzgeci): trafiği uygulamalarla iki kez sayılabilir.
    public var isNetworkExtension: Bool { path.contains(".systemextension/") }
    /// Uygulama uzantısı (`.appex`: paylaşma, widget, Safari uzantısı …).
    public var isAppExtension: Bool { path.contains(".appex/") }
    /// Xcode simülatöründe çalışan süreç.
    public var isSimulator: Bool { path.contains("/CoreSimulator/") || path.contains("/Developer/Platforms/iPhoneSimulator.platform/") }

    public var isAnyProcess: Bool { path.isEmpty && bundleIdentifier == nil && signingIdentifier == nil && !isAppleSystem }
    public var isAnyAppleProcess: Bool { path.isEmpty && bundleIdentifier == nil && signingIdentifier == nil && isAppleSystem }

    /// Kural eşleştirmede kullanılan sabit anahtar: imza kimliği (+ takım), yoksa paket kimliği, yoksa yol.
    public var matchKey: String {
        if isAnyAppleProcess { return "apple:*" }
        if let signingIdentifier, !signingIdentifier.isEmpty {
            return "sig:" + signingIdentifier + ":" + (teamIdentifier ?? "-")
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty { return "bundle:" + bundleIdentifier }
        return "path:" + path
    }

    /// Kuralın kimlik düzeyine göre eşleşme: imza (varsayılan), yalnızca kod tanımlayıcısı ya da yalnızca yol.
    public func matches(_ other: ProcessIdentity, level: IdentityLevel) -> Bool {
        switch level {
        case .signature:
            return matches(other)
        case .codeIdentifier:
            guard let mine = signingIdentifier, !mine.isEmpty, !isAnyAppleProcess else { return matches(other) }
            return other.signingIdentifier == mine
        case .path:
            guard !path.isEmpty else { return matches(other) }
            return other.path == path
        case .folder:
            // Klasör kuralı: klasörün (ve alt klasörlerinin) içindeki her program. Kök ("/") kabul edilmez.
            return Self.folder(path, contains: other.path)
        }
    }

    /// Yolun bileşenleri. Ayırma bayt düzeyindedir: "/" ile birleşen bir işaretle (ör. U+0301) başlayan dosya adı,
    /// karakter düzeyindeki karşılaştırmada ayırıcıyı yutup klasör kuralından kaçamaz.
    static func pathComponents(_ path: String) -> [String] {
        path.utf8.split(separator: UInt8(ascii: "/")).map { String(decoding: $0, as: UTF8.self) }
    }

    /// `path`, `folder` klasörünün (ya da alt klasörlerinin) içinde mi? Bileşen bileşen karşılaştırılır ("/Apps/Foo",
    /// "/Apps/FooEvil" yolunu içermez); kök klasör hiçbir şeyi içermez. `orEqual`: klasörün kendisi de sayılsın mı?
    public static func folder(_ folder: String, contains path: String, orEqual: Bool = false) -> Bool {
        let outer = pathComponents(folder), inner = pathComponents(path)
        guard !outer.isEmpty, inner.count > outer.count || (orEqual && inner.count == outer.count) else { return false }
        return zip(outer, inner).allSatisfy { $0 == $1 }
    }

    /// Kuraldaki kimlik bu akışın sürecine uyuyor mu? "Herhangi bir süreç" her şeye uyar. Kuralda kod imzası varsa
    /// süreç de aynı imzayı (tanımlayıcı + takım) taşımalıdır: imzasız ya da başka imzalı bir ikili dosya, yolu ya da
    /// paket kimliği aynı olsa bile eşleşmez (yerine konmuş program). Apple kuralları yalnızca gerçek Apple koduna,
    /// ad-hoc kurallar yalnızca aynı kod sağlamasına (CDHash) uyar. İmzasız kurallar paket kimliği, o da yoksa yolla
    /// karşılaştırılır.
    public func matches(_ other: ProcessIdentity) -> Bool {
        if isAnyProcess { return true }
        if isAnyAppleProcess { return other.isAppleSystem }
        if let mine = signingIdentifier, !mine.isEmpty {
            guard let theirs = other.signingIdentifier, !theirs.isEmpty, mine == theirs,
                  (teamIdentifier ?? "") == (other.teamIdentifier ?? "") else { return false }
            if (teamIdentifier ?? "").isEmpty {
                // Takımsız imza: Apple kodu ya da ad-hoc. Apple kuralı Apple'a, ad-hoc kural aynı sağlamaya uyar. Dosyaya
                // boş takımla yazılmış kural da takımsızdır (yoksa bu denetimleri atlardı).
                if isAppleSystem { return other.isAppleSystem }
                if let hash = codeHash, !hash.isEmpty { return other.codeHash == hash }
            }
            return true
        }
        // İmzasız kural dosya özetine bağlıysa yalnızca aynı dosya uyar: özeti bilinmeyen süreç de, aynı yola ya da
        // paket kimliğine sonradan konmuş imzalı (ad-hoc dahil) bir ikili de uymaz.
        if let hash = fileHash, !hash.isEmpty {
            guard (other.signingIdentifier ?? "").isEmpty, other.fileHash == hash else { return false }
        }
        if let mine = bundleIdentifier, !mine.isEmpty, let theirs = other.bundleIdentifier, !theirs.isEmpty {
            return mine == theirs
        }
        return !path.isEmpty && path == other.path
    }
}

/// Kuralın süreç kimliğini ne kadar sıkı denetlediği. Gevşek düzeyler, imzası değişen (ör. yeniden imzalanan
/// geliştirici derlemesi) programın kurala uymaya devam etmesini sağlar; karşılığında taklit edilmesi kolaylaşır.
public enum IdentityLevel: String, Codable, CaseIterable, Sendable {
    /// Kod imzası (tanımlayıcı + takım; Apple ve ad-hoc denetimleriyle).
    case signature
    /// Yalnızca kod tanımlayıcısı (takım ve sağlama denetlenmez).
    case codeIdentifier
    /// Yalnızca yürütülebilir dosyanın yolu (imza denetlenmez).
    case path
    /// Klasör kuralı: kuralın yolu bir klasördür ve içindeki her programa uyar (imza denetlenmez).
    case folder

    /// Tek bir programın kuralı için seçilebilen düzeyler (klasör düzeyi yalnızca klasör kurallarındadır).
    public static let programLevels: [IdentityLevel] = [.signature, .codeIdentifier, .path]

    /// Sıkılık: büyük olan daha sıkı.
    public var strength: Int {
        switch self {
        case .signature: 2
        case .codeIdentifier: 1
        case .path: 0
        case .folder: -1
        }
    }
}

/// Görülen süreçteki kimlik sorunu; her biri uyarıda ve imza listesinde kendi açıklamasıyla gösterilir.
public enum SignatureProblem: String, Codable, CaseIterable, Sendable {
    /// Kod imzası yok.
    case unsigned
    /// İmza geçersiz (dosya imzadan sonra değiştirilmiş).
    case invalid
    /// Diskteki imza geçerli, çalışan süreç değil: sürece imzasız ya da geçersiz bir kütüphane yüklenmiş.
    case libraryInvalidated
    /// İmzalayan sertifika ya da onay (notarization) iptal edilmiş.
    case revoked
    /// Geliştirme sertifikasıyla imzalanmış derleme (dağıtım için değil).
    case developerBuild
    /// Yürütülebilir dosya okunamıyor (izin yok ya da silinmiş).
    case unreadable
    /// Ad-hoc imza: sertifika yok, geliştiricinin kimliği bilinmez.
    case adHoc
    /// Sertifika zinciri Apple'a dayanmıyor (ör. kendinden imzalı sertifika).
    case notAppleRoot
    /// Süreç, imzası incelenemeden sona erdi.
    case processEnded

    /// Bağlantının "imza sorunu" sayılıp sayılmadığı (geliştirici derlemesi, ad-hoc imza ve biten süreç yalnızca bilgidir).
    public var isIssue: Bool { ![.developerBuild, .adHoc, .processEnded].contains(self) }
}

/// Kuralın kararı.
public enum RuleAction: String, Codable, CaseIterable, Sendable {
    case allow
    case deny
    /// Sor: uyan bağlantı kuralsız sayılır (uyarı kipinde sorulur, sessiz kiplerde kipin kararı); daha geniş bir izin ya da
    /// ret kuralını o bağlantılar için geçersiz kılar.
    case ask

    /// Eşit özgüllükte hangi eylemin kazandığı: ret > izin > sor.
    public var tieRank: Int {
        switch self {
        case .deny: 2
        case .allow: 1
        case .ask: 0
        }
    }

    public var titleKey: LKey {
        switch self {
        case .allow: .ruleAllow
        case .deny: .ruleDeny
        case .ask: .ruleAsk
        }
    }
}

/// Bağlantı yönü.
public enum ConnectionDirection: String, Codable, CaseIterable, Sendable {
    case outgoing
    case incoming
    case any
}

/// Taşıma protokolü. Ham değer IANA protokol numarasıdır; `any` için -1.
public enum IPProtocol: Int, Codable, CaseIterable, Sendable {
    case any = -1
    case icmp = 1
    case tcp = 6
    case udp = 17
    case icmpv6 = 58

    public var shortName: String {
        switch self {
        case .any: "any"
        case .icmp: "ICMP"
        case .tcp: "TCP"
        case .udp: "UDP"
        case .icmpv6: "ICMPv6"
        }
    }

    /// IANA numarasından; bilinmeyenler `any` değil nil olur (kural yazarken yanlışlıkla her protokole açılmasın).
    public static func from(number: Int32) -> IPProtocol? {
        IPProtocol(rawValue: Int(number))
    }
}

/// Bağlantı noktası seçimi: hepsi, tek bağlantı noktası, aralık ya da liste ("20-30, 80, 443").
public enum PortSpec: Codable, Hashable, Sendable {
    case any
    case single(UInt16)
    case range(ClosedRange<UInt16>)
    /// Sıralı, çakışmayan aralıklar (tek bağlantı noktası tek elemanlı aralıktır); en az iki parça.
    case list([ClosedRange<UInt16>])

    public func matches(_ port: UInt16?) -> Bool {
        switch self {
        case .any: return true
        case .single(let value): return port == value
        case .range(let range): return port.map(range.contains) ?? false
        case .list(let ranges): return port.map { port in ranges.contains { $0.contains(port) } } ?? false
        }
    }

    /// Kapsanan bağlantı noktası sayısı (öncelikte daha az olan kazanır; "her port" 65 536).
    public var portCount: Int {
        ranges.reduce(0) { $0 + Int($1.upperBound) - Int($1.lowerBound) + 1 }
    }

    /// Aralık biçiminde (her port: 0…65535).
    public var ranges: [ClosedRange<UInt16>] {
        switch self {
        case .any: [0...UInt16.max]
        case .single(let value): [value...value]
        case .range(let range): [range]
        case .list(let ranges): ranges
        }
    }

    /// Aralıklardan en sade biçim: birleştirilir, tek parça kalırsa tek port ya da aralık olur.
    public static func from(_ ranges: [ClosedRange<UInt16>]) -> PortSpec {
        var merged: [ClosedRange<UInt16>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, Int(range.lowerBound) <= Int(last.upperBound) + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        guard merged.count > 1 else {
            guard let only = merged.first else { return .any }
            if only == 0...UInt16.max { return .any }
            return only.lowerBound == only.upperBound ? .single(only.lowerBound) : .range(only)
        }
        return .list(merged)
    }

    /// "80", "8000-8080", "20-30, 80, 443", "any" / "*" / "" biçimlerini okur; geçersizse nil.
    public static func parse(_ text: String) -> PortSpec? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).lowercased()
        if trimmed.isEmpty || trimmed == "any" || trimmed == "*" { return .any }
        var ranges: [ClosedRange<UInt16>] = []
        for item in trimmed.split(whereSeparator: { $0 == "," || $0 == " " }) {
            let parts = item.split(separator: "-", omittingEmptySubsequences: false)
            switch parts.count {
            case 1:
                guard let value = UInt16(parts[0]) else { return nil }
                ranges.append(value...value)
            case 2:
                guard let low = UInt16(parts[0]), let high = UInt16(parts[1]), low <= high else { return nil }
                ranges.append(low...high)
            default:
                return nil
            }
        }
        return ranges.isEmpty ? nil : from(ranges)
    }

    public var text: String {
        switch self {
        case .any: "any"
        case .single(let value): String(value)
        case .range(let range): "\(range.lowerBound)-\(range.upperBound)"
        case .list(let ranges):
            ranges.map { $0.lowerBound == $0.upperBound ? String($0.lowerBound) : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
        }
    }

    // Codable: `ClosedRange` için sade bir gösterim ("low-high").
    private enum CodingKeys: String, CodingKey { case port }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let text = try container.decode(String.self, forKey: .port)
        guard let parsed = PortSpec.parse(text) else {
            throw DecodingError.dataCorruptedError(forKey: .port, in: container, debugDescription: "Invalid port spec: \(text)")
        }
        self = parsed
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(text, forKey: .port)
    }
}

/// Karşı uç seçimi.
public enum RemoteSpec: Codable, Hashable, Sendable {
    /// Her adres.
    case any
    /// Yerel ağ (özel IP aralıkları, bağlantı-yerel ve kullanıcının eklediği aralıklar).
    case localNetwork
    /// Alan adı ve alt alan adları ("apple.com" → "www.apple.com" de uyar).
    case domain(String)
    /// Tam ana makine adı (alt alan adları uymaz).
    case host(String)
    /// Tek IP adresi (IPv4 ya da IPv6).
    case address(String)
    /// CIDR aralığı, ör. "10.0.0.0/8".
    case addressRange(String)
    /// Başlangıç–bitiş adres aralığı, ör. "10.0.0.5-10.0.0.90" (iki uç dahil).
    case addressSpan(String)
    /// Joker karakterli desen, ör. "api-*.example.com" ya da "85.140.*.*" (`HostPattern`).
    case pattern(String)
    /// Yayın (broadcast) ve çoğa gönderim (multicast) adresleri.
    case broadcastMulticast
    /// Yalnızca yayın adresleri.
    case broadcast
    /// Yalnızca çoğa gönderim adresleri.
    case multicast
    /// Bonjour (mDNS) grup adresleri.
    case bonjour

    /// Metin kutusundan okur: boş/any → `any`; CIDR ya da "a-b" → aralık; sayısal IP → adres; "*.alan" ya da alan →
    /// `domain`; başka yerinde `*` olan metin → desen; "=host" → tam ana makine. `local` → yerel ağ.
    public static func parse(_ text: String) -> RemoteSpec? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered.isEmpty || lowered == "any" || lowered == "*" { return .any }
        if lowered == "local" || lowered == "local network" { return .localNetwork }
        if lowered == "broadcast" { return .broadcast }
        if lowered == "multicast" { return .multicast }
        if lowered == "bonjour" || lowered == "mdns" { return .bonjour }
        if lowered == "broadcast/multicast" { return .broadcastMulticast }
        if lowered.contains("/"), IPAddress.parseCIDR(lowered) != nil { return .addressRange(lowered) }
        if IPAddress.parse(lowered) != nil { return .address(lowered) }
        if let span = IPAddress.parseSpan(lowered) { return .addressSpan(span.text) }
        if lowered.hasPrefix("=") {
            let host = String(lowered.dropFirst())
            return DomainName.isValid(host) ? .host(host) : nil
        }
        var domain = lowered
        if domain.hasPrefix("*.") { domain.removeFirst(2) }
        if domain.contains("*") { return HostPattern.isValid(lowered) ? .pattern(lowered) : nil }
        return DomainName.isValid(domain) ? .domain(domain) : nil
    }

    /// Kullanıcıya gösterilen değer (çevrilmeyen kısım); `any`, `localNetwork` ve `broadcastMulticast` için nil
    /// (onların adı yerelleştirilir).
    public var valueText: String? {
        switch self {
        case .any, .localNetwork, .broadcastMulticast, .broadcast, .multicast, .bonjour: nil
        case .domain(let value), .host(let value), .address(let value), .addressRange(let value), .addressSpan(let value), .pattern(let value): value
        }
    }
}

/// Kuralın ne kadar geçerli olduğu.
public enum RuleLifetime: String, Codable, CaseIterable, Sendable {
    case forever
    /// Süreç kapanana dek (geçici kural).
    case untilQuit
    /// Oturum kapanana ya da Mac yeniden başlayana dek (uzantı yeniden başlayınca silinir).
    case untilRestart
    /// Oturum kapanana dek (oturum kapanınca ya da Mac yeniden başlayınca silinir).
    case untilLogout
    case oneMinute
    case fiveMinutes
    case tenMinutes
    case fifteenMinutes
    case thirtyMinutes
    case oneHour
    case twoHours
    case oneDay
    case sevenDays
    case thirtyDays
    /// Kullanıcının dakika olarak girdiği süre; bitiş anı kuralın `expiresAt` alanındadır (bu türün sabit bir uzunluğu yok).
    case custom

    /// Hazır seçenekler (özel süre hariç): uyarı, ayarlar ve toplu düzenleme seçicileri bunları sunar.
    public static let presets: [RuleLifetime] = allCases.filter { $0 != .custom }
    /// Özel sürenin üst sınırı (dakika): bir yıl.
    public static let maxCustomMinutes = 365 * 24 * 60

    public var isTemporary: Bool { self != .forever }

    /// Mac açık kaldıkça geçerli olan oturum yaşamları (açılıştan önce oluşturulanlar silinir).
    public var isSession: Bool { self == .untilRestart || self == .untilLogout || self == .untilQuit }

    /// Süreli yaşamların uzunluğu (saniye); `forever`, `untilQuit`, `untilRestart`, `untilLogout` ve `custom` için nil.
    public var duration: TimeInterval? {
        switch self {
        case .forever, .untilQuit, .untilRestart, .untilLogout, .custom: nil
        case .oneMinute: 60
        case .fiveMinutes: 5 * 60
        case .tenMinutes: 10 * 60
        case .fifteenMinutes: 15 * 60
        case .thirtyMinutes: 30 * 60
        case .oneHour: 60 * 60
        case .twoHours: 2 * 60 * 60
        case .oneDay: 24 * 60 * 60
        case .sevenDays: 7 * 24 * 60 * 60
        case .thirtyDays: 30 * 24 * 60 * 60
        }
    }

    /// Süreli yaşamların bitiş anı.
    public func expiry(from date: Date) -> Date? {
        duration.map(date.addingTimeInterval)
    }
}

/// Kuralı kimin oluşturduğu.
public enum RuleOrigin: String, Codable, CaseIterable, Sendable {
    /// Kurallar penceresinden elle.
    case user
    /// Bağlantı uyarısından.
    case alert
    /// Ağ izleyicisinden.
    case monitor
    /// Uygulamanın kendi varsayılan kuralları (kilitli, silinemez).
    case factory
    /// Kimlik denetimi: kod imzası değişen programın bağlantılarını önlem olarak reddeden kural.
    case identityCheck
    /// Bir engel listesi ya da abone olunan kural grubu.
    case blocklist
}

/// Paravan'ın süzme davranışını tanımlayan tek kural.
public struct Rule: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var process: ProcessIdentity
    public var action: RuleAction
    public var direction: ConnectionDirection
    public var ipProtocol: IPProtocol
    public var ports: PortSpec
    /// Yerel bağlantı noktası (gelen bağlantılarda dinlenen bağlantı noktası, ör. 22 ya da 8000-8080).
    public var localPorts: PortSpec
    public var remote: RemoteSpec
    /// Aynı türden ek karşı uçlar ("a.com, b.com"); kural bunlardan herhangi birine uyar. Eski kurallarda yok (nil).
    public var extraRemotes: [RemoteSpec]?
    public var lifetime: RuleLifetime
    /// Süreli kuralın bitişi; `RuleLifetime.expiry` ile hesaplanır.
    public var expiresAt: Date?
    public var isEnabled: Bool
    /// Uyarıdan ya da engel listesinden gelen kurallar kullanıcı onaylayana dek mavi noktayla işaretlidir.
    public var isApproved: Bool
    /// Öncelikli kural: aynı özgüllükteki ötekilerden önce gelir.
    public var isPriority: Bool
    public var notes: String
    /// Kural bir bağlantıya uyunca bildirim gösterilsin mi (Ayarlar › Bildirimler'deki kural bildirimleri açıkken)?
    public var notifiesOnMatch: Bool
    /// Kural bir bağlantıya uyunca ses çalınsın mı?
    public var playsSoundOnMatch: Bool
    /// Kuralın bağlı olduğu profil; nil ise her profilde geçerli.
    public var profileID: UUID?
    /// Engel listesi / kural grubu kimliği (`RuleOrigin.blocklist`).
    public var groupID: UUID?
    /// Kullanıcının yerel kural grubu (`RuleFolder`); nil ise grupsuz. Gruplar yalnızca düzen içindir, eşleşmeyi etkilemez.
    public var folderID: UUID?
    public var origin: RuleOrigin
    public var createdAt: Date
    public var lastUsedAt: Date?
    public var useCount: Int
    /// Aracı süreç koşulu: kural yalnızca bağlantıyı bu yardımcı süreç açtığında uyar (nil: koşul yok).
    public var via: ProcessIdentity?
    /// Süreç kimliğinin denetlenme düzeyi.
    public var identityLevel: IdentityLevel
    /// Son değiştirilme anı (kullanıcı düzenleyince; eski kurallarda yok).
    public var modifiedAt: Date?
    /// Bildirim ve ses hangi kararda: nil ikisinde de, `.allow` yalnızca izinde, `.deny` yalnızca retteki.
    public var notifyOn: RuleAction?
    /// Kural eşleşince çalınacak sistem sesi; nil ise karara göre varsayılan (Pop / Basso).
    public var soundName: String?
    /// Kullanıcı koşulu: kural yalnızca süreç bu kullanıcıyla çalışırken uyar (nil: her kullanıcı).
    public var user: String?
    /// Kural, programın başlattığı süreçlere (ve onların başlattıklarına) da uyar; atalar kod imzasıyla eşlenir.
    /// Eski kurallarda yok (false).
    public var includesChildren: Bool

    public init(
        id: UUID = UUID(), process: ProcessIdentity, action: RuleAction, direction: ConnectionDirection = .outgoing,
        ipProtocol: IPProtocol = .any, ports: PortSpec = .any, localPorts: PortSpec = .any, remote: RemoteSpec = .any,
        lifetime: RuleLifetime = .forever, isEnabled: Bool = true, isApproved: Bool = true, isPriority: Bool = false, notes: String = "",
        notifiesOnMatch: Bool = false, playsSoundOnMatch: Bool = false, profileID: UUID? = nil, groupID: UUID? = nil,
        origin: RuleOrigin = .user, createdAt: Date = Date(), lastUsedAt: Date? = nil, useCount: Int = 0,
        via: ProcessIdentity? = nil, user: String? = nil, identityLevel: IdentityLevel = .signature, includesChildren: Bool = false
    ) {
        self.id = id
        self.includesChildren = includesChildren
        self.identityLevel = identityLevel
        self.via = via.map { identity in
            var copy = identity
            copy.hasSignatureIssue = nil
            copy.signatureProblem = nil
            if !copy.isAdHocSigned { copy.codeHash = nil }
            return copy
        }
        let trimmedUser = user?.trimmingCharacters(in: .whitespaces)
        self.user = trimmedUser?.isEmpty == false ? trimmedUser : nil
        // Gözlemden gelen durum bilgisi (imza sorunu) kural kimliğine taşınmaz. Kod sağlaması yalnızca ad-hoc imzalı
        // programlarda kalır: kural o derlemeye bağlanır (yeniden derlenen program kurala uymaz).
        var identity = process
        identity.hasSignatureIssue = nil
        identity.signatureProblem = nil
        if !identity.isAdHocSigned { identity.codeHash = nil }
        self.process = identity
        self.action = action
        self.direction = direction
        self.ipProtocol = ipProtocol
        self.ports = ports
        self.localPorts = localPorts
        self.remote = remote
        self.lifetime = lifetime
        self.isEnabled = isEnabled
        self.isApproved = isApproved
        self.isPriority = isPriority
        self.notes = notes
        self.notifiesOnMatch = notifiesOnMatch
        self.playsSoundOnMatch = playsSoundOnMatch
        self.profileID = profileID
        self.groupID = groupID
        self.origin = origin
        // Tarihler milisaniyeye yuvarlanır: belgeye yazılıp okunan kural özgün kurala eşit kalır.
        self.createdAt = PreciseDate.rounded(createdAt)
        self.expiresAt = lifetime.expiry(from: self.createdAt)
        self.lastUsedAt = lastUsedAt.map(PreciseDate.rounded)
        self.useCount = useCount
    }

    /// Fabrika kuralları değiştirilemez ve silinemez.
    public var isLocked: Bool { origin == .factory }

    /// Kuralın bütün karşı uçları: önce ana karşı uç, sonra ekler.
    public var remotes: [RemoteSpec] { [remote] + (extraRemotes ?? []) }

    /// Karşı uçları bir listeden ayarlar: ilki ana karşı uç, kalanlar ek (yinelenenler atılır; boşsa "her yer").
    public mutating func setRemotes(_ list: [RemoteSpec]) {
        var unique: [RemoteSpec] = []
        for item in list where !unique.contains(item) { unique.append(item) }
        remote = unique.first ?? .any
        extraRemotes = unique.count > 1 ? Array(unique.dropFirst()) : nil
    }

    /// Özel süreyi ayarlar: kural `date` anından `minutes` dakika sonra biter (1 … `maxCustomMinutes`; dışındaysa false).
    @discardableResult
    public mutating func setCustomLifetime(minutes: Int, from date: Date = Date()) -> Bool {
        guard (1...RuleLifetime.maxCustomMinutes).contains(minutes) else { return false }
        lifetime = .custom
        expiresAt = PreciseDate.rounded(date.addingTimeInterval(TimeInterval(minutes) * 60))
        return true
    }

    /// Süreli kuralın süresi dolmuş mu?
    public func isExpired(at date: Date = Date()) -> Bool {
        // Bitiş anı olmayan süreli kural (özel ya da hazır süre) dolmuş sayılır: süreli diye yazılmış bir kural
        // sessizce kalıcı olmaz.
        guard let expiresAt else { return lifetime == .custom || lifetime.duration != nil }
        return expiresAt <= date
    }

    /// Kural `date` anında geçerli mi: açık, süresi dolmamış ve (verilmişse) etkin profilde.
    public func isActive(at date: Date = Date(), profileID activeProfile: UUID? = nil) -> Bool {
        guard isEnabled, !isExpired(at: date) else { return false }
        if let profileID { return profileID == activeProfile }
        return true
    }

    /// Eşitlik denetimi için anlamlı alanlar (kimlik, sayaçlar ve notlar dışarıda): iki kural aynı şeyi mi söylüyor?
    public struct Signature: Hashable, Sendable {
        public let processKey: String
        public let action: RuleAction
        public let direction: ConnectionDirection
        public let ipProtocol: IPProtocol
        public let ports: PortSpec
        public let localPorts: PortSpec
        public let remote: RemoteSpec
        public let extraRemotes: [RemoteSpec]
        public let profileID: UUID?
        /// Ad-hoc kurallarda derleme (CDHash); aynı tanımlayıcının farklı derlemeleri ayrı kuraldır.
        public let codeHash: String?
        public let viaKey: String?
        public let user: String?
        public let identityLevel: IdentityLevel
        public let includesChildren: Bool
    }

    public var signature: Signature {
        Signature(
            processKey: process.matchKey, action: action, direction: direction, ipProtocol: ipProtocol, ports: ports,
            localPorts: localPorts, remote: remote, extraRemotes: extraRemotes ?? [], profileID: profileID, codeHash: process.codeHash, viaKey: via?.matchKey, user: user,
            identityLevel: identityLevel, includesChildren: includesChildren
        )
    }

    // MARK: - Codable (geriye dönük uyumluluk)

    private enum CodingKeys: String, CodingKey {
        case id, process, action, direction, ipProtocol, ports, localPorts, remote, lifetime, expiresAt, isEnabled, isApproved
        case isPriority, notes, notifiesOnMatch, playsSoundOnMatch, profileID, groupID, origin, createdAt, lastUsedAt, useCount
        case via, user, identityLevel, modifiedAt, notifyOn, soundName, extraRemotes, folderID, includesChildren
    }

    /// Eski dosyalarda bulunmayan alanlar varsayılanlarını alır; yeni alanlar eklenirken eskiler silinmez.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        process = try container.decode(ProcessIdentity.self, forKey: .process)
        action = try container.decode(RuleAction.self, forKey: .action)
        direction = try container.decodeIfPresent(ConnectionDirection.self, forKey: .direction) ?? .outgoing
        ipProtocol = try container.decodeIfPresent(IPProtocol.self, forKey: .ipProtocol) ?? .any
        ports = try container.decodeIfPresent(PortSpec.self, forKey: .ports) ?? .any
        localPorts = try container.decodeIfPresent(PortSpec.self, forKey: .localPorts) ?? .any
        remote = try container.decodeIfPresent(RemoteSpec.self, forKey: .remote) ?? .any
        lifetime = try container.decodeIfPresent(RuleLifetime.self, forKey: .lifetime) ?? .forever
        expiresAt = try container.decodeIfPresent(Date.self, forKey: .expiresAt)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isApproved = try container.decodeIfPresent(Bool.self, forKey: .isApproved) ?? true
        isPriority = try container.decodeIfPresent(Bool.self, forKey: .isPriority) ?? false
        notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        notifiesOnMatch = try container.decodeIfPresent(Bool.self, forKey: .notifiesOnMatch) ?? false
        playsSoundOnMatch = try container.decodeIfPresent(Bool.self, forKey: .playsSoundOnMatch) ?? false
        profileID = try container.decodeIfPresent(UUID.self, forKey: .profileID)
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        origin = try container.decodeIfPresent(RuleOrigin.self, forKey: .origin) ?? .user
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        useCount = max(0, try container.decodeIfPresent(Int.self, forKey: .useCount) ?? 0)
        via = try container.decodeIfPresent(ProcessIdentity.self, forKey: .via)
        user = try container.decodeIfPresent(String.self, forKey: .user)
        identityLevel = try container.decodeIfPresent(IdentityLevel.self, forKey: .identityLevel) ?? .signature
        modifiedAt = try container.decodeIfPresent(Date.self, forKey: .modifiedAt)
        notifyOn = try container.decodeIfPresent(RuleAction.self, forKey: .notifyOn)
        soundName = try container.decodeIfPresent(String.self, forKey: .soundName)
        extraRemotes = try container.decodeIfPresent([RemoteSpec].self, forKey: .extraRemotes).flatMap { $0.isEmpty ? nil : $0 }
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        includesChildren = try container.decodeIfPresent(Bool.self, forKey: .includesChildren) ?? false
        expiresAt = Self.sanitizedExpiry(expiresAt, lifetime: lifetime, createdAt: createdAt)
        // Fabrika kuralının kapsamı dosyadan değil güncel tanımından gelir: eski belgelerdeki fabrika kuralları yeni
        // tanıma taşınır, elle genişletilmiş (ya da öncelik verilmiş) bir fabrika kuralı tanımına geri döner. Tanımı
        // olmayan "fabrika" kuralı kullanıcı kuralına iner (`FactoryRules.demotedIfUnknown`).
        if origin == .factory { self = FactoryRules.canonical(FactoryRules.demotedIfUnknown(self)) }
    }

    /// Dosyadan okunan bitiş anı, yaşam türünün izin verdiği en geç ana çekilir: hazır süreli kural "şimdi + süre"den,
    /// özel süreli kural "şimdi + bir yıl"dan geç bitemez (elle yazılmış ya da içe aktarılmış bir dosya süreli kuralı
    /// kalıcıya çeviremez). Bitiş anı yazılmamış hazır süreli kuralın bitişi oluşturulma anından hesaplanır (gelecekteki
    /// bir oluşturulma anı şimdi sayılır). Uygulamanın kendi yazdığı kurallar bu sınırların içindedir ve değişmez.
    static func sanitizedExpiry(_ expiresAt: Date?, lifetime: RuleLifetime, createdAt: Date, now: Date = Date()) -> Date? {
        let limit: TimeInterval
        if let duration = lifetime.duration {
            limit = duration
        } else if lifetime == .custom {
            limit = TimeInterval(RuleLifetime.maxCustomMinutes) * 60
        } else {
            return expiresAt
        }
        // Saat kayması ve yuvarlama payı.
        let latest = now.addingTimeInterval(limit + 60)
        guard let expiresAt else {
            guard lifetime != .custom else { return nil }
            return PreciseDate.rounded(min(createdAt, now).addingTimeInterval(limit))
        }
        return expiresAt > latest ? PreciseDate.rounded(now.addingTimeInterval(limit)) : expiresAt
    }
}

/// Alan adı yardımcıları.
public enum DomainName {
    /// RFC 1123'e yakın bir denetim: harf, rakam, tire ve nokta; etiketler tireyle başlayıp bitmez; en az bir nokta
    /// gerekmez ("localhost" geçerli).
    public static func isValid(_ name: String) -> Bool {
        let lowered = name.lowercased()
        guard !lowered.isEmpty, lowered.count <= 253, !lowered.hasPrefix("."), !lowered.hasSuffix(".") else { return false }
        for label in lowered.split(separator: ".", omittingEmptySubsequences: false) {
            guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
            guard label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return false }
        }
        return true
    }

    /// `host`, `domain`in kendisi ya da bir alt alan adı mı?
    public static func host(_ host: String, isUnder domain: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")), d = domain.lowercased()
        return h == d || h.hasSuffix("." + d)
    }

    /// "www.cdn.apple.com" → "apple.com". Kamuya açık son ek listesi taşınmaz; iki etiketli kısa son ekler
    /// ("co.uk", "com.tr") için üç etiket alınır.
    public static func registrableDomain(_ host: String) -> String {
        // IP adresi alan adı değildir: "1.2.3.4" için "3.4" üretilmez.
        if IPAddress.parse(host) != nil { return host.lowercased() }
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        // Yanlış eşleşme kuralı daraltır (üç etiket), eksik eşleşme genişletir (bütün bir kamu son eki): liste bu yüzden
        // cömert tutulur.
        let secondLevel = [
            "co", "com", "org", "net", "gov", "edu", "ac", "mil", "gen", "web", "info", "k12", "bel", "pol", "av", "dr", "tv", "name", "biz", "tel",
            "or", "ne", "go", "ad", "ed", "gr", "lg", "sch", "me", "ltd", "plc", "nhs", "nom", "id", "ind", "res", "asn",
        ]
        if labels[labels.count - 2].count <= 3, secondLevel.contains(labels[labels.count - 2]), labels[labels.count - 1].count == 2 {
            return labels.suffix(3).joined(separator: ".")
        }
        return labels.suffix(2).joined(separator: ".")
    }
}
