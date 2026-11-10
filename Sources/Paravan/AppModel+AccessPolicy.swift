// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Uygulamaların bağlantı açıklamaları (Internet Access Policy)

    /// Sürecin paketindeki politika; yalnızca imzası geçerli paketlerde gösterilir (önbellekli, yol başına).
    func accessPolicy(for process: ProcessIdentity) -> InternetAccessPolicy? {
        guard !process.path.isEmpty else { return nil }
        let key = process.path + "|" + settings.languageCode
        if let cached = accessPolicyCache[key] { return cached }
        var policy = Self.loadAccessPolicy(path: process.path, languages: [settings.languageCode], name: process.displayName)
        // Apple servisleri açıklama dağıtmaz: sık görülenler için Paravan'ın kendi açıklaması kullanılır.
        if policy == nil, let explanation = AppleServices.explanation(for: process) {
            policy = InternetAccessPolicy(developerName: t(.iapBuiltinSource), applicationDescription: t(explanation), website: nil, connections: [], services: [])
        }
        accessPolicyCache[key] = .some(policy)
        return policy
    }

    nonisolated static func loadAccessPolicy(path: String, languages: [String], name: String) -> InternetAccessPolicy? {
        guard CodeSignature.info(path: path)?.isValid == true else { return nil }
        if let bundle = CodeSignature.enclosingBundle(ofExecutable: path) {
            return InternetAccessPolicy.load(bundle: bundle.url, languages: languages, appName: bundle.name)
        }
        return InternetAccessPolicy.load(executable: URL(fileURLWithPath: path), languages: languages)
    }

    /// Bağlantıya uyan açıklamalar.
    func accessPolicyDescriptions(for flow: FlowDescriptor, policy: InternetAccessPolicy) -> [InternetAccessPolicy.Connection] {
        policy.descriptions(
            host: flow.remoteHost, address: flow.remoteAddress, port: flow.direction == .incoming ? flow.localPort : flow.remotePort,
            ipProtocol: flow.ipProtocol, incoming: flow.direction == .incoming, extraLocal: settings.parsedExtraLocalRanges
        )
    }
}
