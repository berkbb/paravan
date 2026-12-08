// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

@main
struct ParavanApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var settings = AppSettings.shared
    @State private var model = AppModel.shared

    var body: some Scene {
        let _ = settings.customShortcuts
        Window(settings.t(.appName), id: WindowID.main) {
            ContentView()
                .environment(model)
                .environment(settings)
                .frame(minWidth: 900, minHeight: 560)
                .task { await model.launch() }
        }
        .defaultSize(width: 1240, height: 760)
        // Yalnızca durum menüsüyle açılış istenmişse pencere açılmaz; öteki açılışlarda `AppDelegate` açar.
        .defaultLaunchBehavior(.suppressed)
        .commands { AppCommands(model: model, settings: settings) }

        Window(settings.t(.navMonitor), id: WindowID.monitor) {
            MonitorView()
                .environment(model)
                .environment(settings)
                .frame(minWidth: 900, minHeight: 520)
                .task { await model.launch() }
        }
        .defaultSize(width: 1180, height: 700)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Window(settings.t(.menuAbout), id: WindowID.about) {
            AboutView()
                .environment(model)
                .environment(settings)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        // Menüden ayrılmış Control Center: ayrı pencerede açık kalır.
        Window(settings.t(.ccWindowTitle), id: WindowID.controlCenter) {
            ScrollView {
                StatusMenuView(detached: true)
                    .environment(model)
                    .environment(settings)
            }
            .frame(width: 340)
            .frame(minHeight: 420)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        // Konsol benzeri günlük; Pencere menüsündeki "Günlüğü Göster" (⌥⌘L) ile açılır.
        Window(settings.t(.logTitle), id: WindowID.log) {
            LogView(store: LogStore.shared)
                .environment(settings)
        }
        .defaultSize(width: 960, height: 560)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environment(model)
                .environment(settings)
        }

        MenuBarExtra(isInserted: Binding(get: { settings.showMenuBarIcon }, set: { settings.showMenuBarIcon = $0 })) {
            StatusMenuView()
                .environment(model)
                .environment(settings)
                .task { await model.launch() }
        } label: {
            StatusMenuLabel(model: model, settings: settings)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let services = FinderServices()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        LaunchServicesRegistration.registerIfBuildChanged()
        let model = AppModel.shared
        // ⌥ basılı tutulunca göreli tarihler tam tarihe döner.
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            model.settings.absoluteDatesHeld = event.modifierFlags.contains(.option)
            return event
        }
        model.registerWindowOpener { id in
            // SwiftUI pencere açıcısı komutlardan gelir; gelmeden önce (ör. servisle açılış) burası çağrılırsa menüden açılır.
            AppDelegate.openWindow?(id)
        }
        if model.settings.launchBehavior == .window || !model.settings.showMenuBarIcon {
            Task { @MainActor in model.openWindow(WindowID.main) }
        }
        // Geliştirme: PARAVAN_OPEN_WINDOW=monitor ile izleyici penceresi açılışta açılır (ekran görüntüsü, otomatik sınama).
        if let ids = ProcessInfo.processInfo.environment["PARAVAN_OPEN_WINDOW"], !ids.isEmpty {
            for id in ids.split(separator: ",").map(String.init) {
                // "settings" ContentView tarafından `openSettings` ile açılır.
                if id != "settings" { Task { @MainActor in model.openWindow(id) } }
            }
        }
    }

    /// `AppCommands` kurulunca SwiftUI'nin `openWindow` eylemi buraya bağlanır.
    nonisolated(unsafe) static var openWindow: ((String) -> Void)?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppModel.shared.openWindow(WindowID.main) }
        return true
    }

    /// Kural ve yedek dosyaları: içe aktarma.
    func application(_ application: NSApplication, open urls: [URL]) {
        let model = AppModel.shared
        for url in urls {
            if url.pathExtension == "app" {
                model.createRule(forApplicationAt: url, action: .deny)
            } else {
                model.importDocument(at: url)
            }
        }
        model.presentMainWindow()
    }

    /// Korumalı kilit bu oturum için açıkken korunan kurallar değiştiyse kopya, kapanmadan önce yönetici izniyle
    /// yenilenir (vazgeçilirse değişiklikler sonraki açılışta geri alınır).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = AppModel.shared
        guard model.editingLock == .unlockedUntilQuit, model.lockSnapshotIsStale else { return .terminateNow }
        Task { @MainActor in
            await model.protectLock()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.terminate()
    }

    /// Durum menüsü açıkken son pencere kapanınca uygulama arka planda kalır (süzgeç ve uyarılar sürer).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !AppModel.shared.settings.showMenuBarIcon
    }
}

struct AppCommands: Commands {
    let model: AppModel
    let settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    /// Seçimin kural listesinde görünen kuralları (bölüm, arama ya da süzgeç değişince görünmeyenler hedef olmaz).
    private var visibleSelection: [Rule] {
        model.selectedRuleIDs.isEmpty ? [] : RuleSelection.visibleItems(model.selectedRuleIDs, in: model.visibleRules)
    }

    var body: some Commands {
        let _ = { AppDelegate.openWindow = { [openWindow] id in openWindow(id: id) } }()
        CommandGroup(replacing: .appInfo) {
            Button(settings.t(.menuAbout)) { openWindow(id: WindowID.about) }
            Button(settings.t(.menuCheckAppUpdates)) {
                Task { await model.checkForAppUpdate(interactive: true) }
            }
        }

        CommandGroup(replacing: .newItem) {
            let newRule = settings.shortcut(for: .newRule)
            Button(settings.t(.menuNewRule)) {
                openWindow(id: WindowID.main)
                model.beginNewRule()
            }
            .keyboardShortcut(newRule.keyEquivalent, modifiers: newRule.eventModifiers)
            Button(settings.t(.menuAddBlocklist)) {
                openWindow(id: WindowID.main)
                model.presentBlocklistSheet = true
            }
            Button(settings.t(.menuNewProfile)) {
                openWindow(id: WindowID.main)
                model.beginEditingProfile(nil)
            }
            Divider()
            Button(settings.t(.menuImportRules)) { model.presentImportPanel() }
            Button(settings.t(.menuRestoreBackup)) { model.presentRestoreChooser = true }
            Button(settings.t(.menuExportRules)) { model.exportRules() }
            Button(settings.t(.menuExportSelectedRules)) { model.exportRules(visibleSelection) }
                .disabled(visibleSelection.isEmpty)
            Button(settings.t(.menuExportBackup)) { model.exportBackup() }
        }

        CommandGroup(after: .toolbar) {
            Toggle(settings.t(.menuShowDisabledRules), isOn: Binding(get: { settings.rulesShowDisabled }, set: { settings.rulesShowDisabled = $0 }))
        }

        CommandMenu(settings.t(.menuFilter)) {
            let toggle = settings.shortcut(for: .toggleFilter)
            // Kilitliyken süzgeç açılabilir, kapatılamaz; kip yalnızca daha sıkı bir kipe geçer.
            Toggle(settings.t(.menuFilterEnabled), isOn: Binding(get: { settings.filterEnabled }, set: { model.setFilterEnabled($0) }))
                .keyboardShortcut(toggle.keyEquivalent, modifiers: toggle.eventModifiers)
                .disabled((!model.extensionStatus.isRunning && model.extensionStatus != .installedDisabled) || LockPolicy.locksSwitch(settings.filterEnabled, canEdit: model.canEdit))
            Picker(settings.t(.settingsOperationMode), selection: Binding(get: { settings.operationMode }, set: { model.chooseOperationMode($0) })) {
                ForEach(LockPolicy.offered(current: settings.operationMode, canEdit: model.canEdit), id: \.self) { mode in
                    Text(settings.t(mode.titleKey)).tag(mode)
                }
            }
            if !model.canEdit {
                Text(settings.t(.lockRaiseOnlyHint))
            }
            Divider()
            Menu(settings.t(.sidebarProfiles)) {
                Button(settings.t(.profileNone)) { model.activateProfile(nil) }
                ForEach(model.profiles) { profile in
                    Toggle(profile.name, isOn: Binding(get: { model.activeProfileID == profile.id }, set: { _ in model.activateProfile(profile.id) }))
                }
            }
            Divider()
            Button(settings.t(.menuApproveAll)) { model.approveAllVisible() }
                .keyboardShortcut("k")
                .disabled(model.unapprovedCount == 0)
            Button(settings.t(.menuUpdateBlocklists)) { model.updateAllBlocklists() }
                .disabled(model.blocklists.isEmpty)
            Divider()
            // Komutlar seçimin ekranda görünen bölümüne uygulanır (kural listesi ve denetçiyle aynı hedef).
            let selection = visibleSelection
            Button(settings.t(.menuEditRule)) {
                let rules = visibleSelection
                if rules.count == 1, let rule = rules.first { model.beginEditing(rule) }
            }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(selection.count != 1)
            Button(settings.t(.menuDeleteRules)) { model.requestDelete(Set(visibleSelection.map(\.id))) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(selection.isEmpty)
        }

        CommandGroup(before: .windowList) {
            let rulesShortcut = settings.shortcut(for: .showRules)
            Button(settings.t(.menuShowRules)) { openWindow(id: WindowID.main) }
                .keyboardShortcut(rulesShortcut.keyEquivalent, modifiers: rulesShortcut.eventModifiers)
            let monitorShortcut = settings.shortcut(for: .showMonitor)
            Button(settings.t(.menuShowMonitor)) { openWindow(id: WindowID.monitor) }
                .keyboardShortcut(monitorShortcut.keyEquivalent, modifiers: monitorShortcut.eventModifiers)
            let logShortcut = settings.shortcut(for: .showLog)
            Button(settings.t(.menuShowLog)) { openWindow(id: WindowID.log) }
                .keyboardShortcut(logShortcut.keyEquivalent, modifiers: logShortcut.eventModifiers)
            Divider()
        }

        CommandGroup(replacing: .help) {
            Button(settings.t(.menuManual)) { model.openManual() }
            Button(settings.t(.menuWebsite)) { NSWorkspace.shared.open(AppLinks.website) }
            Button(settings.t(.menuAppleDocs)) { NSWorkspace.shared.open(AppLinks.appleNetworkExtensionDocs) }
            Divider()
            Button(settings.t(.setupRestart)) { model.restartSetup() }
            Button(settings.t(.uninstallMenu)) {
                model.presentMainWindow()
                model.presentUninstall = true
            }
        }
    }
}

extension OperationMode {
    /// Dar yerler (menü paneli) için kısa ve ayırt edici ad: "Uyarı", "İzin Ver", "Reddet".
    var shortTitleKey: LKey {
        switch self {
        case .alert: .modeShortAlert
        case .silentAllow: .modeShortAllow
        case .silentDeny: .modeShortDeny
        }
    }

    var titleKey: LKey {
        switch self {
        case .alert: .modeAlert
        case .silentAllow: .modeSilentAllow
        case .silentDeny: .modeSilentDeny
        }
    }

    var systemImage: String {
        switch self {
        case .alert: "bell.badge.fill"
        case .silentAllow: "checkmark.circle.fill"
        case .silentDeny: "xmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .alert: .orange
        case .silentAllow: .green
        case .silentDeny: .red
        }
    }
}
