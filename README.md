# Paravan

Paravan (Romanian *paravan* = screen, shield) is a native network monitor and application firewall for macOS 26 (Tahoe) and later, written in **Swift 6.2** with **SwiftUI (Liquid Glass)** as a universal binary (`arm64` + `x86_64`). It shows which process connects where, asks you about new connections, and applies your rules through a NetworkExtension content filter.

<p align="center"><img src="docs/screenshots/icon-preview.png" width="256" alt="Paravan app icon"></p>

---

## Three Core Pillars

1. **Rules & Connection Alerts (`ParavanCore.RuleEngine` + `ParavanExtension`):**
   - Every new socket flow is matched against your rules inside a `NEFilterDataProvider` system extension. More specific rules win; on a tie, deny wins; priority rules override everything.
   - Rules identify processes by **code signature** (code ID + team), falling back to bundle ID and then to the executable path. A modified binary at the same path does not match a signed rule.
   - In **Alert** mode a floating connection alert asks you (allow / deny, domain / host / IP scope, port and protocol detail, lifetime from 1 minute to forever or until quit / restart). **Silent Allow** and **Silent Deny** decide without asking. Unsigned processes can be denied automatically.
   - Rules window with sidebar scopes (All, Active, Deny, Recent Changes, Recently Used, Temporary, Unapproved, Factory), profiles, blocklists, an inspector with notes and usage statistics, import/export (`.paravanrules`), backups (`.paravanbackup`) and factory reset.
2. **Network Monitor:**
   - Process list, connection table (state, server, port, protocol, sent, received, time), traffic graph (purple sent / blue received), summary with denied / unconfirmed / incoming counts and top processes and domains, time ranges from 2 minutes to everything.
   - Rules can be created from any connection (domain, host, IP, any, until quit).
   - **Observation mode:** when the network extension is not available (ad-hoc build, extension not yet approved), Paravan samples open connections with `lsof` and per-process traffic with `nettop`. Observation shows everything but cannot block.
3. **Status Menu, Profiles, Blocklists & DNS:**
   - Menu bar popover with operation mode, live rates, traffic graph, recent activity and recently denied connections.
   - Profiles (rule sets) with **automatic profile switching** by network (Wi-Fi name when Location Services allow it, router otherwise).
   - Subscribed **blocklists** over HTTPS in hosts, domain list, Adblock domain and Paravan rule formats with automatic updates.
   - **DNS encryption** (DNS over HTTPS / TLS; Quad9, Cloudflare, Google, Mullvad, AdGuard or a custom server) through Apple's system DNS settings.

---

## Key Features

- **Operation modes:** Alert, Silent Allow, Silent Deny; filter on/off; editing lock protected by Touch ID or an administrator password.
- **Factory rules** keep macOS working (local network, DHCP, mDNS, ICMP, Apple services for Apple processes); they can be disabled but not deleted.
- **Unapproved rules** (blue dot) from alerts, the monitor or blocklist updates; approve with ⌘K or on selection.
- **Notifications** for silent-mode decisions, alert timeouts, blocklist updates and automatic profile switches.
- **Trilingual Localization:** 100% native Turkish (default), English and Romanian tables with 1:1 key parity, enforced by tests.
- **Console-style Log Window** (⌥⌘L) mirroring events to Apple Unified Logging (`com.babadogantech.paravan`) and `~/Library/Logs/Paravan/Paravan.log`.
- **Finder services:** "Block Internet Access with Paravan" and "Show Connections in Paravan" on application bundles; dropping an app on the rules window creates a deny rule.
- **Privacy:** Paravan sends nothing about you. It only downloads the public GitHub release list (after you allow it) and the blocklists you subscribe to; see `Resources/InternetAccessPolicy.plist`.

---

## Installation

**Requires:** macOS 26 (Tahoe) or later. Universal binary for Apple Silicon (`arm64`) and Intel (`x86_64`).

1. Download the latest `Paravan-<version>.dmg` from the [Releases](https://github.com/berkbb/paravan-mac-universal/releases) page.
2. (Optional) Verify the SHA-256 checksum:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Open `Paravan-<version>.dmg` and drag **Paravan** to your **Applications** folder.
4. **First Launch:** Paravan is ad-hoc signed. On first launch, macOS Gatekeeper may show a notice:
   - Click **Done**.
   - Navigate to **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to the Paravan prompt.

### Filtering versus observation

macOS loads network filter system extensions only when the app and the extension are signed with an Apple Developer provisioning profile that carries the Network Extension capability. The ad-hoc builds published on GitHub therefore run in **observation mode**: the monitor, rules editor, profiles, blocklists and DNS settings all work, but connections are not blocked. To enable filtering, build Paravan yourself with a signing identity and provisioning profiles as described in [DEVELOPMENT.md](DEVELOPMENT.md); Paravan then offers "Install Network Filter…" and macOS asks for your approval once in System Settings › General › Login Items & Extensions.

---

## Development

```bash
# Run the test suites (Swift Testing)
swift test

# Build the universal app bundle (observation mode, ad-hoc signed) and verify it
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
