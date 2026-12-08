// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import ParavanCore
import SwiftUI

/// Ayarlar bölümleri: kenar çubuğunda tam adla listelenir, her birinin kendi renk tonu vardır.
enum SettingsCategory: String, CaseIterable, Identifiable {
    case general, statusMenu, alert, monitor, profiles, security, dns, notifications, update, advanced

    var id: String { rawValue }

    var titleKey: LKey {
        switch self {
        case .general: .settingsGeneral
        case .statusMenu: .settingsStatusMenu
        case .alert: .settingsAlert
        case .monitor: .settingsMonitor
        case .profiles: .settingsProfiles
        case .security: .settingsSecurity
        case .dns: .settingsDNS
        case .notifications: .settingsNotifications
        case .update: .settingsUpdate
        case .advanced: .settingsAdvanced
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .statusMenu: "menubar.rectangle"
        case .alert: "bell.badge"
        case .monitor: "waveform.path.ecg.rectangle"
        case .profiles: "arrow.triangle.2.circlepath"
        case .security: "lock"
        case .dns: "lock.shield"
        case .notifications: "bell"
        case .update: "arrow.down.circle"
        case .advanced: "wrench.and.screwdriver"
        }
    }

    var tint: Color {
        switch self {
        case .general, .profiles: Theme.outbound
        case .statusMenu, .monitor, .update: Theme.inbound
        case .alert, .notifications: Theme.caution
        case .security: Theme.deny
        case .dns: Theme.allow
        case .advanced: .secondary
        }
    }
}

/// Ayarlar penceresi: solda tonlu simgeli bölüm listesi, sağda başlık kartı ve gruplu form. Sekme çerçevesi yok.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var category: SettingsCategory = .general

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $category) {
                ForEach(SettingsCategory.allCases) { item in
                    // Tek renk simgeler (sistem kenar çubuğu gibi); seçili satırda sistem rengini alır.
                    Label(settings.t(item.titleKey), systemImage: item.systemImage)
                        .padding(.vertical, 2)
                        .tag(item)
                }
            }
            .listStyle(.sidebar)
            .listItemTint(.monochrome)
            .frame(width: 210)
            Divider()
            Group {
                switch category {
                case .general: GeneralSettingsView()
                case .statusMenu: StatusMenuSettingsView()
                case .alert: AlertSettingsView()
                case .monitor: MonitorSettingsView()
                case .profiles: ProfileSwitchingSettingsView()
                case .security: SecuritySettingsView()
                case .dns: DNSSettingsView()
                case .notifications: NotificationSettingsView()
                case .update: UpdateSettingsView()
                case .advanced: AdvancedSettingsView()
                }
            }
            // Düzenleme kilitliyken ayarlar değiştirilemez; kilit Güvenlik bölmesinden açılır.
            .disabled(isLocked)
            .overlay(alignment: .bottom) {
                if isLocked {
                    HStack(spacing: 10) {
                        Label(settings.t(.settingsLockedBanner), systemImage: "lock.fill").font(.callout)
                        Spacer()
                        Button(settings.t(.securityUnlock)) { Task { await model.unlockEditing(untilQuit: false) } }
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(16)
                    .accessibilityIdentifier("paravan.settings.locked")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 940, height: 660)
        .accessibilityIdentifier("paravan.settings")
    }

    private var isLocked: Bool { !model.canEdit && settings.lockCoversSettings && category != .security }
}

/// Bölme sarmalayıcısı: simgeli başlık kartı ve altında gruplu form.
struct SettingsPane<Content: View>: View {
    let title: String
    let subtitle: String
    let systemImage: String
    var tint: Color = Theme.outbound
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            SettingsPaneHeader(title: title, subtitle: subtitle, systemImage: systemImage, tint: tint)
            content
        }
    }
}

private struct GeneralSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var showRestartAlert = false

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsGeneral), subtitle: settings.t(.settingsNetworkFilterNote), systemImage: "gearshape", tint: Theme.outbound) {
            Form {
                if !model.managed.isEmpty {
                    Label(settings.t(.managedBanner), systemImage: "building.2").font(.callout).foregroundStyle(.secondary)
                }
                Section {
                    if model.extensionStatus.isRunning || model.extensionStatus == .installedDisabled {
                        Toggle(isOn: Binding(get: { settings.filterEnabled }, set: { model.setFilterEnabled($0) })) {
                            Text(settings.t(.settingsNetworkFilter))
                        }
                        .toggleStyle(.switch)
                        .disabled(LockPolicy.locksSwitch(settings.filterEnabled, canEdit: model.canEdit))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text(settings.t(.settingsOperationMode))
                        // Kilitliyken kadran yalnızca daha sıkı bir kipe geçer; en sıkı kipteyken kapalıdır.
                        ModeDial(mode: settings.operationMode, onChange: { model.chooseOperationMode($0) })
                            .disabled(LockPolicy.offered(current: settings.operationMode, canEdit: model.canEdit).count < 2)
                        if !model.canEdit {
                            Label(settings.t(.lockRaiseOnlyHint), systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Text(settings.t(.settingsOperationModeNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Button(settings.t(.setupRestart)) { model.restartSetup() }
                        .help(settings.t(.setupRestartHelp))
                } header: {
                    Text(settings.t(.settingsFilterSection))
                }

                Section(settings.t(.settingsExtensionSection)) {
                    FilterStatusFooter()
                    if model.extensionStatus.isRunning || model.extensionStatus == .installedDisabled {
                        Button(settings.t(.extensionUninstall), role: .destructive) { Task { await model.uninstallExtension() } }
                    }
                }

                Section {
                    Picker(settings.t(.settingsLanguage), selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { language in
                            Text("\(language.flag)  \(language.nativeName ?? settings.t(.languageSystem))").tag(language)
                        }
                    }
                    .onChange(of: settings.language) { old, new in
                        if old != new { showRestartAlert = true }
                    }
                    Picker(settings.t(.settingsAppearance), selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Label(settings.t(appearance.titleKey), systemImage: appearance.systemImage).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)
                    OpenAtLoginRow()
                    Picker(settings.t(.settingsLaunchBehavior), selection: $settings.launchBehavior) {
                        ForEach(LaunchBehavior.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                } footer: {
                    Text(settings.t(.restartMenuBarNotice)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .alert(settings.t(.restartWarningTitle), isPresented: $showRestartAlert) {
            Button(settings.t(.buttonOK), role: .cancel) {}
        } message: {
            Text(settings.t(.restartMenuBarNotice))
        }
    }
}

/// Ayarlar › Genel: "Girişte aç" anahtarı; onay bekliyorsa Sistem Ayarları düğmesi.
struct OpenAtLoginRow: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(settings.t(.settingsOpenAtLogin), isOn: Binding(get: { model.loginItemState.isRequested }, set: { model.setOpenAtLogin($0) }))
                .accessibilityIdentifier("paravan.settings.openAtLogin")
            Text(settings.t(.settingsOpenAtLoginNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if model.loginItemState == .needsApproval {
                HStack(spacing: 8) {
                    Label(settings.t(.loginItemNeedsApproval), systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                    Button(settings.t(.extensionOpenSettings)) { model.openLoginItemSettings() }
                }
            }
        }
        .task { model.refreshLoginItem() }
    }
}

private struct StatusMenuSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsStatusMenu), subtitle: settings.t(.settingsStatusMenuNote), systemImage: "menubar.rectangle", tint: Theme.inbound) {
            Form {
                Section {
                    Toggle(settings.t(.settingsShowStatusMenu), isOn: $settings.showMenuBarIcon)
                    Picker(settings.t(.settingsStatusIcon), selection: $settings.statusIconStyle) {
                        ForEach(StatusIconStyle.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker(settings.t(.settingsStatusRates), selection: $settings.statusRateStyle) {
                        ForEach(StatusRateStyle.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle(settings.t(.settingsStatusBlocked), isOn: $settings.statusFlashBlocked)
                    Toggle(settings.t(.settingsStatusSilent), isOn: $settings.statusShowSilentMode)
                    Toggle(settings.t(.settingsStatusInactivity), isOn: $settings.statusInactivityWarning)
                } footer: {
                    Text(settings.t(.settingsStatusMenuNote)).font(.footnote).foregroundStyle(.secondary)
                }
                .disabled(!settings.showMenuBarIcon)
            }
            .formStyle(.grouped)
        }
    }
}

private struct AlertSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsAlert), subtitle: settings.t(.settingsAlertDetailNote), systemImage: "bell.badge", tint: Theme.caution) {
            Form {
                Section {
                    Picker(settings.t(.settingsAlertDetail), selection: $settings.alertDetailLevel) {
                        ForEach(AlertDetailLevel.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                } footer: {
                    Text(settings.t(.settingsAlertDetailNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section(settings.t(.settingsPreselected)) {
                    Picker(settings.t(.inspectorLifetime), selection: $settings.alertLifetime) {
                        ForEach(RuleLifetime.presets, id: \.self) { Text(model.lifetimeTitle($0)).tag($0) }
                    }
                    Picker(settings.t(.settingsDomainOrHost), selection: $settings.alertRemoteScope) {
                        Text(settings.t(.remoteKindDomain)).tag(RuleTemplate.RemoteScope.domain)
                        Text(settings.t(.remoteKindHost)).tag(RuleTemplate.RemoteScope.host)
                        Text(settings.t(.remoteKindAddress)).tag(RuleTemplate.RemoteScope.address)
                    }
                    Picker(settings.t(.settingsPortProtocol), selection: $settings.alertPortScope) {
                        Text(settings.t(.portAnyAndProtocol)).tag(RuleTemplate.PortScope.any)
                        Text(settings.t(.portSpecific)).tag(RuleTemplate.PortScope.portOnly)
                        Text(settings.t(.portSpecificProtocol)).tag(RuleTemplate.PortScope.portAndProtocol)
                    }
                }
                Section {
                    // Değişiklikler modelden geçer: kilitliyken kendiliğinden izin veren otomatik onay reddedilir.
                    Toggle(settings.t(.settingsAutoConfirm), isOn: Binding(get: { settings.alertAutoConfirm }, set: { model.setAlertAutoConfirm(isOn: $0) }))
                    Picker(settings.t(.settingsAutoConfirmAction), selection: Binding(get: { settings.alertAutoConfirmAction }, set: { model.setAlertAutoConfirm(action: $0) })) {
                        Text(settings.t(.autoConfirmAllow)).tag(RuleAction.allow)
                        Text(settings.t(.autoConfirmDeny)).tag(RuleAction.deny)
                    }
                    .disabled(!settings.alertAutoConfirm)
                    LabeledContent(settings.t(.settingsAutoConfirmAfter)) {
                        HStack {
                            Slider(value: Binding(get: { Double(settings.alertAutoConfirmSeconds) }, set: { model.setAlertAutoConfirm(seconds: Int($0)) }), in: 5...300, step: 5)
                            Text(settings.t(.secondsFormat, settings.alertAutoConfirmSeconds)).monospacedDigit().frame(width: 90, alignment: .trailing)
                        }
                    }
                    // Kilitliyken "İzin Ver" eyleminin süresi kısaltılamaz; sürükleme her adımda kilit uyarısı açmasın.
                    .disabled(!settings.alertAutoConfirm || (!model.canEdit && settings.alertAutoConfirmAction == .allow))
                } footer: {
                    Text(settings.t(.settingsAutoConfirmNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(settings.t(.settingsAlertMinimized), isOn: $settings.alertMinimized)
                } footer: {
                    Text(settings.t(.settingsAlertMinimizedNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(settings.t(.settingsConfirmReturn), isOn: $settings.alertConfirmWithReturn)
                } footer: {
                    Text(settings.t(.settingsConfirmReturnNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button(settings.t(.settingsResetDenyWarnings)) { model.resetDenyWarnings() }
                        .disabled(settings.alertDenyWarningsDismissed.isEmpty)
                } footer: {
                    Text(settings.t(.settingsResetDenyWarningsNote)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct MonitorSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var citySearch = ""
    @State private var cityResults: [CityDatabase.Place] = []

    /// Haritadaki "konumum": şehir veritabanında ada göre arama; seçilen şehir elle konum olur. Konum Servisleri
    /// kapalıyken harita bölge ayarının ülke merkezine odaklanıyordu, bu da çoğu kullanıcı için yanlış şehirdir.
    private var myLocation: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(settings.t(.settingsMyLocation)).font(.subheadline.weight(.semibold))
            if settings.mapManualLocation.count == 2 {
                HStack(spacing: 8) {
                    let name = settings.mapManualLocationName.isEmpty ? String(format: "%.2f, %.2f", settings.mapManualLocation[0], settings.mapManualLocation[1]) : settings.mapManualLocationName
                    Text(settings.t(.settingsLocationCurrent, name)).font(.footnote)
                    Button(settings.t(.mapResetMyLocation)) {
                        settings.mapManualLocation = []
                        settings.mapManualLocationName = ""
                    }
                    .buttonStyle(.link).font(.footnote)
                }
            }
            if model.usesCityData, let database = model.cityDatabase {
                TextField(settings.t(.settingsLocationSearch), text: $citySearch)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 320)
                    .onChange(of: citySearch) { _, query in
                        guard query.count >= 2 else { cityResults = []; return }
                        Task.detached(priority: .userInitiated) {
                            let places = database.places(named: query)
                            await MainActor.run { if citySearch == query { cityResults = places } }
                        }
                    }
                ForEach(cityResults, id: \.key) { place in
                    Button {
                        settings.mapManualLocation = [place.latitude, place.longitude]
                        settings.mapManualLocationName = place.city + (place.region.isEmpty ? "" : ", " + place.region) + " " + Countries.flag(place.country)
                        citySearch = ""
                        cityResults = []
                    } label: {
                        Text("\(Countries.flag(place.country)) \(place.city)" + (place.region.isEmpty ? "" : ", " + place.region))
                    }
                    .buttonStyle(.link)
                    .font(.callout)
                }
            } else {
                Text(settings.t(.settingsLocationNeedsCityData)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsMonitor), subtitle: settings.t(.settingsSamplingNote), systemImage: "waveform.path.ecg.rectangle", tint: Theme.inbound) {
            Form {
                Section {
                    Picker(settings.t(.settingsGraphStyle), selection: $settings.monitorColoredGraph) {
                        Text(settings.t(.graphMonochrome)).tag(false)
                        Text(settings.t(.graphColored)).tag(true)
                    }
                    .pickerStyle(.segmented)
                    Picker(settings.t(.settingsGraphShape), selection: $settings.trafficGraphShape) {
                        ForEach(TrafficGraphShape.allCases) { shape in Text(settings.t(shape.titleKey)).tag(shape) }
                    }
                    .pickerStyle(.segmented)
                    Toggle(settings.t(.settingsIncludeLocal), isOn: $settings.monitorIncludeLocal)
                        .onChange(of: settings.monitorIncludeLocal) { model.pushConfiguration() }
                    LabeledContent(settings.t(.settingsCapacity)) {
                        HStack {
                            Slider(value: Binding(get: { Double(settings.monitorCapacity) }, set: { settings.monitorCapacity = Int($0) }), in: 1000...200_000, step: 1000)
                            Text(settings.t(.connectionsFormat, settings.integer(settings.monitorCapacity))).monospacedDigit().frame(width: 150, alignment: .trailing)
                        }
                    }
                    Picker(settings.t(.monitorTimeRange), selection: $settings.monitorTimeRange) {
                        ForEach(TimeRange.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.settingsAutoLocation), isOn: $settings.monitorAutoLocation)
                            .onChange(of: settings.monitorAutoLocation) { model.refreshLocationIfNeeded() }
                        Text(settings.t(.settingsAutoLocationNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    myLocation
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.settingsGeoAutoUpdate), isOn: $settings.geoAutoUpdate)
                            .onChange(of: settings.geoAutoUpdate) { model.updateGeoDatabaseIfDue() }
                        Text(settings.t(.settingsGeoNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack {
                        Button(settings.t(.settingsGeoCheck)) { Task { await model.updateGeoDatabase() } }
                            .disabled(model.geoUpdating)
                        if model.geoUpdating { ProgressRing(size: 14) }
                        if let error = model.geoUpdateError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).lineLimit(2)
                        }
                    }
                    LabeledContent(settings.t(.settingsGeoLastChecked), value: settings.geoLastChecked.map { settings.date($0) } ?? settings.t(.blocklistNeverUpdated))
                    LabeledContent(settings.t(.settingsGeoVersion), value: model.geoDatabase?.downloadedAt.map { settings.date($0) } ?? settings.t(.unknown))
                } header: {
                    Text(settings.t(.settingsGeoSection))
                }
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.settingsCityEnable), isOn: $settings.geoCityEnabled)
                            .onChange(of: settings.geoCityEnabled) { _, enabled in
                                if enabled { model.updateCityDatabaseIfDue() }
                            }
                        Text(settings.t(.settingsCityNote, CityDatabase.approximateDownloadMegabytes)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        Button(settings.t(model.cityDatabase == nil ? .settingsCityDownload : .settingsGeoCheck)) { Task { await model.downloadCityDatabase() } }
                            .disabled(model.cityUpdating || !settings.geoCityEnabled)
                        if model.cityDatabase != nil {
                            Button(settings.t(.settingsCityRemove), role: .destructive) { model.removeCityDatabase() }
                                .disabled(model.cityUpdating)
                        }
                        if model.cityUpdating {
                            if let progress = model.cityProgress {
                                ProgressRing(fraction: progress, size: 16)
                                Text(settings.t(.settingsCityBuilding, settings.percent(progress))).font(.caption).foregroundStyle(.secondary)
                            } else {
                                ProgressRing(size: 14)
                                Text(settings.t(.settingsCityDownloading)).font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let error = model.cityUpdateError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.caution).lineLimit(2)
                        }
                    }
                    LabeledContent(settings.t(.settingsCityVersion)) {
                        if let database = model.cityDatabase {
                            Text(settings.t(.settingsCityPlaces, settings.integer(database.placeCount)) + " · " + (database.builtAt.map { settings.date($0) } ?? settings.t(.unknown)))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(settings.t(.settingsCityUnavailable)).foregroundStyle(.secondary)
                        }
                    }
                    // CC BY 4.0: veri sağlayıcısına atıf ve lisans bağlantısı.
                    HStack(spacing: 6) {
                        Link(CityDatabase.attributionText, destination: CityDatabase.attributionURL)
                        Text("·").foregroundStyle(.tertiary)
                        Link(settings.t(.settingsCityLicense), destination: CityDatabase.licenseURL)
                    }
                    .font(.footnote)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(settings.t(.customGeoTitle))
                            Spacer()
                            Button(settings.t(.customGeoChoose)) { model.chooseCustomGeoDatabase() }
                        }
                        Text(settings.t(.customGeoNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        ForEach(model.customGeoDatabases, id: \.fileName) { database in
                            HStack {
                                Label(database.fileName, systemImage: "externaldrive").font(.callout)
                                Text(database.databaseType + (database.reader.metadata.buildDate.map { " · " + settings.date($0) } ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button(settings.t(.customGeoRemove), role: .destructive) { model.removeCustomGeoDatabase(database.fileName) }
                                    .controlSize(.small)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.settingsASNEnable), isOn: $settings.geoASNEnabled)
                            .onChange(of: settings.geoASNEnabled) { _, enabled in
                                if enabled { model.updateASNDatabaseIfDue() } else { model.asnDatabase = nil }
                            }
                        Text(settings.t(.settingsASNNote, ASNDatabase.approximateDownloadMegabytes)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        Button(settings.t(model.asnDatabase == nil ? .settingsASNDownload : .settingsGeoCheck)) { Task { await model.downloadASNDatabase() } }
                            .disabled(model.asnUpdating || !settings.geoASNEnabled)
                        if model.asnDatabase != nil {
                            Button(settings.t(.settingsASNRemove), role: .destructive) { model.removeASNDatabase() }
                                .disabled(model.asnUpdating)
                        }
                        if model.asnUpdating {
                            ProgressRing(size: 14)
                        } else if let error = model.asnUpdateError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.caution).lineLimit(2)
                        }
                    }
                    LabeledContent(settings.t(.settingsASNVersion)) {
                        if let database = model.asnDatabase {
                            Text(settings.t(.settingsASNCount, settings.integer(database.organizations.count)) + " · " + (database.builtAt.map { settings.date($0) } ?? settings.t(.unknown)))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(settings.t(.settingsCityUnavailable)).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.settingsReverseDNS), isOn: $settings.monitorReverseDNS)
                        Stepper(value: $settings.flowCollectorPort, in: 1_024...65_535) {
                            LabeledContent(settings.t(.settingsFlowPort), value: String(settings.flowCollectorPort))
                        }
                        .onChange(of: settings.flowCollectorPort) { model.applyFlowCollectorSetting() }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(settings.t(.ipfixExportOption), isOn: $settings.ipfixExportEnabled)
                            .onChange(of: settings.ipfixExportEnabled) { model.applyIPFIXExportSetting() }
                        Text(settings.t(.ipfixExportNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            TextField(settings.t(.ipfixExportHost), text: $settings.ipfixExportHost)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .onSubmit { model.applyIPFIXExportSetting() }
                            Stepper(value: $settings.ipfixExportPort, in: 1...65_535) {
                                Text(String(settings.ipfixExportPort)).monospacedDigit()
                            }
                            .onChange(of: settings.ipfixExportPort) { model.applyIPFIXExportSetting() }
                        }
                        .disabled(!settings.ipfixExportEnabled)
                        if let error = model.ipfixExportError {
                            Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.caution)
                        } else if let last = model.ipfixLastExport {
                            Text(settings.t(.ipfixLastExport, settings.date(last))).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(settings.t(.settingsReverseDNSNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } header: {
                    Text(settings.t(.settingsCitySection))
                }
                Section {
                    Toggle(settings.t(.settingsHistoryPersist), isOn: Binding(get: { settings.monitorPersistHistory }, set: { model.setHistoryPersistence($0) }))
                    Picker(settings.t(.settingsHistoryDays), selection: $settings.monitorHistoryDays) {
                        ForEach([3, 7, 14, 30], id: \.self) { Text(settings.t(.historyDaysFormat, $0)).tag($0) }
                    }
                    .disabled(!settings.monitorPersistHistory)
                    Button(settings.t(.settingsHistoryClear), role: .destructive) { model.eraseSavedHistory() }
                } header: {
                    Text(settings.t(.settingsHistorySection))
                } footer: {
                    Text(settings.t(.settingsHistoryNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    if settings.monitorHiddenProcesses.isEmpty {
                        Text(settings.t(.settingsHiddenEmpty)).font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(settings.monitorHiddenProcesses) { hidden in
                        HStack {
                            Label(hidden.name, systemImage: "eye.slash")
                            Spacer()
                            Button(settings.t(.buttonUnhide)) { model.unhideInMonitor(hidden.key) }
                                .controlSize(.small)
                        }
                    }
                } header: {
                    Text(settings.t(.settingsHiddenSection))
                } footer: {
                    Text(settings.t(.settingsHiddenNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Picker(settings.t(.settingsSamplingInterval), selection: $settings.monitorSamplingInterval) {
                        ForEach([1, 2, 5, 10], id: \.self) { Text(settings.t(.secondsFormat, $0)).tag($0) }
                    }
                    LabeledContent(settings.t(.settingsMonitorSource)) {
                        Text(settings.t(model.monitorMode == .filter ? .monitorSourceFilter : model.monitorMode == .sampling ? .monitorSourceSampling : .monitorSourceOff))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(settings.t(.settingsSamplingSection))
                } footer: {
                    Text(settings.t(.settingsSamplingNote)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct ProfileSwitchingSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        SettingsPane(title: settings.t(.settingsProfiles), subtitle: settings.t(.settingsAPSNote), systemImage: "arrow.triangle.2.circlepath", tint: Theme.outbound) {
            Form {
                Section {
                    Toggle(settings.t(.settingsAPSEnable), isOn: Binding(get: { model.profileSwitching.isEnabled }, set: { model.setProfileSwitchingEnabled($0) }))
                    Text(settings.t(.settingsAPSNote)).font(.footnote).foregroundStyle(.secondary)
                    Picker(settings.t(.settingsAPSUnknown), selection: Binding(
                        get: {
                            let switching = model.profileSwitching
                            return switching.unknownNetworkPolicy == .activateProfile ? "profile:" + (switching.unknownNetworkProfileID?.uuidString ?? "") : switching.unknownNetworkPolicy.rawValue
                        },
                        set: { tag in
                            if tag.hasPrefix("profile:") {
                                model.setUnknownNetworkPolicy(.activateProfile, profileID: UUID(uuidString: String(tag.dropFirst(8))))
                            } else if let policy = UnknownNetworkPolicy(rawValue: tag) {
                                model.setUnknownNetworkPolicy(policy)
                            }
                        }
                    )) {
                        Text(settings.t(.unknownNetworkAsk)).tag(UnknownNetworkPolicy.ask.rawValue)
                        Text(settings.t(.unknownNetworkKeep)).tag(UnknownNetworkPolicy.keepCurrent.rawValue)
                        Text(settings.t(.unknownNetworkDeactivate)).tag(UnknownNetworkPolicy.deactivateProfile.rawValue)
                        if !model.profiles.isEmpty { Divider() }
                        ForEach(model.profiles) { profile in
                            Text(settings.t(.networkActivateProfile, profile.name)).tag("profile:" + profile.id.uuidString)
                        }
                    }
                    .disabled(!model.profileSwitching.isEnabled)
                }
                Section(settings.t(.settingsCurrentNetwork)) {
                    LabeledContent(settings.t(.settingsNetworkName), value: model.currentNetworkName ?? settings.t(.networkUnknown))
                    LabeledContent(settings.t(.settingsActiveProfile), value: model.activeProfile?.name ?? settings.t(.profileNone))
                }
                Section(settings.t(.settingsKnownNetworks)) {
                    if model.profileSwitching.assignments.isEmpty {
                        Text(settings.t(.profileNoNetworks)).foregroundStyle(.secondary)
                    }
                    ForEach(model.profileSwitching.assignments) { assignment in
                        HStack {
                            Label(assignment.displayName, systemImage: assignment.id.hasPrefix("wifi") ? "wifi" : "cable.connector")
                            Spacer()
                            Picker(settings.t(.inspectorProfile), selection: Binding(get: { assignment.profileID }, set: { model.assignNetwork(assignment.id, name: assignment.displayName, to: $0) })) {
                                Text(settings.t(.profileNone)).tag(UUID?.none)
                                ForEach(model.profiles) { Text($0.name).tag(UUID?.some($0.id)) }
                            }
                            .labelsHidden()
                            .frame(width: 160)
                            Button {
                                model.removeNetworkAssignment(assignment.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(settings.t(.networkForget))
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct SecuritySettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsSecurity), subtitle: settings.t(.securityLockNote), systemImage: "lock", tint: Theme.deny) {
            Form {
                Section {
                    HStack {
                        Image(systemName: model.canEdit ? "lock.open.fill" : "lock.fill")
                            .font(.title)
                            .foregroundStyle(model.canEdit ? Color.secondary : Color.orange)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(settings.t(model.canEdit ? .securityUnlockedTitle : .securityLockedTitle)).font(.headline)
                            Text(settings.t(.securityLockNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if model.editingLock == .locked {
                                Label(settings.t(model.lockMarkerPresent ? .securityLockProtected : .securityLockUnprotected),
                                      systemImage: model.lockMarkerPresent ? "checkmark.shield" : "exclamationmark.triangle")
                                    .font(.footnote)
                                    .foregroundStyle(model.lockMarkerPresent ? Color.secondary : Theme.caution)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer()
                        if model.canEdit {
                            Button(settings.t(.securityLock)) { model.lockEditing() }
                        } else if !model.lockMarkerPresent {
                            Button(settings.t(.securityLockProtect)) { Task { await model.protectLock() } }
                            Button(settings.t(.securityUnlock)) { Task { await model.unlockEditing(untilQuit: false) } }
                        } else {
                            Button(settings.t(.securityUnlock)) { Task { await model.unlockEditing(untilQuit: false) } }
                            Button(settings.t(.securityUnlockUntilQuit)) { Task { await model.unlockEditing(untilQuit: true) } }
                        }
                    }
                    // Kilidin kapsamı: yalnızca kilit açıkken değiştirilebilir.
                    Toggle(settings.t(.lockAllowsProfiles), isOn: lockScope(\.lockAllowsProfileSwitching)).disabled(!model.canEdit || model.managed.isManaged(ManagedConfiguration.lockAllowsProfileSwitching))
                    Toggle(settings.t(.lockCoversSettingsLabel), isOn: lockScope(\.lockCoversSettings)).disabled(!model.canEdit || model.managed.isManaged(ManagedConfiguration.lockCoversSettings))
                    Toggle(settings.t(.lockCoversCLI), isOn: lockScope(\.lockCoversCommandLine)).disabled(!model.canEdit || model.managed.isManaged(ManagedConfiguration.lockCoversCommandLine))
                } header: {
                    Text(settings.t(.settingsEditingSection))
                }
                Section(settings.t(.settingsSecurityOther)) {
                    // Kilitliyken korumalar açılabilir ya da sıkılaştırılabilir; kapatılamaz ya da gevşetilemez (model de reddeder).
                    if !model.canEdit {
                        Label(settings.t(.lockRaiseOnlyHint), systemImage: "lock.fill").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(settings.t(.securitySimulatedInput), isOn: protection(\.securityBlockSimulatedInput))
                            .disabled(LockPolicy.locksSwitch(settings.securityBlockSimulatedInput, canEdit: model.canEdit))
                        Text(settings.t(.securitySimulatedInputNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Toggle(settings.t(.securityAdminGlobal), isOn: protection(\.securityAdminForGlobalRules))
                            .disabled(model.managed.isManaged(ManagedConfiguration.adminForGlobalRules) || LockPolicy.locksSwitch(settings.securityAdminForGlobalRules, canEdit: model.canEdit))
                        Text(settings.t(.securityAdminGlobalNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Toggle(settings.t(.privacyHideFromOthers), isOn: protection(\.privacyHideFromOtherUsers))
                            .disabled(LockPolicy.locksSwitch(settings.privacyHideFromOtherUsers, canEdit: model.canEdit))
                            .onChange(of: settings.privacyHideFromOtherUsers) { model.pushConfiguration() }
                        Text(settings.t(.privacyHideFromOthersNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Toggle(settings.t(.securityDenyUnsigned), isOn: protection(\.securityDenyUnsigned))
                            .disabled(model.managed.isManaged(ManagedConfiguration.denyUnsigned) || LockPolicy.locksSwitch(settings.securityDenyUnsigned, canEdit: model.canEdit))
                            .onChange(of: settings.securityDenyUnsigned) { model.pushConfiguration() }
                        Text(settings.t(.securityDenyUnsignedNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Toggle(settings.t(.securityAskNetworkTools), isOn: protection(\.securityAskNetworkTools))
                            .disabled(LockPolicy.locksSwitch(settings.securityAskNetworkTools, canEdit: model.canEdit))
                            .onChange(of: settings.securityAskNetworkTools) {
                                model.pushConfiguration()
                                model.refreshShadowOutcomes()
                            }
                        Text(settings.t(.securityAskNetworkToolsNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(settings.t(.securityVerifyNames), isOn: protection(\.securityVerifyServerNames))
                            .disabled(model.managed.isManaged(ManagedConfiguration.verifyServerNames) || LockPolicy.locksSwitch(settings.securityVerifyServerNames, canEdit: model.canEdit))
                            .onChange(of: settings.securityVerifyServerNames) { model.pushConfiguration() }
                        Text(settings.t(.securityVerifyNamesNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        // Kilitliyken yalnızca o anki yanıt ve daha sıkı olanlar sunulur.
                        Picker(settings.t(.securitySignatureResponse), selection: Binding(get: { settings.signatureChangeResponse }, set: { model.setSignatureChangeResponse($0) })) {
                            ForEach(LockPolicy.offered(current: settings.signatureChangeResponse, canEdit: model.canEdit)) { Text(settings.t($0.titleKey)).tag($0) }
                        }
                        Text(settings.t(.securitySignatureResponseNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    if model.signatureChanges.isEmpty {
                        Text(settings.t(.signatureChangesEmpty)).font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.signatureChanges.reversed()) { change in
                        HStack(alignment: .top) {
                            Image(systemName: "exclamationmark.shield.fill").foregroundStyle(Theme.caution).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(change.displayName).font(.callout.weight(.medium))
                                Text(settings.t(.signatureChangeDetail, model.seenSummary(change.previous), model.signatureSummary(change.current), settings.date(change.date)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                if let problem = model.signatureProblem(of: change.current) {
                                    Text(model.problemText(problem)).font(.caption).foregroundStyle(Theme.caution).fixedSize(horizontal: false, vertical: true)
                                }
                                Text(change.path).font(.caption2).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 4) {
                                Button(settings.t(.signatureTrust)) { model.trustSignatureChange(change) }
                                Button(settings.t(.signatureDenyAction)) { model.denySignatureChange(change) }
                                Button(settings.t(.signatureDismiss)) { model.dismissSignatureChange(change.id) }
                                    .disabled(!model.canEdit)
                            }
                            .controlSize(.small)
                        }
                    }
                    if !model.signatureChanges.isEmpty {
                        Button(settings.t(.signatureClearAll)) { model.clearSignatureChanges() }
                            .disabled(!model.canEdit)
                    }
                } header: {
                    Text(settings.t(.settingsSignatureSection))
                }
                PacketFilterSection()
                Section(settings.t(.settingsBackupSection)) {
                    HStack {
                        Button(settings.t(.menuExportBackup)) { model.exportBackup() }
                        Button(settings.t(.menuImportRules)) { model.presentImportPanel() }
                        Button(settings.t(.menuRestoreBackup)) { model.presentMainWindow(section: model.selectedSection); model.presentRestoreChooser = true }
                        Button(settings.t(.factoryResetAction), role: .destructive) { model.requestFactoryReset() }
                        Button(settings.t(.backupsShow)) { model.revealBackups() }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .disabled(false)
    }

    /// Açık / kapalı koruma: değişiklik modelden geçer (kilitliyken kapatma reddedilir).
    private func protection(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { model.setProtection(keyPath, $0) })
    }

    /// Kilidin kapsamı: değişiklik modelden geçer (kilitliyken daraltma reddedilir).
    private func lockScope(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(get: { settings[keyPath: keyPath] }, set: { model.setLockScope(keyPath, $0) })
    }
}

private struct DNSSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var exceptionText = ""

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsDNS), subtitle: settings.t(.dnsSystemNote), systemImage: "lock.shield", tint: Theme.allow) {
            Form {
                Section {
                    Toggle(isOn: Binding(get: { settings.dnsEncryption.isEnabled }, set: { value in
                        settings.dnsEncryption.isEnabled = value
                        Task { await model.applyDNSEncryption() }
                    })) {
                        Text(settings.t(.settingsDNSEncryption))
                    }
                    .toggleStyle(.switch)
                    Text(settings.t(settings.dnsEncryption.isEnabled ? .dnsEncryptedNote : .dnsUnencryptedNote)).font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Picker(settings.t(.dnsProvider), selection: $settings.dnsEncryption.providerID) {
                            ForEach(DNSEncryption.builtinProviders) { Text($0.name).tag($0.id) }
                            Text(settings.t(.dnsCustomProvider)).tag(DNSEncryption.customProviderID)
                        }
                        .labelsHidden()
                        Picker(settings.t(.dnsTransport), selection: $settings.dnsEncryption.transport) {
                            Text(settings.t(.dnsOverHTTPS)).tag(DNSEncryption.Transport.https)
                            Text(settings.t(.dnsOverTLS)).tag(DNSEncryption.Transport.tls)
                        }
                        .labelsHidden()
                    }
                    if settings.dnsEncryption.providerID == DNSEncryption.customProviderID {
                        TextField(settings.t(.dnsCustomURL), text: $settings.dnsEncryption.customURL, prompt: Text("https://dns.example/dns-query"))
                        TextField(settings.t(.dnsCustomHost), text: $settings.dnsEncryption.customHost, prompt: Text("dns.example"))
                        TextField(settings.t(.dnsCustomAddresses), text: $settings.dnsEncryption.customAddresses, prompt: Text("203.0.113.1, 203.0.113.2"))
                    }
                    if !settings.dnsEncryption.endpointDescription.isEmpty {
                        Text(settings.t(.dnsEndpointNote, settings.dnsEncryption.endpointDescription)).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if settings.dnsEncryption.isEnabled {
                        Button(settings.t(.dnsApply)) { Task { await model.applyDNSEncryption() } }
                            .disabled(!settings.dnsEncryption.isValid || model.dnsApplying)
                    }
                } header: {
                    Text(settings.t(.settingsDNS))
                } footer: {
                    Text(settings.t(.dnsSystemNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section(settings.t(.dnsExceptions)) {
                    ForEach(settings.dnsEncryption.exceptions, id: \.self) { domain in
                        HStack {
                            Text(domain)
                            Spacer()
                            Button {
                                settings.dnsEncryption.exceptions.removeAll { $0 == domain }
                                // İstisna değişikliği sistemde hemen geçerli olur.
                                if settings.dnsEncryption.isEnabled { Task { await model.applyDNSEncryption() } }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(settings.t(.buttonDelete))
                        }
                    }
                    HStack {
                        TextField(settings.t(.dnsExceptionDomain), text: $exceptionText, prompt: Text("intranet.example"))
                        Button(settings.t(.buttonAdd)) {
                            let domain = exceptionText.trimmingCharacters(in: .whitespaces).lowercased()
                            guard DomainName.isValid(domain), !settings.dnsEncryption.exceptions.contains(domain) else { return }
                            settings.dnsEncryption.exceptions.append(domain)
                            exceptionText = ""
                            if settings.dnsEncryption.isEnabled { Task { await model.applyDNSEncryption() } }
                        }
                    }
                }
                Section(settings.t(.dnsTestSection)) {
                    HStack {
                        Button(settings.t(.dnsTest)) { Task { await model.testDNS() } }
                        if let result = model.dnsTestResult {
                            Text(result).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                    Text(settings.t(.dnsTestNote)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }
}

private struct NotificationSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsNotifications), subtitle: settings.t(.settingsNotificationsNote), systemImage: "bell", tint: Theme.caution) {
            Form {
                Section(settings.t(.settingsNotificationsConnections)) {
                    row(settings.t(.notifySilentOption), settings.t(.notifySilentOptionNote), $settings.notifySilentModeConnections)
                    row(settings.t(.notifyTimeoutOption), settings.t(.notifyTimeoutOptionNote), $settings.notifyAlertTimeout)
                    row(settings.t(.notifyRuleOption), settings.t(.notifyRuleOptionNote), $settings.notifyRuleMatches)
                    row(settings.t(.soundRulesOption), settings.t(.soundRulesOptionNote), $settings.soundRulesEnabled)
                    row(settings.t(.notifySignatureOption), settings.t(.notifySignatureOptionNote), $settings.notifySignatureChanges)
                }
                Section(settings.t(.settingsNotificationsTraffic)) {
                    row(settings.t(.notifyFlaggedOption), settings.t(.notifyFlaggedOptionNote), $settings.notifyFlagged)
                    row(settings.t(.notifyFavoriteOption), settings.t(.notifyFavoriteOptionNote), $settings.notifyFavorites)
                    Picker(settings.t(.notifyVolumeOption), selection: $settings.notifyProcessTrafficMB) {
                        Text(settings.t(.thresholdOff)).tag(0)
                        ForEach([100, 500, 1_000, 5_000], id: \.self) { value in Text(settings.t(.thresholdMegabytes, value)).tag(value) }
                    }
                    Picker(settings.t(.notifyRateOption), selection: $settings.notifyRateMBps) {
                        Text(settings.t(.thresholdOff)).tag(0)
                        ForEach([1, 5, 10, 50, 100], id: \.self) { value in Text(settings.t(.thresholdMegabytesPerSecond, value)).tag(value) }
                    }
                }
                Section(settings.t(.settingsNotificationsOther)) {
                    row(settings.t(.notifyProfileOption), settings.t(.notifyProfileOptionNote), $settings.notifyProfileSwitch)
                    row(settings.t(.notifyBlocklistOption), settings.t(.notifyBlocklistOptionNote), $settings.notifyBlocklistUpdates)
                    row(settings.t(.notifyBlocklistFailedOption), settings.t(.notifyBlocklistFailedOptionNote), $settings.notifyBlocklistFailures)
                }
                Section {
                    row(settings.t(.webhookOption), settings.t(.webhookNote), $settings.webhookEnabled)
                    TextField(settings.t(.webhookURL), text: $settings.webhookURL, prompt: Text(verbatim: "https://"))
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .disabled(!settings.webhookEnabled)
                    HStack {
                        if settings.webhookEnabled, !settings.webhookURL.isEmpty, Webhook.isAcceptable(settings.webhookURL) == nil {
                            Label(settings.t(.webhookInvalid), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(Theme.caution)
                        }
                        Spacer()
                        Button(settings.t(.webhookTest)) { model.sendTestWebhook() }
                            .disabled(!settings.webhookEnabled || Webhook.isAcceptable(settings.webhookURL) == nil)
                    }
                } header: {
                    Text(settings.t(.webhookSection))
                }
                Section {
                    if model.notificationLog.isEmpty {
                        Text(settings.t(.notificationHistoryEmpty)).font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(model.notificationLog.suffix(100).reversed()) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.title).font(.callout.weight(.medium))
                                Spacer()
                                Text(settings.date(entry.date)).font(.caption2).foregroundStyle(.tertiary)
                            }
                            Text(entry.body).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !model.notificationLog.isEmpty {
                        Button(settings.t(.notificationHistoryClear), role: .destructive) { model.clearNotificationLog() }
                    }
                } header: {
                    Text(settings.t(.notificationHistorySection))
                }
            }
            .formStyle(.grouped)
        }
    }

    private func row(_ title: String, _ note: String, _ binding: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: binding)
            Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct UpdateSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsUpdate), subtitle: settings.t(.updateSource), systemImage: "arrow.down.circle", tint: Theme.inbound) {
            Form {
                Section(settings.t(.appUpdateSection)) {
                    LabeledContent(settings.t(.settingsVersion), value: "\(AppInfo.version) (\(AppInfo.build))")
                    appUpdateStatus
                    HStack {
                        Button(settings.t(.updateCheck)) { Task { await model.checkForAppUpdate(interactive: false) } }
                            .disabled(model.appUpdateState == .checking)
                        if case .available = model.appUpdateState {
                            Button(settings.t(.appUpdateDownload)) { model.openAppDownload() }.buttonStyle(.glassProminent)
                                .disabled(model.updateDownloadState == .downloading)
                        }
                    }
                    updateDownloadStatus
                    LabeledContent(settings.t(.updateLastChecked), value: settings.appUpdateLastChecked.map { settings.date($0) } ?? settings.t(.blocklistNeverUpdated))
                    Toggle(settings.t(.updateAutoCheck), isOn: $settings.checkUpdatesAtLaunch)
                        .onChange(of: settings.checkUpdatesAtLaunch) { settings.updateConsentAsked = true }
                    Toggle(settings.t(.updatePrereleases), isOn: $settings.updateIncludePrereleases)
                }
                Section {
                    Text(settings.t(.updateSource)).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder
    private var appUpdateStatus: some View {
        switch model.appUpdateState {
        case .idle: EmptyView()
        case .checking: Label { Text(settings.t(.updateChecking)) } icon: { ProgressRing(size: 14) }
        case .available(let release): Label(settings.t(.appUpdateAvailable, release.version, AppInfo.version), systemImage: "arrow.down.circle.fill").foregroundStyle(.tint)
        case .upToDate: Label(settings.t(.appUpdateUpToDate, AppInfo.version), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var updateDownloadStatus: some View {
        switch model.updateDownloadState {
        case .idle: EmptyView()
        case .downloading: Label { Text(settings.t(.appUpdateDownloading)) } icon: { ProgressRing(size: 14) }
        case .verified(let result):
            VStack(alignment: .leading, spacing: 6) {
                Label(settings.t(.appUpdateVerified), systemImage: "checkmark.seal.fill").font(.footnote).foregroundStyle(.green)
                Text(result.fileURL.lastPathComponent + " · SHA-256 " + String(result.sha256.prefix(12)))
                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button(settings.t(.appUpdateOpenInstaller), systemImage: "arrow.up.forward.app") { model.openVerifiedUpdate(result.fileURL) }
                        .buttonStyle(.glassProminent).controlSize(.small)
                    Button(settings.t(.buttonShowInFinder), systemImage: "folder") { model.revealVerifiedUpdate(result.fileURL) }
                        .controlSize(.small)
                }
            }
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(.red)
        }
    }
}

private struct AdvancedSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var confirmReset = false
    @State private var localRangesDraft = ""
    @State private var recordingAction: ShortcutAction?
    @State private var monitor: Any?

    var body: some View {
        @Bindable var settings = settings
        SettingsPane(title: settings.t(.settingsAdvanced), subtitle: settings.t(.settingsAdvancedNote), systemImage: "wrench.and.screwdriver", tint: .secondary) {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.advancedMarkUnapproved), isOn: $settings.markNewRulesUnapproved)
                        Text(settings.t(.advancedMarkUnapprovedNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.advancedMarkBlocklistUnapproved), isOn: $settings.markBlocklistEntriesUnapproved)
                        Text(settings.t(.advancedMarkBlocklistUnapprovedNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle(settings.t(.advancedApproveOnSelection), isOn: $settings.approveOnSelection)
                        Text(settings.t(.advancedApproveOnSelectionNote)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section {
                    Picker(settings.t(.advancedTrafficUnit), selection: $settings.trafficUnit) {
                        ForEach(TrafficUnit.allCases) { Text(settings.t($0.titleKey)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(settings.t(.advancedTrafficUnitNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    // Taslak "Uygula" ile modele gider: aralık eklemek korumayı azaltır (kilit ve yönetici kapısı denetler).
                    TextEditor(text: $localRangesDraft)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 60)
                        .onAppear { localRangesDraft = settings.extraLocalRanges }
                        .onChange(of: settings.extraLocalRanges) { localRangesDraft = settings.extraLocalRanges }
                        .accessibilityLabel(settings.t(.advancedLocalRanges))
                    Button(settings.t(.advancedLocalRangesApply)) { model.applyExtraLocalRanges(localRangesDraft) }
                        .disabled(localRangesDraft == settings.extraLocalRanges)
                } header: {
                    Text(settings.t(.advancedLocalRanges))
                } footer: {
                    Text(settings.t(.advancedLocalRangesNote)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    ForEach(ShortcutAction.allCases) { action in shortcutRow(action) }
                    Button(settings.t(.shortcutResetAll)) {
                        stopRecording()
                        settings.customShortcuts = [:]
                    }
                    .disabled(settings.isAllShortcutsDefault)
                } header: {
                    Text(settings.t(.settingsShortcuts))
                } footer: {
                    Text(settings.t(.shortcutRecordHelp)).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button(settings.t(.settingsReset), role: .destructive) { confirmReset = true }
                }
            }
            .formStyle(.grouped)
        }
        .onDisappear { stopRecording() }
        .confirmationDialog(settings.t(.settingsResetConfirm), isPresented: $confirmReset) {
            Button(settings.t(.settingsReset), role: .destructive) { model.resetSettings() }
        }
    }

    private func shortcutRow(_ action: ShortcutAction) -> some View {
        let current = settings.shortcut(for: action)
        let isRecording = recordingAction == action
        return HStack {
            Text(settings.t(action.titleKey))
            Spacer()
            if current != action.defaultShortcut, !isRecording {
                Button {
                    settings.resetShortcut(for: action)
                } label: {
                    Image(systemName: "arrow.counterclockwise").font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(settings.t(.shortcutResetDefault))
                .accessibilityLabel(settings.t(.shortcutResetDefault))
            }
            Button {
                if isRecording { stopRecording() } else { startRecording(action) }
            } label: {
                Text(isRecording ? settings.t(.shortcutRecordPrompt) : current.displayString)
                    .font(.system(.body, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(isRecording ? Color.accentColor.opacity(0.15) : Color(nsColor: .quaternaryLabelColor).opacity(0.2)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(settings.t(action.titleKey))
            .accessibilityValue(current.displayString)
        }
    }

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recordingAction = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                DispatchQueue.main.async { stopRecording() }
                return nil
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard let chars = event.charactersIgnoringModifiers, let first = chars.first, first.isLetter || first.isNumber else { return nil }
            guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
                NSSound.beep()
                return nil
            }
            let shortcut = KeyboardShortcutData(
                key: String(first).uppercased(), command: flags.contains(.command), shift: flags.contains(.shift),
                option: flags.contains(.option), control: flags.contains(.control)
            )
            if ShortcutAction.allCases.contains(where: { $0 != action && settings.shortcut(for: $0) == shortcut }) {
                NSSound.beep()
                return nil
            }
            DispatchQueue.main.async {
                settings.setShortcut(shortcut, for: action)
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recordingAction = nil
    }
}

/// Ayarlar › Güvenlik: pf ile hedef bazında engelleme (durum, önizleme, uygula / kaldır, üretilen kurallar).
private struct PacketFilterSection: View {
    @Environment(AppModel.self) private var model
    @Environment(AppSettings.self) private var settings
    @State private var working = false
    @State private var showRules = false

    var body: some View {
        let state = model.packetFilterState
        let preview = model.packetFilterPreview
        Section {
            Label(statusText(state), systemImage: statusSymbol(state))
                .foregroundStyle(statusTint(state))
            Text(settings.t(.pfPreview, preview.eligible, preview.processRules)).font(.callout).foregroundStyle(.secondary)
            if let plan = model.lastPacketFilterPlan {
                Text(settings.t(.pfSummary, plan.appliedRuleIDs.count, plan.addressCount)).font(.callout).foregroundStyle(.secondary)
                if !plan.unresolvedNames.isEmpty {
                    Label(settings.t(.pfUnresolved, plan.unresolvedNames.joined(separator: ", ")), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.caution)
                }
                if plan.skippedReservedRules > 0 {
                    Label(settings.t(.pfSkippedReserved, plan.skippedReservedRules), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.caution)
                }
                DisclosureGroup(settings.t(.pfShowRules), isExpanded: $showRules) {
                    ScrollView {
                        Text(plan.ruleText)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }
            }
            HStack {
                Button(settings.t(.pfApply)) { run { await model.applyPacketFilter() } }
                if state != .off {
                    Button(settings.t(.pfRemove), role: .destructive) { run { await model.removePacketFilter() } }
                }
                if working { ProgressRing(size: 14) }
            }
            .disabled(working)
        } header: {
            Text(settings.t(.pfSection))
        } footer: {
            Text(settings.t(.pfNote)).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func run(_ action: @escaping () async -> Void) {
        working = true
        Task {
            await action()
            working = false
        }
    }

    private func statusText(_ state: PacketFilterState) -> String {
        switch state {
        case .off: settings.t(.pfStatusOff)
        case .active(let since): settings.t(.pfStatusActive, settings.date(since))
        case .outdated(let since): settings.t(.pfStatusOutdated, settings.date(since))
        case .clearedByRestart: settings.t(.pfStatusRestart)
        }
    }

    private func statusSymbol(_ state: PacketFilterState) -> String {
        switch state {
        case .off: "shield.slash"
        case .active: "shield.lefthalf.filled"
        case .outdated, .clearedByRestart: "exclamationmark.shield"
        }
    }

    private func statusTint(_ state: PacketFilterState) -> Color {
        switch state {
        case .off: .secondary
        case .active: Theme.allow
        case .outdated, .clearedByRestart: Theme.caution
        }
    }
}
