// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Arayüz dilleri. `system`, macOS'un tercih ettiği dili izler.
public enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case en
    case tr
    case ro

    public static let supportedCodes = ["en", "tr", "ro"]

    public var id: String { rawValue }

    public var nativeName: String? {
        switch self {
        case .system: nil
        case .en: "English"
        case .tr: "Türkçe"
        case .ro: "Română"
        }
    }

    public var flag: String {
        switch self {
        case .system: "🌐"
        case .en: "🇬🇧"
        case .tr: "🇹🇷"
        case .ro: "🇷🇴"
        }
    }

    public func resolvedCode(preferredLanguages: [String] = Locale.preferredLanguages) -> String {
        if self != .system { return rawValue }
        for identifier in preferredLanguages {
            let code = Locale(identifier: identifier).language.languageCode?.identifier ?? String(identifier.prefix(2))
            if Self.supportedCodes.contains(code) { return code }
        }
        return "en"
    }
}

/// Her dil için Localizable.strings tablolarını tutar; uygulama içinde anında dil değişimine izin verir.
public struct StringTable: Sendable {
    public let tables: [String: [String: String]]

    public init(tables: [String: [String: String]]) {
        self.tables = tables
    }

    public init(bundle: Bundle) {
        var loaded: [String: [String: String]] = [:]
        for code in AppLanguage.supportedCodes {
            if let url = bundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: code),
               let table = Self.load(contentsOf: url) {
                loaded[code] = table
            } else if let table = Self.load(contentsOf: Self.sourceResources.appendingPathComponent("\(code).lproj/Localizable.strings")) {
                // `swift run` ve testler: paketlenmemiş çalıştırmada tablolar depo kaynaklarından okunur.
                loaded[code] = table
            }
        }
        self.init(tables: loaded)
    }

    /// Depodaki `Resources` klasörü (paketlenmemiş çalıştırmalar için).
    static var sourceResources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources", isDirectory: true)
    }

    public static func load(contentsOf url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: String]
    }

    /// Eksik çeviride İngilizceye, o da yoksa anahtarın kendisine düşer.
    public func string(_ key: LKey, language code: String) -> String {
        tables[code]?[key.rawValue] ?? tables["en"]?[key.rawValue] ?? key.rawValue
    }
}

/// Tüm arayüz metinlerinin anahtarları. Her anahtar en/tr/ro tablolarında bulunmalıdır (testlerle denetlenir).
public enum LKey: String, CaseIterable, Sendable {
    case aboutAppLicense, aboutCopyright, aboutFrameworkCredit, aboutNotices, aboutPoweredBy, aboutRepository, aboutVersion
    case advancedApproveOnSelection, advancedApproveOnSelectionNote, advancedLocalRanges, advancedLocalRangesNote, advancedLocalRangesApply, advancedLocalRangesRefused
    case advancedMarkBlocklistUnapproved, advancedMarkBlocklistUnapprovedNote, advancedMarkUnapproved, advancedMarkUnapprovedNote
    case advancedTrafficUnit, advancedTrafficUnitNote
    case alertAddressLine, alertAutoAllow, alertAutoDeny, alertDenyAnyway, alertDenyConsequencesMessage, alertDenyConsequencesTitle
    case alertDenyDontWarn, alertDetailDefault, alertDetailPorts, alertDetailPortsProtocol, alertDetails, alertIncomingHeadline
    case alertOnce, alertOutgoingHeadline, alertPortLine, alertQueued, alertSignedBy, alertSignedByApple, alertUnsignedWarning
    case appName, appTagline, appUpdateAvailable, appUpdateDownload, appUpdateNoReleases, appUpdateSection, appUpdateUpToDate
    case appearanceDark, appearanceLight, appearanceSystem
    case autoConfirmAllow, autoConfirmDeny
    case backupDefaultName
    case blocklistAdded, blocklistCustomSection, blocklistEnabled, blocklistEntries, blocklistFormat, blocklistHTTPSNote
    case blocklistInterval, blocklistLastUpdated, blocklistName, blocklistNeverUpdated, blocklistRemove, blocklistSuggestedSection
    case blocklistURL, blocklistUpdateNow
    case buttonAdd, buttonCancel, buttonClose, buttonCopy, buttonCreate, buttonDelete, buttonOK, buttonOpenSettings
    case buttonRename, buttonSave, buttonShowInFinder
    case columnPort, columnProcess, columnProtocol, columnReceived, columnRemote, columnSent, columnState, columnTime
    case connectionsFormat
    case consentAllow, consentDeny, consentMessage, consentTitle
    case deleteRulesMessage, deleteRulesTitle
    case directionAny, directionIncoming, directionOutgoing
    case dnsApply, dnsCustomAddresses, dnsCustomHost, dnsCustomProvider, dnsCustomURL, dnsEncryptedNote, dnsEndpointNote
    case dnsExceptionDomain, dnsExceptions, dnsNeedsSystemApproval, dnsOverHTTPS, dnsOverTLS, dnsProvider, dnsSystemNote
    case dnsTest, dnsTestNote, dnsTestResult, dnsTestSection, dnsTransport, dnsUnencryptedNote
    case editorChooseApplication, editorChooseProcess, editorPortPrompt, editorProcessSection, editorRemoteValue
    case editorRuleSection, editorScopeSection
    case errorBlocklistHTTPS, errorBlocklistTruncated, errorDNS, errorExportFailed, errorExtension, errorImportFailed, errorTitle
    case exportDefaultName
    case extensionInstall, extensionInstallSteps, extensionInstallTitle, extensionOpenSettings, extensionRecheck
    case extensionRetry, extensionUninstall
    case factoryResetAction, factoryResetMessage, factoryResetTitle
    case filterStatusActivating, filterStatusActivatingDetail, filterStatusFailed, filterStatusNeedsApproval, filterStatusNeedsApprovalDetail
    case filterStatusNotInstalled, filterStatusNotInstalledDetail, filterStatusObserving, filterStatusOff, filterStatusOffDetail
    case filterStatusOn, filterStatusOnDetail, filterTurnOn, filterUnavailableHowTo, filterUnavailableLocation
    case filterUnavailableNotBundled, filterUnavailableUnsigned
    case formatAdblock, formatAutomatic, formatDomains, formatHosts, formatRules
    case graphAccessibility, graphAgo, graphColored, graphMonochrome, graphNow, graphReceived, graphSent
    case inspectorAction, inspectorAddress, inspectorBundleID, inspectorCodeID, inspectorConnectionSection, inspectorCreated
    case inspectorDeveloper, inspectorSystemExtension, systemExtensionAppUnknown, systemExtensionOfApp
    case inspectorDirection, inspectorEnded, inspectorExpires, inspectorHostname, inspectorInformation, inspectorLastUsed
    case inspectorLifetime, inspectorMatchingRules, inspectorMultiple, inspectorNeverUsed, inspectorNoMatchingRules
    case inspectorNotes, inspectorOrigin, inspectorPID, inspectorPath, inspectorPathOnlyWarning, inspectorPorts
    case inspectorProcessSection, inspectorProfile, inspectorProtocol, inspectorRemote, inspectorRuleSection, inspectorStarted
    case inspectorTeam, inspectorUseCount
    case intervalDaily, intervalMonthly, intervalNever, intervalWeekly
    case languageSystem
    case launchShowWindow, launchStatusMenuOnly
    case licenseAppSubtitle, licenseCopied, licenseCopyText, licenseLabel, licenseNoticesSubtitle, licensePublisher
    case licenseReadOnly
    case lifetimeFifteenMinutes, lifetimeForever, lifetimeOneDay, lifetimeOneHour, lifetimeOneMinute, lifetimeSevenDays
    case lifetimeTenMinutes, lifetimeThirtyDays, lifetimeThirtyMinutes, lifetimeTwoHours, lifetimeUntilQuit, lifetimeUntilRestart
    case logAllMessages, logCategoryApp, logCategoryDNS, logCategoryFilter, logCategoryMonitor, logCategoryRules
    case logCategoryUpdate, logClear, logColumnCategory, logColumnMessage, logColumnProcess, logColumnTime, logColumnType
    case logEmptyMessage, logEmptyTitle, logLevelError, logLevelInfo, logLevelWarning, logMessageCount, logOpenInConsole
    case logProblems, logSearchPrompt, logSelectHint, logTitle
    case loginItemFailed, loginItemNeedsApproval
    case menuAbout, menuAddBlocklist, menuAppleDocs, menuApproveAll, menuBarQuit, menuCheckAppUpdates, menuDeleteRules
    case menuEditRule, menuExportBackup, menuExportRules, menuFilter, menuFilterEnabled, menuImportRules, menuManual
    case menuNewRule, menuShowLog, menuShowMonitor, menuShowRules, menuUpdateBlocklists, menuWebsite
    case modeAlert, modeSilentAllow, modeSilentDeny
    case monitorAllowProcess, monitorClear, monitorCopyEndpoint, monitorDeniedCount, monitorDenyProcess, monitorEmptyMessage
    case monitorEmptyOff, monitorEmptyTitle, monitorProcessDetail, monitorSourceFilter, monitorSourceOff, monitorSourceSampling
    case monitorSubtitle, monitorTimeRange
    case navMonitor
    case networkActivateProfile, networkDecideLater, networkForget, networkNewMessage, networkNewTitle, networkNoProfile
    case networkUnknown
    case notifyBlocklistFailedBody, notifyBlocklistFailedOption, notifyBlocklistFailedOptionNote, notifyBlocklistFailedTitle
    case notifyBlocklistOption, notifyBlocklistOptionNote, notifyBlocklistUpdatedBody, notifyBlocklistUpdatedTitle
    case notifyProfileBody, notifyProfileOption, notifyProfileOptionNote, notifyProfileTitle, notifySilentAllowedTitle
    case notifyProfileUnidentifiedBody, notifyProfileUnidentifiedTitle
    case notifySilentBody, notifySilentDeniedTitle, notifySilentOption, notifySilentOptionNote, notifyTimeoutAllowed
    case notifyTimeoutDenied, notifyTimeoutOption, notifyTimeoutOptionNote, notifyTimeoutTitle
    case optionOff, optionOn
    case originAlert, originBlocklist, originFactory, originMonitor, originUser
    case portAny, portAnyAndProtocol, portSpecific, portSpecificProtocol, portOnlyFormat, portAndProtocolFormat
    case processAny, processAnyApple, processAppleHelp
    case profileActivate, profileActivateHelp, profileAll, profileAssignCurrentNetwork, profileDeactivate, profileDelete
    case profileNameField, profileNetworks, profileNew, profileNewMessage, profileNoNetworks, profileNone, profileRename
    case protocolAny
    case rangeAll, rangeDay, rangeFiveHours, rangeHour, rangeMonth, rangeTenMinutes, rangeThreeDays, rangeTwoMinutes
    case rangeWeek
    case rateFormat
    case remoteAddress, remoteAddressRange, remoteAny, remoteBroadcastMulticast, remoteDomain, remoteHost, remoteKindAddress
    case remoteKindAddressRange, remoteKindDomain, remoteKindHost, remoteLocalNetwork
    case restartMenuBarNotice, restartWarningTitle
    case restoreBackupAction, restoreBackupMessage, restoreBackupTitle
    case ruleAllow, ruleAnyDirection, ruleApprove, ruleChangeAction, ruleCopySummary, ruleCount, ruleCountLabel
    case ruleDeny, ruleDisable, ruleDuplicateMessage, ruleDuplicateTitle, ruleEnable, ruleIncoming, ruleLockedHelp
    case ruleLockedMessage, ruleLockedTitle, ruleMakePermanent, ruleMakePriority, ruleMerge, ruleOutgoing, rulePort
    case ruleProfileMenu, ruleRemovePriority, ruleUnapprovedHelp
    case rulesEmptyMessage, rulesEmptySearch, rulesEmptyTitle
    case scopeActive, scopeActiveDescription, scopeAllRules, scopeAllRulesDescription, scopeBlocklistDescription
    case scopeDeny, scopeDenyDescription, scopeFactory, scopeFactoryDescription, scopeProfileDescription, scopeRecentChanges
    case scopeRecentChangesDescription, scopeRecentlyUsed, scopeRecentlyUsedDescription, scopeTemporary, scopeTemporaryDescription
    case scopeUnapproved, scopeUnapprovedDescription
    case searchMonitorPrompt, searchRulesPrompt
    case secondsFormat
    case securityDenyUnsigned, securityDenyUnsignedNote, securityLock, securityLockNote, securityLockedMessage
    case securityLockedTitle, securityUnlock, securityUnlockReason, securityUnlockUntilQuit, securityUnlockedTitle
    case lockRaiseOnlyHint
    case rulesUnreadableTitle, rulesUnreadableMessage, rulesUnreadableBackups, rulesUnreadableNoBackups, rulesUnreadableContinue, rulesUnreadableNotCopied, rulesPreviousCopyMessage, rulesSkippedTitle, rulesSkippedMessage, rulesCopyFailedHold, importSkippedUnreadable, editorFolderTooBroadTitle, editorFolderTooBroadMessage, ownerNarrowedToast
    case securityVerifyNames, securityVerifyNamesNote
    case settingsAPSEnable, settingsAPSNote, settingsAPSUnknown, settingsActiveProfile, settingsAdvanced, settingsAlert
    case settingsAlertDetail, settingsAlertDetailNote, settingsAppearance, settingsAutoConfirm, settingsAutoConfirmAction
    case settingsAutoConfirmAfter, settingsAutoConfirmNote, settingsBackupSection, settingsCapacity, settingsConfirmReturn
    case settingsConfirmReturnNote, settingsCurrentNetwork, settingsDNS, settingsDNSEncryption, settingsDomainOrHost
    case settingsEditingSection, settingsExtensionSection, settingsFilterSection, settingsGeneral, settingsGraphStyle
    case settingsIncludeLocal, settingsKnownNetworks, settingsLanguage, settingsLaunchBehavior, settingsMonitor
    case settingsMonitorSource, settingsNetworkFilter, settingsNetworkFilterNote, settingsNetworkName, settingsNotifications
    case settingsNotificationsConnections, settingsNotificationsOther, settingsOpenAtLogin, settingsOpenAtLoginNote
    case settingsOperationMode, settingsOperationModeNote, settingsPortProtocol, settingsPreselected, settingsProfiles
    case settingsReset, settingsResetConfirm, settingsResetDenyWarnings, settingsResetDenyWarningsNote, settingsSamplingInterval
    case settingsSamplingNote, settingsSamplingSection, settingsSecurity, settingsSecurityOther, settingsShortcuts
    case settingsShowStatusMenu, settingsStatusBlocked, settingsStatusIcon, settingsStatusInactivity, settingsStatusMenu
    case settingsStatusMenuNote, settingsStatusRates, settingsStatusSilent, settingsUpdate, settingsVersion
    case shortcutNewRule, shortcutRecordHelp, shortcutRecordPrompt, shortcutResetAll, shortcutResetDefault, shortcutShowMonitor
    case shortcutShowRules, shortcutToggleFilter
    case sidebarBlocklists, sidebarNoProfiles, sidebarProfiles, sidebarRules
    case stateClosed, stateDenied, stateOpen, statePending
    case statusIconColored, statusIconMonochrome, statusIconPlain, statusManageRules, statusNoActivity, statusNoDenied
    case statusRatesColored, statusRatesMonochrome, statusRecentActivity, statusRecentlyDenied, statusSettings
    case summaryConnections, summaryDenied, summaryEntryDetail, summaryIncoming, summaryNone, summaryTitle, summaryTopDomains
    case summaryTopProcesses, summaryUnconfirmed
    case toastBackupRestored, toastBackupSaved, toastBlocklistExists, toastDenyWarningsReset, toastExported, toastImported
    case toastRuleCreated, toastRuleExists, toastCheckingSignature, toastCheckingImportSignatures
    case toolbarInspector
    case unitBitsPerSecond, unitBytesPerSecond
    case monitorClearFilter, settingsAdvancedNote, settingsNotificationsNote
    case alertScopeLabel, navOverview, overviewLiveTraffic, overviewNetwork, overviewObservingDetail, overviewQuickActions, suggestionCount, summaryIncomingTitle, summaryUnconfirmedTitle, tileDenied, tileOpenConnections, tileProcesses, tileShadowDenied, tileSuggestions, tileUnapproved
    case exportConnectionsDefaultName, monitorExport, monitorShadowDeniedCount, scopeSuggestions, scopeSuggestionsDescription, shadowHelp, stateShadowDenied, statusShadowDenied, suggestionAllowAll, suggestionAllowDomains, suggestionDenyAll, suggestionDetail, suggestionsEmptyMessage, suggestionsEmptyTitle, suggestionsIntro, summaryShadowDenied, toastConnectionsExported, toastSuggestionApplied
    case chartHistoryNote, inspectorCountry, mapDataDate, mapLegendHint, mapLegendTitle, mapLoading, mapMyLocation, mapNoDataMessage, mapNoDataTitle, mapNodeDetail, monitorViewChart, monitorViewList, monitorViewMap, monitorViewMode, settingsAutoLocation, settingsAutoLocationNote, settingsGeoAutoUpdate, settingsGeoCheck, settingsGeoLastChecked, settingsGeoNote, settingsGeoSection, settingsGeoVersion, summaryTopCountries
    case filterActive, filterBarLabel, filterCount, filterDenied, filterIncoming, filterOutgoing, filterReset, filterShadowDenied, filterSinceNow, filterSinceTime, filterUnconfirmed
    case inspectorCity, mapLegendActive, mapLegendCities, mapLegendHintCity, settingsCityBuilding, settingsCityDownload, settingsCityDownloading, settingsCityEnable, settingsCityLicense, settingsCityNote, settingsCityPlaces, settingsCityRemove, settingsCitySection, settingsCityUnavailable, settingsCityVersion
    case groupByCountry, groupByProcess, groupByServer, monitorFloatOnTop, monitorGroupBy, monitorOptions, monitorShowLocal, monitorSortBy, sortByActivity, sortByName, sortByReceived, sortBySent, sortByTraffic
    case rangeShortDay, rangeShortFiveHours, rangeShortHour, rangeShortMonth, rangeShortTenMinutes, rangeShortThreeDays, rangeShortTwoMinutes, rangeShortWeek
    case unknown, unknownNetworkAsk, unknownNetworkDeactivate, unknownNetworkKeep
    case updateAutoCheck, updateCheck, updateChecking, updateFailed, updateSource
    case validationAddressInvalid, validationDomainInvalid, validationPortInvalid, validationRemoteRequired
    case welcomeSubtitle, welcomeTitle
    case settingsMyLocation, settingsLocationSearch, settingsLocationCurrent, settingsLocationNeedsCityData
    case networksShowMap, networksNoLocations, networksLocation
    case settingsGraphShape, graphShapeArea, graphShapeBars, ccMuteNotifications, ccUnmuteNotifications
    case mapFilterPlaces, mapMultiSelectHint, mapSetMyLocationHere, mapResetMyLocation
    case logNewestAtBottomLabel, logLoadOlder, logHeaderDetail, logFiltered, logCopyLine
    case chartFocusRange, chartShowRates, chartTotalsPage, chartTotalsSelection
    case monitorHideDomain, monitorHiddenRow
    case rowMeter, rowMeterSentReceived, rowMeterTotal, rowMeterBar
    case sortByDenied, monitorAutoSortLabel
    case treeShape, treeShapeDomain, treeShapeAppDomainHost, treeShapeCountryAppDomain, branchMixed, branchPartial, rowRuleConflict
    case monitorMultipleSelected, monitorMultipleProcesses, inspectorConnects, inspectorLastAllowed, inspectorLastDenied
    case summaryOver, summaryOverRange
    case cliPreferenceFailed, cliDownloadFailed, cliDownloadFailedFor, cliNoHistory, cliUnsupported
    case lockAllowsProfiles, lockCoversSettingsLabel, lockCoversCLI, cliLocked
    case cliAdminRequired, cliManagedGroup, cliSkippedRules, cliKeptCopy, cliCopyFailed, cliUpdatePartial, cliNothingToUpdate, cliExportFailed
    case networksSearch, networksKind, networksKindAll, networksKindWiFi, networksKindWired, networksAction, networksActionAll, networksActionProfile, networksForgetSelected, networksIdentifier, networksLastSeenLabel, profileIcon, profileEdit, menuNewProfile
    case alertKeepMinimized
    case alertNoteSection
    case suggestionsGroupBy, suggestionsByProcess, suggestionsByDomain, suggestionsProcessCount
    case menuRestoreBackup, restoreChooserTitle, restoreChooserMessage, restoreChooserEmpty, restoreChooserBrowse, backupKindDaily, backupKindBeforeRestore, backupKindBeforeImport, backupKindCommandLine, backupKindOther
    case scopeNoIdentityCheck, scopeIdentityMismatch, scopeNoIdentityCheckDescription, scopeIdentityMismatchDescription, redundancyIncludeCovering
    case blocklistDisabledCount, blocklistUnapprovedCount, blocklistUsedCount, groupNewRulesDisabled, groupRejectAllow, filterUsed, ruleCopyDestination
    case ruleCoveredHelp, ruleMissingProgramHelp, ruleUncheckedHelp
    case importIntoFolder, folderCounts, folderNotes, folderCopyHint
    case filterMacOSProcess, filterAnyProcess, filterWithOwner, filterNameDestination, filterAddressDestination, filterLocalDestination, searchScopeMenu, searchScopeNone, searchScopeApp, searchScopeHost, searchScopeIP, searchScopePort, searchScopePath, searchScopeBundle, searchScopeNotes, searchScopeVia, searchScopeUser, searchScopeCountry, searchScopeProto, searchScopeCategory, searchScopeService, searchScopeOrg, searchScopeIface
    case remoteBroadcast, remoteMulticast, remoteBonjour
    case problemLibraryPaths
    case widgetRateMeters
    case monitorDeleteRule, monitorFocusOn
    case networkNewProfile, networkNewProfileMessage
    case ccRulesAndProfiles
    case lifetimeUntilLogout
    case ruleAsk, editorAskNote
    case sidebarFolders, sidebarNoFolders, folderNew, folderNewMessage, folderRename, folderDelete, folderDeleteTitle, folderDeleteMessage, folderDeleteKeepRules, folderDeleteWithRules, folderEnableHelp, ruleFolderMenu, folderNone, folderNewWithSelection, scopeFolderDescription
    case editorRemoteListNote
    case monitorTreeView, monitorExpandAll, monitorCollapseAll
    case rowRuleAllowed, rowRuleDenied, rowRuleNone, rowRuleIdentity
    case chartBack, chartForward, chartZoomIn, chartZoomOut, chartPageFromRange, chartNow
    case bulkEditMenu, bulkUnchanged, bulkOn, bulkOff, bulkEnabled, bulkAppendNote, bulkCount, bulkApplied
    case importStrategyTitle, importStrategyMessage, importKeepExisting, importPreferImported, importReplace, toastImportReport, toastImportSkippedOnly
    case catalogAds, catalogSecurity, catalogAddresses, catalogPeterLowe, catalogOISD, catalogHaGeZiLight, catalogStevenBlack, catalogAdGuard, catalogPhishingArmy, catalogHaGeZiTIF, catalogFireHOL, catalogMeta, catalogLarge, catalogLargeHelp
    case monitorNewRule, monitorCopyName, monitorCopyPath, monitorRemoveFromList, monitorAllowedOnly, monitorFilterBy
    case menuExportSelectedRules, menuShowDisabledRules, inspectorModified, ruleNotifyScope, ruleNotifyBoth, ruleNotifyAllowed, ruleNotifyDenied, ruleSound, ruleSoundDefault, ruleSoundPreview, soundRulesOption, soundRulesOptionNote
    case inspectorParent, parentProcessFormat, captureAction, captureHelp, captureStarted, captureFailed
    case alertNotePrompt, alertDisableIdentityCheck, alertDisableIdentityCheckHelp
    case cliNotFound, cliSaved
    case updateLastChecked, updatePrereleases
    case networkKeepCurrent
    case uninstallMenu, uninstallTitle, uninstallExplanation, uninstallDeleteData, uninstallDeleteDataNote, uninstallAction, uninstallExtension, uninstallPacketFilter, uninstallLoginItem, uninstallLockMarker, uninstallSystemFiles, uninstallUserData, uninstallSettings, uninstallDataKept, uninstallTrash, uninstallFailed, uninstallRestartNote, uninstallQuit
    case modeShortAlert, modeShortAllow, modeShortDeny
    case mapClusterTitle
    case simulatedInputTitle, simulatedInputBody, securitySimulatedInput, securitySimulatedInputNote
    case appleServicePush, appleServiceTrust, appleServiceURLSession, appleServiceCloudKit, appleServiceCloudDrive, appleServiceDNS, appleServiceSoftwareUpdate, appleServiceAppleAccount, appleServiceIDS, appleServiceLocation, appleServiceTime, appleServiceMobileAsset, appleServiceSuggestions, appleServiceSiri, appleServiceRapport, appleServiceSharing, appleServiceURLStorage, appleServiceAccounts, appleServiceStoreDownload, appleServiceAppStoreAgent, appleServiceCalendar, appleServiceContacts, appleServiceMessages, appleServiceFaceTime, appleServiceGatekeeper, appleServiceWebKit, appleServiceMaps, appleServiceSuggestD, appleServiceTrial, appleServiceAdPrivacy, iapBuiltinSource
    case alertOutgoingDestination, alertIncomingSource, alertLockedLifetimeNote, validationUserRequired
    case monitorShowNetworkExtensions, chipSimulator, chipNetworkExtension, chipAppExtension
    case setupLicenseTitle, setupLicenseBody
    case mapUnknownLocation
    case ccVersionLine, ccDragToDetach
    case ccWiden, ccNarrow, ccOpenWidget, ccRemoveWidget
    case cliQuitAppFirst, cliRestored
    case ownerTitle, ownerAnyone, ownerMe, ownerSystem, ownerOther, ownerGlobalReason, securityAdminGlobal, securityAdminGlobalNote, securityAdminGlobalOffReason, privacyHideFromOthers, privacyHideFromOthersNote, monitorShowOtherUsers
    case setupRestart, setupRestartHelp
    case navAdBlocker, adBlockerSubtitle, adBlockerNote, adBlockerAllLists, adBlockerLists, adBlockerEntries, adBlockerBlocked, adBlockerWouldBlock, adBlockerNoLists, adBlockerSuggested, adBlockerRecent, adBlockerNothingBlocked, adBlockerListLine, adBlockerShowEntries
    case ipfixExportOption, ipfixExportNote, ipfixExportHost, ipfixInvalidTarget, ipfixLastExport
    case customGeoTitle, customGeoChoose, customGeoNote, customGeoRemove, customGeoAdded, customGeoInvalid
    case ringAccessibility, widgetRatio
    case packetRate, inspectorPackets, packetsSentReceived
    case inspectorTCPState, inspectorLocalAddress, searchScopeLocal
    case monitorViewFlows, flowsEnable, flowsClear, flowsOff, flowsListening, flowsFailed, flowsExporters, flowsHint, flowsPackets, flowsEmpty, settingsFlowPort
    case webhookSection, webhookOption, webhookNote, webhookURL, webhookInvalid, webhookTest, webhookTestTitle, webhookTestBody, notificationHistorySection, notificationHistoryEmpty, notificationHistoryClear
    case inspectorLatency, latencyMeasure, latencyMilliseconds, latencyFailed, latencyHelp
    case addressKindThisNetwork, addressKindPrivateUse, addressKindCarrierGradeNAT, addressKindLoopback, addressKindLinkLocal, addressKindProtocolAssignments, addressKindDocumentation, addressKindBenchmarking, addressKindMulticast, addressKindReserved, addressKindBroadcast, addressKindUnspecified, addressKindIpv4Mapped, addressKindNat64, addressKindDiscardOnly, addressKindOrchid, addressKindUniqueLocal, addressKindSiteLocal, inspectorAddressKind, warningUnusualAddress
    case categoryWeb, categoryEmail, categoryChat, categoryMedia, categoryFiles, categoryStorage, categoryDatabase, categoryRemote, categoryManagement, categoryDiscovery, categoryNetwork, categoryVpn, categoryIdentity, categoryPrinting, categoryGaming, categorySecurity, categoryDevelopment, categoryMiddleware, categoryLicensing, categoryIndustrial, inspectorCategory, groupByCategory, categoryOther
    case monitorViewDevices, inspectorInterface, interfaceVPN, interfaceLoopback, devicesHeader, devicesRefresh, devicesLocalHint, devicesConnections, devicesEmpty
    case notifyFlaggedTitle, notifyFlaggedBody, notifyFavoriteTitle, notifyFavoriteBody, notifyRateTitle, notifyRateBody, notifyVolumeTitle, notifyVolumeBody, settingsNotificationsTraffic, notifyFlaggedOption, notifyFlaggedOptionNote, notifyFavoriteOption, notifyFavoriteOptionNote, notifyVolumeOption, notifyRateOption, thresholdOff, thresholdMegabytes, thresholdMegabytesPerSecond, monitorFavoriteProcess, monitorFavoriteDomain, monitorFavoritesOnly, monitorFlaggedOnly, monitorFlagged, blocklistWatchOnly, blocklistWatchNote
    case inspectorService, inspectorOrganization, inspectorReverseDNS, settingsASNEnable, settingsASNNote, settingsASNDownload, settingsASNRemove, settingsASNVersion, settingsASNCount, settingsReverseDNS, settingsReverseDNSNote
    case lockRestoredToast, lockSnapshotUnreadableToast
    case managedBanner, managedSettingToast
    case toastImportedSkipped
    case widgetDenied24h, widgetShadowDenied24h, widgetBlocked24h, widgetTraffic24h, widgetSent24h, widgetReceived24h, widgetRate, widgetUnapproved, ccEditWidgets, ccDoneEditing, ccMoveUp, ccMoveDown, ccDetach, ccWindowTitle, ccFocus, ccFocusTitle
    case problemAdHoc, problemNotAppleRoot, problemProcessEnded, warningTranslocated, warningInternationalDomain
    case iapTitle, iapIfDenied, iapFrom, iapServices, iapEssential
    case securityLockProtected, securityLockUnprotected, securityLockProtect, securityLockFailed, securityLockWaitsForRuleFile
    case problemUnsigned, problemInvalid, problemLibraryInvalidated, problemRevoked, problemDeveloperBuild, problemUnreadable, identityLevelTitle, identityLevelSignature, identityLevelCodeIdentifier, identityLevelPath, identityLevelNote, identityWeakenTitle, identityWeakenMessage, identityWeakenConfirm
    case cliUsage, cliUnknownCommand, cliNoDocument, cliDisabled, cliVerdictAllow, cliVerdictDeny, cliVerdictNoRule, cliBackupWritten, cliExported
    case intentCheckTitle, intentCheckDescription, intentAppParameter, intentHostParameter, intentDirectionParameter
    case intentVerdictType, intentVerdictAllow, intentVerdictDeny, intentVerdictNoRule
    case intentRulesTitle, intentRulesDescription, intentRulesSummary, intentRulesCapped
    case inspectorVia, inspectorUser, editorViaAny, editorViaClear, editorUserPrompt, editorViaNote, ruleVia, ruleUser, monitorRuleForHelper
    case backupsShow
    case navNetworks, networksDescription, networksCurrent, networksLastSeen, networksEmpty, profileOperationMode, profileModeUnchanged
    case scopeUnused, scopeUnusedDescription, unusedPeriod, unusedMonthsFormat, unusedDeleteAll, expiredRulesTitle
    case setupTitle, setupStep, setupModeTitle, setupModeSilent, setupModeSilentNote, setupModeAlert, setupModeAlertNote, setupBlockTitle, setupBlockAds, setupBlockAdsNote, setupBlockNone, setupBlockNoneNote, setupDoneTitle, setupDoneNote, buttonNext, buttonBack, buttonFinish
    case filterAllowed, ruleDisabledFilter, ruleFiltersMenu
    case rulesSortPrecedence, rulesFocusOn, rulesFocusBanner, rulesFocusIncludeAny, rulesFocusExit, inspectorDefaultRule, ruleShowInList
    case monitorViewLog, logHeader, logJumpToNow, chartRangeSelected, chartClearRange, chartDragHint, monitorFocusProcess, monitorCopyProcessName, monitorCopyHostname
    case lifetimeFiveMinutes, ccTopProcesses, ccRecentlyDenied, ccDenyFiveMinutes, ccAllowFiveMinutes, ccCancelTimer, ccShowInMonitor, ccShowRules, ccShowInBlocklist, ccCopyDomain, ccCopyAddress, ccTemporaryDenied, ccTemporaryAllowed
    case dnsIncompleteServer, dnsTestFailed
    case appUpdateDownloading, appUpdateVerified, appUpdateVerifyFailed, appUpdateOpenInstaller, alertProfileActive, alertProfileAll, dnsTestResolvedTo
    case settingsLockedBanner
    case mapRouteTitle, mapRouteSummary, mapRouteRepeat, mapRouteClose
    case originIdentityCheck, ruleRevokeDenial, ruleRevokeDenialTitle, ruleRevokeDenialMessage, ruleIdentityDenialHelp, alertModifiedHeadline, alertAcceptModification, alertWildcardSkipped, signatureAdHocFormat
    case pfSection, pfNote, pfStatusOff, pfStatusActive, pfStatusOutdated, pfStatusRestart, pfApply, pfRemove, pfPreview, pfSummary, pfUnresolved, pfSkippedReserved, pfShowRules, pfAppliedToast, pfRemovedToast, pfFailed
    case securitySignatureResponse, securitySignatureResponseNote, signatureResponseAsk, signatureResponseDeny, signatureResponseReport, signatureAlertTitle, signatureAlertMessage, signatureTrust, signatureDenyAction, signatureLater, toastSignatureTrusted, toastSignatureDenied, notifySignatureOption, notifySignatureOptionNote, notifySignatureTitle, notifySignatureBody, signatureUnsigned, signatureRuleNote, toastSignatureChanged, settingsSignatureSection, signatureChangesEmpty, signatureChangeDetail, signatureDismiss, signatureClearAll, tileSignatureChanges, monitorViewListening, listeningIntro, listeningEmptyTitle, listeningEmptyMessage, listeningAllInterfaces, listeningLoopback, listeningAllowIncoming, listeningDenyIncoming, listeningCount, listeningRefresh, listeningPIDs, inspectorLocalPorts, ruleLocalPort, editorLocalPortNote, editorOnMatchSection, ruleNotifyOnMatch, rulePlaySoundOnMatch, editorOnMatchNote, notifyRuleOption, notifyRuleOptionNote, notifyRuleAllowedTitle, notifyRuleDeniedTitle, notifyRuleObservedTitle, notifyRuleBody, inspectorOnMatch, onMatchNotification, onMatchSound, monitorHideProcess, monitorShowHidden, monitorHiddenCount, toastProcessHidden, settingsHiddenSection, settingsHiddenNote, settingsHiddenEmpty, buttonUnhide, scopeRedundant, scopeRedundantDescription, redundantCoveredBy, redundantPriority, redundantDeleteCovered, redundantRemovePriorities, toastPrioritiesRemoved, settingsHistorySection, settingsHistoryPersist, settingsHistoryNote, settingsHistoryDays, historyDaysFormat, settingsHistoryClear, toastHistoryCleared, settingsAlertMinimized, settingsAlertMinimizedNote, alertExpand, alertReviewOthers, alertCancelAll, alertCancelAllHelp, alertQueueTitle, alertAllowOnce, alertDenyOnce, alertShowAlert
    case remotePattern, remoteKindPattern, editorPatternNote, validationPatternInvalid, identityLevelFolder, editorChooseFolder, editorFolderNote, ruleFolderScope, editorIncludesChildren, editorIncludesChildrenNote, ruleIncludesChildren, inspectorProcessScope, inspectorArguments, warningNetworkTool, securityAskNetworkTools, securityAskNetworkToolsNote
    case inspectorLaunchJob, launchJobUserAgent, launchJobGlobalAgent, launchJobDaemon
    case launchJobDetailFormat, launchTriggerKeepAlive, launchTriggerAtLogin, launchTriggerAtBoot, launchTriggerScheduled, launchTriggerOnDemand, launchJobDisabled
    case lifetimeCustom, editorCustomMinutes, validationDurationInvalid
}
