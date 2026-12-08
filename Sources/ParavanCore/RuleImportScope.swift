// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Dışarıdan gelen kuralların (içe aktarma, kural grubu, yedekten geri yükleme) kapsam denetimleri. Saf fonksiyonlar:
/// uygulama ve `paravan-cli` aynı denetimleri uygular.
extension RuleOperations {
    /// İçe aktarılan ya da indirilen (kural grubu) kuralın kapsamı: süreç ve aracı süreç kimliği `importedIdentity` ile
    /// denetlenir, "yalnızca kod tanımlayıcısı" düzeyi imza düzeyine döner (gevşek düzeyi kullanıcı düzenleyicide
    /// onaylayarak seçer) ve fazla geniş klasörün kuralı alınmaz (klasör kuralı içindeki her programa imzası
    /// denetlenmeden uyar). Kural güvenle eşlenemiyorsa nil. Köken, grup ve onay çağıranın işidir.
    static func importedScope(_ rule: Rule, homePath: String = NSHomeDirectory()) -> Rule? {
        var rule = rule
        guard let process = importedIdentity(rule.process) else { return nil }
        rule.process = process
        if let via = rule.via {
            guard let checked = importedIdentity(via) else { return nil }
            rule.via = checked
        }
        if rule.identityLevel == .codeIdentifier { rule.identityLevel = .signature }
        if rule.identityLevel == .folder {
            // Dosya başka bir Mac'ten gelebilir: yol bir kullanıcı klasörünün içindeyse o klasörün geniş alt klasörleri
            // ("/Users/ad/Library") de reddedilir, yalnızca bu Mac'teki kullanıcınınkiler değil.
            let components = ProcessIdentity.pathComponents(rule.process.path)
            let ownerHome = components.count >= 2 && components[0] == "Users" ? "/Users/" + components[1] : homePath
            if isTooBroadFolder(rule.process.path, homePath: homePath) || isTooBroadFolder(rule.process.path, homePath: ownerHome) { return nil }
        }
        return rule
    }

    /// Klasör bir kural için fazla geniş mi: kök, tek bileşenli üst düzey klasörler ("/Applications", "/Users",
    /// "/private" …), kullanıcı klasörleri ve bağlı bölümlerin kökleri ("/Volumes/Yedek"), geniş sistem klasörleri ve
    /// kullanıcı klasörünün geniş alt klasörleri. Yol bileşen bileşen okunur (klasör kuralının eşleşmesi gibi): fazladan
    /// ya da sondaki "/" denetimi atlatmaz.
    public static func isTooBroadFolder(_ path: String, homePath: String) -> Bool {
        let components = ProcessIdentity.pathComponents(path)
        let resolved = "/" + components.joined(separator: "/")
        if components.count <= 1 || resolved == homePath { return true }
        if components.count == 2, components[0] == "Users" || components[0] == "Volumes" { return true }
        return broadFolders.contains(resolved) || broadHomeFolders.contains { resolved == homePath + $0 }
    }

    /// Üst düzey olmasa da bir kural için fazla geniş sistem klasörleri.
    public static let broadFolders: Set<String> = [
        "/private/var", "/private/tmp", "/private/var/tmp", "/private/etc", "/private/var/folders",
        "/usr/bin", "/usr/sbin", "/usr/libexec", "/usr/local",
        "/System/Applications", "/System/Library", "/System/Volumes", "/System/Volumes/Data",
    ]

    /// Kullanıcı klasörünün içinde fazla geniş olanlar.
    public static let broadHomeFolders = ["/Applications", "/Library"]

    /// Yedekten geri yüklenecek belge. Yedek dosyası elle düzenlenebilir; içe aktarmanın attığı kökenler burada da
    /// sınanır: ret olmayan "kimlik denetimi" kuralı önceliği alamaz, onaysız kullanıcı kuralına iner; listesi aynı
    /// belgede olmayan "engel listesi" kuralı (hiçbir listede görünmez, kullanıcı göremez ve silemez) alınmaz.
    /// Bu Mac'in kendi yedeğinde ikisi de olmaz: kimlik denetimi kuralları rettir, liste girdileri listeleriyle yazılır.
    public static func restorable(_ document: RuleDocument) -> RuleDocument {
        var document = document
        let lists = Set(document.blocklists.map(\.id))
        document.rules = document.rules.compactMap { rule in
            switch rule.origin {
            case .identityCheck where rule.action != .deny:
                var rule = rule
                rule.origin = .user
                rule.isApproved = false
                return rule
            case .blocklist:
                guard let list = rule.groupID, lists.contains(list) else { return nil }
                return rule
            default:
                return rule
            }
        }
        return document
    }
}
