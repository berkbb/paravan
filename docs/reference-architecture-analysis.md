# Reference Architecture Analysis: a commercial macOS application firewall (version 6.5)

> **Scope:** This document records the analysis of a well-known commercial macOS application firewall (version 6.5) that informed Paravan's design. The product is deliberately not named anywhere in this repository. The analysis used the non-code resources of the application bundle (Info.plist files, `.strings` tables, entitlements, resource listings, the command-line tool's help text), the application's visible user interface, the vendor's public help pages and, for section 7a, the printable symbol names in two executables as listed by `strings`. No machine code was disassembled or decompiled. Paravan is an original implementation on Apple's public NetworkExtension, SystemExtensions and Security frameworks and shares no code with the reference product. Where the two differ on purpose, Paravan's own features are listed in section 9.

> **Status:** The "Paravan mapping" paragraphs describe Paravan on the date of each section (2026-11-08 and 2026-11-09) and are kept as a record. Several things they list as missing were added later, among them the map and country statistics, the command-line tool, minimized alerts and signature-change tracking; `README.md` and `CHANGELOG.md` describe the current state.

## 1. Process topology

| Component | Bundle | Role observed |
| :--- | :--- | :--- |
| Configuration app | main application bundle (AppKit + SwiftUI, `NSMainNibFile`) | Rules editor, settings, installer; owns document types `.<rules>` (JSON) and `.<backup>` (XML); URL scheme `x-<product>`. |
| Network extension | `<vendor>.<product>` (SYSX, not sandboxed) | `NEFilterDataProvider` (the filter data provider) and `NEDNSProxyProvider` (the DNS proxy provider); `NEMachServiceName = <TEAM>.<vendor>.<product>`; embeds a daemon bundle (model owner, rule statistics, alert queue), a code-signature checker helper and a user XPC service that performs all outgoing HTTP (blocklists, geolocation database). |
| Endpoint Security extension | `<vendor>.<product>` (SYSX, `NSEndpointSecurityEarlyBoot`) | Monitors and controls access to the Berkeley Packet Filter; optional, needs Full Disk Access. |
| Agent | `<vendor>.<product>` (`LSUIElement`, location entitlement) | Menu bar extra, connection alerts, network-trigger alerts, user notifications, automatic profile switching. |
| Network Monitor | `<vendor>.<product>` | Map, connection list, traffic chart, inspector; encrypted history database. |
| Software Update | `<vendor>.<product>` (`LSUIElement`) | Sparkle-like updater with domain pinning. |
| CLI | `<product-cli>` | Root-only XPC client of the daemon; commands such as `export-model`, `restore-model`, `log-traffic`, `capture`, `list-alerts`, `respond-to-alert`, `profile`, `rule-group`, `read-preference`, `write-preference`, `log`. |

Entitlements of the reference main app: `com.apple.developer.networking.networkextension` (`content-filter-provider-systemextension`, `dns-proxy-systemextension`), `com.apple.developer.system-extension.install`, an application group and Apple Events automation. Minimum system 14.0, built with Xcode 26.

**Paravan mapping:** one app (rules window, monitor window, status menu, alerts, settings) and one network system extension (`NEFilterDataProvider` only). The daemon's responsibilities (rule store, alert queue, statistics) are split between the app (document owner) and the extension (in-memory rule evaluation with a persisted copy of the configuration). No Endpoint Security extension, no DNS proxy; encrypted DNS is configured through `NEDNSSettingsManager` instead.

## 2. Rule model

Observed attributes: process identification (Code ID with signing requirement, path, path without identity check, any process, any trusted process, any macOS process, any Simulator process), optional "via" process, process owner (me / system / anyone), direction, protocol, ports (single, range, service name, local port for incoming), destination (any server, hostnames, domains, IP addresses and ranges, local network, Bonjour, broadcast, multicast, Apple domains, iCloud domains, Berkeley Packet Filter), actions (allow, deny, ask, hide, show notification, play sound), lifetimes (once, 1 min, 10 min, 15 min, 30 min, 1 h, 2 h, 1 day, 7 days, 30 days, until quit, until logout, until restart, until login, forever), priorities (normal, high, extra high, internal), membership (profile, local or remote rule group, blocklist), flags (enabled, unapproved, protected/factory, global, temporary), notes, creation/modification/last-used dates and use counts, redundancy analysis.

**Paravan mapping:** `Rule` carries process identity (code ID + team, bundle ID, path), action (allow/deny), direction, protocol, ports (`PortSpec`), destination (`RemoteSpec`: any, local network, domain, host, address, CIDR range, broadcast/multicast), lifetime (12 values), `isPriority`, profile, group (blocklist), approval, factory lock, notes and usage statistics. Omitted on purpose: "via" processes, process owner scopes, hide/notification/sound actions, Berkeley Packet Filter rules, redundancy analysis, country rules. Rule precedence is specificity-based with deny winning ties, which reproduces the visible behavior without the undocumented internal ordering.

## 3. Alert and operation modes

Observed: Alert, Silent Allow, Silent Deny; network filter on/off; connection alert with scope (host / domain / IP / local network / any), optional port and protocol restriction revealed with "D", lifetime popup, profile picker, minimized variant, details pane (parent application, reverse DNS, alternate names, code ID, signature, PID, user), auto-confirm countdown with cancel, deny-consequences popover with per-process opt-out, Return/Escape confirmation option, unsigned processes denied regardless of auto-confirm.

**Paravan mapping:** all three modes; floating non-activating alert panel with headline, port/protocol line, signature line, scope and lifetime pickers, "only this time", details disclosure (`D`), auto-confirm countdown, deny-consequences dialog for system processes and DNS, Return/Escape setting. Minimized alerts, parent process and reverse DNS are not implemented.

## 4. Settings tabs (from screenshots)

General (Network Filter, Operation Mode), Status Menu (icon style, numeric rates, blocked flash, silent mode indicator, inactivity warning), Alert (detail level, preselected lifetime/profile/domain-or-host/port-and-protocol, auto-confirm, Return/Escape, reset deny warnings), Monitor (activity style, hotkey, local traffic, capacity, geolocation), APS (automatic profile switching, unknown network action, geolocation, OpenVPN), Security (rule/profile/settings/global editing locks, verify server names, Terminal access, hide connections, GUI scripting; lock icon), DNS (encryption toggle, provider and protocol, exceptions, test), Notifications (play-sound and show-notification rules; APS, blocklist updates, failed updates, silent mode connections, alert timeout, macOS update denials, ignored simulated input), Update, Registration, Advanced (mark new rules/blocklist entries unapproved, approve automatically, traffic unit, additional local IP ranges, BPF monitoring).

**Paravan mapping:** General, Status Menu, Alert, Monitor, Profiles, Security, DNS, Notifications, Update, Advanced. Registration (licensing) is intentionally absent. GUI scripting, Terminal access and hide-my-connections have no equivalent because Paravan is single-user and has no CLI.

## 5. Rules window and monitor (from screenshots)

Rules window: sidebar with Rules (All Rules, Active, Deny, Recent Changes, Recently Used, Temporary, Unapproved with badge), Rule Groups (checkbox toggles) and Blocklists ("Add Blocklists…"); process-grouped list with gear (notes), lock (protected), checkbox (enabled), colored action icon, direction glyph, summary text and group tag; information inspector on the right.

Network Monitor: process list with per-process allow/deny toggles and activity bars, world map with destinations and arcs, time-range menu (Show All, last 30 days … last 2 minutes, From Now), summary inspector (processes and domains, sent/received totals, denied/unconfirmed/incoming counts, top processes, domains, countries), traffic chart footer.

**Paravan mapping:** the same sidebar scopes plus Factory, profiles and blocklists; grouped list with approval dot, enabled checkbox, action icon, direction glyph, summary and tags; inspector with information, rule details, notes and usage. Monitor with process list, connection table, traffic graph, summary (no map or country statistics: a geolocation database would require an external data source).

## 6. Status menu (from screenshot)

Popover with Operation Mode card, silent-mode and filter toggles, up/down rate pills, traffic graph ("5 minutes ago … now"), Recent Network Activity, Recently Denied, Manage Rules…, Settings…. **Paravan mapping:** same structure in a `MenuBarExtra(.window)`.

## 7. Security and integrity features

Observed: stored signing requirement per process with automatic extra-high deny rule on modification, wildcard rules not applied to invalid processes, Touch ID / admin authorization for mode and profile changes, encrypted configuration and history, network filter verification at boot, strict HTTPS-only blocklist sources.

**Paravan mapping:** code-signature based identity with team check, unsigned processes denied without asking, path-only warning in the inspector, editing lock with `LocalAuthentication`, HTTPS-only blocklists, XPC code-signing requirement between app and extension, persisted extension configuration for pre-login filtering. Configuration encryption and signature-change tracking are left for a later version.

## 7a. Process identity checks in detail (read-only resource inspection, version 6.5 build 7303, 2026-11-09)

Method: the installed bundle was inspected read-only (`plutil -p` on the English string tables of the app, the agent, the network monitor and the extensions; `strings` on the agent and daemon executables for symbol names; nib text). Nothing was executed or modified. Findings are paraphrased; no text is copied.

**What is stored.** On a program's first connection the reference stores identifying characteristics (a code requirement) next to the rule. Per process the rule can use one of four identity levels: trusted code signature, code identifier, path only (no identity check), or identity check disabled. Ad-hoc signed programs are tracked by a checksum of the code (CDHash), so rebuilding an ad-hoc program is detected as a modification.

**What counts as a change.** Separate explanations exist for: Apple-signed program now unsigned or signed by another developer; developer-signed program now unsigned, signed by another developer, signed with a different key, or signed under a different identifier (rename vs. hijack by a script interpreter); untrusted certificate authority; revoked certificate; formally invalid signature; signature invalid because an unsigned library was loaded; checksum mismatch for ad-hoc programs; developer builds; executable unreadable.

**How it is presented.** There is no separate notification category for signature changes. The change is shown inside the connection alert: a "program has been modified" headline, the explanation for the specific case, and the buttons *Accept Modification*, *Disable Identity Check* and an option to *Modify Existing Rules* (with a confirmation text). A menu entry "<program>: Program Modified" exists for queued alerts.

**Precautionary denial.** A dedicated extra-high rule priority (above normal priority rules) is used to deny all connections of a modified program "as a precaution". The rules window shows it with a tooltip and offers *Revoke Connection Denial…*, which accepts the modification afterwards.

**Wildcard rules.** Rules for "any process" are not applied to a process whose signature is invalid, missing where it is required, revoked or modified; the connection is treated as unmatched (alert in Alert mode), and the alert explains that the wildcard rule was skipped.

**Silent modes.** The settings text states that no connection alert is shown in Silent Mode. Since the modification question lives in the connection alert, it cannot be asked there; the resources do not state explicitly which decision is taken for a modified program in Silent Allow. The extra-high precautionary deny is the documented mechanism, so the likely behaviour is denial until the user accepts the modification. This is an inference, not verified at runtime.

**Paravan mapping (2026-11-09).** Signature changes are tracked per executable path (signing identifier + team, plus CDHash for ad-hoc programs). By default the response follows the operation mode: Alert mode asks inside the connection alert when the extension runs (Accept Modification / Deny Connections), otherwise in a floating panel; both silent modes create a precautionary deny rule (origin *Identity check*, priority) that "Revoke Connection Denial…" removes while moving the program's rules to the new signature. Rules for any process are skipped for processes with a missing or invalid signature (factory rules excepted), and the alert names the skipped rule. Not yet implemented: revoked-certificate, unsigned-library and developer-build detection, per-rule identity levels, and a separate extra-high priority level (Paravan uses its normal priority flag on a process-specific rule).

## 7b. Public online help survey (version 6, all 65 pages, 2026-11-09)

Method: every page of the vendor's public help for version 6 was read (introduction, concepts, status menu, network monitor, connection alert, configuration, settings, command line, advanced topics, glossary) and compared with Paravan. Findings are paraphrased.

**Gaps that work without the network extension (observation mode too):**
- Monitor rows carry a rule-state button (allow / deny / partially covered / overridden by a stronger opposite rule / undecided in silent mode / pending alert / identity-check override); one click creates or removes the rule that covers exactly that row.
- From a connection: jump to the rules that cover it, and to the rules that decided it during the last ten minutes.
- Dragging across the traffic chart selects a time range; totals, the connection list and the map follow the selection. Chart navigation (back, forward, now, day/week/month, zoom).
- Rules window: sort by evaluation precedence; "focus on rules affecting this process"; edit several rules at once; combinable filters (action, destination type, process type); search scopes and exact process match.
- Maintenance: unused rules with how long they have been unused; templates kept from expired temporary rules, alert timeouts and denials during login or full-screen use, turnable into permanent rules.
- Blocklists: turn off single entries (false positives) across all lists; per-entry and per-list block statistics; curated catalogue with categories and entry counts.
- Rule model: several hosts / addresses per rule, start–end address ranges, protocol number ranges; destination kinds Bonjour, DNS servers and multicast; an "ask" action; "hide from monitor" as a rule action; lifetime "until logout".
- Profiles can switch the operation mode when activated; the alert chooses whether a new rule goes into the current profile or all profiles.
- Alert: notes field; keyboard shortcuts for lifetimes, scopes and sections; "keep minimized"; IDN homograph hint with Punycode; hint for apps running from App Translocation.
- Map: lines red when every connection to a place was denied; marker clustering; selecting places filters the list; "set my location here".
- Inspector: per-connection counts (connects, denied attempts, last allowed, last denied); clickable fields and category counts that filter the list; address-range owner.
- Monitor list: multi-level grouping (process > domain > host, domain > process, country > …); a summary row for hidden connections; "remove from list"; red flash on denied rows.

**Gaps that need the extension, extra system access or a larger architecture:** parent / responsible process and "process via helper" rules; deep packet inspection to read the host name when several names share an address, and per-process DNS mapping; process owner (user / system / anyone) and global versus per-user rules; packet-capture access control (Endpoint Security) and per-process traffic capture to PCAP; own DNS proxy with DNS over QUIC; a command-line tool (gated by an "allow Terminal access" setting); separate lock switches (rule editing, profile switching, settings, global rules); mass deployment (first-install configuration file, MDM profile); remote rule-group subscriptions; developer-declared internet access policies; code identities for unsigned (executable hash) and self-signed (public-key hash) code, code requirements with alternatives.

**Not applicable to Paravan:** demo mode and registration, vendor-specific file formats.

## 7c. Full-text survey verified against the code (2026-11-09)

Section 7b was based on model summaries of the pages. All 65 pages were then downloaded as raw HTML, converted to text and read line by line, and every finding was checked against Paravan's source with file and line references. Corrections and additions:

**Defects in Paravan found by the comparison (all confirmed in code; all 13 fixed on 2026-11-09, see CHANGELOG "Fixed"):**
1. A rule for a signed program also matches an unsigned binary at the same path or with the same bundle identifier (`ProcessIdentity.matches` compares signatures only when both sides have one; `RuleEngineTests.signatureMismatchDoesNotMatchByPath` asserts the weak behaviour).
2. Apple platform status is guessed from a `com.apple.` identifier on any valid signature without a team, so an ad-hoc look-alike counts as an Apple process (`CodeSignature.info`).
3. Ad-hoc rules match by identifier only; the CDHash is stripped from rule identities.
4. Extension log entries never reach the log file or the unified log (`AppLog.shared` checks the app's bundle identifier only).
5. "Verify server names" is not read anywhere outside its settings toggle.
6. DNS encryption exceptions are stored but never applied (`matchDomains = []`, `onDemandRules = nil`).
7. "Until quit" rules expire only in observation mode; "until restart" rules also expire when Paravan relaunches; there is no logout trigger.
8. Blocklist refreshes and the list toggle reset per-entry state (disabled entries return, use counts reset), so single false positives cannot be switched off permanently.
9. Hosts-format lists become domain rules that also block subdomains; IP lines in lists become domain rules that never match.
10. Subnet broadcast addresses (x.x.x.255) are not recognised, although the comment says so.
11. With the extension running, a rule created in the monitor does not answer a waiting connection (pending flows are not re-evaluated when a configuration arrives).
12. While the editing lock is on, connection alerts still create permanent rules; settings panes are not locked.
13. Paravan's own `InternetAccessPolicy.plist` is English only (no `.strings` per language) and does not declare the geolocation and DNS hosts.

**Precedence differences (design):** the reference compares rules step by step (priority, then destination type and narrowness, then ports, protocol, process, helper, owner, direction, deny over allow over ask). Paravan adds weights, and a specific process (+100) outweighs every destination, so an app-wide allow rule beats a blocklist entry, which the reference would let the blocklist win. Paravan also has no tie-breaks for narrower ranges, fewer domain labels or shorter port ranges, and two port fields can outrank the destination type.

**Items section 7b listed as missing that Paravan already has:** disabled rules, use count and last use per rule, byte counts per connection, port ranges, one-minute and until-restart lifetimes, capacity setting up to 200 000, unnecessary-priority check, hiding the menu bar icon, customisable shortcuts, unified logging for the app, export of selected rules (function exists, no menu item).

**Confirmed gaps (beyond 7b):** 16 of the 21 alert keyboard shortcuts; a minimize button and ⌘M in the full alert; profile choice in the alert; notes in the alert; a "decision pending" marker per connection in silent modes; chart tied to the list selection with hover, drag-to-select, paging and zoom (Paravan's chart covers about ten minutes); history up to a year (Paravan: 3–30 days); cause-specific suspicious-signature warnings; code identities for unsigned (executable hash) and self-signed (key hash) code; blocklists of IP ranges and exact hosts; automatic daily backups and a backup before restore; an encrypted rule store; pre-release update channel.

## 7d. Version 7 beta preview (help pages read 2026-11-09; may change before release)

All 61 pages of the version 7 beta help were read and compared with the 6.5 pages. The installed and current stable version is 6.5; this section records what may come, not verified behaviour.

**Restructuring:** the status menu becomes a "Control Center", the configuration app the "Rules window", Insights "Suggestions", server names "hostnames". The command-line pages are merged into one page; admin and reference sections are separated.

**Rule semantics:** blocklist entries rank explicitly as normal-priority deny rules for any process, any port and any protocol (an IP entry like a single address, a domain or host entry like a two-label domain), so an app-wide allow rule does not override them; a host or IP rule or a priority rule does. The 6.5 text "fewer domain labels win" is corrected to "more labels win". Ports accept lists ("20-30, 80, 443") and the rule matching fewer ports wins; the lower-start tie-break and protocol-number ranges are gone; the "DNS servers" destination kind is removed.

**New features:**
- Control Center: profile selector, a switch to silence sound rules, top processes by volume with "deny for 5 minutes", recently denied grouped by process with "allow for 5 minutes", countdown badges for these temporary rules, a focus frame on the five-minute chart (30 s / 50 s / 5 min) that filters the list, a detachable window, a global hotkey, an editable widget area with 24-hour counters.
- Network monitor: a live connection log (⌘G) in place of the map that follows the selection, filters and chart range; an inspector rules section with the full precedence chain, the default rule and per-rule actions; blocklist rows with "disable entry" and "allow for this app only"; "blocked by blocklist" badges; deny-count sort and a denied-connections chart mode; chart paging up to a year and "focus on interval"; allow/deny submenus with lifetimes (permanently, 5 minutes, until logout).
- Rules window: search scopes (process, server, enclosing folder, bundle identifier, notes), quoted phrases, label-aware domain search, IP-in-range search, combinable filters, focus mode sorted by precedence with an "include Any Process rules" switch, "show in network monitor" from a rule.
- Suggestions: one-click fixes (delete redundant, decrease priority, accept modification, turn on identity check, delete unused), grouping by process or domain, unused-period menu.
- Rule groups: import a rule file into a new or existing local group with replace / prefer imported / prefer existing; deleting a group can keep its rules (disabled, unapproved).
- Alert: an opt-in online "research assistant" that sends file name, code identity, host, port and protocol to the vendor's server for an AI-written explanation; sections (research, policy, details, notes, warnings) of which one is open at a time; new keys (H/? research, 4/5 active profile or all profiles, ⌘← ⌘→ ⌘↑ ⌘↓ sections, ⌘M minimize); a "+N" button listing waiting alerts and "show waiting in monitor".
- Hostnames: a name read by deep packet inspection is used only if the process also looked it up via DNS; "verify server names asserted by process" controls this; an alert warning when no unique hostname can be determined.
- DNS: primary and secondary resolver (failover on error or after 200 ms), provider website and jurisdiction, global and regional providers, custom servers with port, credentials and SPKI pin, per-resolver health status, a DNS dashboard with per-lookup log, "disable in profile", exceptions with their own resolver and profile.
- Setup: a three-step welcome wizard (operation mode, rule groups, "block ads and trackers"); an in-app uninstaller that can delete all data and repairs a failed uninstall on relaunch.
- Monitor settings: show or hide traffic of other network extensions (VPN apps).

**Not suitable for Paravan:** the cloud research assistant conflicts with the redline against cloud and AI services (a local, offline explanation panel is the possible adaptation); command-line additions, MDM upgrade steps, licensing and per-restriction administrator overrides.

## 7e. Version 7 beta, line-by-line and verified against the code (2026-11-09)

All 61 version 7 beta pages were read line by line and every finding was checked against Paravan's current code (after the fixes of 7c). Section 7d stays the overview; this section adds what the verification found.

**Precedence (examples where the outcome differs):** the reference ranks the destination before the process and compares same-kind destinations by narrowness; Paravan adds weights. Same process: allow host `x.example.com` vs deny address 203.0.113.7 → reference deny, Paravan allow. Allow domain `www.example.com` vs deny `example.com` → reference allow (more labels), Paravan deny (tie). Deny address (any port) vs allow domain with port 443 → reference deny, Paravan allow (port points outweigh the destination kind). App-wide allow vs blocklist entry → reference deny, Paravan allow. Any-process allow host `ads.x.com` vs hosts-list entry `ads.x.com` → reference allow, Paravan deny (tie). The identity-check deny is not a separate top tier in Paravan.

**Defects found in Paravan (fixed on 2026-11-09 except the user-writable lock flag; see CHANGELOG "Fixed"):**
- Security: the "skip Any Process rules for processes with a signature issue" change from 7c also skips Any Process *deny* rules and all blocklist entries, so unsigned or tampered binaries escape blocklists (RuleEngine.matches). The editing lock accepts the user's own password (`.deviceOwnerAuthentication`), the lock flag is a plain user default, and profile rename/activation, blocklist interval and network assignments bypass it. Connection alerts take keyboard focus at once with no input delay. Update downloads are never checked against the published checksums or signature.
- Alerts: stopping the countdown does not stop the extension's own timeout, so alerts can close while being read and queued alerts expire early; "Cancel All" flashes every queued panel and plays the sound repeatedly, and by default answers "allow"; alert rules ignore the active profile; the domain segment shows a fragment of the IP when there is no hostname; broken (not missing) signatures get no warning; a resolved local-network alert can stay open.
- Rules: editing an old rule to a timed lifetime makes it expire immediately (expiry computed from the creation date); remote rule groups re-enable user-disabled rules on update; the process rule button can create duplicates and ignores profiles; "allow/deny process" from a group can create an incoming-only rule; applied suggestions ignore "mark new rules unapproved"; "unconfirmed" is never re-evaluated after a rule is created; the matching-rules list lacks the deny tie-break; the identity-check deny rule for an unsigned binary also blocks a properly signed reinstall.
- Monitor: persisted history restores only the last 600 traffic samples; per-connection byte shares drop the division remainder; time ranges filter by start time only; sampling mode and suggestions ignore the user's extra local ranges; the silent-deny notification also fires for rule denials; the inactivity triangle never appears when the filter is switched off; in the monochrome menu bar icon the three modes look alike.
- DNS: adding or removing an exception is not applied until "Apply"; the status text follows the setting, not the system state, and an invalid custom server silently removes the configuration; the DNS test uses a name that does not resolve and inserts an English word into a localized string.
- Policy file: the Core Location service identifier differs from the documented one; the DNS test connection is undeclared.
- Dead code: the extension always reports an empty pruned list; `includesLocalTraffic` is never read by the extension.

## 8. Localization

The reference ships English and German (`Base`, `en`, `de`); 57 string tables in the main app with about 1,500 keys. Paravan ships Turkish, English and Romanian with one table of 556 keys and parity tests.

## 9. Paravan's own additions (not in the reference)

- **Shadow filtering (Gölge Süzme):** in observation mode the rule engine is still evaluated against every observed connection; connections that *would* be denied are marked, counted in the summary and shown in the status menu, so rules can be tuned before the system extension is available.
- **Observation-driven rule suggestions:** a *Suggestions* section lists processes seen in the monitor that no rule covers, with their top domains and one-click allow/deny or allow-these-domains actions.
- **Offline, registry-based geolocation:** country mapping from the public RIR statistics, refreshed by script or in-app, with no third-party database or service.
- **Connection export:** the monitor exports the visible connections as CSV.
- **Trilingual UI (Turkish first), GPL-3.0 licence, no licensing/registration layer.**
