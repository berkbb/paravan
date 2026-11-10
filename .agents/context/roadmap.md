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

Observation-mode work lives in section 3 (group A); everything that needs a signed build is in section 4.

## 3. Reference Help Audit (2026-11-09)

Gaps found by a line-by-line comparison of the reference product's help pages (offline copy on the Desktop; never name the product in the repository). Groups: **A** works in observation mode and is worth doing, **B** needs the signed network extension (now section 4), **C** targets multi-user Macs (low value), **D** deliberately different or low value (implement only on request).

### Agreed short plan (2026-11-09)

Delivered on 2026-11-10, together with the larger A items (Ask action, several remotes, local rule groups, domain tree, chart paging, row rule button, blocklist catalogue, import merge, multi-rule edit). Only "Until Logout" is still open (A1).

### A. Observation-mode features (remaining after the 2026-11-10 pass)

Delivered and removed: alert helper/owner, note, modifiers and shortcuts, Turn Off Identity Check; Ask action; several remotes per rule; local rule groups; import merge choice and export selected; show in monitor, modified date, show disabled; notification and sound scope; multi-rule edit; blocklist catalogue and Ad Blocker page; row rule button; row menu; ⌘I and clickable inspector; domain tree in the monitor; chart paging, zoom, page sizes and Now; allowed chip and `proto:` scope; log selection; Control Center profile picker; Do Nothing per network; update details; `paravan-cli --version` / `profile` / `rulegroup` / `restore`; uninstall.

**A1. Connection alert**
- [ ] Path of the unsigned library for library-invalidated signatures.
- [ ] Lifetime "Until Logout" (separate from "Until Restart"); `L` selects it.
- [ ] Sections that open one at a time (Warnings, IAP, Details, Notes) with buttons and shortcuts (`H`/`?`, `I`, `W`, `C`, ⌘←/⌘→, ⌘↑/⌘↓).
- [ ] Minimized alert placed in a screen corner (draggable between corners) with a context menu (pending list, keep minimized for the session, show Network Monitor).

**A2. Rules, rule groups and blocklists**
- [ ] Separate Broadcast, Multicast and Bonjour destinations.
- [ ] Rule group description; Option-drag copies rules into a group.
- [ ] Import into a chosen rule group.
- [ ] Row icons for covering rule, invalid rule (missing executable) and unchecked process.
- [ ] More rule filters: process type (app, background, web app, macOS), process owner, server kind, blocklists, IAP, active/inactive, factory; a scope menu for the search field.
- [ ] Blocklist inspector with disabled, unapproved and used counts; "Used Entries" filter and entry menu (copy, show in monitor).
- [ ] Remote group options: add new rules disabled, never allow new allow rules.
- [ ] Maintenance sections "No Identity Check" and "Identity Mismatch"; "Include covering rules" toggle in the redundancy view.
- [ ] Restore chooser listing daily, pre-restore and other found backups with Browse…
- [ ] Suggestions grouped by process or domain.

**A3. Network Monitor**
- [ ] Row rule button states partial, conflict and mixed.
- [ ] Row menu: focus on domain/host/IP/country, Delete Rule, Reset Unconfirmed, "Until Logout"; ⌥ copies the IP.
- [ ] Multi-selection inspector, Connects / Last Allowed / Last Denied, "summary over" interval, ⌥ for absolute dates; clickable summary totals and top lists.
- [ ] Deeper hierarchies (app group › parent › process › direction › local net › domain › host; country › process › domain) with expand shortcuts.
- [ ] Chart: ⌘-click paging to the ends, "Focus on interval", ⌥ shows rates, totals for hovered or selected bars, denied counts per bar, history up to one year.
- [ ] Automatic sort switching (traffic volume during a selection, deny count with the denied filter) and restore of the previous sort.
- [ ] Per-token scope menu and location scopes in the search; a "From Now" shortcut that does not collide with ⌘K.
- [ ] Traffic meter styles in rows (current rate, 5-minute history, total / sent / received); IAP and app-extension badges; red flash for denied rows; "Show in Blocklist".
- [ ] Rule-based "Hide" action with an aggregated "Hidden Connections" row.
- [ ] Connection log: descriptive header, copy of the whole line, day headings with newest at the bottom and older lines loaded on scroll.
- [ ] Map: multi-select places to filter the list, line colours for active/inactive/denied, "Set My Location Here".

**A4. Control Center, networks and profiles**
- [ ] "Rules and Profiles" button; collapse the whole Recently Denied list; Cancel Timer in the entry menu.
- [ ] Traffic totals of the last five minutes (or the focus interval) inside the chart; optional focus button instead of always-on hover; "Show traffic rates above chart".
- [ ] Rate meter widget style.
- [ ] "New Profile…" in the new-network alert; default action "activate profile X" for unknown networks.
- [ ] Networks view filters, search, inspector and multi-select delete; optional network geolocation and map; profile editor sheet.

**A5. Settings and command-line tool**
- [ ] Separate locks: profile switching while locked, settings editing apart from rule editing; gate for command-line write access.
- [ ] `paravan-cli`: `update-rule-groups`; `list-preferences` / `read-preference` / `write-preference`; `log-traffic` (CSV from the encrypted history).
- [ ] Managed configuration: a key to skip the setup wizard and more forced settings.
- [ ] Code identity of unsigned programs by SHA-256 of the executable; user-visible Code ID string (TEAM/identifier).

Group B moved to section 4 (needs signing).

Groups C and D are fully delivered (see `CHANGELOG.md`).

_All post-v1.0 milestones from the original list are delivered in the Unreleased section of `CHANGELOG.md` (signature-change tracking, local-port incoming rules and listening sockets, per-rule notification and sound, hidden processes, redundancy analysis, encrypted traffic history, minimized alerts and the alert queue). Add new items here._

## 4. Blocked Until Paravan Can Be Signed

These need a Developer ID signing identity and provisioning profiles for the network extension; ad-hoc builds run in observation mode and cannot exercise them. Parent process and traffic capture were delivered without the extension (process tree and `tcpdump` with an administrator prompt). Do not start these until signing is available.

**Network extension (former group B)**
- [ ] Name sources: DNS sniffing, HTTP `Host` header, "hostname could not be determined" warning with candidate names, "name from DPI" and alternate names in the alert details.
- [ ] Include traffic of other network extensions (VPN apps); notification for connections denied during a macOS update.
- [ ] "DNS Lookups / 24h" widget and per-process DNS statistics (with the own DNS proxy below).
- [ ] Suggestion categories that need connection timing: login, full screen, alert timeout.

**Own DNS proxy extension**
- [ ] **Own DNS proxy (`NEDNSProxyProvider`):** secondary resolver, a DNS dashboard with per-process queries, and DNS over QUIC. Needs a second system extension with the `dns-proxy` entitlement and its provisioning profile; it cannot be exercised on ad-hoc builds.
