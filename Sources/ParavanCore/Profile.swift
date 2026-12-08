// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Kural profili ("Ev", "İş", "Kafe"): kurallar bir profile bağlanabilir, yalnızca o profil etkinken geçerli olur.
public struct Profile: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var systemImage: String
    public var createdAt: Date
    /// Profil etkinleşince geçilecek çalışma kipi (ör. sunumda Sessiz İzin); nil: kip değişmez.
    public var operationMode: OperationMode?

    public init(id: UUID = UUID(), name: String, systemImage: String = "person.crop.circle", createdAt: Date = Date(), operationMode: OperationMode? = nil) {
        self.id = id
        self.name = name
        self.systemImage = systemImage
        self.createdAt = createdAt
        self.operationMode = operationMode
    }

    private enum CodingKeys: String, CodingKey { case id, name, systemImage, createdAt, operationMode }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        systemImage = try container.decodeIfPresent(String.self, forKey: .systemImage) ?? "person.crop.circle"
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        operationMode = try container.decodeIfPresent(OperationMode.self, forKey: .operationMode)
    }
}

/// Bilinen bir ağ ve otomatik profil değişiminde (APS) etkinleştirilecek profil.
public struct NetworkAssignment: Codable, Identifiable, Hashable, Sendable {
    /// Ağın kimliği (`NetworkIdentity`): yönlendiricinin MAC adresine (yoksa erişim noktasının BSSID'sine) bağlıdır.
    /// Eski sürümlerin yalnızca SSID'ye ya da yönlendirici IP'sine dayanan kimlikleri hiçbir ağla eşleşmez.
    public var id: String
    public var displayName: String
    /// nil: bu ağda profil değiştirme ("profilsiz" kalır).
    public var profileID: UUID?
    public var lastSeen: Date
    /// "Hiçbir şey yapma": bu ağa katılınca etkin profil olduğu gibi kalır ve bir daha sorulmaz (eski dosyalarda yok).
    public var keepsCurrentProfile: Bool?
    /// Ağa son katılındığında Mac'in yaklaşık konumu (Konum Servisleri açıksa; eski dosyalarda yok).
    public var latitude: Double?
    public var longitude: Double?

    public init(id: String, displayName: String, profileID: UUID?, lastSeen: Date = Date(), keepsCurrentProfile: Bool = false, latitude: Double? = nil, longitude: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.id = id
        self.displayName = displayName
        self.profileID = profileID
        self.lastSeen = lastSeen
        self.keepsCurrentProfile = keepsCurrentProfile ? true : nil
    }
}

/// Bilinmeyen bir ağa katılınca ne yapılacağı.
public enum UnknownNetworkPolicy: String, Codable, CaseIterable, Sendable {
    case ask
    case keepCurrent
    case deactivateProfile
    /// Bilinmeyen ağda `ProfileSwitching.unknownNetworkProfileID` profili etkinleştirilir.
    case activateProfile
}

/// Otomatik profil değişimi ayarları ve bilinen ağlar.
public struct ProfileSwitching: Codable, Hashable, Sendable {
    public var isEnabled: Bool
    public var unknownNetworkPolicy: UnknownNetworkPolicy
    public var assignments: [NetworkAssignment]
    /// `activateProfile` politikasının profili (eski belgelerde yok).
    public var unknownNetworkProfileID: UUID?
    /// Ayarlardaki anahtar: ağa göre değişimin kendiliğinden etkinleştirdiği profilin kimliği. Etkin profil bu değilse
    /// elle seçilmiştir. Komut satırı aracı da profili değiştirince bu ayarı siler.
    public static let automaticProfileKey = "automaticProfileID"

    public init(isEnabled: Bool = false, unknownNetworkPolicy: UnknownNetworkPolicy = .ask, assignments: [NetworkAssignment] = []) {
        self.isEnabled = isEnabled
        self.unknownNetworkPolicy = unknownNetworkPolicy
        self.assignments = assignments
    }

    /// Ağa katılınca etkinleştirilecek profil: bilinen ağsa ataması; değilse politikaya göre nil (bilinmeyen) ya da
    /// `current` (koru). `.some(nil)`: profilsiz; `nil`: bilinmeyen ağ, karar sorulmalı.
    public func profile(forNetwork id: String, current: UUID?) -> UUID?? {
        if let assignment = assignments.first(where: { $0.id == id }) {
            return assignment.keepsCurrentProfile == true ? .some(current) : .some(assignment.profileID)
        }
        switch unknownNetworkPolicy {
        case .ask: return nil
        case .keepCurrent: return .some(current)
        case .deactivateProfile: return .some(nil)
        case .activateProfile: return .some(unknownNetworkProfileID)
        }
    }
}

/// Bağlı ağın kimliği. Profil değişimi bu kimliğe göre yapıldığından kimlik, taklit edilmesi kolay değerlere (yalnızca
/// SSID ya da yönlendiricinin IP adresi: aynı adlı sahte bir erişim noktası ya da her evdeki 192.168.1.1) dayanmaz;
/// yönlendiricinin MAC adresine, o okunamıyorsa erişim noktasının BSSID'sine bağlanır. İkisi de bilinmiyorsa ağ
/// kimliksizdir: profil kendiliğinden değişmez.
public enum NetworkIdentity {
    /// Kimlik ve görünen ad. `id` nil ise ağ doğrulanamadı.
    public struct Result: Equatable, Sendable {
        public var id: String?
        public var name: String

        public init(id: String?, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// - Parameters:
    ///   - isWiFi: arayüz Wi-Fi mi?
    ///   - typeName: görünen arayüz türü ("Wi-Fi", "Ethernet").
    ///   - ssid, bssid: Konum izni yoksa nil.
    ///   - router: IPv4 varsayılan ağ geçidi (görünen ad için).
    ///   - routerMAC: ağ geçidinin MAC adresi (ARP tablosundan).
    public static func identify(isWiFi: Bool, typeName: String, ssid: String?, bssid: String?, router: String?, routerMAC: String?) -> Result {
        let ssid = (ssid ?? "").isEmpty ? nil : ssid
        let fallbackName = "\(typeName) (\(router ?? "-"))"
        let name = isWiFi ? (ssid ?? fallbackName) : fallbackName
        let anchor: String
        if let mac = routerMAC.flatMap(ArpTable.normalizedMAC) {
            anchor = mac
        } else if isWiFi, let station = bssid.flatMap(ArpTable.normalizedMAC) {
            anchor = "bssid=" + station
        } else {
            return Result(id: nil, name: name)
        }
        // Çapa önde, serbest metin (SSID) sonda: SSID ne içerirse içersin başka bir ağın kimliğine dönüşemez. Eski
        // kimlikler "wifi:" ve "iface:" ile başlar; yenileri "wifi@" ve "iface@" ile.
        return Result(id: isWiFi ? "wifi@\(anchor):\(ssid ?? "")" : "iface@\(anchor)", name: name)
    }

    /// Eski sürümlerin kimliği mi (yalnızca SSID ya da arayüz adı + yönlendirici IP'si)? Böyle bir atama artık hiçbir
    /// ağla eşleşmez; ağa yeniden katılınca kullanıcı profili bir kez daha seçer.
    public static func isLegacy(_ id: String) -> Bool {
        id.hasPrefix("wifi:") || id.hasPrefix("iface:")
    }

    /// Yeni kimliğin yerini aldığı eski Wi-Fi kimliği ("wifi:<SSID>"); kablolu ağlarda ve SSID bilinmiyorsa nil.
    public static func legacyID(replacedBy id: String) -> String? {
        guard id.hasPrefix("wifi@") else { return nil }
        // Çapa sabit uzunluktadır: MAC 17 karakter, BSSID çapası "bssid=" + 17 karakter; ardından ":" ve SSID gelir.
        let body = id.dropFirst("wifi@".count)
        let length = body.hasPrefix("bssid=") ? "bssid=".count + 17 : 17
        guard body.count > length + 1 else { return nil }
        let separator = body.index(body.startIndex, offsetBy: length)
        guard body[separator] == ":" else { return nil }
        return "wifi:" + body[body.index(after: separator)...]
    }

    /// `arp -an` çıktısından ağ geçidinin MAC adresi: adres ve (biliniyorsa) arayüz eşleşmelidir; aynı ağ geçidi
    /// adresi birden çok arayüzde görülebilir.
    public static func gatewayMAC(arpOutput: String, router: String, interface: String?) -> String? {
        for line in arpOutput.split(whereSeparator: \.isNewline) {
            // "? (192.168.1.1) at 3c:22:fb:1:2:3 on en0 ifscope [ethernet]"
            guard let open = line.firstIndex(of: "("), let close = line.firstIndex(of: ")"), open < close,
                  line[line.index(after: open)..<close] == router else { continue }
            let fields = line[line.index(after: close)...].split(separator: " ")
            guard fields.count >= 2, fields[0] == "at", let mac = ArpTable.normalizedMAC(String(fields[1])) else { continue }
            // Arayüz istenmişse girdi o arayüzde olmalıdır; arayüzü yazılmamış girdi başka bir ağa ait olabilir.
            if let interface {
                guard let on = fields.firstIndex(of: "on"), on + 1 < fields.count, fields[on + 1] == interface else { continue }
            }
            return mac
        }
        return nil
    }
}
