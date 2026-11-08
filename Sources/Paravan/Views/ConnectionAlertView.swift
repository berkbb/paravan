// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Bağlantı uyarısı: "X, Y'ye bağlanmak istiyor". İzin ver / Reddet, kural kapsamı, süre, ayrıntılar ve otomatik onay sayacı.
struct ConnectionAlertView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let flow: FlowDescriptor

    @State private var lifetime: RuleLifetime = .forever
    @State private var remoteScope: RuleTemplate.RemoteScope = .domain
    @State private var portScope: RuleTemplate.PortScope = .any
    @State private var once = false
    @State private var showDetails = false
    @State private var remaining: Int?
    @State private var countdownCancelled = false
    @State private var confirmDeny = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ProcessIcon(process: flow.process, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if flow.process.signingIdentifier == nil {
                            Chip(text: settings.t(.alertUnsignedWarning), systemImage: "exclamationmark.triangle.fill", tint: Theme.caution)
                        }
                        if model.pendingFlows.count > 1 {
                            Chip(text: settings.t(.alertQueued, model.pendingFlows.count - 1), systemImage: "tray.full")
                        }
                    }
                }
                Spacer(minLength: 0)
                if let remaining, !countdownCancelled {
                    Button {
                        countdownCancelled = true
                    } label: {
                        CountdownRing(remaining: remaining, total: settings.alertAutoConfirmSeconds, tint: settings.alertAutoConfirmAction == .allow ? Theme.allow : Theme.deny)
                    }
                    .buttonStyle(.plain)
                    .help(settings.t(settings.alertAutoConfirmAction == .allow ? .alertAutoAllow : .alertAutoDeny, remaining))
                    .accessibilityLabel(settings.t(settings.alertAutoConfirmAction == .allow ? .alertAutoAllow : .alertAutoDeny, remaining))
                }
            }

            // Kapsam: bölümlü denetim (açılır menü değil)
            VStack(alignment: .leading, spacing: 8) {
                Text(settings.t(.alertScopeLabel)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker(settings.t(.alertScopeLabel), selection: $remoteScope) {
                    Text(DomainName.registrableDomain(flow.remoteHost ?? flow.remoteAddress)).tag(RuleTemplate.RemoteScope.domain)
                    if let host = flow.remoteHost { Text(host).tag(RuleTemplate.RemoteScope.host) }
                    Text(flow.remoteAddress).tag(RuleTemplate.RemoteScope.address)
                    if IPAddress.isLocal(flow.remoteAddress) { Text(settings.t(.remoteLocalNetwork)).tag(RuleTemplate.RemoteScope.localNetwork) }
                    Text(settings.t(.remoteAny)).tag(RuleTemplate.RemoteScope.any)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(once)
                HStack(spacing: 10) {
                    Picker(settings.t(.inspectorLifetime), selection: $lifetime) {
                        ForEach(RuleLifetime.allCases, id: \.self) { Text(model.lifetimeTitle($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 190)
                    .disabled(once)
                    if showDetails || settings.alertDetailLevel != .standard {
                        Picker(settings.t(.inspectorPorts), selection: $portScope) {
                            Text(settings.t(.portAnyAndProtocol)).tag(RuleTemplate.PortScope.any)
                            if let port = flow.remotePort {
                                Text(settings.t(.portOnlyFormat, Int(port))).tag(RuleTemplate.PortScope.portOnly)
                                Text(settings.t(.portAndProtocolFormat, Int(port), flow.ipProtocol.shortName)).tag(RuleTemplate.PortScope.portAndProtocol)
                            }
                        }
                        .labelsHidden()
                        .disabled(once)
                    }
                    Spacer()
                    Toggle(settings.t(.alertOnce), isOn: $once)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))

            if showDetails {
                details
            }

            HStack(spacing: 10) {
                Button {
                    showDetails.toggle()
                } label: {
                    Label(settings.t(.alertDetails), systemImage: showDetails ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(.glass)
                .keyboardShortcut("d", modifiers: [])
                Spacer()
                Button {
                    deny()
                } label: {
                    Label(settings.t(.ruleDeny).capitalized(with: settings.locale), systemImage: "xmark")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.deny)
                .keyboardShortcut(settings.alertConfirmWithReturn ? .cancelAction : KeyboardShortcut(.escape, modifiers: .command))
                Button {
                    allow()
                } label: {
                    Label(settings.t(.ruleAllow).capitalized(with: settings.locale), systemImage: "checkmark")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.allow)
                .keyboardShortcut(settings.alertConfirmWithReturn ? .defaultAction : KeyboardShortcut(.return, modifiers: .command))
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(width: 540)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.heroGradient, lineWidth: 2))
        .padding(6)
        .onAppear {
            lifetime = settings.alertLifetime
            remoteScope = flow.remoteHost == nil && settings.alertRemoteScope != .any && settings.alertRemoteScope != .localNetwork ? .address : settings.alertRemoteScope
            portScope = settings.alertPortScope
            if settings.alertAutoConfirm { remaining = settings.alertAutoConfirmSeconds }
        }
        .task {
            guard settings.alertAutoConfirm else { return }
            while let left = remaining, left > 0, !countdownCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if !countdownCancelled { remaining = left - 1 }
            }
            if remaining == 0, !countdownCancelled { model.alertTimedOut(flow) }
        }
        .confirmationDialog(settings.t(.alertDenyConsequencesTitle), isPresented: $confirmDeny, titleVisibility: .visible) {
            Button(settings.t(.alertDenyAnyway), role: .destructive) { commit(.deny) }
            Button(settings.t(.alertDenyDontWarn)) {
                model.dismissDenyWarnings(for: flow.process)
                commit(.deny)
            }
            Button(settings.t(.buttonCancel), role: .cancel) {}
        } message: {
            Text(settings.t(.alertDenyConsequencesMessage, flow.process.displayName))
        }
        .accessibilityIdentifier("paravan.alert")
    }

    private var headline: String {
        flow.direction == .incoming
            ? settings.t(.alertIncomingHeadline, flow.process.displayName, flow.remoteDisplay)
            : settings.t(.alertOutgoingHeadline, flow.process.displayName, flow.remoteDisplay)
    }

    private var subline: String {
        var parts: [String] = []
        if let port = flow.remotePort { parts.append(settings.t(.alertPortLine, Int(port), flow.ipProtocol.shortName)) }
        if flow.remoteHost != nil { parts.append(settings.t(.alertAddressLine, flow.remoteAddress)) }
        if let team = flow.process.teamIdentifier { parts.append(settings.t(.alertSignedBy, team)) } else if flow.process.isAppleSystem { parts.append(settings.t(.alertSignedByApple)) }
        return parts.joined(separator: " · ")
    }

    private var details: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                row(settings.t(.inspectorPath), flow.process.path)
                if let bundle = flow.process.bundleIdentifier { row(settings.t(.inspectorBundleID), bundle) }
                if let signing = flow.process.signingIdentifier { row(settings.t(.inspectorCodeID), signing) }
                row(settings.t(.inspectorPID), String(flow.pid))
                if let host = flow.remoteHost { row(settings.t(.inspectorHostname), host) }
                row(settings.t(.inspectorAddress), flow.remoteAddress)
                row(settings.t(.columnPort), flow.remotePort.map(String.init) ?? "–")
                row(settings.t(.columnProtocol), flow.ipProtocol.shortName)
                row(settings.t(.inspectorStarted), settings.date(flow.date))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
            Text(value).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }
    }

    private func allow() {
        countdownCancelled = true
        commit(.allow)
    }

    private func deny() {
        countdownCancelled = true
        if model.shouldWarnBeforeDeny(flow) {
            confirmDeny = true
        } else {
            commit(.deny)
        }
    }

    private func commit(_ action: RuleAction) {
        let template = RuleTemplate(remoteScope: remoteScope, portScope: portScope, lifetime: lifetime, profileID: nil)
        model.decide(flow, action: action, template: template, once: once)
    }
}
