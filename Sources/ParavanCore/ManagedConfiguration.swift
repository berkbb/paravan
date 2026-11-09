// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Kuruluşun yapılandırma profiliyle (MDM, `com.babadogantech.paravan` alanı) zorunlu kıldığı ayarlar. macOS zorunlu
/// değerleri `UserDefaults` üzerinden verir (`objectIsForced`); kullanıcı bunları değiştiremez.
public struct ManagedConfiguration: Sendable {
    /// Zorunlu tutulabilen ayar anahtarları (uygulamanın tercih anahtarlarıyla aynı).
    public static let operationMode = "operationMode"
    public static let filterEnabled = "filterEnabled"
    public static let lockEditing = "securityLockEditing"
    public static let denyUnsigned = "securityDenyUnsigned"
    public static let verifyServerNames = "securityVerifyServerNames"
    /// Dağıtılan kural grupları ve engel listeleri: https adresleri dizisi.
    public static let ruleGroups = "ManagedRuleGroups"

    public let forcedKeys: Set<String>
    public let ruleGroupURLs: [URL]

    public init(forcedKeys: Set<String>, ruleGroupURLs: [URL]) {
        self.forcedKeys = forcedKeys
        self.ruleGroupURLs = ruleGroupURLs
    }

    public init(defaults: UserDefaults) {
        let keys = [Self.operationMode, Self.filterEnabled, Self.lockEditing, Self.denyUnsigned, Self.verifyServerNames, Self.ruleGroups]
        forcedKeys = Set(keys.filter { defaults.objectIsForced(forKey: $0) })
        let urls = forcedKeys.contains(Self.ruleGroups) ? (defaults.stringArray(forKey: Self.ruleGroups) ?? []) : []
        ruleGroupURLs = urls.compactMap(URL.init(string:)).filter { $0.scheme?.lowercased() == "https" }
    }

    public var isEmpty: Bool { forcedKeys.isEmpty }

    public func isManaged(_ key: String) -> Bool { forcedKeys.contains(key) }

    /// Listeyi dağıtılan adreslere uydurur: eksikleri ekler (yönetilen kural grubu), artık dağıtılmayan yönetilen
    /// listeleri kaldırır. Kaldırılan listelerin kimlikleri döner (kuralları da silinmeli).
    public func reconcile(_ blocklists: inout [Blocklist]) -> (added: Int, removed: Set<UUID>) {
        var removed: Set<UUID> = []
        for list in blocklists where list.isManaged && !ruleGroupURLs.contains(list.url) { removed.insert(list.id) }
        blocklists.removeAll { removed.contains($0.id) }
        var added = 0
        for url in ruleGroupURLs {
            if let index = blocklists.firstIndex(where: { $0.url == url }) {
                blocklists[index].isManaged = true
                blocklists[index].isEnabled = true
            } else {
                blocklists.append(Blocklist(name: url.host() ?? url.absoluteString, url: url, isManaged: true))
                added += 1
            }
        }
        return (added, removed)
    }
}
