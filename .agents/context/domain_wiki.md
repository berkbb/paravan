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

- **Process identity:** a rule with a signing identifier matches only a process with the same identifier and team (never an unsigned binary, whatever its path or bundle id); team-less rules for Apple code require `isAppleSystem` (set only when the signature satisfies `anchor apple`), team-less ad-hoc rules require the same `codeHash` (CDHash; legacy rules without one match by identifier). Unsigned rules fall back to bundle identifier, then path. `anyProcess` matches everything; `anyAppleProcess` matches platform binaries only.
- **Destination (`RemoteSpec`):** any, local network (RFC 1918, link-local, loopback, CGNAT, ULA plus user ranges), domain (with subdomains), host (exact), address, CIDR range, broadcast/multicast.
- **Lifetime:** forever, until quit, until restart (or logout), 1 min, 10 min, 15 min, 30 min, 1 h, 2 h, 1 day, 7 days, 30 days. `RuleOperations.pruneExpired` removes expired rules and until-quit rules whose executable path is no longer running (`SystemClock.runningExecutablePaths`, both monitor modes); `pruneSessionRules` removes session rules created before `SystemClock.bootTime()`; `AppModel.endSession` (NSWorkspace `willPowerOff`) removes them at logout. While editing is locked, alerts create until-quit rules only.
- **Server-name verification:** with `FilterConfiguration.verifyServerNames`, `ExtensionService.decide` checks via `ServerNameVerifier` (cached getaddrinfo, resolved off the flow queue while the flow is paused) whether the reported hostname resolves to the remote address whenever `decisionDependsOnName`; unverified names are dropped and the flow is judged by address. A new configuration re-evaluates paused flows (`resolvePendingFlowsCoveredByRules`).
- **Blocklist entries:** `Blocklist.disabledEntries` (entry keys = remote value) survive refreshes and list toggles; `AppModel.setBlocklistEntries` applies a toggle to every list containing the entry; `RuleOperations.replaceGroup` keeps id, approval, created date, use count, last use and notes by rule signature. Hosts lists produce `.host` rules, IP/CIDR lines `.address` / `.addressRange` rules.
- **Ports:** `ports` is the remote port, `localPorts` the local (listening) port; both add +8 (single) / +5 (range) to specificity. `RuleTemplate` writes incoming flows' port into `localPorts`.
- **Untrusted code:** `ProcessIdentity.hasSignatureIssue` (set by `CodeSignature.identity` when the signature is missing or invalid, nil when unknown) makes `RuleEngine.matches` skip `anyProcess` rules except factory rules; `skippedWildcardRule` explains it in the alert. `codeHash` (CDHash) is set for ad-hoc programs only. `Rule.init` strips both from rule identities.
- **Precedence:** `RuleEngine.specificity` returns an ordered `Specificity` key compared step by step: tier (identity-check denial > priority > normal), destination kind (address/range > host > domain > broadcast/multicast > local network > any), narrowness (range prefix, domain label count; blocklist entries count as two-label domains), fewer remote ports, fewer local ports, specific protocol, specific process (Any macOS Process between), specific direction; full tie → deny. `PortSpec.list` holds port lists ("20-30, 80, 443").
- **On match:** `notifiesOnMatch` / `playsSoundOnMatch` (`AppModel.ruleMatched`, rate-limited to one per rule and registrable domain per minute; notifications also need `settings.notifyRuleMatches`).
- **Conditions:** `Rule.via` (helper process; the extension fills `FlowDescriptor.via` from `sourceProcessAuditToken` when it differs from the source app) and `Rule.user` (`AuditToken.userID` → `userName`; `lsof -F …L` in observation mode). Both rank after the process step in `Specificity`; `RuleAnalysis` requires equal or absent conditions to cover and treats different users as non-overlapping.
- **Identity level:** `Rule.identityLevel` (`signature` default, `codeIdentifier`, `path`) selects `ProcessIdentity.matches(_:level:)`; rules with different levels never cover each other. `SignatureProblem` (unsigned, invalid, libraryInvalidated, revoked, developerBuild, unreadable) is set on observed identities by `CodeSignature`; revocation (`kSecCSEnforceRevocationChecks`, OCSP) runs only in the app, once per path and team, into `AppModel.revokedPaths`.
- **SNI:** for outgoing TCP flows on TLS ports without a system host name the extension returns a data verdict peeking `TLSClientHello.peekBytes` outbound bytes and decides in `handleOutboundData` (`ExtensionService.Outcome` maps to new-flow or data verdicts; paused data-phase flows resume with `NEFilterDataVerdict`).
- **Internet Access Policy:** `InternetAccessPolicy.load(bundle:languages:)` (plist + `<lang>.lproj` strings, nested bundles under Frameworks/SharedFrameworks/PlugIns/XPCServices, `%APPNAME%`) or `load(executable:)` (embedded Info.plist); `descriptions(…)` returns an exact host match alone, otherwise all matching entries (essential first), otherwise the `*` fallback. `AppModel.accessPolicy(for:)` caches per path and language and requires a valid signature.
- **Rule group files:** `RuleGroupFile.parse` converts the other-firewall JSON format (one Paravan rule per remote entry; `ask`, `bpf` and address ranges written as `a-b` are skipped and counted); `BlocklistParser` tries it before `RuleDocument` for remote groups.
- **Managed configuration:** `ManagedConfiguration(defaults:)` reads forced keys (`objectIsForced`) and `ManagedRuleGroups`; `reconcile` adds or adopts managed lists and removes ones no longer distributed. Managed settings are refused in `setOperationMode`/`setFilterEnabled`; managed lists cannot be removed or disabled.
- **Editing lock marker:** `EditingLockMarker` (root-owned file, created and removed through an administrator prompt) keeps the lock on whatever the preference says. `LockSnapshot` (root-owned `locked-rules.json`) covers permanent and timed non-blocklist, non-identity-check rules, profiles and blocklist subscriptions, ignoring counters and list update state; `AppModel.enforceLockSnapshot` restores it at launch, and `applicationShouldTerminate` refreshes it after a session unlock.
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

- Backups: `BackupStore` writes `daily-*` and `before-restore-*` `.paravanbackup` files (JSON `RuleDocument`) to `Backups/` next to the rule file, keeping the newest 14; `paravan-cli backup` writes `cli-*`.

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
- **Signature-change tracking:** `SignatureTracker` (path → signing identifier + team, `signatures.json` next to the rule document) is fed by `AppModel.observeSignature` for every new sampled or filtered connection. A change from a signed identity is recorded (max 200), notified, and handled by `settings.signatureChangeResponse`: `ask` (default) follows the operation mode via `effectiveSignatureResponse` (Alert → ask, both silent modes → precautionary deny rule with origin `.identityCheck`, removed by `revokeDenial`, which also moves the program's other rules by path); asking queues it (`showNextSignatureAlertIfNeeded` skips changes whose path has a pending connection alert; `ConnectionAlertView` then shows the modification banner with `acceptModification` / `denyModification`), and in `signatureQueue` and shows `SignatureChangeAlertView` (trust → `trustSignatureChange` rewrites rules keyed to the old `sig:` match key; deny → approved priority deny rule; later → stays listed), `deny` adds an unapproved priority deny rule (`SignatureTracker.denyRule`), `report` only lists it. Unsigned → signed is learned silently.
- **Listening sockets:** `lsof -F pcPnT` (the `T` field carries `TST=LISTEN`); `ListeningSocket.collect` merges IPv4/IPv6 duplicates. `SamplingState.apply` marks connected TCP sockets on a port the same pid listens on as incoming. `AppModel.createIncomingRule` writes `direction: .incoming` + `localPorts`.
- **Redundancy analysis:** `RuleAnalysis.findings` reports `coveredBy` (same action, `covers` in every dimension, profile-compatible, outlives, and no opposite-action overlapping rule whose specificity lies between the two) and `unnecessaryPriority`. Factory, blocklist and disabled rules are never reported. `AppModel.redundancyFindings` caches by `rulesRevision`.
- **Hidden processes:** `settings.monitorHiddenProcesses` (match keys); `AppModel.monitoredRecords` drops them from lists, chart, map and summaries unless `monitorShowHidden`. Filtering is untouched.
- **Traffic history:** `HistoryStore` writes `history.paravanhistory` = "PRVH" + version + AES-GCM box of LZFSE-compressed JSON (`HistorySnapshot`). The key comes from `KeychainHistoryKeyProvider` only for the real rule-document location; tests and other locations use `InMemoryHistoryKeyProvider`. `HistorySnapshot.bounded` drops old/pending records and closes open ones.
- **pf destination blocking:** `PacketFilter.plan` exports enabled, active, user-made deny rules for `anyProcess` whose remote is address / range / domain / host (never any / local network / broadcast) into pf lines (`block drop out|in quick [proto] from … to … [port]`; ports without a protocol become `proto { tcp udp }`; incoming uses `localPorts` on the "to any" side). Only parsed IP / CIDR text reaches pf; domains go through `getaddrinfo` (max 64 addresses). `applyCommand` pipes base64 text into `pfctl -a com.apple/250.Paravan -f -` and runs `pfctl -E` only when no token is held this boot; `removeCommand` flushes the anchor and releases the token (`-X`). Both run via `osascript … with administrator privileges` (`AppModel.applyPacketFilter` / `removePacketFilter`). `AppModel.packetFilterState` compares `PacketFilter.rulesKey` with `settings.pfAppliedKey` and `pfAppliedAt` with `kern.boottime`. pf settings survive `AppSettings.resetAll` so loaded rules stay removable.
- **Alert queue:** `settings.alertMinimized` starts `ConnectionAlertView` compact; `AlertQueueView` (popover) answers queued flows once (`answerQueued`) or brings one to the front (`bringAlertToFront`); `cancelAllAlerts` answers all once with `alertAutoConfirmAction`. `AlertWindowController` opens panels only inside the real app bundle.
- **Map route details:** `MapMonitorView` wraps the map in a `MapReader`; taps are converted to screen points and matched by `MapMonitorView.hitTest` (markers first, then arc segments within 8 pt; antimeridian jumps ignored). `MapRouteDetail.apps(for:)` groups the selected place's visible connections by process and by server + port + direction + protocol.
- **Monitor filters:** `ConnectionFilter` (denied, shadowDenied, unconfirmed, incoming, outgoing, active) plus `AppModel.monitorSince` ("from now on") are applied in `AppModel.visibleConnections`, which feeds the list, the chart, the map and the CSV export.
