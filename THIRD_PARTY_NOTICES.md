# Third-Party Notices

Paravan is free software released under the GNU General Public License v3.0 only (`GPL-3.0-only`, full text in `LICENSE`).

Paravan bundles no third-party code. It is built only on Apple frameworks that ship with macOS:

- **NetworkExtension** (`NEFilterDataProvider`, `NEFilterManager`, `NEDNSSettingsManager`) for the content filter and encrypted DNS configuration.
- **SystemExtensions** for installing the network extension.
- **Security** for code-signature identification of processes.
- **Network**, **CoreWLAN** and **SystemConfiguration** for network change detection.
- **ServiceManagement**, **UserNotifications**, **LocalAuthentication**, **SwiftUI** and **AppKit**.

## Geolocation data (regional internet registries)

The IP-to-country mapping in `Resources/GeoIP/` (`ipv4.csv`, `ipv6.csv`) is compacted by `Scripts/update-geoip.sh` from the public *delegated-extended* statistics files published by APNIC, RIPE NCC, ARIN, LACNIC and AFRINIC. These files are published for public use by the registries; Paravan redistributes only the derived country-level ranges and records the download date and source URLs in `Resources/GeoIP/SOURCE.txt`. Country names come from macOS (`Locale`), country centroids are Paravan's own table.

In observation mode Paravan runs the macOS command-line tools `/usr/sbin/lsof` and `/usr/bin/nettop`, which are part of the operating system and are not redistributed.

Suggested blocklists in the "Add Blocklist" sheet are downloaded on demand from their publishers' own servers only after the user adds them; their content is governed by the publishers' licenses (StevenBlack/hosts: MIT; Peter Lowe's list: McRae General Public License; OISD: CC BY-NC-SA 4.0; URLhaus: CC0).
