// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ParavanCore

extension AppModel {
    var activeProfile: Profile? { profiles.first { $0.id == activeProfileID } }

    func addProfile(named name: String) {
        guard requireEditing() else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let profile = Profile(name: trimmed)
        profiles.append(profile)
        selectedSection = .profile(profile.id)
        documentChanged()
        log.info(.rules, "Profile created")
    }

    func renameProfile(_ id: UUID, to name: String) {
        guard requireEditing() else { return }
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        profiles[index].name = trimmed
        documentChanged()
    }

    /// Profil silinir; kuralları silinmez, profilsiz kalır ve kapatılıp onaysız işaretlenir (yanlışlıkla geniş uygulanmasın).
    func removeProfile(_ id: UUID) {
        guard requireEditing() else { return }
        // Profilin kuralları kapatılır: herkesin (ya da başka bir hesabın) kuralı varsa yönetici kimliği istenir.
        withGlobalRuleAuthorization(affecting: rules.filter { $0.profileID == id }) { [self] in
            guard profiles.contains(where: { $0.id == id }) else { return }
            let leavingMode = activeProfileID == id ? activeProfile?.operationMode : nil
            profiles.removeAll { $0.id == id }
            if profileSwitching.unknownNetworkProfileID == id {
                profileSwitching.unknownNetworkPolicy = .ask
                profileSwitching.unknownNetworkProfileID = nil
            }
            for index in rules.indices where rules[index].profileID == id {
                rules[index].profileID = nil
                rules[index].isEnabled = false
                rules[index].isApproved = false
            }
            if activeProfileID == id {
                activeProfileID = nil
                syncOperationModeWithProfile(leaving: leavingMode)
            }
            profileSwitching.assignments = profileSwitching.assignments.map { assignment in
                var assignment = assignment
                if assignment.profileID == id { assignment.profileID = nil }
                return assignment
            }
            if case .profile(let selected) = selectedSection, selected == id { selectedSection = .allRules }
            documentChanged()
            log.info(.rules, "Profile removed")
        }
    }

    func activateProfile(_ id: UUID?, automatic: Bool = false) {
        // Elle geçiş kilitliyken yapılamaz (ayar izin vermedikçe); ağa göre kendiliğinden geçiş sürer.
        if !automatic, !(settings.lockAllowsProfileSwitching && !canEdit), !requireEditing() { return }
        // Nasıl etkinleştiği kaydedilir: kullanıcının her seçimi (aynı profil yeniden seçilse de) profili elle seçilmiş
        // yapar; ağa göre değişim yalnızca profili gerçekten değiştirdiğinde "kendiliğinden" işaretler.
        if !automatic { settings.automaticProfileID = nil }
        guard activeProfileID != id else { return }
        let leavingMode = activeProfile?.operationMode
        activeProfileID = id
        if automatic { settings.automaticProfileID = id }
        syncOperationModeWithProfile(leaving: leavingMode)
        documentChanged()
        let name = activeProfile?.name ?? "-"
        log.info(.filter, "Profile activated\(automatic ? " automatically" : "")", detail: name)
        if automatic, settings.notifyProfileSwitch, let profile = activeProfile {
            notify(title: t(.notifyProfileTitle), body: t(.notifyProfileBody, profile.name))
        }
    }

    /// Etkin profilin çalışma kipini uygular. Profilin kendi kipi varsa ona geçilir ve o andaki kip saklanır; kipi olan
    /// profil bırakılınca saklanan kipe dönülür (profilin kipi, ağdan ayrıldıktan sonra da yürürlükte kalmasın).
    /// `leaving`: az önce bırakılan profilin (ya da profilin eski) kipi. Kullanıcı bu arada kipi elle değiştirdiyse
    /// onun seçimi korunur.
    func syncOperationModeWithProfile(leaving: OperationMode?) {
        if let mode = activeProfile?.operationMode {
            // Kipi olan bir profilden ötekine geçerken ilk saklanan (profil öncesi) kip korunur.
            if settings.operationModeBeforeProfile == nil { settings.operationModeBeforeProfile = settings.operationMode }
            if mode != settings.operationMode { setOperationMode(mode) }
            // Kip zorunlu tutuluyorsa değişmemiştir; dönülecek bir şey de yoktur.
            if settings.operationMode != mode { settings.operationModeBeforeProfile = nil }
        } else if let previous = settings.operationModeBeforeProfile {
            settings.operationModeBeforeProfile = nil
            if let leaving, settings.operationMode == leaving, previous != leaving { setOperationMode(previous) }
        }
    }

    // MARK: - Otomatik profil değişimi

    func startNetworkObserver() {
        guard networkObserver == nil else { return }
        let observer = NetworkObserver()
        observer.onChange = { [weak self] id, name in self?.networkChanged(id: id, name: name) }
        observer.start()
        networkObserver = observer
    }

    func networkChanged(id: String?, name: String?) {
        currentNetworkID = id
        currentNetworkName = name
        guard let id, let name else {
            if let name { unidentifiedNetworkJoined(name: name) }
            return
        }
        log.info(.app, "Network changed", detail: name)
        if let index = profileSwitching.assignments.firstIndex(where: { $0.id == id }) {
            profileSwitching.assignments[index].lastSeen = Date()
            profileSwitching.assignments[index].displayName = name
            stampLocation(&profileSwitching.assignments[index])
        }
        guard profileSwitching.isEnabled else { return }
        switch profileSwitching.profile(forNetwork: id, current: activeProfileID) {
        case .some(let profileID):
            activateProfile(profileID, automatic: true)
        case nil:
            pendingNetworkDecision = (id, name)
        }
    }

    /// Yönlendiricisi (MAC adresi) ve erişim noktası okunamayan ağ doğrulanamaz: hiçbir ağın ataması ona uygulanmaz,
    /// önceki ağda kendiliğinden etkinleşmiş (belki daha serbest) profil de orada kalmaz. Bilinmeyen ağ politikası
    /// uygulanır; "sor" politikasında karar kaydedilemeyeceği için kendiliğinden etkinleşmiş profil kapatılır ("sor" ve
    /// "profili kapat" politikaları elle seçilmiş profile dokunmaz). Kapatılan profil sessizce gitmez: bildirim
    /// gösterilir ve kullanıcı profili elle yeniden seçebilir (gözlemci aynı ağ için yeniden bildirim yapmaz).
    func unidentifiedNetworkJoined(name: String) {
        guard profileSwitching.isEnabled else {
            // Otomatik değişim kapalıyken etkin profil elle seçilmiştir: dokunulmaz.
            log.info(.app, "Network could not be identified; the profile is left unchanged", detail: name)
            return
        }
        let target: UUID?
        switch profileSwitching.unknownNetworkPolicy {
        case .keepCurrent: target = activeProfileID
        case .ask, .deactivateProfile:
            // Elle seçilmiş profil kalır: yalnızca ağa göre değişimin etkinleştirdiği profil kapatılır.
            let automatic = activeProfileID != nil && activeProfileID == settings.automaticProfileID
            target = automatic ? nil : activeProfileID
        case .activateProfile: target = profileSwitching.unknownNetworkProfileID.flatMap { id in profiles.contains { $0.id == id } ? id : nil }
        }
        guard target != activeProfileID else {
            log.info(.app, "Network could not be identified; the profile is left unchanged", detail: name)
            return
        }
        let leaving = activeProfile?.name
        log.info(.app, "Network could not be identified; the unknown network policy is applied", detail: name)
        activateProfile(target, automatic: true)
        if target == nil, let leaving {
            notify(title: t(.notifyProfileUnidentifiedTitle), body: t(.notifyProfileUnidentifiedBody, leaving))
        }
    }

    /// Bilinmeyen ağ için kullanıcının kararı: profil (ya da nil: profilsiz) atanır ve uygulanır.
    func assignNetwork(_ id: String, name: String, to profileID: UUID?, keepCurrent: Bool = false) {
        guard requireEditing() else { return }
        // Eski sürümün yalnızca SSID'ye dayanan ataması artık hiçbir ağla eşleşmez; kullanıcı aynı adlı ağı yeniden
        // atayınca eski kayıt (konumu yenisine aktarılarak) kaldırılır. Kendiliğinden taşınmaz: aynı adı taşıyan sahte
        // bir ağ, eski atamanın profilini devralabilirdi.
        let legacyID = NetworkIdentity.legacyID(replacedBy: id)
        let previous = profileSwitching.assignments.first { $0.id == id } ?? profileSwitching.assignments.first { $0.id == legacyID }
        profileSwitching.assignments.removeAll { $0.id == id || $0.id == legacyID }
        var assignment = NetworkAssignment(id: id, displayName: name, profileID: keepCurrent ? nil : profileID, keepsCurrentProfile: keepCurrent, latitude: previous?.latitude, longitude: previous?.longitude)
        stampLocation(&assignment)
        profileSwitching.assignments.append(assignment)
        pendingNetworkDecision = nil
        documentChanged()
        if profileSwitching.isEnabled, currentNetworkID == id, !keepCurrent { activateProfile(profileID, automatic: true) }
    }

    /// Reddedilen girdiden izleyici: süreç seçilir ve yalnızca reddedilenler (gözlemde: reddedilecekler) gösterilir.
    func showDeniedInMonitor(_ process: ProcessIdentity) {
        resetMonitorFilters()
        monitorFilters = [monitorMode == .sampling ? .shadowDenied : .denied]
        selectProcess(process)
        openWindow(WindowID.monitor)
    }

    func removeNetworkAssignment(_ id: String) {
        guard requireEditing() else { return }
        profileSwitching.assignments.removeAll { $0.id == id }
        documentChanged()
    }

    /// Konum Servisleri açıksa ve konum biliniyorsa ağın konumu kaydedilir (Ağlar görünümündeki harita için).
    func stampLocation(_ assignment: inout NetworkAssignment) {
        guard settings.monitorAutoLocation, let located = locatedCoordinate else { return }
        assignment.latitude = located.latitude
        assignment.longitude = located.longitude
    }

    func setProfileSwitchingEnabled(_ enabled: Bool) {
        guard requireEditing() else { return }
        profileSwitching.isEnabled = enabled
        documentChanged()
        if enabled, let id = currentNetworkID, let name = currentNetworkName { networkChanged(id: id, name: name) }
    }

    func setUnknownNetworkPolicy(_ policy: UnknownNetworkPolicy, profileID: UUID? = nil) {
        guard requireEditing() else { return }
        profileSwitching.unknownNetworkPolicy = policy
        profileSwitching.unknownNetworkProfileID = policy == .activateProfile ? profileID : nil
        documentChanged()
    }

    /// Yeni ağ uyarısından: profil oluşturulur ve ağa atanır.
    func createProfile(named name: String, forNetwork id: String, networkName: String) {
        guard requireEditing() else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let profile = Profile(name: trimmed)
        profiles.append(profile)
        assignNetwork(id, name: networkName, to: profile.id)
    }
}

extension AppModel {
    /// Profilin çalışma kipi (nil: profil kipi değiştirmez).
    func setProfileOperationMode(_ mode: OperationMode?, for id: UUID) {
        guard requireEditing(), let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        let leavingMode = profiles[index].operationMode
        profiles[index].operationMode = mode
        if activeProfileID == id { syncOperationModeWithProfile(leaving: leavingMode) }
        documentChanged()
    }

    /// Bilinen ağın görünen adı.
    func renameNetwork(_ id: String, to name: String) {
        guard requireEditing(), let index = profileSwitching.assignments.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        profileSwitching.assignments[index].displayName = trimmed
        documentChanged()
    }
}

extension AppModel {
    /// Profil düzenleyicisinin sonucu: profil eklenir ya da güncellenir; seçilen ağlar bu profile, seçimden çıkarılan
    /// ağlar profilsize atanır.
    func saveProfile(_ profile: Profile, networks: Set<String>) {
        guard requireEditing() else { return }
        var profile = profile
        profile.name = profile.name.trimmingCharacters(in: .whitespaces)
        guard !profile.name.isEmpty else { return }
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            let leavingMode = profiles[index].operationMode
            profiles[index] = profile
            if activeProfileID == profile.id { syncOperationModeWithProfile(leaving: leavingMode) }
        } else {
            profiles.append(profile)
            selectedSection = .profile(profile.id)
        }
        for index in profileSwitching.assignments.indices {
            let id = profileSwitching.assignments[index].id
            if networks.contains(id) {
                profileSwitching.assignments[index].profileID = profile.id
                profileSwitching.assignments[index].keepsCurrentProfile = nil
            } else if profileSwitching.assignments[index].profileID == profile.id {
                profileSwitching.assignments[index].profileID = nil
            }
        }
        documentChanged()
    }

    func beginEditingProfile(_ profile: Profile?) {
        guard requireEditing() else { return }
        let target = profile ?? Profile(name: "")
        profileEditor = ProfileEditorRequest(profile: target, isNew: profile == nil)
    }
}

/// Açık profil düzenleyicisi.
struct ProfileEditorRequest: Identifiable {
    var id: UUID { profile.id }
    let profile: Profile
    let isNew: Bool
}
