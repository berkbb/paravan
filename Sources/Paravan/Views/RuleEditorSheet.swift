// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Kural düzenleyici: süreç, karar, yön, karşı uç, bağlantı noktası, protokol, yaşam süresi, profil, notlar.
struct RuleEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var rule: Rule
    @State private var remoteKind: RemoteKind
    @State private var remoteText: String
    @State private var portText: String
    @State private var localPortText: String
    @State private var userText: String
    @State private var confirmsWeakening = false
    /// Yönetici kimliği soruluyor: alanlar ve düğmeler kapalıdır, kaydedilen yetki verilen taslaktır.
    @State private var isAuthorizing = false
    private let originalLevel: IdentityLevel
    @State private var validationKey: LKey?
    /// Özel süre alanı (dakika; metin olarak tutulur, görünen değer kaydedilen değerdir) ve düzenlenen kural zaten özel
    /// süreliyse açılıştaki kalan süresi. İkisi de bir kez, sayfa açılırken alınır; alan değiştirilmediyse bitiş anı korunur.
    @State private var customMinutesText: String
    @State private var initialCustomMinutesText: String?

    enum RemoteKind: String, CaseIterable, Identifiable {
        case any, domain, host, pattern, address, addressRange, localNetwork, broadcastMulticast, broadcast, multicast, bonjour

        var id: String { rawValue }

        var titleKey: LKey {
            switch self {
            case .any: .remoteAny
            case .domain: .remoteKindDomain
            case .host: .remoteKindHost
            case .pattern: .remoteKindPattern
            case .address: .remoteKindAddress
            case .addressRange: .remoteKindAddressRange
            case .localNetwork: .remoteLocalNetwork
            case .broadcastMulticast: .remoteBroadcastMulticast
            case .broadcast: .remoteBroadcast
            case .multicast: .remoteMulticast
            case .bonjour: .remoteBonjour
            }
        }

        var needsValue: Bool { self == .domain || self == .host || self == .pattern || self == .address || self == .addressRange }

        init(_ remote: RemoteSpec) {
            switch remote {
            case .any: self = .any
            case .domain: self = .domain
            case .host: self = .host
            case .address: self = .address
            case .addressRange, .addressSpan: self = .addressRange
            case .pattern: self = .pattern
            case .localNetwork: self = .localNetwork
            case .broadcastMulticast: self = .broadcastMulticast
            case .broadcast: self = .broadcast
            case .multicast: self = .multicast
            case .bonjour: self = .bonjour
            }
        }
    }

    init(rule: Rule) {
        _rule = State(initialValue: rule)
        _remoteKind = State(initialValue: RemoteKind(rule.remote))
        _remoteText = State(initialValue: rule.remotes.compactMap(\.valueText).joined(separator: ", "))
        _portText = State(initialValue: rule.ports == .any ? "" : rule.ports.text)
        _localPortText = State(initialValue: rule.localPorts == .any ? "" : rule.localPorts.text)
        _userText = State(initialValue: rule.user ?? "")
        originalLevel = rule.identityLevel
        _validationKey = State(initialValue: nil)
        let remaining = rule.lifetime == .custom ? rule.expiresAt.map { RuleEditorInput.remainingMinutesText(until: $0) } : nil
        _initialCustomMinutesText = State(initialValue: remaining)
        _customMinutesText = State(initialValue: remaining ?? "60")
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section(settings.t(.editorProcessSection)) {
                    HStack(spacing: 10) {
                        ProcessIcon(process: rule.process, size: 32)
                        VStack(alignment: .leading) {
                            Text(model.processName(rule.process)).font(.headline)
                            if !rule.process.path.isEmpty {
                                Text(rule.process.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            }
                        }
                        Spacer()
                        Menu(settings.t(.editorChooseProcess)) {
                            Button(settings.t(.editorChooseApplication)) {
                                model.chooseApplication { setProcess($0) }
                            }
                            Button(settings.t(.editorChooseFolder)) {
                                if let identity = model.chooseFolder() { setProcess(identity, level: .folder) }
                            }
                            Button(settings.t(.processAny)) { setProcess(.anyProcess) }
                            Button(settings.t(.processAnyApple)) { setProcess(.anyAppleProcess) }
                        }
                        .fixedSize()
                    }
                    LabeledContent(settings.t(.inspectorVia)) {
                        HStack {
                            Text(rule.via.map(model.processName) ?? settings.t(.editorViaAny)).foregroundStyle(rule.via == nil ? .secondary : .primary)
                            Menu(settings.t(.editorChooseProcess)) {
                                Button(settings.t(.editorChooseApplication)) {
                                    model.chooseApplication { rule.via = $0 }
                                }
                                if rule.via != nil { Button(settings.t(.editorViaClear)) { rule.via = nil } }
                            }
                            .fixedSize()
                        }
                    }
                    if !rule.process.isAnyProcess, !rule.process.isAnyAppleProcess {
                        if rule.identityLevel == .folder {
                            Label(settings.t(.editorFolderNote), systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                        } else {
                            VStack(alignment: .leading, spacing: 3) {
                                Picker(settings.t(.identityLevelTitle), selection: $rule.identityLevel) {
                                    ForEach(IdentityLevel.programLevels, id: \.self) { level in Text(model.identityLevelTitle(level)).tag(level) }
                                }
                                Text(settings.t(.identityLevelNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Toggle(settings.t(.editorIncludesChildren), isOn: $rule.includesChildren)
                            Text(settings.t(.editorIncludesChildrenNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Picker(settings.t(.ownerTitle), selection: Binding(get: { ownerChoice }, set: { choice in
                            switch choice {
                            case .anyone: userText = ""
                            case .me: userText = NSUserName()
                            case .system: userText = UserScope.systemToken
                            case .other: if userText == UserScope.systemToken || userText == NSUserName() || userText.isEmpty { userText = " " }
                            }
                        })) {
                            Text(settings.t(.ownerAnyone)).tag(OwnerChoice.anyone)
                            Text(settings.t(.ownerMe, NSUserName())).tag(OwnerChoice.me)
                            Text(settings.t(.ownerSystem)).tag(OwnerChoice.system)
                            Text(settings.t(.ownerOther)).tag(OwnerChoice.other)
                        }
                        if ownerChoice == .other {
                            TextField(settings.t(.inspectorUser), text: $userText, prompt: Text(settings.t(.editorUserPrompt)))
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                        }
                        Text(settings.t(.editorViaNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section(settings.t(.editorRuleSection)) {
                    Picker(settings.t(.inspectorAction), selection: $rule.action) {
                        Label(settings.t(.ruleAllow).capitalized(with: settings.locale), systemImage: "checkmark.circle.fill").tag(RuleAction.allow)
                        Label(settings.t(.ruleDeny).capitalized(with: settings.locale), systemImage: "xmark.circle.fill").tag(RuleAction.deny)
                        Label(settings.t(.ruleAsk).capitalized(with: settings.locale), systemImage: "questionmark.circle.fill").tag(RuleAction.ask)
                    }
                    .pickerStyle(.segmented)
                    if rule.action == .ask {
                        Text(settings.t(.editorAskNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Picker(settings.t(.inspectorDirection), selection: $rule.direction) {
                        Text(settings.t(.directionOutgoing)).tag(ConnectionDirection.outgoing)
                        Text(settings.t(.directionIncoming)).tag(ConnectionDirection.incoming)
                        Text(settings.t(.directionAny)).tag(ConnectionDirection.any)
                    }
                    Picker(settings.t(.inspectorRemote), selection: $remoteKind) {
                        ForEach(RemoteKind.allCases) { kind in Text(settings.t(kind.titleKey)).tag(kind) }
                    }
                    if remoteKind.needsValue {
                        VStack(alignment: .leading, spacing: 3) {
                            TextField(settings.t(.editorRemoteValue), text: $remoteText, prompt: Text(remotePrompt))
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                            Text(settings.t(remoteKind == .pattern ? .editorPatternNote : .editorRemoteListNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    TextField(settings.t(.inspectorPorts), text: $portText, prompt: Text(settings.t(.editorPortPrompt)))
                        .textFieldStyle(.roundedBorder)
                    if rule.direction != .outgoing || !localPortText.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            TextField(settings.t(.inspectorLocalPorts), text: $localPortText, prompt: Text(settings.t(.editorPortPrompt)))
                                .textFieldStyle(.roundedBorder)
                            Text(settings.t(.editorLocalPortNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Picker(settings.t(.inspectorProtocol), selection: $rule.ipProtocol) {
                        Text(settings.t(.protocolAny)).tag(IPProtocol.any)
                        ForEach([IPProtocol.tcp, .udp, .icmp, .icmpv6], id: \.self) { proto in Text(proto.shortName).tag(proto) }
                    }
                    Toggle(settings.t(.ruleMakePriority), isOn: $rule.isPriority)
                }

                Section {
                    Toggle(settings.t(.ruleNotifyOnMatch), isOn: $rule.notifiesOnMatch)
                    Toggle(settings.t(.rulePlaySoundOnMatch), isOn: $rule.playsSoundOnMatch)
                    if rule.notifiesOnMatch || rule.playsSoundOnMatch {
                        Picker(settings.t(.ruleNotifyScope), selection: $rule.notifyOn) {
                            Text(settings.t(.ruleNotifyBoth)).tag(RuleAction?.none)
                            Text(settings.t(.ruleNotifyAllowed)).tag(RuleAction?.some(.allow))
                            Text(settings.t(.ruleNotifyDenied)).tag(RuleAction?.some(.deny))
                        }
                    }
                    if rule.playsSoundOnMatch {
                        HStack {
                            Picker(settings.t(.ruleSound), selection: $rule.soundName) {
                                Text(settings.t(.ruleSoundDefault)).tag(String?.none)
                                ForEach(AppModel.systemSounds, id: \.self) { name in Text(name).tag(String?.some(name)) }
                            }
                            Button { NSSound(named: NSSound.Name(rule.soundName ?? (rule.action == .allow ? "Pop" : "Basso")))?.play() } label: {
                                Image(systemName: "speaker.wave.2")
                            }
                            .buttonStyle(.borderless)
                            .help(settings.t(.ruleSoundPreview))
                            .accessibilityLabel(settings.t(.ruleSoundPreview))
                        }
                    }
                } header: {
                    Text(settings.t(.editorOnMatchSection))
                } footer: {
                    Text(settings.t(.editorOnMatchNote)).font(.footnote).foregroundStyle(.secondary)
                }

                Section(settings.t(.editorScopeSection)) {
                    Picker(settings.t(.inspectorLifetime), selection: $rule.lifetime) {
                        ForEach(RuleLifetime.allCases, id: \.self) { lifetime in Text(model.lifetimeTitle(lifetime)).tag(lifetime) }
                    }
                    if rule.lifetime == .custom {
                        TextField(settings.t(.editorCustomMinutes), text: $customMinutesText)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                    }
                    Picker(settings.t(.inspectorProfile), selection: $rule.profileID) {
                        Text(settings.t(.profileAll)).tag(UUID?.none)
                        ForEach(model.profiles) { profile in Text(profile.name).tag(UUID?.some(profile.id)) }
                    }
                    TextField(settings.t(.inspectorNotes), text: $rule.notes, axis: .vertical)
                        .lineLimit(2...4)
                }

                if let validationKey {
                    Label(settings.t(validationKey), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout)
                }
            }
            .formStyle(.grouped)
            .disabled(isAuthorizing)

            Divider()
            HStack {
                Text(summaryPreview)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button(settings.t(.buttonCancel)) {
                    model.cancelEditing()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isAuthorizing)
                Button(settings.t(model.isNewRule ? .buttonCreate : .buttonSave)) { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(isAuthorizing)
            }
            .padding(14)
        }
        .frame(width: 560, height: 720)
        .confirmationDialog(settings.t(.identityWeakenTitle), isPresented: $confirmsWeakening) {
            Button(settings.t(.identityWeakenConfirm), role: .destructive) { save(confirmed: true) }
            Button(settings.t(.buttonCancel), role: .cancel) {}
        } message: {
            Text(settings.t(.identityWeakenMessage, model.identityLevelTitle(rule.identityLevel)))
        }
        .accessibilityIdentifier("paravan.ruleEditor")
    }

    private var remotePrompt: String {
        switch remoteKind {
        case .domain: "example.com"
        case .host: "www.example.com"
        case .pattern: "api-*.example.com"
        case .address: "203.0.113.5"
        case .addressRange: "203.0.113.0/24"
        default: ""
        }
    }

    private var summaryPreview: String {
        guard let draft = draft() else { return "" }
        return model.processName(draft.process) + ": " + model.ruleSummary(draft)
    }

    /// Alanlardan kural; geçersizse nil ve uyarı anahtarı.
    private func draft() -> Rule? {
        var draft = rule
        let remote: RemoteSpec?
        switch remoteKind {
        case .any: remote = .any
        case .localNetwork: remote = .localNetwork
        case .broadcastMulticast: remote = .broadcastMulticast
        case .broadcast: remote = .broadcast
        case .multicast: remote = .multicast
        case .bonjour: remote = .bonjour
        case .domain, .host, .pattern, .address, .addressRange:
            // Virgül, boşluk ya da satırla ayrılmış birden çok değer: hepsi aynı türde olmalı. Aralıkta "a - b" tek değerdir.
            let source = remoteKind == .addressRange ? remoteText.replacingOccurrences(of: #"\s*-\s*"#, with: "-", options: .regularExpression) : remoteText
            let values = source.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
            guard !values.isEmpty else { return nil }
            var list: [RemoteSpec] = []
            for text in values {
                let item: RemoteSpec?
                switch remoteKind {
                case .domain: item = DomainName.isValid(text) ? .domain(text.lowercased()) : nil
                case .host: item = DomainName.isValid(text) ? .host(text.lowercased()) : nil
                case .pattern: item = HostPattern.isValid(text) ? .pattern(text.lowercased()) : nil
                case .address: item = IPAddress.parse(text) != nil ? .address(text) : nil
                default: item = IPAddress.parseCIDR(text) != nil ? .addressRange(text) : IPAddress.parseSpan(text).map { .addressSpan($0.text) }
                }
                guard let item else { return nil }
                list.append(item)
            }
            draft.setRemotes(list)
            remote = draft.remote
        }
        guard let remote else { return nil }
        if !remoteKind.needsValue { draft.setRemotes([remote]) }
        guard let ports = PortSpec.parse(portText), let localPorts = PortSpec.parse(localPortText) else { return nil }
        draft.ports = ports
        draft.localPorts = localPorts
        // "Belirli bir kullanıcı" seçilip ad boş bırakılırsa kural herkese uygulanmaz; geçersizdir.
        guard !RuleEditorInput.isMissingUser(text: userText) else { return nil }
        let user = userText.trimmingCharacters(in: .whitespaces)
        draft.user = user.isEmpty ? nil : user
        // Özel süre şimdiden sayılır; zaten özel süreli kuralda alan değiştirilmediyse bitiş anı korunur.
        if draft.lifetime == .custom,
           !RuleEditorInput.keepsCustomExpiry(text: customMinutesText, initialText: initialCustomMinutesText, expiresAt: draft.expiresAt) {
            guard let minutes = RuleEditorInput.customMinutes(from: customMinutesText), draft.setCustomLifetime(minutes: minutes) else { return nil }
        }
        return draft
    }

    /// Süreci değiştirir; klasör düzeyi yalnızca klasör seçilince kalır, "herhangi bir süreç"te alt süreç seçeneği kapanır.
    private func setProcess(_ identity: ProcessIdentity, level: IdentityLevel = .signature) {
        rule.process = identity
        if level == .folder || rule.identityLevel == .folder { rule.identityLevel = level }
        if identity.isAnyProcess || identity.isAnyAppleProcess { rule.includesChildren = false }
    }

    enum OwnerChoice: Hashable { case anyone, me, system, other }

    private var ownerChoice: OwnerChoice {
        let user = userText.trimmingCharacters(in: .whitespaces)
        if userText.isEmpty { return .anyone }
        if user == UserScope.systemToken { return .system }
        if user == NSUserName() { return .me }
        return .other
    }

    private func save(confirmed: Bool = false) {
        guard !isAuthorizing else { return }
        if remoteKind.needsValue, remoteText.trimmingCharacters(in: .whitespaces).isEmpty {
            validationKey = .validationRemoteRequired
            return
        }
        guard PortSpec.parse(portText) != nil, PortSpec.parse(localPortText) != nil else {
            validationKey = .validationPortInvalid
            return
        }
        if rule.lifetime == .custom, RuleEditorInput.customMinutes(from: customMinutesText) == nil {
            validationKey = .validationDurationInvalid
            return
        }
        if RuleEditorInput.isMissingUser(text: userText) {
            validationKey = .validationUserRequired
            return
        }
        guard let draft = draft() else {
            validationKey = remoteKind == .address || remoteKind == .addressRange ? .validationAddressInvalid : remoteKind == .pattern ? .validationPatternInvalid : .validationDomainInvalid
            return
        }
        // Kimlik denetimi gevşetiliyorsa önce onay istenir.
        if !confirmed, draft.identityLevel.strength < originalLevel.strength {
            confirmsWeakening = true
            return
        }
        // Ayar açıksa taslak ya da özgün kural herkesi, sistemi ya da başka bir hesabı etkiliyorsa yönetici kimliği istenir.
        // Kimlik penceresi açıkken alanlar ve "Kaydet" kapalıdır; kaydedilen, yetki verilen taslağın kendisidir (alanlar
        // yeniden okunmaz). Düzenleme bu arada kapandıysa hiçbir şey kaydedilmez.
        if model.editingNeedsAdministrator(draft) {
            isAuthorizing = true
            Task {
                let granted = await model.authorizeEditing(draft)
                isAuthorizing = false
                guard granted, model.editingRule != nil else { return }
                model.commitEditing(draft)
                dismiss()
            }
            return
        }
        model.commitEditing(draft)
        dismiss()
    }
}

/// Engel listesi ekleme sayfası: öneriler ya da kendi adresi.
struct BlocklistSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var urlText = ""
    @State private var format: Blocklist.Format = .automatic
    @State private var watchOnly = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                ForEach(AppModel.BlocklistCategory.allCases, id: \.self) { category in
                    Section(settings.t(category.titleKey)) {
                        ForEach(AppModel.catalog.filter { $0.category == category }) { entry in
                            CatalogRow(entry: entry)
                        }
                    }
                }
                Section(settings.t(.blocklistCustomSection)) {
                    TextField(settings.t(.blocklistName), text: $name)
                    TextField(settings.t(.blocklistURL), text: $urlText, prompt: Text("https://…"))
                        .autocorrectionDisabled()
                    Picker(settings.t(.blocklistFormat), selection: $format) {
                        ForEach(Blocklist.Format.allCases, id: \.self) { format in Text(settings.t(format.titleKey)).tag(format) }
                    }
                    Text(settings.t(.blocklistHTTPSNote)).font(.footnote).foregroundStyle(.secondary)
                    Toggle(settings.t(.blocklistWatchOnly), isOn: $watchOnly)
                    Text(settings.t(.blocklistWatchNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button(settings.t(.buttonClose)) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(settings.t(.buttonAdd)) {
                    guard let url = URL(string: urlText.trimmingCharacters(in: .whitespaces)) else { return }
                    let title = name.trimmingCharacters(in: .whitespaces)
                    model.addBlocklist(Blocklist(name: title.isEmpty ? (url.host ?? url.absoluteString) : title, url: url, format: format, isWatchlist: watchOnly))
                    name = ""
                    urlText = ""
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.glassProminent)
                .disabled(URL(string: urlText.trimmingCharacters(in: .whitespaces))?.host == nil)
            }
            .padding(14)
        }
        .frame(width: 540, height: 520)
    }
}

extension Blocklist.Format {
    var titleKey: LKey {
        switch self {
        case .automatic: .formatAutomatic
        case .hosts: .formatHosts
        case .domains: .formatDomains
        case .adblock: .formatAdblock
        case .paravanRules: .formatRules
        }
    }
}

/// Katalogdaki bir liste: ad, açıklama, yaklaşık girdi sayısı, lisans ve ekleme düğmesi.
struct CatalogRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    let entry: AppModel.CatalogEntry

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.blocklist.name).font(.body)
                    if entry.isLarge { Chip(text: settings.t(.catalogLarge), systemImage: "scalemass", tint: Theme.caution) }
                }
                Text(settings.t(entry.description)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(settings.t(.catalogMeta, settings.integer(entry.approximateEntries), entry.license, entry.blocklist.url.host ?? ""))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            if model.blocklists.contains(where: { $0.url == entry.blocklist.url }) {
                Label(settings.t(.blocklistAdded), systemImage: "checkmark").foregroundStyle(.secondary).font(.caption)
            } else {
                Button(settings.t(.buttonAdd)) { model.addBlocklist(entry.blocklist) }
                    .controlSize(.small)
            }
        }
        .help(entry.isLarge ? settings.t(.catalogLargeHelp) : "")
    }
}
