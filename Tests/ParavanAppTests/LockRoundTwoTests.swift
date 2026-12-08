// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Paravan
@testable import ParavanCore

/// İkinci inceleme turu: düzenleme kilidi ve korumalar (H-2, M-11), uyarı seçicilerinin girdi denetimi (M-4, M-5) ve
/// menü komutlarının seçimi (L-18). Pencere açılmadan sınanabilen bölümler.
@MainActor
@Suite struct LockRoundTwoTests {
    private func makeModel() throws -> (AppModel, TestDefaults, URL) {
        let defaults = try TestDefaults("ParavanLockRoundTwo")
        let settings = AppSettings(defaults: defaults.defaults, bundle: .main)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ParavanLockRoundTwo-\(UUID().uuidString)")
        let store = RuleStore(fileURL: folder.appendingPathComponent("rules.paravanrules"))
        let model = AppModel(settings: settings, store: store, extensionManager: FakeExtensionManager(), loginItem: FakeLoginItem(), historyKeys: InMemoryHistoryKeyProvider())
        return (model, defaults, folder)
    }

    // MARK: - H-2: süzgeç anahtarı ve çalışma kipi

    @Test func lockedFilterCanBeTurnedOnButNotOff() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.filterEnabled = true
        model.editingLock = .locked
        model.setFilterEnabled(false)
        #expect(model.settings.filterEnabled)
        // Reddedilen değişiklik kilit uyarısını (kilidi açma düğmesiyle) gösterir.
        #expect(model.alert?.title == model.t(.securityLockedTitle))

        model.alert = nil
        model.settings.filterEnabled = false
        model.setFilterEnabled(true)
        #expect(model.settings.filterEnabled)
        #expect(model.alert == nil)

        model.editingLock = .unlockedUntilQuit
        model.setFilterEnabled(false)
        #expect(!model.settings.filterEnabled)
    }

    @Test func lockedOperationModeOnlyMovesToStricterModes() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.operationMode = .alert
        model.editingLock = .locked
        model.chooseOperationMode(.silentAllow)
        #expect(model.settings.operationMode == .alert)
        #expect(model.alert != nil)
        model.alert = nil

        model.chooseOperationMode(.silentDeny)
        #expect(model.settings.operationMode == .silentDeny)
        #expect(model.alert == nil)
        model.chooseOperationMode(.alert)
        #expect(model.settings.operationMode == .silentDeny)

        model.editingLock = .unlocked
        model.chooseOperationMode(.silentAllow)
        #expect(model.settings.operationMode == .silentAllow)
    }

    @Test func automaticProfileSwitchingStillChangesTheModeWhileLocked() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.operationMode = .alert
        let quiet = Profile(name: "Presentation", operationMode: .silentAllow)
        model.profiles = [quiet]
        model.editingLock = .locked
        // Ağa göre kendiliğinden geçiş kilidi denetlemeyen iç yoldan kipi uygular.
        model.activateProfile(quiet.id, automatic: true)
        #expect(model.settings.operationMode == .silentAllow)
        model.activateProfile(nil, automatic: true)
        #expect(model.settings.operationMode == .alert)
    }

    @Test func operationModeOrderAndOfferedModes() {
        #expect(LockPolicy.lowers(from: OperationMode.alert, to: .silentAllow))
        #expect(LockPolicy.lowers(from: OperationMode.silentDeny, to: .alert))
        #expect(!LockPolicy.lowers(from: OperationMode.alert, to: .silentDeny))
        #expect(!LockPolicy.lowers(from: OperationMode.alert, to: .alert))
        #expect(LockPolicy.offered(current: OperationMode.alert, canEdit: true) == OperationMode.allCases)
        #expect(LockPolicy.offered(current: OperationMode.alert, canEdit: false) == [.alert, .silentDeny])
        #expect(LockPolicy.offered(current: OperationMode.silentAllow, canEdit: false) == OperationMode.allCases)
        #expect(LockPolicy.offered(current: OperationMode.silentDeny, canEdit: false) == [.silentDeny])
        #expect(LockPolicy.locksSwitch(true, canEdit: false))
        #expect(!LockPolicy.locksSwitch(false, canEdit: false))
        #expect(!LockPolicy.locksSwitch(true, canEdit: true))
    }

    // MARK: - M-11: Güvenlik bölmesi

    @Test func lockedSecurityTogglesCanBeTurnedOnButNotOff() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let protections: [ReferenceWritableKeyPath<AppSettings, Bool>] = [
            \.securityDenyUnsigned, \.securityVerifyServerNames, \.securityAdminForGlobalRules,
            \.securityBlockSimulatedInput, \.securityAskNetworkTools, \.privacyHideFromOtherUsers,
        ]
        for keyPath in protections {
            model.editingLock = .unlocked
            model.settings[keyPath: keyPath] = true
            model.editingLock = .locked
            model.setProtection(keyPath, false)
            #expect(model.settings[keyPath: keyPath], "locked protection was switched off: \(keyPath)")
            model.alert = nil

            model.settings[keyPath: keyPath] = false
            model.setProtection(keyPath, true)
            #expect(model.settings[keyPath: keyPath])
            #expect(model.alert == nil)

            model.editingLock = .unlocked
            model.setProtection(keyPath, false)
            #expect(!model.settings[keyPath: keyPath])
        }
    }

    @Test func lockedSignatureResponseOnlyBecomesStricter() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        model.settings.signatureChangeResponse = .ask
        model.editingLock = .locked
        model.setSignatureChangeResponse(.report)
        #expect(model.settings.signatureChangeResponse == .ask)
        model.setSignatureChangeResponse(.deny)
        #expect(model.settings.signatureChangeResponse == .deny)
        model.setSignatureChangeResponse(.ask)
        #expect(model.settings.signatureChangeResponse == .deny)
        #expect(LockPolicy.offered(current: SignatureChangeResponse.ask, canEdit: false) == [.ask, .deny])
        #expect(LockPolicy.offered(current: SignatureChangeResponse.report, canEdit: false) == SignatureChangeResponse.allCases)
        model.editingLock = .unlocked
        model.setSignatureChangeResponse(.report)
        #expect(model.settings.signatureChangeResponse == .report)
    }

    @Test func lockHintIsTranslated() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        #expect(model.t(.lockRaiseOnlyHint) != LKey.lockRaiseOnlyHint.rawValue)
    }

    // MARK: - M-4: seçici değişikliğinin kaynağı

    @Test func controlChangeWithoutAnEventNeedsVoiceOverOrRealInput() {
        // Erişilebilirlik eylemi: olay yok, VoiceOver kapalı, gerçek girdi yok → reddedilir.
        #expect(!AlertInputGate.acceptsControlChange(blocksSimulatedInput: true, pointerOrKeyEvent: false, eventAccepted: false, voiceOverRunning: false, stemsFromRealInput: false))
        // VoiceOver kullanıcısı seçicileri değiştirebilir.
        #expect(AlertInputGate.acceptsControlChange(blocksSimulatedInput: true, pointerOrKeyEvent: false, eventAccepted: false, voiceOverRunning: true, stemsFromRealInput: false))
        // Gerçek tıklamayla açılan açılır menüden gelen seçim kabul edilir.
        #expect(AlertInputGate.acceptsControlChange(blocksSimulatedInput: true, pointerOrKeyEvent: false, eventAccepted: false, voiceOverRunning: false, stemsFromRealInput: true))
        // Fare / klavye olayında düğmelerle aynı denetim karar verir.
        #expect(AlertInputGate.acceptsControlChange(blocksSimulatedInput: true, pointerOrKeyEvent: true, eventAccepted: true, voiceOverRunning: false, stemsFromRealInput: false))
        #expect(!AlertInputGate.acceptsControlChange(blocksSimulatedInput: true, pointerOrKeyEvent: true, eventAccepted: false, voiceOverRunning: true, stemsFromRealInput: true))
        // Kullanıcı benzetilmiş girdi engelini kapattıysa olaysız değişiklik de kabul edilir (düğmeler gibi).
        #expect(AlertInputGate.acceptsControlChange(blocksSimulatedInput: false, pointerOrKeyEvent: false, eventAccepted: false, voiceOverRunning: false, stemsFromRealInput: false))
    }

    @Test func alertPanelClassifiesOnlyHardwarePointerAndKeyEventsAsReal() {
        let hid = SyntheticInput.hidSystemState
        #expect(AlertRealInput.isReal(type: .leftMouseDown, sourceStateID: hid))
        #expect(AlertRealInput.isReal(type: .keyDown, sourceStateID: hid))
        // Benzetilmiş olay (başka bir olay kaynağı durumu), kaynağı bilinmeyen olay ve fare / tuş dışı olaylar gerçek değildir.
        #expect(!AlertRealInput.isReal(type: .leftMouseDown, sourceStateID: 0))
        #expect(!AlertRealInput.isReal(type: .leftMouseDown, sourceStateID: nil))
        #expect(!AlertRealInput.isReal(type: .appKitDefined, sourceStateID: hid))
        #expect(!AlertRealInput.isReal(type: .mouseMoved, sourceStateID: hid))
    }

    @Test func realInputTrackerAcceptsOnlyMenusOpenedByRealInput() {
        let tracker = AlertRealInput()
        let start = Date()
        #expect(!tracker.changeStemsFromRealInput(now: start))

        // Gerçek tıklama iletilirken değişiklik gerçek girdidendir; iletim bitince değildir.
        tracker.beginDispatch(real: true)
        #expect(tracker.changeStemsFromRealInput(now: start))
        tracker.endDispatch(real: true)
        #expect(!tracker.changeStemsFromRealInput(now: start))

        // Benzetilmiş olay iletimi sayılmaz.
        tracker.beginDispatch(real: false)
        #expect(!tracker.changeStemsFromRealInput(now: start))
        tracker.endDispatch(real: false)

        // Gerçek tıklamayla açılan menü: izlenirken ve kapandıktan kısa süre sonra seçim kabul edilir.
        let realMenu = NSMenu()
        tracker.beginDispatch(real: true)
        tracker.menuBeganTracking(ObjectIdentifier(realMenu))
        tracker.endDispatch(real: true)
        #expect(tracker.changeStemsFromRealInput(now: start))
        tracker.menuEndedTracking(ObjectIdentifier(realMenu), now: start)
        #expect(tracker.changeStemsFromRealInput(now: start.addingTimeInterval(AlertRealInput.menuGrace / 2)))
        #expect(!tracker.changeStemsFromRealInput(now: start.addingTimeInterval(AlertRealInput.menuGrace + 0.01)))
        // Saat geri alınmışsa kabul edilmez.
        #expect(!tracker.changeStemsFromRealInput(now: start.addingTimeInterval(-5)))

        // Erişilebilirlik eylemiyle (gerçek olay olmadan) açılan menü sayılmaz.
        let axMenu = NSMenu()
        let later = start.addingTimeInterval(10)
        tracker.menuBeganTracking(ObjectIdentifier(axMenu))
        #expect(!tracker.changeStemsFromRealInput(now: later))
        tracker.menuEndedTracking(ObjectIdentifier(axMenu), now: later)
        #expect(!tracker.changeStemsFromRealInput(now: later))
    }

    // MARK: - M-5: reddedilen seçici değişikliği

    @Test func rejectedControlChangeKeepsStateAndAsksForRefresh() {
        var value = 1
        var refreshes = 0
        var accepting = false
        let binding = Binding(get: { value }, set: { value = $0 })
        let gated = ConnectionAlertView.gate(binding, accepts: { accepting }, rejected: { refreshes += 1 })

        gated.wrappedValue = 2
        #expect(value == 1)
        #expect(refreshes == 1)
        #expect(gated.wrappedValue == 1)

        accepting = true
        gated.wrappedValue = 3
        #expect(value == 3)
        #expect(refreshes == 1)
    }

    // MARK: - L-18: menü komutları ve denetçi görünen seçimi kullanır

    @Test func visibleSelectionKeepsListOrderAndDropsHiddenRules() throws {
        let (model, defaults, folder) = try makeModel()
        defer {
            defaults.remove()
            try? FileManager.default.removeItem(at: folder)
        }
        let process = ProcessIdentity(path: "/tmp/tool", signingIdentifier: "test.tool", teamIdentifier: "TEAM", displayName: "Tool")
        let first = Rule(process: process, action: .allow)
        let second = Rule(process: process, action: .deny)
        var hidden = Rule(process: process, action: .deny)
        hidden.origin = .blocklist
        hidden.groupID = UUID()
        model.rules += [first, second, hidden]
        model.selectedSection = .allRules
        model.selectedRuleIDs = [hidden.id, second.id, first.id]

        let visible = model.visibleRules
        #expect(!visible.contains { $0.id == hidden.id })
        let selected = RuleSelection.visibleItems(model.selectedRuleIDs, in: visible)
        #expect(Set(selected.map(\.id)) == [first.id, second.id])
        #expect(selected.map(\.id) == visible.filter { $0.id == first.id || $0.id == second.id }.map(\.id))
        #expect(RuleSelection.visibleItems(Set<UUID>(), in: visible).isEmpty)
    }
}
