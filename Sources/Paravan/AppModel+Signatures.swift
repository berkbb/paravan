// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import ParavanCore

extension AppModel {
    // MARK: - Kod imzası değişiklikleri

    /// Ağa bağlanan sürecin imzası kaydedilir; aynı yoldaki programın imzası değiştiyse bildirilir ve ayara göre
    /// kullanıcıya sorulur (varsayılan), onaylanmamış öncelikli bir reddetme kuralı oluşturulur ya da yalnızca listelenir.
    /// `user`: süreci çalıştıran hesap (bilinmiyorsa nil); önlem kuralının kimin için oluşacağını belirler.
    func observeSignature(of process: ProcessIdentity, at date: Date = Date(), user: String? = nil) {
        // Paravan'ın kendi ikilileri (uygulama, komut satırı aracı, uzantı) denetlenmez: her derlemede imzaları değişir
        // ve kendine ret kuralı üretmek anlamsızdır.
        guard !Self.isOwnProcess(process) else { return }
        checkRevocation(of: process)
        guard let change = signatureTracker.observe(process, at: date) else {
            scheduleSignatureSave(delay: 60)
            return
        }
        signatureChanges = signatureTracker.changes
        scheduleSignatureSave(delay: 2)
        let before = seenSummary(change.previous)
        let after = signatureSummary(change.current)
        // Program adı ve yolu yalnızca ayrıntıdadır (sistem günlüğünde gizli alan); özet ad içermez.
        log.warning(.filter, "Code signature changed for a program", detail: change.displayName + " — " + change.path + ": " + before + " → " + after)
        if settings.notifySignatureChanges {
            notify(title: t(.notifySignatureTitle), body: t(.notifySignatureBody, change.displayName, after, before))
        }
        showToast(t(.toastSignatureChanged, change.displayName), systemImage: "exclamationmark.shield.fill")
        switch effectiveSignatureResponse {
        case .ask:
            signatureQueue.append(change)
            showNextSignatureAlertIfNeeded()
        case .deny:
            addSignatureDenyRule(for: change, approved: false, now: date, ownFlow: user == currentUserName)
        case .report:
            break
        }
    }

    /// Süreç Paravan'ın kendisi mi? Yalnızca taklit edilemeyenle tanınır: yürütülebilir dosya çalışan uygulamanın kendi
    /// paketinin içindedir (bağlar çözülmüş yolla) ve uygulamanın takımı varsa süreç de aynı takımı ve Paravan'ın
    /// tanımlayıcısını taşır. Paket kimliği (imzasız Info.plist beyanı) ve yolda geçen "Paravan.app" yetmez.
    static func isOwnProcess(_ process: ProcessIdentity) -> Bool {
        isOwnProcess(process, appBundlePath: ownBundlePath, appTeam: ownTeamIdentifier)
    }

    static func isOwnProcess(_ process: ProcessIdentity, appBundlePath: String, appTeam: String?) -> Bool {
        guard !process.path.isEmpty, !appBundlePath.isEmpty else { return false }
        let path = URL(fileURLWithPath: process.path).resolvingSymlinksInPath().path
        guard ProcessIdentity.folder(appBundlePath, contains: path, orEqual: true) else { return false }
        guard let appTeam else { return true }
        let identifier = ParavanIPC.appBundleIdentifier
        guard process.teamIdentifier == appTeam, let signing = process.signingIdentifier else { return false }
        return signing == identifier || signing.hasPrefix(identifier + ".")
    }

    /// Çalışan uygulamanın paketi (bağlar çözülmüş) ve imzasındaki takım (ad-hoc derlemede nil); açılışta bir kez okunur.
    private static let ownBundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
    private static let ownTeamIdentifier = CodeSignature.info(path: Bundle.main.bundlePath, validation: .basic)?.teamIdentifier

    /// "Sor" çalışma kipini izler: Uyarı kipinde sorulur; sessiz kiplerde soru gösterilemez, bu yüzden önlem amaçlı
    /// reddetme kuralı oluşur ("Bağlantı Reddini Geri Al…" ile kabul edilir).
    var effectiveSignatureResponse: SignatureChangeResponse {
        guard settings.signatureChangeResponse == .ask else { return settings.signatureChangeResponse }
        switch settings.operationMode {
        case .alert: return .ask
        case .silentDeny: return .deny
        // Sessiz kipte uyarı gösterilmez; değiştirilmiş programın bağlantıları kullanıcı kabul edene dek önlem olarak reddedilir.
        case .silentAllow: return .deny
        }
    }

    /// Sırada bekleyen ilk imza sorusu yüzen panelde gösterilir.
    func showNextSignatureAlertIfNeeded() {
        // Aynı programın bekleyen bir bağlantı uyarısı varsa soru o uyarının içinde sorulur; ayrı panel açılmaz.
        guard let change = signatureQueue.first(where: { change in !pendingFlows.contains { $0.process.path == change.path } }),
              !alertWindows.isShowing(change.id) else { return }
        alertWindows.present(signatureChange: change, model: self)
    }

    /// Bağlantı uyarısındaki akışın programı için yanıt bekleyen imza değişikliği.
    func pendingSignatureChange(for flow: FlowDescriptor) -> SignatureTracker.Change? {
        guard !flow.process.path.isEmpty else { return nil }
        return signatureQueue.first { $0.path == flow.process.path }
    }

    /// Bağlantı uyarısında "Değişikliği Kabul Et": kurallar yeni imzaya taşınır, akış yeniden değerlendirilir; bir kural
    /// karar verirse uyarı o kararla kapanır, yoksa uyarı açık kalır (artık değişiklik bandı olmadan).
    func acceptModification(for flow: FlowDescriptor) {
        guard let change = pendingSignatureChange(for: flow) else { return }
        // Akış, kurallar taşındıktan sonra (yönetici kimliği istendiyse verildikten sonra) yeniden değerlendirilir.
        trustSignatureChange(change) { [self] in reevaluateAfterTrust(flow) }
    }

    /// Kurallar yeni imzaya taşındı: bekleyen akışa bir kural karar veriyorsa uyarı o kararla kapanır. Bu gerçek bir
    /// karardır: gösterim motorunun (bitmiş süreçlerin atalarını koruyan) değil, süzgecin katı ata zinciri kullanılır.
    private func reevaluateAfterTrust(_ flow: FlowDescriptor) {
        guard pendingFlows.contains(where: { $0.id == flow.id }) else { return }
        switch settings.decisionEngine.evaluate(flow, rules: rules, activeProfile: activeProfileID) {
        case .allow: decide(flow, action: .allow, template: nil, once: true)
        case .deny: decide(flow, action: .deny, template: nil, once: true)
        case .ask: break
        }
    }

    /// İmza değişikliğini kabul eder ve bu programın kurallarında kimlik denetimini kapatır (yalnızca yol): program
    /// yeniden imzalandığında (ör. geliştirici derlemesi) kurallar uymaya devam eder. Kimlik denetimini kapatmak kuralı
    /// zayıflatır: herkesin (ya da başka bir hesabın) kuralıysa taşıma ile birlikte tek bir yönetici kimliği sorusu.
    func disableIdentityCheck(for flow: FlowDescriptor) {
        guard requireEditing(), let change = pendingSignatureChange(for: flow) else { return }
        let weakened: (Rule) -> Bool = { $0.process.path == change.path && !$0.isLocked && $0.identityLevel != .folder }
        trustSignatureChange(change, alsoAffecting: rules.filter(weakened)) { [self] in
            reevaluateAfterTrust(flow)
            var changed = 0
            for index in rules.indices where weakened(rules[index]) {
                rules[index].identityLevel = .path
                changed += 1
            }
            if changed > 0 { documentChanged() }
            log.info(.rules, "Identity check turned off for a program (\(changed) rules)", detail: change.displayName)
        }
    }

    /// Bağlantı uyarısında değişikliği reddet: önlem kuralı oluşur ve bu bağlantı reddedilir.
    func denyModification(for flow: FlowDescriptor) {
        guard let change = pendingSignatureChange(for: flow) else { return }
        denySignatureChange(change, flowUser: flow.user)
        if pendingFlows.contains(where: { $0.id == flow.id }) { decide(flow, action: .deny, template: nil, once: true) }
    }

    /// Kurallar penceresinde "Bağlantı Reddini Geri Al…": önlem kuralı silinir, programın öteki kuralları şimdiki imzaya
    /// taşınır ve aynı yoldaki değişiklik kayıtları kapanır.
    func requestRevokeDenial(_ rule: Rule) {
        alert = AlertItem(
            title: t(.ruleRevokeDenialTitle, processName(rule.process)), message: t(.ruleRevokeDenialMessage),
            actionTitle: t(.alertAcceptModification), action: { [weak self] in self?.revokeDenial(rule.id) }
        )
    }

    func revokeDenial(_ ruleID: UUID) {
        guard requireEditing(), let rule = rules.first(where: { $0.id == ruleID }), rule.origin == .identityCheck else { return }
        let path = rule.process.path
        let moves: (Rule) -> Bool = { other in
            !path.isEmpty && !other.isLocked && other.process.path == path
                && (other.process.matchKey != rule.process.matchKey || other.process.codeHash != rule.process.codeHash)
        }
        // Önlem kuralı herkes içindir ve taşınan kurallar herkesin olabilir: kapı denetler.
        withGlobalRuleAuthorization(affecting: rules.filter { $0.id == ruleID || moves($0) }) { [self] in
            guard rules.contains(where: { $0.id == ruleID }) else { return }
            rules.removeAll { $0.id == ruleID }
            var moved = 0
            if !path.isEmpty {
                for index in rules.indices where moves(rules[index]) {
                    rules[index].process.signingIdentifier = rule.process.signingIdentifier
                    rules[index].process.teamIdentifier = rule.process.teamIdentifier
                    rules[index].process.isAppleSystem = rule.process.isAppleSystem
                    rules[index].process.codeHash = rule.process.codeHash
                    moved += 1
                }
                for change in signatureChanges where change.path == path { signatureTracker.dismissChange(change.id) }
                signatureChanges = signatureTracker.changes
                for change in signatureQueue where change.path == path { alertWindows.dismiss(change.id) }
                signatureQueue.removeAll { $0.path == path }
                saveSignaturesNow()
            }
            selectedRuleIDs.remove(ruleID)
            documentChanged()
            log.info(.rules, "Revoked a precautionary denial; \(moved) rule(s) moved", detail: rule.process.displayName)
            showToast(t(.toastSignatureTrusted, processName(rule.process), moved))
        }
    }

    /// İmza sorunu yüzünden bu akışa uygulanmayan "herhangi bir süreç" kuralı (uyarıdaki açıklama).
    func skippedWildcardRule(for flow: FlowDescriptor) -> Rule? {
        settings.ruleEngine.skippedWildcardRule(for: flow, rules: rules, activeProfile: activeProfileID)
    }

    /// Önceki imzanın okunur özeti; ad-hoc programlarda kod sağlamasının başı da gösterilir.
    func seenSummary(_ seen: SignatureTracker.Seen) -> String {
        guard let signing = seen.signingIdentifier, !signing.isEmpty else { return t(.signatureUnsigned) }
        if seen.teamIdentifier == nil, let hash = seen.codeHash { return t(.signatureAdHocFormat, signing, String(hash.prefix(8))) }
        return seen.teamIdentifier.map { signing + " (" + $0 + ")" } ?? signing
    }

    /// "Yeni İmzaya Güven": eski imzaya yazılmış kurallar yeni imzaya taşınır; değişiklik listeden kalkar.
    /// `followUp` kurallar taşındıktan sonra, aynı yetkiyle çalışır; `alsoAffecting` kapının ayrıca denetleyeceği kurallar.
    func trustSignatureChange(_ change: SignatureTracker.Change, alsoAffecting extra: [Rule] = [], then followUp: (() -> Void)? = nil) {
        guard requireEditing() else { return }
        // Taşınan kurallar ve silinecek önlem kuralları herkesi etkiliyorsa ve ayar gerektiriyorsa önce yönetici kimliği istenir.
        let affected = rules.filter { rule in
            (!rule.isLocked && Self.isWritten(for: change.previous, rule, path: change.path))
                || (rule.origin == .identityCheck && rule.process.path == change.path)
        }
        withGlobalRuleAuthorization(affecting: affected + extra) { [self] in
            moveRules(toSignatureOf: change)
            followUp?()
        }
    }

    /// Kural, değişiklikten önceki imzaya mı yazılmış? İmzalı programda imza anahtarı karşılaştırılır. İmzasız programın
    /// kuralı paket kimliğiyle anahtarlanmış olabilir ("bundle:…", önceki kayıtta paket kimliği yoktur): aynı yoldaki
    /// imzasız kural da önceki imzaya yazılmış sayılır.
    static func isWritten(for previous: SignatureTracker.Seen, _ rule: Rule, path: String) -> Bool {
        let oldKey = ProcessIdentity(path: path, signingIdentifier: previous.signingIdentifier, teamIdentifier: previous.teamIdentifier).matchKey
        if rule.process.matchKey == oldKey { return true }
        let unsigned: (String?) -> Bool = { $0?.isEmpty ?? true }
        return unsigned(previous.signingIdentifier) && unsigned(rule.process.signingIdentifier) && !rule.process.isAnyAppleProcess && rule.process.path == path
    }

    private func moveRules(toSignatureOf change: SignatureTracker.Change) {
        var moved = 0
        // Bu değişiklik için daha önce oluşmuş önlem kuralı kalkar.
        let before = rules.count
        rules.removeAll { $0.origin == .identityCheck && $0.process.path == change.path }
        if rules.count != before { documentChanged() }
        for index in rules.indices where !rules[index].isLocked && Self.isWritten(for: change.previous, rules[index], path: change.path) {
            rules[index].process.signingIdentifier = change.current.signingIdentifier
            rules[index].process.teamIdentifier = change.current.teamIdentifier
            rules[index].process.isAppleSystem = change.current.isAppleSystem
            rules[index].process.codeHash = change.current.isAdHocSigned ? change.current.codeHash : nil
            // Dosya özeti de yeni dosyaya taşınır: eski özetle kalan kural (imzasızken sabitlenmişti) bir daha uymazdı.
            rules[index].process.fileHash = change.current.fileHash
            moved += 1
        }
        if moved > 0 { documentChanged() }
        log.info(.rules, "Trusted the new signature of a program; \(moved) rule(s) moved", detail: change.displayName)
        showToast(t(.toastSignatureTrusted, change.displayName, moved))
        resolveSignatureChange(change)
    }

    /// "Bağlantıları Reddet": kullanıcının seçimiyle (onaylı) öncelikli reddetme kuralı. `flowUser`: soru bir bağlantı
    /// uyarısında sorulduysa akışın hesabı; panelde ya da ayarlarda (akışsız) kullanıcı kendi adına karar verir.
    func denySignatureChange(_ change: SignatureTracker.Change, flowUser: String? = nil) {
        guard requireEditing() else { return }
        addSignatureDenyRule(for: change, approved: true, now: Date(), ownFlow: flowUser.map { $0 == currentUserName } ?? true)
        showToast(t(.toastSignatureDenied, change.displayName), systemImage: "xmark.shield.fill")
        resolveSignatureChange(change)
    }

    /// "Sonra Karar Ver": panel kapanır, değişiklik Ayarlar › Güvenlik'te kalır.
    func postponeSignatureChange(_ change: SignatureTracker.Change) {
        signatureQueue.removeAll { $0.id == change.id }
        alertWindows.dismiss(change.id)
        showNextSignatureAlertIfNeeded()
    }

    private func resolveSignatureChange(_ change: SignatureTracker.Change) {
        forgetSignatureChange(change.id)
        postponeSignatureChange(change)
    }

    /// Önlem kuralı. Yönetici kimliği gerekiyorsa ve değişiklik kullanıcının kendi akışında görüldüyse kural bu kullanıcı
    /// içindir (öteki yeni kurallar gibi daralır): kullanıcı kendi programının güncellemesine yönetici olmadan güvenebilir
    /// ve reddi geri alabilir. Başka bir hesabın (ya da hesabı bilinmeyen) akışında görülen değişikliğin kuralı herkes
    /// içindir; ona güvenmek yönetici kimliği ister.
    private func addSignatureDenyRule(for change: SignatureTracker.Change, approved: Bool, now: Date, ownFlow: Bool) {
        let before = seenSummary(change.previous)
        var rule = SignatureTracker.denyRule(for: change, notes: t(.signatureRuleNote, before, signatureSummary(change.current), settings.date(change.date)), now: now)
        rule.isApproved = approved
        if requiresAdministratorForGlobalRules, ownFlow { rule.user = currentUserName }
        guard !rules.contains(where: { $0.signature == rule.signature }) else { return }
        rules.append(rule)
        documentChanged()
        log.info(.rules, "Created a deny rule for a changed signature", detail: change.displayName)
    }

    /// Takımlı imzanın sertifikası ya da onayı iptal edilmiş mi? Ağ gerektirir (OCSP): program başına bir kez, arka planda.
    /// Paketlenmemiş çalıştırmalarda (testler) yapılmaz.
    func checkRevocation(of process: ProcessIdentity) {
        guard Bundle.main.bundleIdentifier == ParavanIPC.appBundleIdentifier, let team = process.teamIdentifier, !process.path.isEmpty,
              !process.isAppleSystem else { return }
        let key = process.path + "|" + team
        guard revocationChecked.insert(key).inserted else { return }
        let path = process.path
        // Denetimler tek bir düşük öncelikli kuyrukta sırayla yapılır: açılışta görülen onlarca program aynı anda
        // denetlenince bütün çekirdekler dolu kalıyordu.
        Self.revocationQueue.async { [weak self] in
            guard CodeSignature.isRevoked(path: path) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.revokedPaths.insert(path)
                self.log.warning(.filter, "The signing certificate or notarization was revoked", detail: path)
                self.showToast(self.t(.problemRevoked), systemImage: "exclamationmark.shield.fill")
            }
        }
    }

    static let revocationQueue = DispatchQueue(label: "paravan.revocation", qos: .utility)

    /// Sürecin kimlik sorunu: iptal denetiminin sonucu imzadan okunan sorunun önüne geçer.
    func signatureProblem(of process: ProcessIdentity) -> SignatureProblem? {
        if revokedPaths.contains(process.path) { return .revoked }
        if let problem = process.signatureProblem { return problem }
        return process.signingIdentifier == nil && !process.path.isEmpty ? .unsigned : nil
    }

    /// Sürecin geliştiricisinin adı (yaprak sertifikadaki kuruluş); yalnızca gösterilir. Süreç takımlı, Apple dışı ve
    /// imza sorunsuz olmalı (geliştirme sertifikası bilgi sayılır; iptal edilmiş imzada gösterilmez); diskteki programın
    /// imzası da aynı takımı taşımalı. İmza arka planda okunur: sonuç gelene dek nil döner, gelince görünüm yenilenir.
    func developerName(for process: ProcessIdentity) -> String? {
        guard let team = process.teamIdentifier, !process.path.isEmpty, !process.isAppleSystem, process.signingIdentifier != nil else { return nil }
        switch signatureProblem(of: process) {
        case nil, .developerBuild: break
        default: return nil
        }
        guard case .some(.some(let developer)) = SignatureLookups.shared.developer(path: process.path), developer.team == team else { return nil }
        return developer.name
    }

    /// Kütüphane yüzünden geçersiz imzada sorumlu kütüphaneler (çalışan süreçten okunur; yoksa nil). Kütüphanelerin
    /// imzası arka planda doğrulanır: sonuç gelene dek nil döner, gelince görünüm yeniden çizilir.
    func invalidatingLibraries(pid: Int32, process: ProcessIdentity) -> String? {
        guard signatureProblem(of: process) == .libraryInvalidated,
              let found = SignatureLookups.shared.unsignedLibraries(pid: pid, executable: process.path)
        else { return nil }
        return found.isEmpty ? nil : t(.problemLibraryPaths, found.joined(separator: "\n"))
    }

    func problemText(_ problem: SignatureProblem) -> String {
        switch problem {
        case .unsigned: t(.problemUnsigned)
        case .invalid: t(.problemInvalid)
        case .libraryInvalidated: t(.problemLibraryInvalidated)
        case .revoked: t(.problemRevoked)
        case .developerBuild: t(.problemDeveloperBuild)
        case .unreadable: t(.problemUnreadable)
        case .adHoc: t(.problemAdHoc)
        case .notAppleRoot: t(.problemNotAppleRoot)
        case .processEnded: t(.problemProcessEnded)
        }
    }

    func warningText(_ warning: AlertWarning) -> String {
        switch warning {
        case .translocated: t(.warningTranslocated)
        case .internationalizedDomain(let unicode, let ascii): t(.warningInternationalDomain, unicode, ascii)
        case .unusualAddress(let address, let kind, let range): t(.warningUnusualAddress, address, addressKindTitle(kind), range)
        case .networkTool(let name): t(.warningNetworkTool, name)
        }
    }

    func identityLevelTitle(_ level: IdentityLevel) -> String {
        switch level {
        case .signature: t(.identityLevelSignature)
        case .codeIdentifier: t(.identityLevelCodeIdentifier)
        case .path: t(.identityLevelPath)
        case .folder: t(.identityLevelFolder)
        }
    }

    /// "kimlik (takım)" ya da imzasız.
    func signatureSummary(_ process: ProcessIdentity) -> String {
        guard let signing = process.signingIdentifier, !signing.isEmpty else { return t(.signatureUnsigned) }
        if process.teamIdentifier == nil, let hash = process.codeHash { return t(.signatureAdHocFormat, signing, String(hash.prefix(8))) }
        return process.teamIdentifier.map { signing + " (" + $0 + ")" } ?? signing
    }

    func dismissSignatureChange(_ id: UUID) {
        // Ayarlar › Güvenlik'teki düğmeler de düzenleme kilidine uyar (değişikliği kapatmak onu yanıtsız bırakır).
        guard requireEditing() else { return }
        forgetSignatureChange(id)
    }

    private func forgetSignatureChange(_ id: UUID) {
        signatureTracker.dismissChange(id)
        signatureChanges = signatureTracker.changes
        scheduleSignatureSave(delay: 1)
    }

    func clearSignatureChanges() {
        guard requireEditing() else { return }
        signatureTracker.clearChanges()
        signatureChanges = []
        scheduleSignatureSave(delay: 1)
    }

    private func scheduleSignatureSave(delay: Int) {
        // "Tüm verileri sil"den sonra silinen klasör yeniden oluşmasın.
        guard !uninstallDeletedData else { return }
        // Daha kısa bir gecikme istendiyse bekleyen yazma onunla değiştirilir; aksi hâlde bekleyen yazma korunur.
        if signatureSaveTask != nil, delay >= 60 { return }
        signatureSaveTask?.cancel()
        signatureSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.saveSignaturesNow()
        }
    }

    func saveSignaturesNow() {
        signatureSaveTask?.cancel()
        signatureSaveTask = nil
        guard !uninstallDeletedData else { return }
        do {
            try signatureStore.save(signatureTracker)
        } catch {
            log.warning(.filter, "Signature records could not be saved", detail: error.localizedDescription)
        }
    }
}

extension AppModel {
    // MARK: - Benzetilmiş girdiye karşı koruma

    /// Uyarı düğmesine gelen olay gerçek bir kullanıcıdan mı? Benzetilmişse yok sayılır ve (dakikada bir) bildirilir.
    func acceptsAlertInput(now: Date = Date()) -> Bool {
        guard settings.securityBlockSimulatedInput, let app = NSApp else { return true }
        let event = app.currentEvent
        let relevant: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
        let stateID: Int64?
        let sourcePID: Int64?
        if let event, relevant.contains(event.type) {
            // CGEvent yoksa olay sınıflandırılamaz; uyarı kullanılamaz hâle gelmesin diye kabul edilir.
            guard let cgEvent = event.cgEvent else { return true }
            stateID = cgEvent.getIntegerValueField(.eventSourceStateID)
            sourcePID = cgEvent.getIntegerValueField(.eventSourceUnixProcessID)
        } else {
            stateID = nil
            sourcePID = nil
        }
        guard SyntheticInput.isSynthetic(sourceStateID: stateID, sourcePID: sourcePID, voiceOverRunning: NSWorkspace.shared.isVoiceOverEnabled) else { return true }
        let pid = event?.cgEvent.map { pid_t($0.getIntegerValueField(.eventSourceUnixProcessID)) } ?? 0
        let source = pid > 0 ? (NSRunningApplication(processIdentifier: pid)?.localizedName ?? String(pid)) : t(.unknown)
        log.warning(.filter, "Ignored simulated input in a connection alert", detail: source)
        if lastSimulatedInputNotice.map({ now.timeIntervalSince($0) > 60 }) ?? true {
            lastSimulatedInputNotice = now
            notify(title: t(.simulatedInputTitle), body: t(.simulatedInputBody, source))
        }
        return false
    }
}
