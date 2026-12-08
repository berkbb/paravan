# Development

## Requirements

- macOS 26 (Tahoe) or later, Xcode 27 / Swift 6.2 toolchain (`swift-tools-version: 6.2`).
- No external dependencies: pure SwiftPM, Apple frameworks only.
- For **filtering** (not for observation): an Apple Developer account with an App ID for `com.babadogantech.paravan` and `com.babadogantech.paravan.extension` that enables the **Network Extensions** (content filter) and **System Extension** capabilities, plus one provisioning profile per bundle. Development profiles work on registered Macs; `systemextensionsctl developer on` allows loading from outside `/Applications` during development.

## Folder layout

| Path | Responsibility |
| :--- | :--- |
| `Package.swift` | Targets `ParavanCore` (library), `Paravan` (SwiftUI app), `ParavanExtension` (system extension), `ParavanCLI` (`paravan-cli`), `ParavanCoreTests`, `ParavanAppTests`. |
| `Sources/ParavanCore/` | `Rule`, `RuleEngine`, `RuleDocument` (+ `RuleStore`, `RuleOperations`, `FactoryRules`), `Connection` (records, traffic history, summary), `Profile`, `Blocklist` (+ parser), `DNSEncryption`, `IPAddress`, `CodeSignature`, `SamplingMonitor` (lsof/nettop parsers), `ExtensionIPC` (XPC contract), `CommandRunner`, `AppLog`, `AppUpdate`, `Localization`. |
| `Sources/Paravan/` | `ParavanApp` (scenes, commands, delegate), `AppModel` + `AppModel+Rules/Filter/Monitor/Blocklists/Profiles/DNS/Updates`, `AppModelTypes`, `AppSettings`, `ExtensionManager`, `XPCClient`, `AlertWindowController`, `SystemServices` (login item, authentication, notifications, network observer, Launch Services, Finder services), `LogStore`, `Views/`. |
| `Sources/ParavanExtension/` | `main.swift`, `FilterDataProvider` (`NEFilterDataProvider`), `ExtensionService` (rule evaluation, pending flows, XPC listener, persisted configuration). |
| `Sources/ParavanCLI/` | `main.swift`: wires `CommandLineTool` (Core) to the rule store, the preferences and the editing lock; built into `Paravan.app/Contents/MacOS/paravan-cli`. |
| `Resources/` | `AppIcon.icns`, `InternetAccessPolicy.plist`, `GeoIP/` (`ipv4.csv`, `ipv6.csv` downloaded by `Scripts/update-geoip.sh`, git-ignored; `SOURCE.txt`), `tr.lproj`, `en.lproj`, `ro.lproj` (`Localizable.strings`, `InfoPlist.strings`, `InternetAccessPolicy.strings`, `ServicesMenu.strings`). |
| `Support/` | `Info.plist`, `Extension-Info.plist`, `Paravan.entitlements`, `ParavanExtension.entitlements`. |
| `Scripts/` | `build_app.sh`, `package.sh`, `release.sh`, `set-version.sh`, `verify_bundle.sh`, `update-geoip.sh`, `sync_upstream.sh` (developer-only upstream tracker), `make_icon.swift`, `update_signing.swift`. |
| `Tests/` | Swift Testing suites for Core and App. |
| `docs/` | `reference-architecture-analysis.md` (analysis of the reference application firewall this design follows), `upstream-references.md` and `upstream-ledger.json` (LuLu, the tracked GPL-3.0 study reference, its review position and the features modelled on it), screenshots. |
| `.agents/` | Agent constitution, context, rules and skills (English only). |

## Architecture

### Processes

- **Paravan.app** owns the rule document (`~/Library/Application Support/Paravan/rules.paravanrules`), the UI, alerts, profiles, blocklists and settings. It activates the system extension with `OSSystemExtensionRequest`, enables the content filter with `NEFilterManager`, and talks to the extension over XPC (`ProviderXPC` / `AppXPC`, JSON-encoded `Codable` payloads).
- **com.babadogantech.paravan.extension** (`Contents/Library/SystemExtensions/…systemextension`) runs as root under `nesessiond`. `FilterDataProvider.handleNewFlow` builds a `FlowDescriptor` (process identity from the audit token via `SecCodeCopyGuestWithAttributes`, remote host/address/port, protocol, direction) and asks `ExtensionService.decide`, which applies `RuleEngine`. Alert mode pauses the flow (`.pause()`), queues it, notifies the app and resumes it when `resolveFlow` arrives or the timeout fires. Traffic counts come from `NEFilterReport` (`statisticsReportFrequency = .medium`). The last `FilterConfiguration` is persisted to `/Library/Application Support/Paravan/filter-configuration.json` so filtering works before login.
- The XPC listener accepts only clients that satisfy a code-signing requirement for the app's bundle identifier and the extension's team.

### Observation mode

When `ExtensionManager.unavailableReason()` returns a reason (ad-hoc build without a team identifier, extension not bundled, app outside `/Applications`) or the extension is not running, `AppModel.startMonitoring` reads the kernel's socket list (`KernelSocketList`: the `net.inet.tcp.pcblist_n` / `net.inet.udp.pcblist_n` sysctls, with per-socket byte counters and no helper process). The first sample is compared with `lsof`; when the list is unavailable or the two disagree, sampling falls back to `lsof -i -n -P -F pcPnTL` and `nettop -P -L 0 -x -d -s 2 -J bytes_in,bytes_out` every few seconds. `SamplingState` turns sockets into `ConnectionRecord`s and byte deltas into `TrafficSample`s. Observation never blocks.

### Rule precedence

`RuleEngine.evaluate` keeps the matching rule with the highest `specificity`: priority (+1000), specific process (+100), host (+50) > address (+45) > domain (+40) > range (+30) > local/broadcast (+20), single port (+8) > range (+5), protocol (+3), direction (+1). Equal scores: deny beats allow. No match returns `.ask`, which the operation mode resolves. In the process step a specific program ranks above a folder rule or a rule matched through an ancestor (`Rule.includesChildren`), which rank above "Any macOS Process" and "Any Process"; wildcard patterns rank with domains and start–end ranges with address ranges.

### Geolocation data

`GeoIPDatabase` (Core) answers IP → ISO country code from two sorted CSVs produced by `Scripts/update-geoip.sh` (RIR delegated-extended statistics, `allocated`/`assigned` rows only). `build_app.sh` downloads them when missing and copies `Resources/GeoIP/` into the bundle; the app can also refresh them into `~/Library/Application Support/Paravan/GeoIP` (Settings › Monitor), and the newer copy wins. `Countries` supplies flags, localized names (`Locale`) and centroids for the map arcs in `MapMonitorView`.

## Adding strings (localization)

1. Add the case to `LKey` in `Sources/ParavanCore/Localization.swift`.
2. Add the same key to `Resources/en.lproj`, `tr.lproj` and `ro.lproj` `Localizable.strings` with identical format specifiers.
3. Never write user-facing text in views; `HardcodedTextGuardTests` scans `Sources/Paravan` and `LocalizationTests` enforces parity and non-English translations.

## Build, test, package

```bash
swift test                                   # all suites; tests use temporary UserDefaults and rule folders
./Scripts/build_app.sh                       # build/Paravan.app, ad-hoc signed, observation mode
./Scripts/verify_bundle.sh                   # structure, strings, architectures, signature
./Scripts/package.sh [--skip-tests]          # dist/Paravan-<version>.dmg + SHA256SUMS.txt (+ .sig and .relsig when the Ed25519 key is present)
./Scripts/set-version.sh 1.0.1               # bumps both Info.plist files
```

### Signed build with filtering

```bash
SIGN_IDENTITY="Apple Development: Name (TEAMID)" TEAM_ID=TEAMID \
APP_PROFILE=/path/Paravan.provisionprofile EXT_PROFILE=/path/ParavanExtension.provisionprofile \
./Scripts/build_app.sh
```

`build_app.sh` replaces `TEAM_IDENTIFIER` in the entitlements and the extension's `NEMachServiceName`, embeds the profiles, signs the extension first and then the app with hardened runtime. Copy the result to `/Applications`, open it, choose "Install Network Filter…", allow it in System Settings › General › Login Items & Extensions › Network Extensions, and turn the filter on.

### Update signing

Releases can carry an Ed25519 signature: `xcrun swift Scripts/update_signing.swift generate .secrets/paravan-update-signing-key.txt`, then paste the printed public key into `Support/Info.plist` under `ParavanUpdatePublicEDKey`. `package.sh` signs the DMG when the keychain key matches and writes two files: `Paravan-<version>.dmg.sig` (`sign`: the bytes of the DMG only; the versions up to 1.1.5 require it, so its meaning must not change) and `Paravan-<version>.dmg.relsig` (`sign-release <version> <file>`: the message `paravan-update-v1\n<version>\n<sha256>\n`, the same as `UpdateSignature.message`). Later versions require the `.relsig` and refuse a DMG signed for another version; a release with only the `.sig` opens its release page. `package.sh` verifies both (`verify`, `verify-release`) and exits with 1 when either cannot be produced or verified.

## Publishing a release (locally)

`Yayimla.command` runs `Scripts/release.sh --dry-run`, asks for confirmation, then tags `v<version>` and creates the GitHub release with `gh`. Requirements: clean `main` equal to `origin/main`, a `## [<version>]` section in `CHANGELOG.md`, `gh auth login`. The release carries the DMG, `SHA256SUMS.txt`, `.dmg.sig` and `.dmg.relsig`; `release.sh` stops before tagging when one is missing. A changelog section over 120,000 bytes is replaced in the release notes by a link to `CHANGELOG.md` at the tag (GitHub limits a release body to 125,000 characters).

## Agent tooling (.agents/ and Graphify)

Read `.agents/AGENTS.md` first. The knowledge graph is regenerated with `GRAPHIFY_NO_TIPS=1 GRAPHIFY_QUERY_LOG_DISABLE=1 GRAPHIFY_BACKEND=off graphify extract . --code-only`; `graphify-out/` is ignored by git.
