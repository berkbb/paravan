# Reference Architecture Analysis: a commercial macOS application firewall (version 6.5)

> **Scope:** This document records the analysis of a well-known commercial macOS application firewall (version 6.5) that informed Paravan's design. The product is deliberately not named anywhere in this repository. The analysis used only the public, non-code resources of the application bundle (Info.plist files, `.strings` tables, entitlements, resource listings, the command-line tool's help text) and the application's visible user interface. No machine code was disassembled or decompiled. Paravan is an original implementation on Apple's public NetworkExtension, SystemExtensions and Security frameworks and shares no code with the reference product. Where the two differ on purpose, Paravan's own features are listed in section 9.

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

## 8. Localization

The reference ships English and German (`Base`, `en`, `de`); 57 string tables in the main app with about 1,500 keys. Paravan ships Turkish, English and Romanian with one table of 556 keys and parity tests.

## 9. Paravan's own additions (not in the reference)

- **Shadow filtering (Gölge Süzme):** in observation mode the rule engine is still evaluated against every observed connection; connections that *would* be denied are marked, counted in the summary and shown in the status menu, so rules can be tuned before the system extension is available.
- **Observation-driven rule suggestions:** a *Suggestions* section lists processes seen in the monitor that no rule covers, with their top domains and one-click allow/deny or allow-these-domains actions.
- **Offline, registry-based geolocation:** country mapping from the public RIR statistics, refreshed by script or in-app, with no third-party database or service.
- **Connection export:** the monitor exports the visible connections as CSV.
- **Trilingual UI (Turkish first), GPL-3.0 licence, no licensing/registration layer.**
