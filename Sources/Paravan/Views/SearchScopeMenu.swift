// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Arama kutusunun kapsam menüsü: son terimi seçilen alana (uygulama, sunucu, IP …) bağlar.
struct SearchScopeMenu: View {
    @Environment(AppSettings.self) private var settings
    @Binding var text: String
    let scopes: [String]

    var body: some View {
        Menu {
            ForEach(scopes, id: \.self) { scope in
                Button(settings.t(Self.titleKey(scope)) + "  (" + scope + ":)") { text = SearchQuery.applyingScope(scope, to: text) }
            }
            Divider()
            Button(settings.t(.searchScopeNone)) { text = SearchQuery.applyingScope(nil, to: text) }
        } label: {
            Image(systemName: "text.magnifyingglass")
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .controlSize(.small)
        .fixedSize()
        .help(settings.t(.searchScopeMenu))
        .accessibilityLabel(settings.t(.searchScopeMenu))
    }

    static let ruleScopes = ["app", "host", "ip", "port", "path", "bundle", "notes", "via", "user"]
    static let monitorScopes = ["app", "host", "ip", "port", "local", "country", "proto", "state", "category", "service", "org", "iface", "via", "user", "pid"]

    static func titleKey(_ scope: String) -> LKey {
        switch scope {
        case "app": .searchScopeApp
        case "host": .searchScopeHost
        case "ip": .searchScopeIP
        case "port": .searchScopePort
        case "path": .searchScopePath
        case "bundle": .searchScopeBundle
        case "notes": .searchScopeNotes
        case "via": .searchScopeVia
        case "user": .searchScopeUser
        case "country": .searchScopeCountry
        case "proto": .searchScopeProto
        case "category": .searchScopeCategory
        case "service": .searchScopeService
        case "org": .searchScopeOrg
        case "state": .inspectorTCPState
        case "pid": .inspectorPID
        case "local": .searchScopeLocal
        default: .searchScopeIface
        }
    }
}
