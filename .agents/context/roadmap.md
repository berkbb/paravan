# Roadmap & SOTA Checklist — Paravan

> **Memory Category:** TencentDB Knowledge Asset
> **Scope:** Delivered v1.0 capabilities and planned future milestones.

---

## 1. Delivered in v1.0

- [x] **Apple Silicon (`arm64`) macOS 26 Liquid Glass App** with Swift 6.2 strict concurrency.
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

Delivered on 2026-11-10, together with the larger A items (Ask action, several remotes, local rule groups, domain tree, chart paging, row rule button, blocklist catalogue, import merge, multi-rule edit, "Until Logout" lifetime).

### A. Observation-mode features (remaining after the 2026-11-10 second pass)

Everything in group A was delivered by 2026-11-10 (see `CHANGELOG.md`), including ⌥ for absolute dates, per-bar totals on hover and the known-networks map. Nothing is left in this group; add new observation-mode items here.

- Dropped: "Reset Unconfirmed" — unconfirmed is derived (allowed without a rule), so there is no stored mark to reset.

Groups C and D are fully delivered (see `CHANGELOG.md`).

_All post-v1.0 milestones from the original list are delivered in the Unreleased section of `CHANGELOG.md` (signature-change tracking, local-port incoming rules and listening sockets, per-rule notification and sound, hidden processes, redundancy analysis, encrypted traffic history, minimized alerts and the alert queue). Add new items here._

## 4. Blocked Until Paravan Can Be Signed

These need a Developer ID signing identity and provisioning profiles for the network extension; ad-hoc builds run in observation mode and cannot exercise them. Parent process and traffic capture were delivered without the extension (process tree and `tcpdump` with an administrator prompt). Do not start these until signing is available.

**Network extension (former group B)**
- [ ] Name sources: DNS sniffing, HTTP `Host` header, "hostname could not be determined" warning with candidate names, "name from DPI" and alternate names in the alert details.
- [ ] Include traffic of other network extensions (VPN apps); notification for connections denied during a macOS update.
- [ ] "DNS Lookups / 24h" widget and per-process DNS statistics (with the own DNS proxy below).
- [ ] Suggestion categories that need connection timing: login, full screen, alert timeout.

**From the upstream comparison (approved 2026-12-08; see `docs/upstream-references.md` › Pending)**
- [ ] Block-everything mode: one switch that denies every connection except those the factory rules allow (`user_rejected_spec.md` redline 1 amendment).
- [ ] Decisions made while the app was not running: create a reviewable, unapproved rule and tell the user at the next launch (today only the timeout decision is logged).
- [ ] Resolver DNS exemption: a deny rule for an app must not drop the lookup the system resolver makes on its behalf; verify the behaviour on a signed build first.
- [ ] Self-defence: refuse termination by other programs (needs the Endpoint Security entitlement).

**Own DNS proxy extension**
- [ ] **Own DNS proxy (`NEDNSProxyProvider`):** secondary resolver, a DNS dashboard with per-process queries, and DNS over QUIC. Needs a second system extension with the `dns-proxy` entitlement and its provisioning profile; it cannot be exercised on ad-hoc builds.

**Housekeeping after signing (noted 2026-11-11)**
- [ ] "Move to Applications and Reopen" button next to the `filterUnavailableLocation` message (from the upstream comparison, 2026-12-08). The message appears only on signed builds started outside `/Applications`, so ad-hoc builds never show it.
- [ ] Keychain prompt for the history key reappears after every ad-hoc rebuild (signature changes each build); a stable Developer ID signature makes the "Always Allow" choice stick.
- [ ] `AppModel.lastSampleDate` is observed but never read by a view; mark it `@ObservationIgnored` (or drop it) in the same pass.

