// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// En sık görülen macOS servisleri için Paravan'ın kendi kısa açıklamaları: servis ne yapar ve reddedilirse ne olur.
/// Apple bu süreçler için bağlantı açıklaması (Internet Access Policy) dağıtmaz; açıklama yalnızca Apple'ın imzaladığı
/// (platform) süreçlere, çalıştırılabilir dosya adına göre uygulanır.
public enum AppleServices {
    public static let explanations: [String: LKey] = [
        "apsd": .appleServicePush,
        "trustd": .appleServiceTrust,
        "nsurlsessiond": .appleServiceURLSession,
        "cloudd": .appleServiceCloudKit,
        "bird": .appleServiceCloudDrive,
        "mDNSResponder": .appleServiceDNS,
        "softwareupdated": .appleServiceSoftwareUpdate,
        "akd": .appleServiceAppleAccount,
        "identityservicesd": .appleServiceIDS,
        "locationd": .appleServiceLocation,
        "timed": .appleServiceTime,
        "mobileassetd": .appleServiceMobileAsset,
        "parsecd": .appleServiceSuggestions,
        "assistantd": .appleServiceSiri,
        "rapportd": .appleServiceRapport,
        "sharingd": .appleServiceSharing,
        "nsurlstoraged": .appleServiceURLStorage,
        "accountsd": .appleServiceAccounts,
        "storedownloadd": .appleServiceStoreDownload,
        "appstoreagent": .appleServiceAppStoreAgent,
        "CalendarAgent": .appleServiceCalendar,
        "AddressBookSourceSync": .appleServiceContacts,
        "imagent": .appleServiceMessages,
        "avconferenced": .appleServiceFaceTime,
        "syspolicyd": .appleServiceGatekeeper,
        "com.apple.WebKit.Networking": .appleServiceWebKit,
        "geod": .appleServiceMaps,
        "suggestd": .appleServiceSuggestD,
        "triald": .appleServiceTrial,
        "adprivacyd": .appleServiceAdPrivacy,
    ]

    public static func explanation(for process: ProcessIdentity) -> LKey? {
        guard process.isAppleSystem, !process.path.isEmpty else { return nil }
        return explanations[URL(fileURLWithPath: process.path).lastPathComponent]
    }
}
