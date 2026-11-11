// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// İzleyicinin "Dinleyenler" görünümü: gelen bağlantı bekleyen programlar, erişilebilirlikleri ve gelen bağlantı kuralları.
struct ListeningSocketsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let sockets = visibleSockets
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                // Dikey `fixedSize` yok: sütunun en küçük boyutu sıfır genişlikle ölçülür, metin harf harf alt alta sarılıp
                // ~1760 pt yükseklik bildirir ve bölünmüş görünüm pencereden taşar. Metin yine sarılır; liste esnektir.
                Text(settings.t(.listeningIntro))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(settings.t(.listeningCount, settings.integer(sockets.count))).font(.caption).foregroundStyle(.secondary)
                Button {
                    Task { await model.refreshListeningSockets() }
                } label: {
                    Label(settings.t(.listeningRefresh), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .help(settings.t(.listeningRefresh))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            List(sockets) { socket in
                ListeningSocketRow(socket: socket, verdict: model.incomingVerdict(for: socket))
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 2, trailing: 8))
                    .listRowBackground(Color.clear)
                    .contextMenu {
                        Button(settings.t(.listeningAllowIncoming, Int(socket.port))) { model.createIncomingRule(for: socket, action: .allow) }
                        Button(settings.t(.listeningDenyIncoming, Int(socket.port))) { model.createIncomingRule(for: socket, action: .deny) }
                        Divider()
                        if !socket.process.path.isEmpty {
                            Button(settings.t(.buttonShowInFinder)) { model.revealProcess(socket.process) }
                        }
                    }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if sockets.isEmpty, model.listeningUpdatedAt != nil {
                    ContentUnavailableView {
                        Label(settings.t(.listeningEmptyTitle), systemImage: "ear")
                    } description: {
                        Text(settings.t(.listeningEmptyMessage))
                    }
                } else if model.listeningUpdatedAt == nil {
                    ProgressRing()
                }
            }
        }
        .onAppear { model.startListeningRefresh() }
        .onDisappear { model.stopListeningRefresh() }
        .accessibilityIdentifier("paravan.monitor.listening")
    }

    /// Arama ve gizli süreçler dinleyen yuvalara da uygulanır.
    private var visibleSockets: [ListeningSocket] {
        let query = model.monitorSearchText.trimmingCharacters(in: .whitespaces)
        let hidden = settings.monitorShowHidden ? [] : model.hiddenProcessKeys
        return model.listeningSockets.filter { socket in
            !hidden.contains(socket.process.matchKey)
                && (query.isEmpty || socket.process.displayName.localizedCaseInsensitiveContains(query) || String(socket.port).contains(query))
        }
    }
}

struct ListeningSocketRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let socket: ListeningSocket
    let verdict: RuleAction?

    var body: some View {
        HStack(spacing: 10) {
            ProcessIcon(process: socket.process, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.processName(socket.process)).font(.callout.weight(.medium)).lineLimit(1)
                Text(settings.t(.listeningPIDs, socket.pids.map(String.init).joined(separator: ", ")))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(socket.ipProtocol.shortName).font(.caption.monospaced()).foregroundStyle(.secondary)
            Text(String(socket.port)).font(.callout.monospacedDigit().weight(.semibold)).frame(minWidth: 52, alignment: .trailing)
            if socket.isLoopbackOnly {
                Chip(text: settings.t(.listeningLoopback), systemImage: "lock.laptopcomputer", tint: Theme.allow)
            } else {
                Chip(text: socket.localAddress == "*" ? settings.t(.listeningAllInterfaces) : socket.localAddress, systemImage: "network", tint: Theme.caution)
            }
            if let verdict {
                Image(systemName: verdict == .allow ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(verdict == .allow ? Theme.allow : Theme.deny)
                    .accessibilityLabel(settings.t(verdict == .allow ? .ruleAllow : .ruleDeny))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }
}
