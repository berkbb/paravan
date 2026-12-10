// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Uygulamaların bağlantı açıklamaları (Internet Access Policy)

    /// Sürecin kendi paketindeki politika; yalnızca imzası geçerli kodda gösterilir. İmza ana iş parçacığının dışında
    /// denetlenir: sonuç gelene dek nil döner (açıklama ve rozet sonuç gelince belirir). Sonuç, dayandığı dosyalar
    /// değişene dek önbelleklidir (`SignatureLookups`).
    func accessPolicy(for process: ProcessIdentity) -> InternetAccessPolicy? {
        guard !process.path.isEmpty, case .some(var policy) = SignatureLookups.shared.policy(path: process.path, language: settings.languageCode)
        else { return nil }
        // Geliştirici adı Paravan'ın kendi açıklamalarının kaynak etiketini taklit edemez.
        if let developer = policy?.developerName, isBuiltinSourceLabel(developer) { policy?.developerName = nil }
        // Apple servisleri açıklama dağıtmaz: sık görülenler için Paravan'ın kendi açıklaması kullanılır.
        if policy == nil, let explanation = AppleServices.explanation(for: process) {
            policy = InternetAccessPolicy(developerName: t(.iapBuiltinSource), applicationDescription: t(explanation), website: nil, connections: [], services: [])
        }
        return policy
    }

    /// Ad, Paravan'ın yerleşik açıklama etiketiyle (herhangi bir dilde) aynı mı? Boşluk ve görünmez karakterler
    /// temizlendikten sonra büyük/küçük harf, aksan ve genişlik farkı gözetilmeden karşılaştırılır.
    func isBuiltinSourceLabel(_ name: String) -> Bool {
        let folded = Self.foldedLabel(name)
        return AppLanguage.supportedCodes.contains { Self.foldedLabel(settings.strings.string(.iapBuiltinSource, language: $0)) == folded }
    }

    /// Noktasız ı da i sayılır: Türkçe etiketin büyük harfli yazımı ("AÇIKLAMA") yerel ayarsız katlamada "acıklama"ya inmez.
    nonisolated static func foldedLabel(_ text: String) -> String {
        CodeSignature.sanitizedText(text, limit: .max).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }

    /// Politika yalnızca imzası geçerli kodun kendi paketinden (imzanın bildirdiği yol; tek dosyalı programda gömülü
    /// Info.plist) okunur. Kodu saran başka bir paketin politikası ve adı kullanılmaz: o paket bu kodun imzasına bağlı
    /// değildir. Doğrulama temeldir (imza, zincir, Info.plist); paketin kaynak dosyaları özetlenmez, bu yüzden açıklama
    /// metni kaynakları sonradan değiştirilmiş geçerli imzalı bir paketten de gelebilir (yalnızca gösterilir).
    nonisolated static func loadAccessPolicy(path: String, languages: [String]) -> InternetAccessPolicy? {
        guard let info = CodeSignature.info(path: path, validation: .basic), info.isValid else { return nil }
        if let bundle = CodeSignature.ownBundle(of: info.path), bundle.url.path == info.path {
            return InternetAccessPolicy.load(bundle: bundle.url, languages: languages, appName: bundle.name)
        }
        return InternetAccessPolicy.load(executable: URL(fileURLWithPath: info.path), languages: languages)
    }

    /// Bağlantıya uyan açıklamalar.
    func accessPolicyDescriptions(for flow: FlowDescriptor, policy: InternetAccessPolicy) -> [InternetAccessPolicy.Connection] {
        policy.descriptions(
            host: flow.remoteHost, address: flow.remoteAddress, port: flow.direction == .incoming ? flow.localPort : flow.remotePort,
            ipProtocol: flow.ipProtocol, incoming: flow.direction == .incoming, extraLocal: settings.parsedExtraLocalRanges
        )
    }
}

/// Görünümlerin istediği imza aramaları (bağlantı açıklaması, diskteki programın kimliği). Kod imzası doğrulaması büyük
/// paketlerde saniyelerce sürer (Xcode, Office); görünüm gövdesinde, ana iş parçacığında yapılamaz. Aramalar sırayla,
/// düşük öncelikli bir kuyrukta yapılır; aynı arama ikinci kez başlatılmaz. Sonuç gözlemlenebilir: geldiğinde onu
/// okuyan görünümler yeniden çizilir. Her sonuç dayandığı dosyaların parmak iziyle (aygıt, düğüm, ctime, boyut)
/// saklanır; dosyalardan biri değişince sonuç eskimiş sayılır ve yeniden aranır.
@MainActor @Observable
final class SignatureLookups {
    static let shared = SignatureLookups()

    struct Stamped<Value: Sendable>: Sendable {
        var files: [String]
        var stamps: [String?]
        var value: Value

        var isCurrent: Bool { files.map(FileDigest.fingerprint(path:)) == stamps }
    }

    private(set) var policies: [String: Stamped<InternetAccessPolicy?>] = [:]
    private(set) var identities: [String: Stamped<ProcessIdentity>] = [:]
    private(set) var libraries: [String: [String]] = [:]
    private(set) var developers: [String: Stamped<Developer?>] = [:]
    @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]

    nonisolated static let queue = DispatchQueue(label: "paravan.signature-lookups", qos: .utility)

    /// Yol ve dil için politika: hazırsa `.some(politika ya da nil)`, aranıyorsa nil.
    func policy(path: String, language: String) -> InternetAccessPolicy?? {
        let key = path + "|" + language
        if let entry = policies[key], entry.isCurrent { return .some(entry.value) }
        start("policy|" + key) {
            Self.stamped(path: path) { AppModel.loadAccessPolicy(path: path, languages: [language]) }
        } apply: { [weak self] in self?.policies[key] = $0 }
        return nil
    }

    /// Diskteki programın kimliği (temel doğrulamayla): hazırsa kimlik, aranıyorsa nil.
    func diskIdentity(path: String) -> ProcessIdentity? {
        if let entry = identities[path], entry.isCurrent { return entry.value }
        start("identity|" + path) {
            Self.stamped(path: path) { CodeSignature.identity(from: CodeSignature.info(path: path, validation: .basic), fallbackPath: path) }
        } apply: { [weak self] in self?.identities[path] = $0 }
        return nil
    }

    /// Diskteki programın geliştiricisi ve imzanın takımı (takımı çağıran sürecinkiyle karşılaştırır).
    struct Developer: Sendable, Equatable {
        var name: String
        var team: String
    }

    /// Diskteki programın geliştirici adı (temel doğrulamayla, `CodeSignature.Info.developerName`): hazırsa
    /// `.some(geliştirici ya da nil)`, aranıyorsa nil.
    func developer(path: String) -> Developer?? {
        if let entry = developers[path], entry.isCurrent { return .some(entry.value) }
        start("developer|" + path) {
            Self.stamped(path: path) {
                let info = CodeSignature.info(path: path, validation: .basic, includeDeveloper: true)
                guard let info, info.isValid, let name = info.developerName, let team = info.teamIdentifier else { return nil }
                return Developer(name: name, team: team)
            }
        } apply: { [weak self] in self?.developers[path] = $0 }
        return nil
    }

    /// Çalışan sürecin imzası geçersiz kütüphaneleri: hazırsa liste, aranıyorsa nil. Süreç ve yol başına bir kez aranır.
    func unsignedLibraries(pid: Int32, executable: String) -> [String]? {
        let key = "\(pid)|" + executable
        if let entry = libraries[key] { return entry }
        start("libraries|" + key) {
            Stamped(files: [], stamps: [], value: LoadedLibraries.unsignedLibraries(pid: pid, executable: executable))
        } apply: { [weak self] in self?.libraries[key] = $0.value }
        return nil
    }

    /// Bekleyen aramaların hepsi bitene dek bekler (testler).
    func settle() async {
        while let task = running.values.first { await task.value }
    }

    private func start<Value: Sendable>(
        _ key: String, work: @escaping @Sendable () -> Stamped<Value>, apply: @escaping @MainActor (Stamped<Value>) -> Void
    ) {
        guard running[key] == nil else { return }
        running[key] = Task { [weak self] in
            let result = await withCheckedContinuation { continuation in
                Self.queue.async { continuation.resume(returning: work()) }
            }
            apply(result)
            self?.running[key] = nil
        }
    }

    /// Parmak izleri işten önce alınır: dosya iş sürerken değişirse sonuç hemen eskimiş sayılır.
    nonisolated static func stamped<Value: Sendable>(path: String, _ work: () -> Value) -> Stamped<Value> {
        let files = dependencies(of: path)
        let stamps = files.map(FileDigest.fingerprint(path:))
        return Stamped(files: files, stamps: stamps, value: work())
    }

    /// İmza sonucunun dayandığı dosyalar: yolun kendisi, pakette ana yürütülebilir dosya (gömülü imza), Info.plist,
    /// kaynak mührü ve politika dosyası. Güncelleme paketi değiştirince bunlardan en az biri değişir.
    nonisolated static func dependencies(of path: String) -> [String] {
        guard let bundle = CodeSignature.ownBundle(of: path), bundle.url.path == path else { return [path] }
        let contents = bundle.url.appendingPathComponent("Contents")
        let executable = Bundle(url: bundle.url)?.executableURL?.path
        return [path, executable].compactMap { $0 } + [
            contents.appendingPathComponent("Info.plist").path,
            contents.appendingPathComponent("_CodeSignature/CodeResources").path,
            contents.appendingPathComponent("Resources/" + InternetAccessPolicy.fileName + ".plist").path,
        ]
    }
}
