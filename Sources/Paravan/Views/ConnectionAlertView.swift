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
                ProcessIcon(process: flow.process, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(headline)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if flow.process.signingIdentifier == nil {
                        Label(settings.t(.alertUnsignedWarning), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                if model.pendingFlows.count > 1 {
                    Text(settings.t(.alertQueued, model.pendingFlows.count - 1))
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.2), in: Capsule())
                }
            }

            GlassEffectContainer(spacing: 8) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Picker(settings.t(.inspectorLifetime), selection: $lifetime) {
                            ForEach(RuleLifetime.allCases, id: \.self) { Text(model.lifetimeTitle($0)).tag($0) }
                        }
                        .labelsHidden()
                        .disabled(once)
                        Picker(settings.t(.inspectorRemote), selection: $remoteScope) {
                            Text(settings.t(.remoteDomain, DomainName.registrableDomain(flow.remoteHost ?? flow.remoteAddress))).tag(RuleTemplate.RemoteScope.domain)
                            if let host = flow.remoteHost { Text(settings.t(.remoteHost, host)).tag(RuleTemplate.RemoteScope.host) }
                            Text(settings.t(.remoteAddress, flow.remoteAddress)).tag(RuleTemplate.RemoteScope.address)
                            if IPAddress.isLocal(flow.remoteAddress) { Text(settings.t(.remoteLocalNetwork)).tag(RuleTemplate.RemoteScope.localNetwork) }
                            Text(settings.t(.remoteAny)).tag(RuleTemplate.RemoteScope.any)
                        }
                        .labelsHidden()
                        .disabled(once)
                    }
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
                    Toggle(settings.t(.alertOnce), isOn: $once)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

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
                if let remaining, !countdownCancelled {
                    Button(settings.t(settings.alertAutoConfirmAction == .allow ? .alertAutoAllow : .alertAutoDeny, remaining)) {
                        countdownCancelled = true
                    }
                    .buttonStyle(.glass)
                    .font(.caption)
                }
                Button(settings.t(.ruleDeny)) { deny() }
                    .buttonStyle(.glass)
                    .tint(.red)
                    .keyboardShortcut(settings.alertConfirmWithReturn ? .cancelAction : KeyboardShortcut(.escape, modifiers: .command))
                Button(settings.t(.ruleAllow)) { allow() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(settings.alertConfirmWithReturn ? .defaultAction : KeyboardShortcut(.return, modifiers: .command))
            }
        }
        .padding(18)
        .frame(width: 520)
        .background(.thickMaterial)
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
