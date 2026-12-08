# User-Rejected Specifications & Redlines — Paravan

> **Memory Category:** TencentDB L3 Persona & Redline Asset
> **Scope:** Permanently banned behaviors and anti-features.

---

## Redline Specifications (Strictly Forbidden)

### 1. Silent Blocking Without a Rule
- **Rule:** Paravan never denies a connection without either a matching rule, the user's choice in an alert, the Silent Deny mode the user selected, the configured alert timeout, the "deny unsigned processes" setting, or the block-everything mode the user switched on. No heuristic or reputation-based blocking.
- **Amendment (owner, 2026-12-08):** a block-everything mode is approved: one explicit switch that denies every connection except those the factory rules allow (redline 3 stays in force). It is not implemented yet (`roadmap.md` §4).

### 2. Weakening Code-Signature Identity
- **Rule:** Never match a signed process by path alone, and never let a rule for a signed process apply to a differently signed binary at the same path.
- **Exception (owner, 2026-12-08):** folder rules (`IdentityLevel.folder`) match every program inside a folder the user chose, without an identity check. They are created only through "Choose Folder…" in the rule editor, require the identity-weakening confirmation, show a warning in the editor and the inspector, and are listed in the "no identity check" scope. No other rule may match by path prefix, and ancestors of "program and the programs it starts" rules are matched by code signature.

### 3. Deleting or Editing Factory Rules
- **Rule:** Factory rules can be disabled, never deleted or rewritten; they keep DNS, DHCP, mDNS, ICMP and local traffic working.

### 4. Unauthenticated External Sources
- **Rule:** Blocklists and update checks use HTTPS only. Never add plain-HTTP sources, never download or execute code, never add telemetry or crash reporting that sends data about the user.

### 5. Explicit Mentions of the Reference Firewall Product
- **Rule:** Never mention the commercial firewall the design was analysed against in the application interface, localization strings, user-facing notices, source comments, tests, README, CHANGELOG or DEVELOPMENT. The only permitted place is `docs/reference-architecture-analysis.md`.

### 6. Paid Cloud Services
- **Rule:** No geolocation, reputation or AI cloud APIs. A geographic view may be added only with an offline, freely licensed database.

## User-Rejected Features (do not propose or implement)

### 7. Developer ID Signing and Notarization Proposals
- **Rule:** Paravan's public releases are ad-hoc signed and run in observation mode (sibling-project decision, 04.11.2026). Document the signed build path for users who have their own provisioning profiles, but do not propose buying a Developer ID certificate or notarizing releases, and do not flag ad-hoc signing or Gatekeeper prompts as defects.

### 8. Unsolicited Reminders
- **Rule:** No scheduled nudges, "review your rules" reminders or promotional notifications. Notifications are limited to the categories in Settings › Notifications and are off when the user turns them off.

### 9. Map Layer Refresh Slower Than 10 s
- **Rule:** The monitor map layer refreshes every 10 s; do not propose 30 s or slower refreshes to shave MapKit's remaining 3–5% CPU (rejected 2026-11-11).

### 10. Disabling Detached Control Center Restoration
- **Rule:** The detached Control Center window keeps restoring at launch; do not propose turning off its restoration (rejected 2026-11-11). Its hidden-window cost is already zero.


### 11. Moving the Overview Live-Traffic Card to AppKit
- **Rule:** The Overview "Live Traffic" card (rate pills and the 10-minute graph) and the monitor's chart mode stay in SwiftUI; do not propose redrawing them with the AppKit live column to save the remaining 2–4% CPU while Overview is open (declined as unnecessary 2026-11-11). The monitor's live column is the only AppKit-drawn copy.
