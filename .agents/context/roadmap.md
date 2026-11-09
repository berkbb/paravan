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

- [ ] **More identity checks:** revoked signing certificates, signatures invalidated by an unsigned library loaded into the process, developer builds and unreadable executables, each with its own explanation in the alert and the signature-change list.
- [ ] **Per-rule identity level:** choose per process between trusted code signature, code identifier, path only (no identity check) or identity check disabled, with a confirmation when weakening it; a dedicated extra-high priority level for precautionary denials.

_All post-v1.0 milestones from the original list are delivered in the Unreleased section of `CHANGELOG.md` (signature-change tracking, local-port incoming rules and listening sockets, per-rule notification and sound, hidden processes, redundancy analysis, encrypted traffic history, minimized alerts and the alert queue). Add new items here._
