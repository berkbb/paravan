# Roadmap & SOTA Checklist — Paravan

> **Memory Category:** TencentDB Knowledge Asset
> **Scope:** Delivered v1.0 capabilities and planned future milestones.

---

## 1. Delivered in v1.0

- [x] **Universal macOS 26 Liquid Glass App (`arm64` + `x86_64`)** with Swift 6.2 strict concurrency.
- [x] **Rule model and engine** with code-signature identity, specificity precedence, priority rules, lifetimes, profiles, approval state and factory rules.
- [x] **Network system extension** (`NEFilterDataProvider`) with paused flows for alerts, XPC decisions, traffic reports and persisted configuration.
- [x] **Connection alert** panel with scope/lifetime pickers, auto-confirm, deny-consequences warning and details.
- [x] **Rules window** (scopes, profiles, blocklists, inspector, editor, import/export/backup).
- [x] **Network monitor** with observation fallback (`lsof` + `nettop`).
- [x] **Status menu** with live traffic-bars icon, **profiles with automatic switching**, **HTTPS blocklists**, **DNS encryption** via system DNS settings.
- [x] **Map view and country statistics** from the public RIR delegated statistics (offline, country-level); **opt-in city-level map** from the free DB-IP City Lite database (CC BY 4.0, downloaded and converted locally), live pulses along open connections, and a monitor **filter bar** (denied / shadow-denied / unconfirmed / incoming / outgoing / open now / from now on).
- [x] **Paravan-specific:** shadow filtering in observation mode, observation-driven rule suggestions, CSV export.
- [x] **Complete trilingual localization (`tr`, `en`, `ro`)**, log window, update check with consent, login item, Finder services, build/package/release scripts, Swift Testing suites.

## 2. Future Milestones (Post-v1.0)

- [ ] **Own DNS proxy (`NEDNSProxyProvider`):** secondary resolver, a DNS dashboard with per-process queries, and DNS over QUIC. Needs a second system extension with the `dns-proxy` entitlement and its provisioning profile; it cannot be exercised on ad-hoc builds.

## 3. Reference Help Audit (2026-11-09)

Gaps found by a line-by-line comparison of the reference product's help pages (offline copy on the Desktop; never name the product in the repository). Groups: **A** works in observation mode and is worth doing, **B** needs the signed network extension, **C** targets multi-user Macs (low value), **D** deliberately different or low value (implement only on request).

### Agreed short plan (2026-11-09, about 8 hours)

Do first, in this order: the high-value subset of A1–A6 (alert: helper and owner, note, Until Logout, Shift/Control modifiers, disable identity check; rules: export selected, show in monitor, show disabled, modified date, notification scope and sound; monitor: row menu, ⌘I, log selection, allowed chip, protocol scope, clickable inspector; Control Center profile selector, denied filter, network "Do Nothing"; update check details, `paravan-cli --version` / `profile` / `rulegroup`; uninstall), then from C the simulated-input protection, from D the curated explanations for the ~30 most common Apple services, and optionally map clustering. Everything else in A–D waits.

### A. Observation-mode features (planned in six batches)

**A1. Connection alert**
- [ ] Show the helper process ("App via helper") and the process owner in the alert description and details.
- [ ] Note field in the alert that is stored with the created rule.
- [ ] Reverse DNS name in the alert details; path of the unsigned library for library-invalidated signatures.
- [ ] Lifetime "Until Logout" (separate from "Until Restart"); `L` selects it.
- [ ] Modifier keys: hold Shift for "Once", hold Control for "Forever" (or "Until Quit" when Forever is the default); `N` cycles the domain/host name options; ⌥Return and ⌘. deny.
- [ ] Sections that open one at a time (Warnings, IAP, Details, Notes) with buttons and shortcuts (`H`/`?`, `I`, `W`, `C`, ⌘←/⌘→, ⌘↑/⌘↓); the full IAP is always reachable.
- [ ] "Disable Identity Check" option in the process-modification warning (switches the rule to path-only identity).
- [ ] Minimized alert placed in a screen corner (draggable between corners) with a context menu (pending list, keep minimized for the session, show Network Monitor); blinking rule button for the waiting row in the monitor.

**A2. Rules, rule groups and blocklists**
- [ ] "Ask" rule action (hold the connection and show the alert even when a broader rule would decide).
- [ ] Several domains, hosts or addresses in one rule (comma/space list).
- [ ] Separate Broadcast, Multicast and Bonjour destinations.
- [ ] Local rule groups: create, name and describe, enable together, move rules in by drag (Option-drag copies), delete with "Keep Rules" / "Delete Rules".
- [ ] Import options: target rule group, merge strategy (Replace / Prefer Imported / Prefer Existing), report added and removed rules; File › Export Selected Rules…
- [ ] Rule context menu "Show in Network Monitor"; rule "Modified" date; View › Show Disabled Rules; row icons for covering rule, invalid rule (missing executable) and unchecked process.
- [ ] More rule filters: process type (app, background, web app, macOS), process owner, server kind, blocklists, IAP, active/inactive, factory; a scope menu for the search field.
- [ ] Notification/sound scope per rule (allowed, denied, both) and sound choice; global switch for sound rules.
- [ ] Multi-rule edit sheet (Edit Rules…).
- [ ] Blocklist catalogue with categories, descriptions and entry estimates; an "All Blocklists" view with enable/disable all; blocklist inspector with description, disabled, unapproved and used counts; "Used Entries" filter and entry menu (copy, show in monitor).
- [ ] Remote group options: add new rules disabled, never allow new allow rules.
- [ ] Maintenance sections "No Identity Check" and "Identity Mismatch"; "Include covering rules" toggle in the redundancy view.
- [ ] Restore chooser listing daily, pre-restore and other found backups with Browse…
- [ ] Suggestions grouped by process or domain.

**A3. Network Monitor**
- [ ] Per-row rule button with states (partial, conflict, mixed, unconfirmed, waiting alert, identity failure) covering exactly that row's connections.
- [ ] Row context menu: Copy Path / Copy Name (⌥ copies the IP), focus on domain/host/IP/country, Remove from List, Delete Rule, Reset Unconfirmed, New Rule…, Show Rules (inspector / rule list / recently used); Allow/Deny with "5 Minutes" and "Until Logout".
- [ ] Multi-selection inspector ("multiple processes selected"), Connects / Last Allowed / Last Denied, "summary over" interval, click a host/IP/port/protocol/location to filter, ⌥ for absolute dates, ⌘I and View › Show Inspector; clickable summary totals and top lists.
- [ ] Hierarchical list (app group › parent › process › direction › local net › domain › host) with expand shortcuts (⌥, ⌘, ⌥⌘) and alternative hierarchies (e.g. country › process › domain › host).
- [ ] Traffic chart of the selected connections; zoom, backward/forward paging (⌘-click to the ends), page size (1 minute to 1 year), Now button, "Focus on interval"; ⌥ shows rates; sent/received totals for hovered or selected bars; denied counts per bar when the denied filter is on; history up to one year.
- [ ] Automatic sort switching (traffic volume during a selection, deny count with the denied filter) and restore of the previous sort.
- [ ] Search tokens with a per-token scope menu, protocol and location scopes; "Allowed" chip in the filter bar; a "From Now" shortcut that does not collide with ⌘K.
- [ ] Traffic meter styles in rows (current rate, 5-minute rate history, total / sent / received); IAP badge, app-extension badge and red flash for denied rows; "Show in Blocklist" from the row.
- [ ] Rule-based "Hide" action with an aggregated "Hidden Connections" row.
- [ ] Connection log: selection drives the inspector, descriptive header, "Copy" of the whole line, day headings with newest at the bottom and older lines loaded on scroll.
- [ ] Map: multi-select places to filter the list, line colours for active/inactive/denied, "Set My Location Here" in the map menu.

**A4. Control Center, networks and profiles**
- [ ] Profile selector in the Control Center; "Rules and Profiles" button; collapse the whole Recently Denied list; "Show in Network Monitor" for a denied entry turns on the denied filter; Cancel Timer in the entry menu.
- [ ] Traffic totals of the last five minutes (or the focus interval) inside the chart; optional focus button instead of always-on hover; "Show traffic rates above chart" setting.
- [ ] DNS-free widget styles: traffic volume ring and two rate meters.
- [ ] Per-network action "Do Nothing" (keep the current profile, never ask) besides Deactivate; "New Profile…" in the new-network alert; default action "activate profile X" for unknown networks.
- [ ] Networks view filters (Wi-Fi, VPN, Ethernet; by action), search, inspector and multi-select delete; optional network geolocation and map; profile editor sheet (File › New Profile…).

**A5. Settings and command-line tool**
- [ ] Updates: show pre-release versions, "last checked" time, daily automatic check.
- [ ] Separate locks: profile switching while locked, settings editing apart from rule editing; gate for command-line write access.
- [ ] `paravan-cli`: `--version`; `profile` (list, activate, deactivate all); `rulegroup` (list, enable, disable); `update-rule-groups`; `list-preferences` / `read-preference` / `write-preference`; `restore`; `log-traffic` (CSV from the encrypted history, date range, stream).
- [ ] Managed configuration: document a key to skip the setup wizard and allow forcing more settings.
- [ ] Code identity of unsigned programs by SHA-256 of the executable (today matched by path); user-visible Code ID string (TEAM/identifier).

**A6. Uninstall**
- [ ] Help › Uninstall… that deactivates the extension, removes pf rules, login item and lock marker, optionally deletes rules, settings, history and keychain key, reports what was kept and moves the app to the Trash; documented manual clean-up.

### B. Needs the signed network extension

- [ ] Name sources: DNS sniffing (map addresses to the names a process looked up), HTTP `Host` header, "hostname could not be determined" warning with candidate names, separate "name from DPI" and alternate names in the alert details.
- [ ] Traffic capture to `.pcap` (monitor menu and CLI `capture-traffic`).
- [ ] Include traffic of other network extensions (VPN apps); notification for connections denied during a macOS update.
- [ ] "DNS Lookups / 24h" widget and per-process DNS statistics (with the own DNS proxy above).
- [ ] Parent / responsible application with its PID and signature in the alert details.
- [ ] Suggestion categories that need connection timing: login, full screen, alert timeout.

### C. Multi-user Macs (low value for Paravan)

- [ ] Process owner classes Me / System / Anyone with "Allow Global Rule Editing" for rules that affect all users.
- [ ] "Hide my connections from other users"; "Show Connections of Other Users" view option.
- [ ] Block simulated user input (GUI scripting) in alerts and notify about ignored input.
- [ ] Restore with user-ID mapping on the command line.

### D. Deliberately different or low value (only on request)

- [ ] Resize widgets by dragging, drag-and-drop widget editor, widget click menus.
- [ ] Detach the Control Center by dragging a handle; re-attach by clicking the menu bar icon.
- [ ] Map cluster symbols and a placeholder location for unknown servers.
- [ ] License agreement step on first launch (Paravan is GPL).
- [ ] Bundled Internet Access Policies for Apple apps and system processes (a curated database).
- [ ] Separate "Show Network Extensions" monitor option and app-group rows for Xcode simulators (`/simulator` code IDs).

_All post-v1.0 milestones from the original list are delivered in the Unreleased section of `CHANGELOG.md` (signature-change tracking, local-port incoming rules and listening sockets, per-rule notification and sound, hidden processes, redundancy analysis, encrypted traffic history, minimized alerts and the alert queue). Add new items here._
