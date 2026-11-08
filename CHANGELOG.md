# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Monitor filter bar:** denied, would-be-denied (observation mode), unconfirmed, incoming, outgoing, open-now and "from now on" toggles that apply to the connection list, the chart and the map together, with a visible / in-range counter and one-click reset. CSV export follows the filters.
- **City-level map (opt-in):** Settings › Monitor › "Show cities on the map" downloads the free DB-IP City Lite database (CC BY 4.0, about 85 MB) and converts it on the Mac into a memory-mapped binary file (`CityDatabase`, `CityDatabaseBuilder`, streaming gzip reader). Map nodes, connection rows and the connection details then show cities; the required attribution is shown in the map legend and in Settings. Country-level data from the registries stays the default and the fallback.
- **Monitor list options:** the process column has a header with Group by (process / server / country), Sort by (activity / name / total traffic / sent / received), Show local network and Keep window on top, plus a compact time-range menu; the selected group filters the connection list.
- **Live map:** light pulses travel along open connections (outgoing towards the destination, incoming towards you), newly seen places ripple, open connections get a jade ring and the node list refreshes every second.

### Changed
- Process cards show sent/received as coloured text instead of truncated chips.
- The menu bar sparkline now covers the last 60 seconds in 2-second buckets with square-root scaling, so it visibly scrolls on every sample instead of staying flat on light traffic; the label observes the model directly.

## [1.0.0] - 2026-11-08

### Added
- **Rule model and engine (`ParavanCore`):** process identity by code signature, bundle ID or path; allow/deny; direction; protocol; ports and ranges; domain, host, address, CIDR range, local network and broadcast/multicast destinations; lifetimes from 1 minute to 30 days plus until quit, until restart and forever; priority rules; profiles; approval state; notes; usage statistics. Precedence: priority, then specificity, deny wins ties. Tests: `RuleEngineTests`, `PortAndRemoteParsingTests`.
- **Factory rules** for local network, DHCP, mDNS, ICMP and Apple services, with stable identifiers; disable-only.
- **Rule document** (`.paravanrules`, `.paravanbackup`) with schema version, backward-compatible decoding, atomic saves and a `.bak` fallback; import with duplicate detection, export, backup restore and factory reset. Tests: `RuleDocumentTests`.
- **Network extension (`ParavanExtension`):** `NEFilterDataProvider` that evaluates rules per flow, pauses flows in Alert mode and resumes them with the user's decision over XPC, applies the alert timeout, denies unsigned processes, reports traffic through `NEFilterReport`, and persists its configuration so it filters before the app connects.
- **Connection alert** panel: headline, port/protocol details, signature chip, segmented rule scope, lifetime picker, "only this time", ring countdown for auto-confirm, deny-consequences warning for system processes and DNS, keyboard confirmation options.
- **Paravan visual language (`Theme`):** violet/teal traffic colours, mirrored area charts instead of bars, verdict stripes and chips instead of icon columns, a three-position operation-mode dial, stat tiles and a ring countdown. Settings use sidebar tabs.
- **Overview section:** the default screen with filter status hero, mode dial, live traffic, open/denied/shadow/suggestion tiles, top processes with sent/received bars, network and profile card and quick actions.
- **Rules window:** sidebar scopes, profiles, blocklists, process cards with verdict-striped rule rows, inspector with details and notes, rule editor sheet with validation.
- **Network monitor:** process list with allow/deny switches, connection table, traffic chart view, **map view** (arcs from your location to destination countries, country nodes sized by traffic), summary with top processes, domains and countries, time ranges, rule creation from connections.
- **Geolocation (offline):** IP-to-country database compacted from the public RIR delegated statistics (`Scripts/update-geoip.sh`, in-app update in Settings › Monitor, optional monthly refresh); country names from macOS, centroid table in `Countries`. Tests: `GeoIPTests`.
- **Observation mode:** `lsof` sampling plus a long-lived `nettop` delta stream (`NettopStream`) when the extension is unavailable; one-shot `nettop` as fallback. Tests: `SamplingParserTests`, `NettopStreamTests`.
- **Shadow filtering:** observed connections carry the verdict the rules *would* have given (`ConnectionRecord.shadowOutcome`), shown in the monitor, the summary and the status menu. Tests: `InsightsTests`.
- **Suggestions section:** processes seen in the last 24 hours without a rule, with observed domains and one-click allow/deny actions (`Insights.suggestions`).
- **CSV export** of the monitor's visible connections (`Insights.csv`).
- **Status menu** (`MenuBarExtra`) with a live mirrored-sparkline menu bar icon (operation-mode glyph, blocked flash, inactivity warning), operation mode, filter toggle, rates, graph with peak labels, recent activity and recently denied.
- **Profiles and automatic profile switching** by network (Wi-Fi SSID or router), unknown-network policy, notifications.
- **Blocklists** over HTTPS (hosts, domains, Adblock domains, Paravan rules) with scheduled updates and approval handling. Tests: `BlocklistParserTests`.
- **DNS encryption** through `NEDNSSettingsManager` (DoH / DoT, built-in providers or custom server, exceptions, lookup test).
- **Settings** in ten tabs: General, Status Menu, Alert, Monitor, Profiles, Security (editing lock with Touch ID / password), DNS, Notifications, Update, Advanced (unapproved marking, traffic unit, extra local ranges, keyboard shortcuts).
- **Trilingual localization** (tr, en, ro) with 612 keys and parity tests; About window, in-app license viewer, log window, GitHub release update check with first-run consent, login item, Finder services, Launch Services re-registration.
- **Build tooling:** `Scripts/build_app.sh` (bundles the system extension, optional signing identity and provisioning profiles), `package.sh`, `release.sh`, `set-version.sh`, `verify_bundle.sh`, `make_icon.swift`, `update_signing.swift`, `Paketle.command`, `Yayimla.command`.
