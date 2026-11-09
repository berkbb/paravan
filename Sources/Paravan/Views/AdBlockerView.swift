// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Reklam Engelleyici: engel listelerinin tek sayfası. Toplu aç/kapat, istatistikler, listeler, öneriler ve son
/// engellenen alan adları.
struct AdBlockerView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let blocked = model.blockedCount(since: Date().addingTimeInterval(-AppModel.widgetWindow))
        let allOn = !model.blocklists.isEmpty && model.blocklists.allSatisfy(\.isEnabled)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: allOn ? "shield.lefthalf.filled" : "shield.slash")
                        .font(.system(size: 34))
                        .foregroundStyle(allOn ? Theme.allow : Color.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.t(.navAdBlocker)).font(.title2.weight(.semibold))
                        Text(settings.t(.adBlockerNote)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle(settings.t(.adBlockerAllLists), isOn: Binding(get: { allOn }, set: { model.setAllBlocklistsEnabled($0) }))
                        .toggleStyle(.switch)
                        .disabled(model.blocklists.isEmpty)
                }
                HStack(spacing: 10) {
                    StatTile(title: settings.t(.adBlockerLists), value: settings.integer(model.blocklists.count), systemImage: "list.bullet", tint: Theme.outbound)
                    StatTile(title: settings.t(.adBlockerEntries), value: settings.integer(model.activeBlocklistEntryCount), systemImage: "shield", tint: Theme.inbound)
                    StatTile(title: settings.t(model.monitorMode == .sampling ? .adBlockerWouldBlock : .adBlockerBlocked), value: settings.integer(blocked), systemImage: "hand.raised", tint: Theme.deny)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.blocklists.isEmpty {
                            Text(settings.t(.adBlockerNoLists)).font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
                        }
                        ForEach(model.blocklists) { list in
                            listRow(list)
                            if list.id != model.blocklists.last?.id { Divider() }
                        }
                        HStack {
                            Button(settings.t(.menuAddBlocklist), systemImage: "plus") { model.presentBlocklistSheet = true }
                            Button(settings.t(.menuUpdateBlocklists), systemImage: "arrow.clockwise") { model.updateAllBlocklists() }
                                .disabled(model.blocklists.isEmpty)
                            Spacer()
                        }
                        .controlSize(.small)
                        .padding(.top, 8)
                    }
                } label: {
                    Text(settings.t(.adBlockerLists))
                }

                let suggestions = AppModel.suggestedBlocklists.filter { suggestion in !model.blocklists.contains { $0.url == suggestion.url } }
                if !suggestions.isEmpty {
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(suggestions, id: \.url) { suggestion in
                                HStack {
                                    Label(suggestion.name, systemImage: "shield").font(.callout)
                                    Spacer()
                                    Button(settings.t(.buttonAdd)) { model.addBlocklist(suggestion) }.controlSize(.small)
                                }
                            }
                        }
                    } label: {
                        Text(settings.t(.adBlockerSuggested))
                    }
                }

                let domains = model.recentlyBlockedDomains()
                GroupBox {
                    VStack(alignment: .leading, spacing: 4) {
                        if domains.isEmpty {
                            Text(settings.t(.adBlockerNothingBlocked)).font(.callout).foregroundStyle(.secondary)
                        }
                        ForEach(domains, id: \.domain) { entry in
                            HStack {
                                Text(entry.domain).font(.callout).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(entry.list).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                Text(settings.integer(entry.count)).font(.callout.monospacedDigit()).frame(minWidth: 36, alignment: .trailing)
                            }
                        }
                    }
                } label: {
                    Text(settings.t(.adBlockerRecent))
                }
            }
            .padding(20)
            .frame(maxWidth: 820, alignment: .leading)
        }
    }

    private func listRow(_ list: Blocklist) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { list.isEnabled }, set: { model.setBlocklistEnabled($0, list.id) })) { EmptyView() }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(list.isManaged)
                .accessibilityLabel(settings.t(.blocklistEnabled))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(list.name).font(.callout.weight(.medium)).lineLimit(1)
                    if list.isWatchlist { Chip(text: settings.t(.blocklistWatchOnly), systemImage: "flag") }
                    if list.isManaged { Chip(text: settings.t(.managedSettingToast), systemImage: "building.2") }
                }
                Group {
                    if let error = list.lastError {
                        Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.caution)
                    } else {
                        Text(settings.t(.adBlockerListLine, settings.integer(list.entryCount), list.lastUpdated.map { settings.date($0) } ?? settings.t(.blocklistNeverUpdated)))
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if model.blocklistUpdating.contains(list.id) { ProgressView().controlSize(.small) }
            Button(settings.t(.adBlockerShowEntries)) { model.selectedSection = .blocklist(list.id) }
                .controlSize(.small)
            Menu {
                Button(settings.t(.blocklistUpdateNow)) { Task { await model.updateBlocklist(list.id) } }
                Divider()
                Button(settings.t(.blocklistRemove), role: .destructive) { model.removeBlocklist(list.id) }
                    .disabled(list.isManaged)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(settings.t(.monitorOptions))
        }
        .padding(.vertical, 6)
    }
}
