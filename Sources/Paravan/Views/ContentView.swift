// SPDX-License-Identifier: GPL-3.0-only
import ParavanCore
import SwiftUI

/// Kurallar penceresi: kenar çubuğu, kural listesi ve sağda denetleyici.
struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var selectionFolderName = ""
    /// Yeni ağ uyarısından "Yeni Profil…": profil adı sorulan ağ.
    @State private var profileForNetwork: NetworkChoice?
    @State private var networkProfileName = ""

    struct NetworkChoice: Identifiable {
        let id: String
        let name: String
    }
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
        } detail: {
            // Sabit genişlikli denetleyici: bölünmüş görünüm, dar pencerede negatif genişlik üretip içeriği boşaltıyordu.
            if model.selectedSection == .overview {
                OverviewView()
            } else if model.selectedSection == .networks {
                NetworksView()
            } else if model.selectedSection == .adBlocker {
                AdBlockerView()
            } else {
                HStack(spacing: 0) {
                    RulesListView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if model.showInspector, model.selectedSection != .suggestions {
                        Divider()
                        RuleInspectorView()
                            .frame(width: 300)
                    }
                }
            }
        }
        .navigationTitle(settings.t(model.selectedSection.titleKey))
        .onAppear {
            // Geliştirme: PARAVAN_OPEN_WINDOW içinde "settings" varsa Ayarlar da açılır (ekran görüntüsü, otomatik sınama).
            if ProcessInfo.processInfo.environment["PARAVAN_OPEN_WINDOW"]?.split(separator: ",").contains("settings") == true {
                openSettings()
            }
        }
        .navigationSubtitle(subtitle)
        .toolbar { toolbarContent }
        .searchable(text: $model.searchText, placement: .toolbar, prompt: Text(settings.t(.searchRulesPrompt)))
        .dropDestination(for: URL.self) { urls, _ in
            let apps = urls.filter { $0.pathExtension == "app" }
            apps.forEach { model.createRule(forApplicationAt: $0, action: .deny) }
            urls.filter { $0.pathExtension != "app" }.forEach { model.importDocument(at: $0) }
            return !urls.isEmpty
        }
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: model.toast)
        .sheet(item: $model.editingRule) { rule in RuleEditorSheet(rule: rule) }
        .sheet(isPresented: $model.presentBlocklistSheet) { BlocklistSheet() }
        .sheet(isPresented: $model.presentRestoreChooser) { RestoreChooserSheet() }
        .sheet(item: $model.profileEditor) { request in
            ProfileEditorSheet(
                profile: request.profile,
                networks: Set(model.profileSwitching.assignments.filter { $0.profileID == request.profile.id }.map(\.id)),
                isNew: request.isNew
            )
        }
        .alert(settings.t(.folderNew), isPresented: Binding(get: { model.newFolderRuleIDs != nil }, set: { if !$0 { model.newFolderRuleIDs = nil } })) {
            TextField(settings.t(.profileNameField), text: $selectionFolderName)
            Button(settings.t(.buttonAdd)) {
                model.addFolder(named: selectionFolderName, with: model.newFolderRuleIDs ?? [])
                selectionFolderName = ""
                model.newFolderRuleIDs = nil
            }
            .disabled(selectionFolderName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(settings.t(.buttonCancel), role: .cancel) { selectionFolderName = "" }
        } message: {
            Text(settings.t(.folderNewMessage))
        }
        .sheet(isPresented: $model.showSetupWizard) { SetupWizardView() }
        .sheet(isPresented: $model.presentUninstall) { UninstallSheet() }
        .sheet(isPresented: Binding(get: { model.bulkEditIDs != nil }, set: { if !$0 { model.bulkEditIDs = nil } })) {
            BulkRuleEditSheet(ids: model.bulkEditIDs ?? [])
        }
        .confirmationDialog(
            settings.t(.importStrategyTitle, model.pendingImport?.rules.count ?? 0),
            isPresented: Binding(get: { model.pendingImport != nil }, set: { if !$0 { model.pendingImport = nil } }),
            titleVisibility: .visible
        ) {
            Button(settings.t(.importKeepExisting)) { model.applyImport(.keepExisting) }
            Button(settings.t(.importPreferImported)) { model.applyImport(.preferImported) }
            Button(settings.t(.importReplace), role: .destructive) { model.applyImport(.replace) }
            Button(settings.t(.buttonCancel), role: .cancel) { model.pendingImport = nil }
        } message: {
            if let target = model.pendingImport?.targetFolderID, let folder = model.folders.first(where: { $0.id == target }) {
                Text(settings.t(.importStrategyMessage) + "\n\n" + settings.t(.importIntoFolder, folder.name))
            } else {
                Text(settings.t(.importStrategyMessage))
            }
        }
        .alert(
            model.alert?.title ?? "",
            isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }),
            presenting: model.alert
        ) { alert in
            if let actionTitle = alert.actionTitle, let action = alert.action {
                Button(actionTitle, role: alert.isDestructive ? .destructive : nil, action: action)
                Button(alert.cancelTitle ?? settings.t(.buttonCancel), role: .cancel) { alert.cancelAction?() }
            } else {
                Button(settings.t(.buttonOK)) {}
            }
        } message: { alert in
            Text(alert.message)
        }
        .alert(settings.t(.networkNewTitle), isPresented: Binding(get: { model.pendingNetworkDecision != nil }, set: { if !$0 { model.pendingNetworkDecision = nil } }), presenting: model.pendingNetworkDecision) { decision in
            ForEach(model.profiles) { profile in
                Button(settings.t(.networkActivateProfile, profile.name)) { model.assignNetwork(decision.id, name: decision.name, to: profile.id) }
            }
            Button(settings.t(.networkNoProfile)) { model.assignNetwork(decision.id, name: decision.name, to: nil) }
            Button(settings.t(.networkNewProfile)) {
                profileForNetwork = NetworkChoice(id: decision.id, name: decision.name)
                model.pendingNetworkDecision = nil
            }
            Button(settings.t(.networkDecideLater), role: .cancel) { model.pendingNetworkDecision = nil }
        } message: { decision in
            Text(settings.t(.networkNewMessage, decision.name))
        }
        .alert(settings.t(.profileNew), isPresented: Binding(get: { profileForNetwork != nil }, set: { if !$0 { profileForNetwork = nil } }), presenting: profileForNetwork) { choice in
            TextField(settings.t(.profileNameField), text: $networkProfileName)
            Button(settings.t(.buttonAdd)) {
                model.createProfile(named: networkProfileName, forNetwork: choice.id, networkName: choice.name)
                networkProfileName = ""
                profileForNetwork = nil
            }
            .disabled(networkProfileName.trimmingCharacters(in: .whitespaces).isEmpty)
            Button(settings.t(.buttonCancel), role: .cancel) { networkProfileName = "" }
        } message: { choice in
            Text(settings.t(.networkNewProfileMessage, choice.name))
        }
    }

    private var subtitle: String {
        switch model.selectedSection {
        case .overview: settings.t(.appTagline)
        case .suggestions: settings.t(.suggestionCount, model.suggestions.count)
        case .networks: settings.t(.networksDescription)
        case .adBlocker: settings.t(.adBlockerSubtitle, model.activeBlocklistEntryCount)
        default: settings.t(.ruleCount, model.visibleRules.count)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                model.beginNewRule()
            } label: {
                Label(settings.t(.menuNewRule), systemImage: "plus")
            }
            .help(settings.t(.menuNewRule))

            Menu {
                // Kilitliyken yalnızca o anki kip ve daha sıkı olanlar sunulur.
                Picker(settings.t(.settingsOperationMode), selection: Binding(get: { settings.operationMode }, set: { model.chooseOperationMode($0) })) {
                    ForEach(LockPolicy.offered(current: settings.operationMode, canEdit: model.canEdit), id: \.self) { mode in
                        Label(settings.t(mode.titleKey), systemImage: mode.systemImage).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                if !model.canEdit {
                    Text(settings.t(.lockRaiseOnlyHint))
                }
            } label: {
                Label(settings.t(settings.operationMode.titleKey), systemImage: settings.operationMode.systemImage)
                    .foregroundStyle(settings.operationMode.tint)
            }
            .help(settings.t(.settingsOperationMode))
            .accessibilityLabel(settings.t(.settingsOperationMode))

            Button {
                model.showInspector.toggle()
            } label: {
                Label(settings.t(.toolbarInspector), systemImage: "sidebar.right")
            }
            .help(settings.t(.toolbarInspector))
        }
    }
}

/// Pencerenin altında kısa süre görünen bildirim.
struct ToastView: View {
    let toast: Toast

    var body: some View {
        Label(toast.message, systemImage: toast.systemImage)
            .font(.callout.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .accessibilityIdentifier("paravan.toast")
    }
}
