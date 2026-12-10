# Third-Party Notices

Paravan is free software released under the GNU General Public License v3.0 only (`GPL-3.0-only`, full text in `LICENSE`).

Paravan bundles no third-party code (one third-party data file is listed below). It is built only on Apple frameworks that ship with macOS:

- **NetworkExtension** (`NEFilterDataProvider`, `NEFilterManager`, `NEDNSSettingsManager`) for the content filter and encrypted DNS configuration.
- **SystemExtensions** for installing the network extension.
- **Security** for code-signature identification of processes.
- **Network**, **CoreWLAN** and **SystemConfiguration** for network change detection.
- **ServiceManagement**, **UserNotifications**, **LocalAuthentication**, **SwiftUI** and **AppKit**.

## Acknowledgement: LuLu (GNU General Public License v3.0)

Several rule features were designed after studying the behaviour of [LuLu](https://github.com/objective-see/LuLu), the free, open-source macOS firewall by Patrick Wardle (Objective-See), which is licensed under the GNU General Public License v3.0: wildcard destinations, start–end address ranges, process arguments in the connection details, rules that also cover the programs a program starts, folder rules, and the separate treatment of general-purpose macOS tools such as `curl` and `ssh`. Paravan contains no LuLu source code, assets, icons or translations; these features were written from scratch in Swift from the observable behaviour. Paravan itself is released under `GPL-3.0-only`.

## Acknowledgement: Netiquette (GNU General Public License v3.0)

The JSON export of the monitor's connections, the TCP state shown for a connection and the `pid:` and local-address search scopes were designed after studying the behaviour of [Netiquette](https://github.com/objective-see/Netiquette), the free, open-source macOS network monitor by Patrick Wardle (Objective-See), which is licensed under the GNU General Public License v3.0. Paravan contains no Netiquette source code, assets, icons or translations; they were written from scratch in Swift from the observable behaviour. Paravan itself is released under `GPL-3.0-only`.

## Acknowledgement: KnockKnock (GNU General Public License v3.0)

The "Startup item" row in the connection details (with its trigger and disabled state), the developer name and the "System extension" row were designed after the ideas of [KnockKnock](https://github.com/objective-see/KnockKnock), the free, open-source macOS tool by Patrick Wardle (Objective-See) that lists what starts by itself and who signed it, which is licensed under the GNU General Public License v3.0. Paravan contains no KnockKnock source code, assets, icons or translations; the rows were written from scratch in Swift. Paravan itself is released under `GPL-3.0-only`.

Paravan also tracks [DNSMonitor](https://github.com/objective-see/DNSMonitor) (GNU General Public License v3.0) as a read-only study reference for a planned feature; nothing modelled on it has shipped and nothing of it is included.

## Service categories (Sniffnet, MIT License)

`Resources/ServiceCategories.tsv` maps service names to categories (web, email, chat, media, files …). It is taken from `resources/services/categories.txt` of [Sniffnet](https://github.com/GyulyVGC/sniffnet) (dual-licensed MIT / Apache-2.0; used here under the MIT License), with the entries of the category "other" omitted. No Sniffnet code is used.

```
MIT License

Copyright (c) 2022 - Bellini Giuliano

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Organization data (DB-IP ASN Lite, optional)

When the user turns on *Settings › Monitor › Show organizations (ASN)*, Paravan downloads the free **IP to ASN Lite** database published by [DB-IP](https://db-ip.com) and converts it on the Mac; it is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) and attributed in the settings. Service names come from the system file `/etc/services` (IANA registry), which is not redistributed.

## Geolocation data (regional internet registries)

The IP-to-country mapping in `Resources/GeoIP/` (`ipv4.csv`, `ipv6.csv`) is compacted by `Scripts/update-geoip.sh` from the public *delegated-extended* statistics files published by APNIC, RIPE NCC, ARIN, LACNIC and AFRINIC. These files are published for public use by the registries; Paravan redistributes only the derived country-level ranges and records the download date and source URLs in `Resources/GeoIP/SOURCE.txt`. Country names come from macOS (`Locale`), country centroids are Paravan's own table.

## City-level geolocation data (DB-IP, optional)

When the user turns on *Settings › Monitor › Show cities on the map*, Paravan downloads the free **IP to City Lite** database published by [DB-IP](https://db-ip.com) (`https://download.db-ip.com/free/dbip-city-lite-YYYY-MM.csv.gz`) and converts it on the user's Mac into Paravan's own binary file (`~/Library/Application Support/Paravan/GeoCity/city.bin`). The database is licensed under the [Creative Commons Attribution 4.0 International License](https://creativecommons.org/licenses/by/4.0/); Paravan shows the required attribution ("IP Geolocation by DB-IP", linked to db-ip.com) in the map legend and in the Settings pane whenever city data is in use. Nothing from this database is bundled with Paravan or redistributed; it is downloaded only after the user opts in and can be removed from the same pane.

In observation mode Paravan runs the macOS command-line tools `/usr/sbin/lsof` and `/usr/bin/nettop`, which are part of the operating system and are not redistributed.

Suggested blocklists in the "Add Blocklist" sheet are downloaded on demand from their publishers' own servers only after the user adds them; their content is governed by the publishers' licenses (Peter Lowe's list: McRae General Public License; OISD: CC BY-NC-SA 4.0; HaGeZi Light and Threat Intelligence: GPL-3.0; StevenBlack/hosts: MIT; AdGuard DNS filter: GPL-3.0; Phishing Army: CC BY-NC 4.0; FireHOL Level 1: compiled from sources with their own terms).
