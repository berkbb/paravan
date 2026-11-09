// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    /// Bağlantının hizmet kategorisi (web, e-posta …); bilinmiyorsa nil.
    func serviceCategory(for record: ConnectionRecord) -> ServiceCategory? {
        ServiceCategory.category(of: serviceName(for: record))
    }

    func categoryTitle(_ category: ServiceCategory?) -> String {
        guard let category else { return t(.categoryOther) }
        return t(category.titleKey)
    }
}

extension AppModel {
    func addressKindTitle(_ kind: AddressKind) -> String {
        switch kind {
        case .thisNetwork: t(.addressKindThisNetwork)
        case .privateUse: t(.addressKindPrivateUse)
        case .carrierGradeNAT: t(.addressKindCarrierGradeNAT)
        case .loopback: t(.addressKindLoopback)
        case .linkLocal: t(.addressKindLinkLocal)
        case .protocolAssignments: t(.addressKindProtocolAssignments)
        case .documentation: t(.addressKindDocumentation)
        case .benchmarking: t(.addressKindBenchmarking)
        case .multicast: t(.addressKindMulticast)
        case .reserved: t(.addressKindReserved)
        case .broadcast: t(.addressKindBroadcast)
        case .unspecified: t(.addressKindUnspecified)
        case .ipv4Mapped: t(.addressKindIpv4Mapped)
        case .nat64: t(.addressKindNat64)
        case .discardOnly: t(.addressKindDiscardOnly)
        case .orchid: t(.addressKindOrchid)
        case .uniqueLocal: t(.addressKindUniqueLocal)
        case .siteLocal: t(.addressKindSiteLocal)
        }
    }

    /// "Operatör NAT'ı (CGNAT) · 100.64.0.0/10"; olağan internet adresiyse nil.
    func addressKindText(for address: String) -> String? {
        AddressKind.classify(address).map { addressKindTitle($0.kind) + " · " + $0.range }
    }
}

extension ServiceCategory {
    var titleKey: LKey {
        switch self {
        case .web: .categoryWeb
        case .email: .categoryEmail
        case .chat: .categoryChat
        case .media: .categoryMedia
        case .files: .categoryFiles
        case .storage: .categoryStorage
        case .database: .categoryDatabase
        case .remote: .categoryRemote
        case .management: .categoryManagement
        case .discovery: .categoryDiscovery
        case .network: .categoryNetwork
        case .vpn: .categoryVpn
        case .identity: .categoryIdentity
        case .printing: .categoryPrinting
        case .gaming: .categoryGaming
        case .security: .categorySecurity
        case .development: .categoryDevelopment
        case .middleware: .categoryMiddleware
        case .licensing: .categoryLicensing
        case .industrial: .categoryIndustrial
        }
    }
}
