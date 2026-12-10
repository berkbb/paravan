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

**Network extension security review (2026-12-08)**

Found by the multi-agent security review of 2026-12-08. Every item changes code that only runs inside the loaded extension or on its XPC link, so none can be exercised on an ad-hoc build. The parts of the same review that live in `ParavanCore` or the app were fixed at once (see `CHANGELOG.md`).
- [ ] First signed build: confirm the filter really starts. The provider class name in `Support/Extension-Info.plist` named a module that does not exist and was corrected to `ParavanExtension.FilterDataProvider` (`Scripts/verify_bundle.sh` now checks the name against the binary), but the start itself was never observed.
- [ ] Configuration push needs an answer: `applyConfiguration` has no reply, an undecodable payload is dropped without a log line, and the app keeps showing rules as active. Return an accept/reject result (rule count or hash), log failures, and derive "running" from `FilterStatus.isFiltering` instead of `NEFilterManager.isEnabled`.
- [ ] Version skew: compare `FilterStatus.version` with the app version on connect and request a replacement of an older running extension; today activation is requested only from the Install/Retry buttons.
- [ ] Signature work on the flow path: `handleNewFlow` runs a full on-disk bundle validation per new flow (measured in seconds for large bundles) and ancestry is resolved while the service lock is held. Cache the signature result per pid and pid version (or code hash), validate the dynamic code, and resolve ancestry outside the lock.
- [ ] Flow attribution by pid version: `AuditToken` ignores the pid version; key the extension's ancestry and identity lookups by pid plus pid version so a recycled pid can never borrow a chain.
- [ ] XPC listener: a new connection replaces the stored app connection (and receives the queued events) before any of its messages passed the code-signing requirement. Promote a connection only inside its first validated call.
- [ ] XPC client: the app does not set a code-signing requirement on its end of the connection; a user-domain service that shadows the name would receive the configuration and could raise alerts or prune rules.
- [ ] Several users: one app slot makes two logged-in users evict each other in a loop, the last pusher's configuration wins machine-wide, and prompts ignore `hidesFromOtherUsers`. Keep one connection per user, route prompts and events by flow owner, define which configuration is authoritative, add reconnect backoff.
- [ ] Server names in prompts: a name that was never verified is shown in the alert and used when pending flows are re-evaluated after an answer. Verify before queuing the prompt (or mark the name unverified) and send the re-evaluation through `decide`.
- [ ] Bounded tables: the event queue grows for as long as no app is connected, pending flows without a deadline are kept after their process is gone, and the flow maps are keyed by object identity. Cap or coalesce the queue, drop pending entries when the flow closes, key by `flow.identifier`.
- [ ] Flow attribution through the engine: pass the audit token's pid version through `FlowDescriptor`, `RuleEngine` and `ExtensionService` so the ancestry lookup of a flow cannot land on a recycled pid (the app-side half, `ProcessInstance` and the exec check in `ProcessAncestry`, is done).
- [ ] Orphaned children: a process whose parent exited (double fork) is re-parented to launchd and escapes "deny … and programs it starts"; decide on a signed build whether the extension should remember the chain it saw at the first flow of a process tree.
- [ ] Fail-open paths to review on a signed build: no persisted configuration at start (alert mode, 45 s, then allow); a configuration without `alertTimeoutAction` decodes as allow; a flow without a socket or remote endpoint is allowed without consulting rules or Silent Deny; name verification can resume a flow before `handleNewFlow` returned `.pause`; the persisted configuration is world-readable for a moment on each write.
- [ ] Root-owned rule store: the administrator gate for rules that affect everyone is enforced by the app and `paravan-cli` only, because the rule file belongs to the user. A privileged helper that owns the rule store (or signs each accepted document) would make the gate hold against direct edits of the file.
- [ ] Session rules across a relaunch under the protected lock: ask the extension which session rules it actually received, so that rules created by alerts earlier in the same boot can be kept while forged ones are dropped. Today all session allow and ask rules in the file are removed at launch when the lock marker is present.
- [ ] Filter switch and operation mode on a signed build: confirm that a locked user cannot lower either through the extension's own preferences (System Settings › Network › Filters) and decide whether the app should restore the filter when it finds it switched off while locked.
- [ ] Alert pickers: check by hand on a signed build that the lifetime, port and profile menus accept a choice made with the mouse and with the keyboard, and refuse one made through an accessibility action (`AlertRealInput` relies on `NSMenu` tracking notifications, which cannot be exercised without a window server).
- [ ] Server-name verification after the third review round (`ServerNameVerifier.nameLoosens`): on the first signed build confirm that a deny rule for a domain blocks a browser that uses DNS over HTTPS (and a content-delivery name whose system lookup returns other addresses) without a "does not resolve" log line or a delay, that an allow rule by domain with a faked name (`curl --connect-to`) is still decided by address, and that allowed content-delivery traffic loads.
- [ ] Active profile under the protected lock: at launch the current network is unknown, so any profile assigned to a network is accepted. When the first network report arrives and editing is locked, compare the active profile with what the snapshot allows for that network and go back to the snapshot's profile if it does not fit.

**Own DNS proxy extension**
- [ ] **Own DNS proxy (`NEDNSProxyProvider`):** secondary resolver, a DNS dashboard with per-process queries, and DNS over QUIC. Needs a second system extension with the `dns-proxy` entitlement and its provisioning profile; it cannot be exercised on ad-hoc builds.
  - Design notes from the DNSMonitor comparison (2026-12-10; proposals, not approved scope):
    - The proxy's own upstream connections must honour the user's encrypted DNS choice (and its exceptions); otherwise switching the proxy on silently downgrades DoH / DoT to plain DNS.
    - One switch for blocklists at DNS level and at connection level, and the alert says which layer blocked.
    - Answer a blocked query with NXDOMAIN instead of closing the flow, so the program fails at once.
    - A visible "proxy not answering" state and a way to switch the configuration off from the app, so an enabled but dead proxy never leaves the Mac without name resolution.
    - Query names are a new sensitive category for the history, IPFIX export and the privacy text.
    - The content filter must not prompt for the proxy's own connections.
    - Apps with their own DoH / DoT bypass the proxy; that gap must be shown, not hidden.

**Housekeeping after signing (noted 2026-11-11)**
- [ ] "Move to Applications and Reopen" button next to the `filterUnavailableLocation` message (from the upstream comparison, 2026-12-08). The message appears only on signed builds started outside `/Applications`, so ad-hoc builds never show it.
- [ ] Keychain prompt for the history key reappears after every ad-hoc rebuild (signature changes each build); a stable Developer ID signature makes the "Always Allow" choice stick.
- [ ] `AppModel.lastSampleDate` is observed but never read by a view; mark it `@ObservationIgnored` (or drop it) in the same pass.

