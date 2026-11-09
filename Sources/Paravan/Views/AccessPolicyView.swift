// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Geliştiricinin bağlantı açıklaması: uygulama açıklaması, ilgili bağlantıların amacı ve reddedilirse ne olacağı.
/// `connections` nil ise politikanın tümü (hizmetler dahil) gösterilir.
struct AccessPolicyView: View {
    @Environment(AppSettings.self) private var settings
    let policy: InternetAccessPolicy
    var connections: [InternetAccessPolicy.Connection]?
    var showsApplication = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsApplication {
                Text(Self.markdown(policy.applicationDescription)).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array((connections ?? policy.connections).enumerated()), id: \.offset) { _, connection in
                VStack(alignment: .leading, spacing: 2) {
                    if connections == nil {
                        Text(connection.hosts.joined(separator: ", ") + (connection.isEssential ? " · " + settings.t(.iapEssential) : ""))
                            .font(.caption.weight(.semibold))
                    }
                    Text(Self.markdown(connection.purpose)).font(.caption).fixedSize(horizontal: false, vertical: true)
                    if let deny = connection.denyConsequences {
                        Label { Text(Self.markdown(settings.t(.iapIfDenied, deny))) } icon: { Image(systemName: "xmark.octagon") }
                            .font(.caption)
                            .foregroundStyle(Theme.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if connections == nil, !policy.services.isEmpty {
                Text(settings.t(.iapServices)).font(.caption.weight(.semibold))
                ForEach(Array(policy.services.enumerated()), id: \.offset) { _, service in
                    Text(Self.markdown(service.name + ": " + service.purpose)).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let developer = policy.developerName {
                Text(settings.t(.iapFrom, developer)).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    /// Geliştirici metinlerindeki Markdown bağlantıları (yalnızca satır içi biçim).
    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}
