# Paravan

![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white) ![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white) ![Apple Silicon](https://img.shields.io/badge/arch-arm64-blue) [![License: GPL-3.0-only](https://img.shields.io/badge/License-GPL--3.0--only-blue.svg)](LICENSE)

Paravan (Romanian *paravan* = screen, shield) is a native network monitor and application firewall for macOS 26 (Tahoe) and later, written in **Swift 6.2** with **SwiftUI (Liquid Glass)** for Apple Silicon (`arm64`). It shows which process connects where, asks you about new connections, and applies your rules through a NetworkExtension content filter.

<p align="center">
  <img src="docs/screenshots/overview.png" width="850" alt="Paravan overview: observation mode, live traffic, top processes and network profile">
</p>

---

## Three Core Pillars

1. **Rules & Connection Alerts (`ParavanCore.RuleEngine` + `ParavanExtension`):**
   - Every new socket flow is matched against your rules inside a `NEFilterDataProvider` system extension. More specific rules win; on a tie, deny wins; priority rules override everything.
   - Rules identify processes by **code signature** (code ID + team), falling back to bundle ID and then to the executable path. A modified binary at the same path does not match a signed rule.
   - In **Alert** mode a floating connection alert asks you (allow / deny, domain / host / IP scope, port and protocol detail, lifetime from 1 minute to forever or until quit / restart). **Silent Allow** and **Silent Deny** decide without asking. Unsigned processes can be denied automatically.
   - Rules window with sidebar scopes (All, Active, Deny, Recent Changes, Recently Used, Temporary, Unapproved, Factory), profiles, blocklists, an inspector with notes and usage statistics, import/export (`.paravanrules`), backups (`.paravanbackup`) and factory reset.
2. **Network Monitor:**
   - Process list with per-process allow/deny switches, connection table (state, server, port, protocol, sent, received, time), a large traffic chart and a **live world map** that draws arcs from your location to the places your apps talk to (countries from the public internet registries; cities optionally from the free DB-IP City Lite database, both fully offline) with light pulses travelling along open connections, a **filter bar** (denied, would-be-denied, unconfirmed, incoming, outgoing, open now, "from now on"), summary with denied / unconfirmed / incoming counts and top processes, domains and countries, time ranges from 2 minutes to everything.
   - Rules can be created from any connection (domain, host, IP, any, until quit).
   - **Observation mode:** when the network extension is not available (ad-hoc build, extension not yet approved), Paravan reads open connections and per-connection byte counters from the kernel's socket list, without helper processes. If that list is unavailable or disagrees with `lsof` on the first sample, Paravan falls back to sampling open connections with `lsof` and per-process traffic with `nettop`. Observation shows everything but cannot block.
3. **Status Menu, Profiles, Blocklists & DNS:**
   - Menu bar icon with a live mirrored traffic sparkline (sent above, received below) and an operation-mode dot; popover with operation mode, live rates, traffic graph with peak labels, recent activity and recently denied connections.
   - Profiles (rule sets) with **automatic profile switching** by network (identified by the router's hardware address; the Wi-Fi name is shown when Location Services allow it).
   - Subscribed **blocklists** over HTTPS in hosts, domain list, Adblock domain and Paravan rule formats with automatic updates.
   - **DNS encryption** (DNS over HTTPS / TLS; Quad9, Cloudflare, Google, Mullvad, AdGuard or a custom server) through Apple's system DNS settings.

---

## What Makes Paravan Different

- **Shadow filtering:** even when the system extension is not available, Paravan evaluates your rules against every observed connection and marks what *would* have been blocked. Tune rules first, flip the switch later.
- **Observation-driven suggestions:** the *Suggestions* section lists processes seen in the last 24 hours that no rule covers, with the domains they used and one-click "allow these domains", "allow everything" or "deny everything".
- **Registry-based geolocation, offline:** the map and the country statistics use the public statistics of the five regional internet registries, refreshed by a script or in-app. No third-party service, no API key. City-level locations are an opt-in download of the free DB-IP City Lite database (CC BY 4.0, about 85 MB), converted on your Mac into a compact binary file; lookups never leave the computer.
- **Connection export:** the visible connections of the monitor can be saved as CSV or JSON (chosen in the save panel; the same fields in both, including the TCP state when it is known) for your own analysis.
- **Signature-change tracking:** a program at a known path that is suddenly signed by someone else (or not at all) is reported and Paravan asks whether to trust the new signature (rules move with it) or deny the program's connections.
- **Destination blocking without the extension:** Paravan can load your "Any Process" deny rules for addresses, ranges, domains and hosts into the macOS packet filter (pf). That really blocks those destinations, for every program, after an administrator password; per-application decisions still need the network extension.
- **Rule hygiene:** the *Redundant* section finds rules another rule already covers and priorities that never matter; the monitor's *Listening* view shows which programs accept incoming connections and whether the network can reach them.
- **Its own look:** an Overview dashboard, a three-position mode dial, mirrored violet/teal traffic curves, process cards with verdict stripes and chips, a ring-countdown connection alert and sidebar-style settings. Not a copy of any existing firewall's layout.
- **No licensing layer, no telemetry, GPL-3.0, Turkish-first trilingual UI.**

## Key Features

- **Operation modes:** Alert, Silent Allow, Silent Deny; filter on/off; editing lock protected by Touch ID or an administrator password.
- **Factory rules** keep macOS working (local network, DHCP, mDNS, ICMP, Apple services for Apple processes); they can be disabled but not deleted.
- **Unapproved rules** (blue dot) from alerts, the monitor or blocklist updates; approve with ⌘K or on selection.
- **Notifications** for silent-mode decisions, alert timeouts, blocklist updates, automatic profile switches, code-signature changes and rules you mark with "Show a notification" (rules can also play a sound).
- **Monitor comfort:** hide noisy processes, keep an encrypted traffic history between launches (AES-GCM, key in the login keychain, 3–30 days), minimized connection alerts and a review list for queued alerts.
- **Fast decisions:** Control Center with five-minute allow/deny and countdown badges, recently denied connections with actions, alert keyboard shortcuts, scoped search (`app:`, `host:`, `ip:`, `port:`, `via:`, `user:` …; in the monitor also `state:`, `pid:` and `local:`) and a rule chain that shows which rule wins and why.
- **Flexible rules:** allow, deny or ask; several destinations in one rule; local rule groups that turn on and off together; multi-rule edit and import with a merge choice.
- **Finer rule scopes:** wildcard destinations (`api-*.example.com`, `85.140.*.*`), start–end address ranges (`10.0.0.5-10.0.0.90`), folder rules for every program in a folder, rules that also cover the programs a program starts, process arguments in the alert and monitor details, and an option that keeps the general-purpose tools of macOS (curl, ssh, shells, script interpreters) out of blanket allow rules.
- **Identity and conditions:** per-rule identity level, helper-process (via) and user conditions, and explanations for unsigned, broken, library-invalidated, revoked, developer and unreadable programs.
- **Housekeeping:** first-launch wizard, unused-rule cleanup, expired temporary rules kept as suggestions, known networks with per-profile operation mode, and daily automatic backups (plus one before every restore).
- **Command-line tool:** `Paravan.app/Contents/MacOS/paravan-cli` lists rules, tests a connection (`check --app … --host … --port …`, exit code 0 allow / 1 deny / 2 no rule; other commands use 64 usage, 66 not found, 70 failure, 77 refused by the editing lock, the administrator requirement or a managed list), backs up, exports, switches profiles and rule groups, updates rule groups, reads and writes preferences and prints the traffic history as CSV (`log-traffic`).
- **Shortcuts actions:** "Check Connection" (verdict Allowed / Denied / No Rule) and "List Rules" run the command-line tool's read-only `check` and `rules` commands on the same rule file; no action changes a rule, mode, setting or the filter. **Signed builds only:** macOS runs an app's Shortcuts actions only when the app's signature carries a Team ID (an Apple-issued signing identity). The ad-hoc signed build, the default of `Scripts/build_app.sh`, therefore leaves the actions out and the Shortcuts app does not list them; a build made with `SIGN_IDENTITY` includes them.
- **Context for decisions:** apps' own Internet Access Policy explanations, a "Startup item" row in the alert and the monitor details when a launchd property list of the user, of all users or of the system is set up to start the connecting program (information only; the row names when the job starts and says "disabled" when launchd's record or the plist says so, but Paravan does not know whether the job is loaded or running), the developer's name from the signing certificate, a "System extension" row that names the app a system extension belongs to, the TCP state and local address of a connection in observation mode, warnings for translocated apps, look-alike domains and suspicious signatures, and Control Center widgets with a focus frame and a detachable window.
- **Interoperability and management:** import JSON rule groups from other firewalls, and manage settings and rule groups with a configuration profile (see `Support/ManagedConfiguration-Example.mobileconfig`); the editing lock is protected by an administrator-only marker.
- **Network insight:** service names and categories, owning organization (ASN), reverse DNS, interface, special address types, latency, local devices, and an optional IPFIX / NetFlow collector for the whole network.
- **Security policy:** see `SECURITY.md`, `THREAT_MODEL.md` and `INCIDENT_RESPONSE.md`.
- **Trilingual Localization:** 100% native Turkish (default), English and Romanian tables with 1:1 key parity, enforced by tests.
- **Console-style Log Window** (⌥⌘L) mirroring events to Apple Unified Logging (`com.babadogantech.paravan`) and `~/Library/Logs/Paravan/Paravan.log`.
- **Finder services:** "Block Internet Access with Paravan" and "Show Connections in Paravan" on application bundles; dropping an app on the rules window creates a deny rule.
- **Geolocation without a service:** IP addresses are mapped to countries with the registries' public statistics (`Scripts/update-geoip.sh`, `GeoIP-Guncelle.command`, or Settings › Monitor › Update Now). Cities are optional: Settings › Monitor › "Show cities on the map" downloads the DB-IP City Lite file once (attribution shown in the map and in Settings, as the CC BY 4.0 license requires). No API key, no third-party service at lookup time.
- **Privacy:** Paravan has no telemetry and sends nothing about you to its author or to any analytics service. It asks macOS whether the certificate of each team-signed program it sees has been revoked (an online check with Apple, the same one macOS makes when a program is opened). It downloads the public GitHub release list (after you allow it), the blocklists and rule groups you subscribe to and, when you turn them on, the registries' geolocation statistics and the optional city and network-owner (ASN) databases. Three optional features, all off by default, send data to an address you enter yourself: remote notifications (https), IPFIX export (connection records over unencrypted UDP, meant for a trusted network) and latency measurement (ICMP echo, only when you ask). See `Resources/InternetAccessPolicy.plist` and `THREAT_MODEL.md`.

---

## Installation

**Requires:** macOS 26 (Tahoe) or later on Apple Silicon (`arm64`).

1. Download the latest `Paravan-<version>.dmg` from the [Releases](https://github.com/berkbb/paravan/releases) page.
2. (Optional) Verify the SHA-256 checksum:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
   Releases also carry Ed25519 signatures: `Paravan-<version>.dmg.relsig` covers the version and the disk image, and `Paravan-<version>.dmg.sig` (the disk image only) is kept for versions up to 1.1.5. Paravan checks the signature by itself before it offers a downloaded update; to check it by hand, run this from a checkout of this repository with the public key from `ParavanUpdatePublicEDKey` in `Support/Info.plist`:
   ```bash
   xcrun swift Scripts/update_signing.swift verify-release <version> Paravan-<version>.dmg "$(cat Paravan-<version>.dmg.relsig)" <public key>
   ```
3. Open `Paravan-<version>.dmg` and drag **Paravan** to your **Applications** folder.
4. **First launch:** Paravan is ad-hoc signed rather than signed with an Apple Developer ID and is not notarized. When a file is downloaded from the internet, macOS adds a `com.apple.quarantine` attribute to it, and Gatekeeper blocks quarantined apps that are not notarized, so the first launch shows a "Paravan can't be opened" warning.
   - Close the warning with **Done**.
   - Go to **System Settings › Privacy & Security**, click **Open Anyway** next to "Paravan was blocked", and confirm with your password.
   - Or, instead of the two steps above, remove the quarantine flag in Terminal. Only do this for a copy you downloaded from the Releases page above:
     ```bash
     xattr -dr com.apple.quarantine /Applications/Paravan.app
     ```
   - On newer macOS versions Gatekeeper may also refuse to open the downloaded **DMG** itself. Allow it the same way in **Privacy & Security**, or run `xattr -d com.apple.quarantine ~/Downloads/Paravan-*.dmg` before opening it.
   - You only need to do this once, although macOS may ask again after an update.

### Filtering versus observation

macOS loads network filter system extensions only when the app and the extension are signed with an Apple Developer provisioning profile that carries the Network Extension capability. The ad-hoc builds published on GitHub therefore run in **observation mode**: the monitor, rules editor, profiles, blocklists and DNS settings all work, but connections are not blocked by application. Destinations can still be blocked for every program with Settings › Security › Destination Blocking (pf). To enable per-application filtering, build Paravan yourself with a signing identity and provisioning profiles as described in [DEVELOPMENT.md](DEVELOPMENT.md); Paravan then offers "Install Network Filter…" and macOS asks for your approval once in System Settings › General › Login Items & Extensions.

---

## Development

```bash
# Run the test suites (Swift Testing)
swift test

# Build the arm64 app bundle (observation mode, ad-hoc signed) and verify it
./Scripts/build_app.sh && ./Scripts/verify_bundle.sh

# Build with a provisioning profile so the network filter can load
SIGN_IDENTITY="Apple Development: Name (TEAMID)" TEAM_ID=TEAMID \
APP_PROFILE=~/Profiles/Paravan.provisionprofile EXT_PROFILE=~/Profiles/ParavanExtension.provisionprofile \
./Scripts/build_app.sh

# Package the .dmg (also runs the tests)
./Scripts/package.sh
```

---

## License & Third-Party Notices

Paravan is free software licensed under the **GNU General Public License v3.0 only** (`GPL-3.0-only`); see [LICENSE](LICENSE). It bundles no third-party code; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for the Apple frameworks and system tools it relies on and the licenses of the suggested blocklists.

Some rule features follow ideas studied in [LuLu](https://github.com/objective-see/LuLu), the free, open-source macOS firewall by Objective-See (GNU General Public License v3.0). The JSON export of connections, the TCP state and the `pid:` and local-address search are modelled on the behaviour of [Netiquette](https://github.com/objective-see/Netiquette); the startup item row, the developer name and the system extension row on ideas of [KnockKnock](https://github.com/objective-see/KnockKnock) (both GNU General Public License v3.0, also by Objective-See). Everything was written from scratch for Paravan; no code or asset of these projects is included. For the developer's periodic comparison, LuLu, Netiquette, KnockKnock and [DNSMonitor](https://github.com/objective-see/DNSMonitor) are tracked as read-only study references (`docs/upstream-references.md`).
