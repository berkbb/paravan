# Domain Wiki — Paravan

> **Memory Category:** TencentDB LLM-Wiki Knowledge Asset
> **Scope:** Domain knowledge, business workflows and data schemas of the Paravan network monitor and application firewall.

---

## 1. System Overview

Paravan has two processes:

- **Paravan.app** — owns the rule document (`~/Library/Application Support/Paravan/rules.paravanrules`), all windows (rules, monitor, log, about), the status menu, connection alert panels, settings and notifications. It installs the system extension (`OSSystemExtensionRequest`), enables the content filter (`NEFilterManager`) and exchanges `Codable` JSON messages with the extension over XPC (`ProviderXPC` app→extension, `AppXPC` extension→app).
- **com.babadogantech.paravan.extension** — a `NEFilterDataProvider` system extension. For every new socket flow it builds a `FlowDescriptor` and asks `ExtensionService.decide`, which runs `RuleEngine`. It pauses flows in Alert mode, resumes them on the app's `FlowDecision` or on timeout, reports traffic through `NEFilterReport`, and persists the last `FilterConfiguration` so it filters before the app connects.

When the extension cannot run (ad-hoc build without a team identifier, extension not approved, app outside `/Applications`), the app enters **observation mode** and samples `lsof` and `nettop`. Observation never blocks.

## 2. Rule Semantics

- **Process identity:** signing identifier + team → bundle identifier → path. `anyProcess` matches everything; `anyAppleProcess` matches platform binaries only.
- **Destination (`RemoteSpec`):** any, local network (RFC 1918, link-local, loopback, CGNAT, ULA plus user ranges), domain (with subdomains), host (exact), address, CIDR range, broadcast/multicast.
- **Lifetime:** forever, until quit, until restart, 1 min, 10 min, 15 min, 30 min, 1 h, 2 h, 1 day, 7 days, 30 days. Expired and session rules are pruned by `RuleOperations`.
- **Precedence:** highest `specificity` wins; equal → deny; priority rules add 1000.
- **Approval:** rules created outside the rules window (alert, monitor, blocklist) are unapproved until selected (setting) or approved with ⌘K.
- **Factory rules:** local network in/out, ICMP, ICMPv6, mDNS (UDP 5353 to multicast), DHCP (UDP 67–68), DNS to the local network, apple.com and icloud.com for Apple processes. Locked.

## 3. Operation Modes

| Mode | No matching rule |
| :--- | :--- |
| Alert | Flow paused; alert shown; auto-confirm after `alertAutoConfirmSeconds` when enabled; unsigned processes denied immediately when `securityDenyUnsigned`. |
| Silent Allow | Allowed; first occurrence per process+domain may notify. |
| Silent Deny | Denied; first occurrence may notify. |

## 4. Workflows

1. **Connection alert:** extension `.pause()` → `flowNeedsDecision` → `AppModel.pendingFlows` → `AlertWindowController` panel → `decide` → optional `Rule` from `RuleTemplate` → `FlowDecision` → `resumeFlow`.
2. **Rule editing:** `RuleEditorSheet` → `commitEditing` (duplicate check by `Rule.signature`) → `documentChanged` → debounce save + `pushConfiguration`.
3. **Blocklist update:** HTTPS download → `BlocklistParser` (hosts / domains / Adblock / Paravan rules) → `RuleOperations.replaceGroup` keeping approvals → notification.
4. **Profile switching:** `NetworkObserver` (NWPathMonitor; SSID via CoreWLAN when permitted, else router) → `ProfileSwitching.profile(forNetwork:)` → activate or ask.
5. **DNS encryption:** `DNSEncryption` → `NEDNSSettingsManager` (DoH/DoT) → user enables in System Settings › Network.

## 5. Schemas

- `RuleDocument` v1: `version`, `exportedAt`, `rules[]`, `profiles[]`, `blocklists[]`, `activeProfileID`, `profileSwitching`. Decoding supplies defaults for missing fields; a bare rule array is accepted.
- `FilterConfiguration`: rules, operation mode, active profile, extra local ranges, alert timeout and action, deny-unsigned flag, traffic reporting, local traffic inclusion.
- `FilterEvent`: `connection`, `traffic`, `sample`, `ruleUsed`, `rulesPruned`.

## 6. Paravan-specific features

- **Shadow filtering:** `Insights.shadowOutcome` evaluates the rule engine for observation-mode records; `AppModel.refreshShadowOutcomes` recomputes after rule changes. The monitor shows an orange hollow cross, the summary and status menu show counts.
- **Suggestions:** `Insights.suggestions` lists non-Apple processes seen in the last 24 hours without a non-factory rule, with their top registrable domains; `AppModel.applySuggestion` creates domain or blanket rules.
- **CSV export:** `Insights.csv` (RFC 4180 quoting) with optional country column.
- **Registry-based geolocation:** see `GeoIPDatabase` and `Countries`.
- **Opt-in city geolocation:** `CityDatabase` (memory-mapped binary: sorted IPv4/IPv6 range tables + place table) is built by `CityDatabaseBuilder` from the monthly DB-IP City Lite CSV (`CityDatabase.sourceURL`, streamed through `GzipStreamReader` and `LineSplitter`). `AppModel.mapLocation(for:)` returns the city when `settings.geoCityEnabled` and the file is loaded, otherwise the country centroid. CC BY 4.0 attribution: `CityDatabase.attributionText`.
- **Monitor grouping:** `MonitorGrouping` / `MonitorSorting` (AppSettings) drive `AppModel.monitorGroups`; `groupKey(for:)` maps a record to its group and `groupedConnections` is the selected group's slice. `selectProcess(_:)` switches grouping back to process for status-menu and Finder-service selections.
- **Monitor filters:** `ConnectionFilter` (denied, shadowDenied, unconfirmed, incoming, outgoing, active) plus `AppModel.monitorSince` ("from now on") are applied in `AppModel.visibleConnections`, which feeds the list, the chart, the map and the CSV export.
