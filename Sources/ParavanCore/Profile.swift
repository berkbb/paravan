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
    /// Ağın kimliği: Wi-Fi SSID'si ya da kablolu ağ için yönlendiricinin MAC adresi / arayüz adı.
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
