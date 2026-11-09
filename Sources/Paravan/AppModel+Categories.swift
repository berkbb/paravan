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
