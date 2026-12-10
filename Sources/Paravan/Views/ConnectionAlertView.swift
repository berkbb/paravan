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
    /// Uyarının açılır bölümleri; aynı anda yalnızca biri açıktır.
    enum AlertSection: CaseIterable { case policy, details, note }
    @State private var openSection: AlertSection?
    private var showDetails: Bool { openSection == .details }
    @State private var remaining: Int?
    @State private var countdownCancelled = false
    @State private var confirmDeny = false
    /// Küçültülmüş uyarı genişletildi mi (ayar kapalıysa baştan geniş)?
    @State private var expanded = true
    /// Uyarı açıldıktan sonraki ilk saniyede tuşlar yok sayılır: başka bir uygulamada yazılan Return bağlantıya izin vermesin.
    @State private var armed = false
    /// Panelin göründüğü an: ilk anlarda fare tıklaması da karar sayılmaz (önceki uyarıya yapılan çift tıklama, aynı yerde
    /// açılan bu uyarıya düşmesin).
    @State private var shownAt = Date()
    /// Bir profil etkinken yeni kural o profile yazılır (varsayılan); kapatılınca tüm profillerde geçerli olur.
    @State private var inActiveProfile = true
    /// Oluşturulacak kurala yazılacak not (Ayrıntılar açıkken).
    @State private var note = ""
    /// Reddedilen seçici değişikliğinden sonra seçiciler yeniden oluşturulur: durumun almadığı değeri göstermesinler.
    @State private var controlsRefresh = 0

    var body: some View {
        content
            .background { if armed { keyboardShortcuts } }
            .onAppear {
                shownAt = Date()
                lifetime = AlertInputGate.effectiveLifetime(settings.alertLifetime, canEdit: model.canEdit)
                remoteScope = flow.remoteHost == nil && settings.alertRemoteScope != .any && settings.alertRemoteScope != .localNetwork ? .address : settings.alertRemoteScope
                portScope = settings.alertPortScope
                // İmza değişikliği küçük uyarıda yanıtlanamaz; uyarı geniş açılır.
                expanded = !(settings.alertMinimized || model.alertsMinimizedForSession) || model.pendingSignatureChange(for: flow) != nil
                model.alertWindows.setMinimized(flow.id, !expanded)
                // Sayaç, uzantının zaman aşımıyla aynı andan (bağlantının geldiği an) sayar; sırada bekleyen uyarılar da doğru kalır.
                if settings.alertAutoConfirm {
                    remaining = max(0, settings.alertAutoConfirmSeconds - Int(Date().timeIntervalSince(flow.date)))
                }
            }
            .task {
                try? await Task.sleep(for: .seconds(1))
                armed = true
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
            .onChange(of: model.pendingSignatureChange(for: flow)?.id) { _, _ in
                // İmza değişikliği bandı açılınca ya da kapanınca düğmeler yer değiştirir: panel yeniden kısa süre bekler.
                shownAt = Date()
            }
            .onChange(of: model.canEdit) { _, canEdit in
                // Uyarı açıkken düzenleme kilitlendiyse seçili süre sunulanlara çekilir.
                lifetime = AlertInputGate.effectiveLifetime(lifetime, canEdit: canEdit)
            }
            .onChange(of: countdownCancelled) { _, cancelled in
                // Sayaç durdurulunca uzantının zaman aşımı da durur: uyarı okunurken kendiliğinden kapanmaz.
                if cancelled, remaining != nil { model.holdAlert(flow) }
            }
            .accessibilityIdentifier("paravan.alert")
    }

    /// Klavye kısayolları (görünmez düğmeler; ilk saniyeden sonra etkin):
    /// süre 1/F sonsuza dek, 2/→ sonraki, 3/← önceki, 0 bir dakika, Q program kapanana dek, R ve L yeniden başlatma ya da
    /// oturum kapanana dek, O yalnızca bu kez; kapsam A herhangi bir bağlantı, ↑/↓ önceki/sonraki, S sıradaki;
    /// profil P değiştir, 4 etkin profil, 5 tüm profiller; N alan adı / ana makine; ⌥Return ve ⌘. reddet; ⌘M küçült.
    /// Tıklarken Shift "yalnızca bu kez", Control "sonsuza dek" seçer.
    private var keyboardShortcuts: some View {
        Group {
            shortcut("1") { setLifetime(.forever) }
            shortcut("f") { setLifetime(.forever) }
            shortcut(.rightArrow) { stepLifetime(1) }
            shortcut("2") { stepLifetime(1) }
            shortcut(.leftArrow) { stepLifetime(-1) }
            shortcut("3") { stepLifetime(-1) }
            shortcut("0") { setLifetime(.oneMinute) }
            shortcut("q") { setLifetime(.untilQuit) }
            shortcut("r") { setLifetime(.untilRestart) }
            shortcut("l") { setLifetime(.untilLogout) }
            shortcut("n") { cycleNameScope() }
            // ⌥Return ve ⌘. de reddeder (Esc ile birlikte).
            Button("") { deny() }.keyboardShortcut(.return, modifiers: .option)
            Button("") { deny() }.keyboardShortcut(".", modifiers: .command)
            shortcut("o") { once.toggle() }
            shortcut("a") { remoteScope = .any }
            shortcut(.downArrow) { stepScope(1) }
            shortcut("s") { stepScope(1) }
            shortcut(.upArrow) { stepScope(-1) }
            shortcut("p") { inActiveProfile.toggle() }
            shortcut("4") { inActiveProfile = true }
            shortcut("5") { inActiveProfile = false }
            Button("") { expanded = false }.keyboardShortcut("m", modifiers: .command)
            Button("") { stepSection(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
            Button("") { stepSection(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Bölüm düğmesi: açıksa kapatır, değilse onu açar (öteki kapanır).
    private func sectionButton(_ section: AlertSection, title: String, symbol: String, key: KeyEquivalent) -> some View {
        Button {
            toggleSection(section)
        } label: {
            Label(title, systemImage: openSection == section ? symbol.replacingOccurrences(of: ".circle", with: ".circle.fill") : symbol)
        }
        .help(title + " (" + String(key.character).uppercased() + ")")
        .keyboardShortcut(armed ? KeyboardShortcut(key, modifiers: []) : nil)
    }

    private func toggleSection(_ section: AlertSection) {
        countdownCancelled = true
        openSection = openSection == section ? nil : section
    }

    private func stepSection(_ step: Int) {
        let available = AlertSection.allCases.filter { $0 != .policy || model.accessPolicy(for: flow.process) != nil }
        guard !available.isEmpty else { return }
        let index = openSection.flatMap { available.firstIndex(of: $0) } ?? (step > 0 ? -1 : available.count)
        let next = index + step
        openSection = available.indices.contains(next) ? available[next] : nil
    }

    /// Kuralın kapsamını ya da süresini değiştiren tuşlar da benzetilmiş girdi denetiminden geçer (izin vermeden hemen
    /// önce basılan sahte bir "A", kapsamı "herhangi bir bağlantı"ya çevirmesin).
    private func shortcut(_ key: KeyEquivalent, _ action: @escaping () -> Void) -> some View {
        Button("") {
            guard model.acceptsAlertInput() else { return }
            countdownCancelled = true
            action()
        }
        .keyboardShortcut(key, modifiers: [])
    }

    /// Uyarıda sunulan süreler: düzenleme kilitliyken yalnızca oturum süreleri.
    private var lifetimes: [RuleLifetime] { AlertInputGate.offeredLifetimes(canEdit: model.canEdit) }

    private func setLifetime(_ value: RuleLifetime) {
        guard lifetimes.contains(value) else { return }
        lifetime = value
    }

    private func stepLifetime(_ step: Int) {
        let all = lifetimes
        guard !all.isEmpty else { return }
        guard let index = all.firstIndex(of: lifetime) else {
            lifetime = all[0]
            return
        }
        lifetime = all[(index + step + all.count) % all.count]
    }

    /// Karar kabul edilir mi? Panel yeni açıldıysa ya da girdi benzetilmişse edilmez.
    private func acceptsDecision() -> Bool {
        AlertInputGate.isArmed(shownAt: shownAt) && model.acceptsAlertInput()
    }

    /// Seçiciler ve onay kutusu: güncel olay bir fare ya da klavye olayıysa düğmelerle aynı denetimden geçer. Olay yoksa ya
    /// da başka türdense (erişilebilirlik eylemi ya da açılır menü izlemesi) değişiklik yalnızca VoiceOver açıkken ya da
    /// panele gelen gerçek bir tıklama / tuşla açılan menüden geldiyse kabul edilir.
    private func acceptsControlChange() -> Bool {
        let relevant: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
        let classified = NSApp?.currentEvent.map { relevant.contains($0.type) } ?? false
        let accepted = AlertInputGate.acceptsControlChange(
            blocksSimulatedInput: settings.securityBlockSimulatedInput, pointerOrKeyEvent: classified,
            eventAccepted: classified && model.acceptsAlertInput(), voiceOverRunning: NSWorkspace.shared.isVoiceOverEnabled,
            stemsFromRealInput: AlertRealInput.shared.changeStemsFromRealInput()
        )
        // Reddedilen olaysız değişiklik de günlüğe yazılır ve kullanıcıya bildirilir (düğmelerdeki benzetilmiş girdi gibi).
        if !accepted, !classified { _ = model.acceptsAlertInput() }
        return accepted
    }

    /// Seçiciler de panelin ilk anlarında değişmez (önceki uyarıya yapılan çift tıklama kapsamı değiştirmesin).
    private func gated<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        Self.gate(binding, accepts: { AlertInputGate.isArmed(shownAt: shownAt) && acceptsControlChange() }, rejected: { controlsRefresh &+= 1 })
    }

    /// Kabul edilmeyen değişiklik durumu değiştirmez ve `rejected` çağrılır: AppKit denetimi (ör. bölümlü seçici) kendi
    /// gösterdiği değeri kendisi değiştirdiğinden yeniden oluşturulur; yoksa durumun almadığı bir değeri gösterirdi.
    static func gate<Value>(_ binding: Binding<Value>, accepts: @escaping () -> Bool, rejected: @escaping () -> Void) -> Binding<Value> {
        Binding(get: { binding.wrappedValue }, set: { value in
            guard accepts() else {
                rejected()
                return
            }
            binding.wrappedValue = value
        })
    }

    /// Uyarıda sunulan kapsamlar, görünüş sırasıyla.
    private var scopes: [RuleTemplate.RemoteScope] {
        var list: [RuleTemplate.RemoteScope] = []
        if flow.remoteHost != nil { list += [.domain, .host] }
        list.append(.address)
        if IPAddress.isLocal(flow.remoteAddress) { list.append(.localNetwork) }
        list.append(.any)
        return list
    }

    /// N: alan adı ile ana makine adı arasında geçiş (ad yoksa adres).
    private func cycleNameScope() {
        guard flow.remoteHost != nil else { return }
        remoteScope = remoteScope == .domain ? .host : .domain
    }

    private func stepScope(_ step: Int) {
        let list = scopes
        let index = list.firstIndex(of: remoteScope) ?? 0
        remoteScope = list[(index + step + list.count) % list.count]
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if expanded { fullAlert } else { minimizedAlert }
        }
        .onChange(of: expanded) { _, open in model.alertWindows.setMinimized(flow.id, !open) }
    }

    /// Küçük uyarı: süreç, karşı uç, İzin Ver / Reddet (ön seçili kapsam ve süreyle) ve genişletme.
    private var minimizedAlert: some View {
        HStack(spacing: 10) {
            ProcessIcon(process: flow.process, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                // Süreç adı ve karşı uç ayrı satırlardadır: uzun (ya da yanıltıcı) bir ad karşı ucu ekrandan itemez.
                VStack(alignment: .leading, spacing: 1) {
                    Text(flow.process.displayName).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(destinationLine).font(.callout).lineLimit(1).truncationMode(.middle)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(headline)
                HStack(spacing: 6) {
                    if let problem = model.signatureProblem(of: flow.process) {
                        Image(systemName: problem.isIssue ? "exclamationmark.triangle.fill" : "hammer.fill")
                            .foregroundStyle(problem.isIssue ? Theme.caution : .secondary)
                            .help(model.problemText(problem))
                    }
                    if model.pendingFlows.count > 1 {
                        Text(settings.t(.alertQueued, model.pendingFlows.count - 1)).font(.caption2).foregroundStyle(.secondary)
                    }
                    if let remaining, !countdownCancelled {
                        Text(settings.t(settings.alertAutoConfirmAction == .allow ? .alertAutoAllow : .alertAutoDeny, remaining)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 6)
            Button {
                countdownCancelled = true
                expanded = true
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.glass)
            .help(settings.t(.alertExpand))
            .accessibilityLabel(settings.t(.alertExpand))
            Button {
                deny()
            } label: {
                Label(settings.t(.ruleDeny).capitalized(with: settings.locale), systemImage: "xmark")
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.deny)
            .keyboardShortcut(armed ? (settings.alertConfirmWithReturn ? .cancelAction : KeyboardShortcut(.escape, modifiers: .command)) : nil)
            Button {
                allow()
            } label: {
                Label(settings.t(.ruleAllow).capitalized(with: settings.locale), systemImage: "checkmark")
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.allow)
            .keyboardShortcut(armed ? (settings.alertConfirmWithReturn ? .defaultAction : KeyboardShortcut(.return, modifiers: .command)) : nil)
        }
        .padding(12)
        .frame(width: 540)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.heroGradient, lineWidth: 1.5))
        .padding(6)
        .contextMenu {
            if model.pendingFlows.count > 1 {
                Button(settings.t(.alertReviewOthers)) {
                    expanded = true
                    model.showAlertQueue = true
                }
            }
            Toggle(settings.t(.alertKeepMinimized), isOn: Binding(get: { model.alertsMinimizedForSession }, set: { model.alertsMinimizedForSession = $0 }))
            Button(settings.t(.menuShowMonitor)) { model.openWindow(WindowID.monitor) }
            Divider()
            Button(settings.t(.alertExpand)) { expanded = true }
        }
    }

    /// Bekleyen öteki uyarılar için "Diğerlerini İncele" ve "Tümünü İptal Et".
    @ViewBuilder
    private var queueControls: some View {
        if model.pendingFlows.count > 1 {
            HStack(spacing: 8) {
                @Bindable var model = model
                Button(settings.t(.alertReviewOthers)) { model.showAlertQueue = true }
                    .popover(isPresented: $model.showAlertQueue, arrowEdge: .bottom) { AlertQueueView(current: flow.id) }
                Button(settings.t(.alertCancelAll), role: .destructive) { if acceptsDecision() { model.cancelAllAlerts() } }
                    .help(settings.t(.alertCancelAllHelp, settings.t(.ruleDeny)))
                Spacer()
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
    }

    /// Programın kod imzası değiştiyse uyarının başında açıklama ve kabul / reddet.
    @ViewBuilder
    private var modificationBanner: some View {
        if let change = model.pendingSignatureChange(for: flow) {
            VStack(alignment: .leading, spacing: 8) {
                Label(settings.t(.alertModifiedHeadline, change.displayName), systemImage: "exclamationmark.shield.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.deny)
                Text(settings.t(.signatureAlertMessage, model.seenSummary(change.previous), model.signatureSummary(change.current)))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Button(settings.t(.signatureDenyAction)) {
                        guard acceptsDecision() else { return }
                        countdownCancelled = true
                        model.denyModification(for: flow)
                    }
                    .tint(Theme.deny)
                    Button(settings.t(.alertDisableIdentityCheck)) {
                        guard acceptsDecision() else { return }
                        countdownCancelled = true
                        model.disableIdentityCheck(for: flow)
                    }
                    .help(settings.t(.alertDisableIdentityCheckHelp))
                    Button(settings.t(.alertAcceptModification)) {
                        guard acceptsDecision() else { return }
                        countdownCancelled = true
                        model.acceptModification(for: flow)
                    }
                    .tint(Theme.allow)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
            .padding(12)
            .background(Theme.deny.opacity(0.10), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .accessibilityIdentifier("paravan.alert.modified")
        } else if let skipped = model.skippedWildcardRule(for: flow) {
            Label(settings.t(.alertWildcardSkipped, model.ruleSummary(skipped)), systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Theme.caution)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var fullAlert: some View {
        VStack(alignment: .leading, spacing: 14) {
            modificationBanner
            HStack(alignment: .top, spacing: 12) {
                ProcessIcon(process: flow.process, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    // Süreç adı ve karşı uç ayrı satırlardadır: uzun (ya da yanıltıcı) bir ad karşı ucu ekrandan itemez.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flow.process.displayName)
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(destinationLine)
                            .font(.system(.title3, design: .rounded))
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(headline)
                    Text(subline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if let problem = model.signatureProblem(of: flow.process), problem.isIssue {
                            Chip(text: settings.t(.alertUnsignedWarning), systemImage: "exclamationmark.triangle.fill", tint: Theme.caution)
                        }
                        if model.pendingFlows.count > 1 {
                            Chip(text: settings.t(.alertQueued, model.pendingFlows.count - 1), systemImage: "tray.full")
                        }
                    }
                    if let problem = model.signatureProblem(of: flow.process) {
                        Text(model.problemText(problem))
                            .font(.caption)
                            .foregroundStyle(problem.isIssue ? Theme.caution : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let libraries = model.invalidatingLibraries(pid: flow.pid, process: flow.process) {
                            Text(libraries).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    ForEach(Array(AlertWarning.warnings(processPath: flow.process.path, host: flow.remoteHost, address: flow.remoteAddress, process: flow.process).enumerated()), id: \.offset) { _, warning in
                        Label(model.warningText(warning), systemImage: "exclamationmark.bubble")
                            .font(.caption)
                            .foregroundStyle(Theme.caution)
                            .fixedSize(horizontal: false, vertical: true)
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
                Picker(settings.t(.alertScopeLabel), selection: gated($remoteScope)) {
                    // Ana makine adı yoksa alan adı seçeneği yoktur (IP'nin bir parçası alan adı gibi gösterilmez).
                    if let host = flow.remoteHost { Text(DomainName.registrableDomain(host)).tag(RuleTemplate.RemoteScope.domain) }
                    if let host = flow.remoteHost { Text(host).tag(RuleTemplate.RemoteScope.host) }
                    Text(flow.remoteAddress).tag(RuleTemplate.RemoteScope.address)
                    if IPAddress.isLocal(flow.remoteAddress) { Text(settings.t(.remoteLocalNetwork)).tag(RuleTemplate.RemoteScope.localNetwork) }
                    Text(settings.t(.remoteAny)).tag(RuleTemplate.RemoteScope.any)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .disabled(once)
                .id(controlsRefresh)
                HStack(spacing: 10) {
                    Picker(settings.t(.inspectorLifetime), selection: gated($lifetime)) {
                        ForEach(lifetimes, id: \.self) { Text(model.lifetimeTitle($0)).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 190)
                    .disabled(once)
                    if showDetails || settings.alertDetailLevel != .standard {
                        Picker(settings.t(.inspectorPorts), selection: gated($portScope)) {
                            Text(settings.t(.portAnyAndProtocol)).tag(RuleTemplate.PortScope.any)
                            if let port = rulePort {
                                Text(settings.t(.portOnlyFormat, Int(port))).tag(RuleTemplate.PortScope.portOnly)
                                Text(settings.t(.portAndProtocolFormat, Int(port), flow.ipProtocol.shortName)).tag(RuleTemplate.PortScope.portAndProtocol)
                            }
                        }
                        .labelsHidden()
                        .disabled(once)
                    }
                    Spacer()
                    if let profile = model.profiles.first(where: { $0.id == model.activeProfileID }) {
                        Picker(settings.t(.inspectorProfile), selection: gated($inActiveProfile)) {
                            Text(settings.t(.alertProfileActive, profile.name)).tag(true)
                            Text(settings.t(.alertProfileAll)).tag(false)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(once)
                    }
                    Toggle(settings.t(.alertOnce), isOn: gated($once))
                        .toggleStyle(.checkbox)
                        .font(.callout)
                }
                .id(controlsRefresh)
                if !model.canEdit {
                    // Düzenleme kilitliyken uyarı kalıcı kural oluşturamaz; sunulmayan süreler bu yüzden yoktur.
                    Label(settings.t(.alertLockedLifetimeNote), systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))

            if let policy = model.accessPolicy(for: flow.process) {
                let matching = model.accessPolicyDescriptions(for: flow, policy: policy)
                if !matching.isEmpty || openSection == .policy {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(settings.t(.iapTitle), systemImage: "text.bubble").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        AccessPolicyView(policy: policy, connections: matching, showsApplication: openSection == .policy || matching.isEmpty)
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                }
            }

            if showDetails {
                details
            }
            if openSection == .note {
                TextField(settings.t(.alertNotePrompt), text: $note, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .disabled(once)
            }

            queueControls

            HStack(spacing: 10) {
                // Bölüm düğmeleri: Açıklama (I), Ayrıntılar (D), Not (C); ⌘← / ⌘→ bölümler arasında gezer.
                HStack(spacing: 6) {
                    if model.accessPolicy(for: flow.process) != nil {
                        sectionButton(.policy, title: settings.t(.iapTitle), symbol: "text.bubble", key: "i")
                    }
                    sectionButton(.details, title: settings.t(.alertDetails), symbol: "info.circle", key: "d")
                    sectionButton(.note, title: settings.t(.alertNoteSection), symbol: "note.text", key: "c")
                }
                .buttonStyle(.glass)
                .controlSize(.regular)
                .fixedSize()
                Spacer()
                Button {
                    deny()
                } label: {
                    Label(settings.t(.ruleDeny).capitalized(with: settings.locale), systemImage: "xmark")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.deny)
                .keyboardShortcut(armed ? (settings.alertConfirmWithReturn ? .cancelAction : KeyboardShortcut(.escape, modifiers: .command)) : nil)
                Button {
                    allow()
                } label: {
                    Label(settings.t(.ruleAllow).capitalized(with: settings.locale), systemImage: "checkmark")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.glassProminent)
                .tint(Theme.allow)
                .keyboardShortcut(armed ? (settings.alertConfirmWithReturn ? .defaultAction : KeyboardShortcut(.return, modifiers: .command)) : nil)
            }
            .controlSize(.large)
        }
        .padding(18)
        .frame(width: 540)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.heroGradient, lineWidth: 2))
        .padding(6)
    }

    /// Kuralın yazılacağı bağlantı noktası: gelen bağlantıda dinlenen yerel bağlantı noktası.
    private var rulePort: UInt16? { flow.direction == .incoming ? flow.localPort : flow.remotePort }

    private var headline: String {
        flow.direction == .incoming
            ? settings.t(.alertIncomingHeadline, flow.process.displayName, flow.remoteDisplay)
            : settings.t(.alertOutgoingHeadline, flow.process.displayName, flow.remoteDisplay)
    }

    /// Karşı uç, kendi satırında ("… adresine bağlanmak istiyor").
    private var destinationLine: String {
        settings.t(flow.direction == .incoming ? .alertIncomingSource : .alertOutgoingDestination, flow.remoteDisplay)
    }

    private var subline: String {
        var parts: [String] = []
        if let via = flow.via { parts.append(settings.t(.ruleVia, model.processName(via))) }
        if let user = flow.user, user != NSUserName() { parts.append(settings.t(.ruleUser, user)) }
        if let port = rulePort { parts.append(settings.t(.alertPortLine, Int(port), flow.ipProtocol.shortName)) }
        if flow.remoteHost != nil { parts.append(settings.t(.alertAddressLine, flow.remoteAddress)) }
        if let team = flow.process.teamIdentifier { parts.append(settings.t(.alertSignedBy, team)) } else if flow.process.isAppleSystem { parts.append(settings.t(.alertSignedByApple)) }
        return parts.joined(separator: " · ")
    }

    private var details: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 4) {
                row(settings.t(.inspectorPath), flow.process.path)
                if let bundle = flow.process.bundleIdentifier { row(settings.t(.inspectorBundleID), bundle) }
                if let codeID = flow.process.codeID { row(settings.t(.inspectorCodeID), codeID) }
                if let developer = model.developerName(for: flow.process) { row(settings.t(.inspectorDeveloper), developer) }
                row(settings.t(.inspectorPID), String(flow.pid))
                if let parent = model.parentProcessText(pid: flow.pid) { row(settings.t(.inspectorParent), parent) }
                if let arguments = model.processArgumentsText(pid: flow.pid) { row(settings.t(.inspectorArguments), arguments) }
                ForEach(model.launchJobRows(for: flow.process.path)) { job in row(settings.t(.inspectorLaunchJob), job.text).help(job.help) }
                if let owner = model.systemExtensionRow(for: flow.process) { row(settings.t(.inspectorSystemExtension), owner.text).help(owner.help) }
                if let host = flow.remoteHost { row(settings.t(.inspectorHostname), host) }
                row(settings.t(.inspectorAddress), flow.remoteAddress)
                if let kind = model.addressKindText(for: flow.remoteAddress) { row(settings.t(.inspectorAddressKind), kind) }
                if let organization = model.organization(for: flow.remoteAddress) { row(settings.t(.inspectorOrganization), organization.label) }
                if flow.remoteHost == nil, let name = model.reverseName(for: flow.remoteAddress) { row(settings.t(.inspectorReverseDNS), name) }
                row(settings.t(.columnPort), flow.remotePort.map(String.init) ?? "–")
                if let service = model.serviceName(port: flow.direction == .incoming ? flow.localPort : flow.remotePort, ipProtocol: flow.ipProtocol) {
                    row(settings.t(.inspectorService), service)
                }
                if let local = flow.localPort { row(settings.t(.inspectorLocalPorts), String(local)) }
                row(settings.t(.columnProtocol), flow.ipProtocol.shortName)
                row(settings.t(.inspectorStarted), settings.date(flow.date))
                if let via = flow.via { row(settings.t(.inspectorVia), model.processName(via) + " — " + via.path) }
                if let user = flow.user { row(settings.t(.inspectorUser), user) }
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

    /// Shift basılıyken "yalnızca bu kez"; Control basılıyken "sonsuza dek" (varsayılan zaten sonsuzsa "süreç kapanana dek").
    private func applyModifierKeys() {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) { once = true }
        if flags.contains(.control) { setLifetime(settings.alertLifetime == .forever ? .untilQuit : .forever) }
    }

    private func allow() {
        guard acceptsDecision() else { return }
        applyModifierKeys()
        countdownCancelled = true
        commit(.allow)
    }

    private func deny() {
        guard acceptsDecision() else { return }
        applyModifierKeys()
        countdownCancelled = true
        if model.shouldWarnBeforeDeny(flow) {
            confirmDeny = true
        } else {
            commit(.deny)
        }
    }

    private func commit(_ action: RuleAction) {
        // Kilitliyken sunulmayan bir süre (uyarı açıkken kilitlendiyse) kurala yazılmaz.
        let effective = AlertInputGate.effectiveLifetime(lifetime, canEdit: model.canEdit)
        let template = RuleTemplate(remoteScope: remoteScope, portScope: portScope, lifetime: effective, profileID: inActiveProfile ? model.activeProfileID : nil)
        model.decide(flow, action: action, template: template, once: once, note: note)
    }
}

/// "Diğerlerini İncele": bekleyen öteki bağlantılar; her biri bir kez yanıtlanabilir ya da tam uyarısı öne alınabilir.
struct AlertQueueView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let current: UUID
    /// Liste göründüğünden ya da satırlar yer değiştirdiğinden beri geçen ilk anlarda yanıt kabul edilmez: bir satır
    /// yanıtlanınca alttaki satır aynı yere kayar ve çift tıklama ona düşerdi.
    @State private var armedAt = Date()

    private func accepts() -> Bool {
        AlertInputGate.isArmed(shownAt: armedAt) && model.acceptsAlertInput()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(settings.t(.alertQueueTitle)).font(.headline)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(model.pendingFlows.filter { $0.id != current }) { flow in
                        HStack(spacing: 8) {
                            ProcessIcon(process: flow.process, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(flow.process.displayName).font(.callout.weight(.medium)).lineLimit(1)
                                Text(flow.remoteDisplay + (flow.remotePort.map { ":\($0)" } ?? "")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 6)
                            Button(settings.t(.alertShowAlert)) { if accepts() { model.bringAlertToFront(flow) } }
                            Button(settings.t(.alertDenyOnce)) { if accepts() { model.answerQueued(flow, action: .deny) } }
                                .tint(Theme.deny)
                            Button(settings.t(.alertAllowOnce)) { if accepts() { model.answerQueued(flow, action: .allow) } }
                                .tint(Theme.allow)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
            .frame(maxHeight: 320)
        }
        .padding(14)
        .frame(width: 560)
        .onAppear { armedAt = Date() }
        .onChange(of: model.pendingFlows.map(\.id)) { old, new in
            if AlertInputGate.rowsShifted(from: old, to: new) { armedAt = Date() }
        }
        .accessibilityIdentifier("paravan.alert.queue")
    }
}
