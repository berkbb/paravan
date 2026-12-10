# Code-Graph Wiki — Paravan

> **Memory Category:** TencentDB Code-Graph Memory Asset
> **Scope:** Indexed symbols, call hierarchy and impact map. Regenerate from `graphify-out/GRAPH_REPORT.md` after structural refactors with `GRAPHIFY_NO_TIPS=1 GRAPHIFY_QUERY_LOG_DISABLE=1 GRAPHIFY_BACKEND=off graphify extract . --code-only` followed by `graphify cluster-only . --no-label`.

---

## Hub Nodes

| Symbol | Module | Depends on | Depended on by |
| :--- | :--- | :--- | :--- |
| `Rule`, `ProcessIdentity`, `RemoteSpec`, `PortSpec`, `RuleLifetime` | ParavanCore/Rule.swift | `IPAddress`, `DomainName` | `RuleEngine`, `RuleDocument`, `RuleOperations`, `FactoryRules`, `BlocklistParser`, `AppModel+Rules`, `RuleEditorSheet`, `RulesListView`, `ExtensionService` |
| `RuleEngine`, `FlowDescriptor`, `Verdict`, `OperationMode`, `RuleTemplate` | ParavanCore/RuleEngine.swift | `Rule`, `IPAddress` | `ExtensionService`, `AppModel+Monitor`, `AppModel+Rules`, `ConnectionAlertView` |
| `RuleDocument`, `RuleStore`, `RuleOperations`, `FactoryRules` | ParavanCore/RuleDocument.swift | `Rule`, `Profile`, `Blocklist`, `AppLog` | `AppModel`, `AppModel+Rules`, `ExtensionService` |
| `ConnectionRecord`, `TrafficHistory`, `TrafficSummary`, `ConnectionLog`, `TimeRange` | ParavanCore/Connection.swift | `FlowDescriptor` | `AppModel+Monitor`, `MonitorView`, `StatusMenuView`, `ExtensionService` |
| `FilterConfiguration`, `FlowDecision`, `FilterEvent`, `ProviderXPC`, `AppXPC`, `ParavanIPC` | ParavanCore/ExtensionIPC.swift | `Rule`, `ConnectionRecord` | `XPCClient`, `ExtensionService`, `AppModel+Filter` |
| `CodeSignature` | ParavanCore/CodeSignature.swift | Security | `FilterDataProvider`, `AppModel+Monitor`, `AppModel+Rules`, `AppInfo.teamIdentifier`, `ExtensionManager` |
| `Insights` (`csv`, `json`), `ConnectionExportFormat` | ParavanCore/Insights.swift | `ConnectionRecord`, `UTType` | `AppModel.exportConnections` (AppModel+Monitor) |
| `LaunchJob` (`Trigger`, `isDisabled`), `LaunchJobs` (scanner, `OverrideFiles`, `Overrides`), `LaunchJobIndex` | ParavanCore/LaunchJobs.swift | `CodeSignature.sanitizedText` | `AppModel.launchJobRows(for:)`, `refreshLaunchJobsIfDue()`, `LaunchJobWatch`, `LaunchJobRow` (AppModel+Enrichment), `ConnectionAlertView`, `MonitorView`, `SystemExtensions.load` (`boundedContents`) |
| `SystemExtensions` (`Entry`, `bundlePath`, `parse`, `load`, `owner`) | ParavanCore/SystemExtensions.swift | `LaunchJobs.boundedContents`, `CodeSignature.ownBundle`, `displayName` | `AppModel.systemExtensionRow(for:)`, `refreshSystemExtensionsIfDue()`, `SystemExtensionWatch`, `SystemExtensionRow` (AppModel+SystemExtensions), `ConnectionAlertView`, `MonitorView` |
| `SearchQuery` (`scopes`, `exactScopes`, `scopedOnlyFields`) | ParavanCore/SearchQuery.swift | – | `AppModel.filteredConnections`, `AppModel.visibleRules`, `SearchScopeMenu` |
| `SamplingParsers`, `SamplingState` | ParavanCore/SamplingMonitor.swift | `IPAddress`, `ConnectionRecord` | `AppModel+Monitor` |
| `AppModel` | Paravan/AppModel.swift (+ extensions) | everything above, `ExtensionManager`, `XPCClient`, `AlertWindowController`, `AppSettings` | all views, `AppDelegate`, `FinderServices` |
| `AppSettings` | Paravan/AppSettings.swift | `StringTable`, `LKey`, `DNSEncryption`, `RuleTemplate` | all views, `AppModel` |
| `FilterDataProvider` | ParavanExtension | `ExtensionService`, `CodeSignature` | `NEProvider` runtime |
| `ExtensionService` | ParavanExtension | `RuleEngine`, `RuleOperations`, `ParavanIPC` | `FilterDataProvider`, XPC clients |

## Impact Map

- Changing `Rule`'s stored properties → update `Rule.init(from:)` defaults, `RuleDocumentTests.decodesMinimalLegacyRule`, `ruleSummary`, the editor and the inspector.
- Changing `LKey` → update all three `Localizable.strings`; run `LocalizationTests`.
- Changing `LaunchJobs` limits (entry, size or length caps, system prefixes) → update `LaunchJobsTests`, `LaunchJobRowsTests` and the launchd section of `THREAT_MODEL.md`; the `launchJob*` `LKey`s need all three tables.
- Changing the exported fields of `Insights.csv` or `Insights.json` → keep both key sets identical and update `ConnectionJSONExportTests` and the export bullet in `README.md`.
- Changing `LaunchJob.Trigger`, its key list or the override lookup → update `LaunchJobDetailsTests`, `LaunchJobDetailRowsTests`, the `launchTrigger*` keys in all three tables and the startup item paragraphs of `THREAT_MODEL.md` §5.
- Adding a monitor search scope → add it to `SearchQuery.scopes`, to the field dictionary in `AppModel.filteredConnections`, to `SearchScopeMenu.monitorScopes` and `titleKey`; decide whether it belongs in `scopedOnlyFields` / `exactScopes`; update `TCPStateSearchTests` and `MonitorTCPStateScopeTests`.
- Adding a stored property to `ConnectionRecord` → add the coding key and decode it with `decodeIfPresent` (older history files and XPC payloads lack it); `TCPStateSearchTests.recordsEncodedWithoutTheNewKeysStillDecode` guards the pattern.
- Changing `SystemExtensions` limits or the fields read from `db.plist` → update `DeveloperAndSystemExtensionTests`, `SystemExtensionRowsTests` and `THREAT_MODEL.md` §3 and §5.
- Changing `CodeSignature.developerName` conditions → update `DeveloperAndSystemExtensionTests` and the developer-name paragraph of `THREAT_MODEL.md` §5; the name must stay display only.
- Changing `FilterEvent` or `FilterConfiguration` → both app (`AppModel+Filter.handle`) and extension (`ExtensionService`) must change together; they ship in the same bundle, so no version negotiation exists.
- Changing `RuleEngine.specificity` → update `rules/math_rules.md` and `RuleEngineTests`.
- Changing `UpdateSignature.message` or `messagePrefix` → change `releaseMessage` in `Scripts/update_signing.swift` identically; `Scripts/package.sh` and `Scripts/release.sh` must keep producing both `.dmg.sig` (DMG bytes, for versions up to 1.1.5) and `.dmg.relsig` (version-bound); run `AppUpdateDownloadTests`.
