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
| `SamplingParsers`, `SamplingState` | ParavanCore/SamplingMonitor.swift | `IPAddress`, `ConnectionRecord` | `AppModel+Monitor` |
| `AppModel` | Paravan/AppModel.swift (+ extensions) | everything above, `ExtensionManager`, `XPCClient`, `AlertWindowController`, `AppSettings` | all views, `AppDelegate`, `FinderServices` |
| `AppSettings` | Paravan/AppSettings.swift | `StringTable`, `LKey`, `DNSEncryption`, `RuleTemplate` | all views, `AppModel` |
| `FilterDataProvider` | ParavanExtension | `ExtensionService`, `CodeSignature` | `NEProvider` runtime |
| `ExtensionService` | ParavanExtension | `RuleEngine`, `RuleOperations`, `ParavanIPC` | `FilterDataProvider`, XPC clients |

## Impact Map

- Changing `Rule`'s stored properties → update `Rule.init(from:)` defaults, `RuleDocumentTests.decodesMinimalLegacyRule`, `ruleSummary`, the editor and the inspector.
- Changing `LKey` → update all three `Localizable.strings`; run `LocalizationTests`.
- Changing `FilterEvent` or `FilterConfiguration` → both app (`AppModel+Filter.handle`) and extension (`ExtensionService`) must change together; they ship in the same bundle, so no version negotiation exists.
- Changing `RuleEngine.specificity` → update `rules/math_rules.md` and `RuleEngineTests`.
- Changing `UpdateSignature.message` or `messagePrefix` → change `releaseMessage` in `Scripts/update_signing.swift` identically; `Scripts/package.sh` and `Scripts/release.sh` must keep producing both `.dmg.sig` (DMG bytes, for versions up to 1.1.5) and `.dmg.relsig` (version-bound); run `AppUpdateDownloadTests`.
