# Reflexion Memory Log — Paravan

> **Memory Category:** TencentDB Reflexion Asset (Shinn et al., NeurIPS 2023)
> **Scope:** Episodic observations and corrections gathered while building and maintaining Paravan.

---

## Episode 1 — 2026-11-08 — Network endpoints on the macOS 26 SDK
- **Observation:** `NEFilterSocketFlow.remoteEndpoint` / `localEndpoint` (`NWHostEndpoint`) are unavailable to Swift on the macOS 26 SDK.
- **Correction:** Use `remoteFlowEndpoint` / `localFlowEndpoint` (`Network.NWEndpoint`) and pattern-match `.hostPort(host, port)`; `FilterDataProvider.hostPort` formats IPv4/IPv6/name hosts.

## Episode 2 — 2026-11-08 — `NENetworkRule` initializer label
- **Observation:** The catch-all rule initializer is imported as `NENetworkRule(__remoteNetwork:remotePrefix:localNetwork:localPrefix:protocol:direction:)`.
- **Correction:** Call it with the `__remoteNetwork:` label; `NEFilterSettings(rules:defaultAction:)` with `.allow` keeps unfiltered traffic flowing if the provider fails.

## Episode 3 — 2026-11-08 — `Mutex` with non-Sendable payloads
- **Observation:** `Synchronization.Mutex` over a struct holding `NEFilterFlow`, `NSXPCConnection` and provider references triggered region-isolation errors (`inout sending`).
- **Correction:** `ExtensionService` is `@unchecked Sendable` with an `NSLock`-guarded `withState` accessor; the invariant "state is only touched under the lock" is documented in code.

## Episode 4 — 2026-11-08 — Main-actor isolation by default in the app target
- **Observation:** `defaultIsolation(MainActor.self)` makes helper classes used from `NWPathMonitor` callbacks main-actor isolated.
- **Correction:** `NetworkObserver` is declared `nonisolated` and hops to the main actor through its `onChange` wrapper.

## Episode 5 — 2026-11-08 — Entitlements on ad-hoc builds
- **Observation:** Restricted NetworkExtension entitlements on an ad-hoc signed app prevent launch.
- **Correction:** `build_app.sh` signs ad-hoc builds without entitlements (observation mode) and adds them only with `SIGN_IDENTITY` + `TEAM_ID` + provisioning profiles; `ExtensionManager.unavailableReason()` detects the missing team identifier and the UI explains observation mode.

## Episode 6 — 2026-11-08 — Date precision in rule documents
- **Observation:** `Rule` equality after a JSON round trip failed: ISO 8601 encoding drops sub-millisecond fractions and `Double` seconds lose digits in JSON.
- **Correction:** `Rule.init` rounds `createdAt`/`lastUsedAt` to milliseconds (`PreciseDate.rounded`); documents and XPC payloads encode dates as integer Unix milliseconds and decode ISO strings and legacy second values too. `RuleDocumentTests.roundTrip` and `ipcRoundTrip` guard it.

## Episode 7 — 2026-11-08 — `nettop` CSV layout
- **Observation:** `nettop -P -L 0 -x -d -s 2 -J bytes_in,bytes_out` prints the header `,bytes_in,bytes_out,`: the process column has an empty header and the row ends with a trailing comma.
- **Correction:** `SamplingParsers.parseNettop` locates the process column by its empty header (falling back to the second column) instead of assuming the first field.

## Episode 8 — 2026-11-11 — Vertical `fixedSize` inside a split-view column
- **Observation:** `Text(...).fixedSize(horizontal: false, vertical: true)` in the header of `ListeningSocketsView` and `ExportedFlowsView` made the monitor's detail column report a minimum height of ~1760/2800 pt: `NavigationSplitView` measures the column at zero width, the text wraps letter by letter and the whole split view overflowed the window, so the list started above the toolbar.
- **Correction:** Drop the vertical `fixedSize` on multi-line captions that sit in a split-view column (the text still wraps), keep `minHeight: 0` on the monitor's content container, and guard it with `RenderDiagnosticsTests.monitorModesFitTheWindow` (`NSHostingController.sizeThatFits(in: .zero)` must stay small, `MonitorView.fittingSize` must fit the minimum window in every mode and language).

## Episode 9 — 2026-11-28 — Optional signature check and a service window behind Finder
- **Observation:** Porting two fixes from Verificator 1.3.2 into Paravan 1.1.2 (5). `AppModel.openAppDownload` verified the Ed25519 signature only when both the `.sig` asset and the embedded public key were present (`if verified, let signatureURL, let key`), so a build without the key, or a failed key lookup, skipped the signature silently; it also required `SHA256SUMS.txt` and refused a release that published only the `.sig`. The Finder services called `activate(ignoringOtherApps:)`, which macOS 14+ may decline while Finder is frontmost.
- **Correction:** `AppUpdateChecker.downloadAndVerify(release:)` carries Verificator's logic: every published verification file must verify, a missing embedded key is an error (`missingPublicKey`), a release with neither file is refused, and the file reaches Downloads only after verification. `AppModel.downloadAndVerifyAppUpdate` takes the downloader as a parameter so tests need neither the network nor Finder. `FinderServices.requestActivationFromBackground()` re-opens `Bundle.main.bundleURL` through `NSWorkspace.openApplication(at:configuration:)` with `activates = true` (only when the bundle is an `.app`), and `bringWindowToFront(_:attempt:)` orders the requested window front, retrying every 120 ms for about 2 s.
- **Verification:** `swift test` passes (289 tests). `Scripts/package.sh` produced the DMG with a valid Ed25519 signature.
- **Not verified:** the service change was not exercised on a running app. Paravan was not installed on the development Mac and had never been launched there (no settings, no system extension); a first launch starts monitoring, database downloads and the setup wizard, so it was left to the user. Also not verified: a real in-app download of a newer release.
- **Known limit:** the app downloads the file itself and does not set `LSFileQuarantineEnabled`, so the disk image has no quarantine attribute; the signature check is the only gate. As in Verificator, a release that publishes `SHA256SUMS.txt` but no `.sig` is accepted on the checksum alone; requiring the signature unconditionally is a decision for all sibling apps together.


## Episode 10 — 2026-12-01 — Update signature without the version
- **Observation:** The Ed25519 update signature covered only the DMG bytes, so an older, validly signed DMG could be served as a newer release (downgrade replay). The versions already installed (up to 1.1.5) require a valid DMG-only signature in `<name>.dmg.sig`, so that file could not change meaning.
- **Correction:** A second asset `<name>.dmg.relsig` signs `paravan-update-v1\n<version>\n<sha256>\n` (`UpdateSignature.message`, `releaseMessage` in `Scripts/update_signing.swift`). `AppUpdateChecker.parse` looks only for `.relsig`, `downloadAndVerify` validates the version text (`isVersionText`) and verifies the version-bound signature; `package.sh` writes and verifies both files, `release.sh` requires both. `release.sh` also replaces a changelog section over 120,000 bytes with a link to `CHANGELOG.md` at the tag.
- **Verification:** `swift test`; `verify-release` and `verify` were run with a throwaway key on a scratch file (right version accepted, other version and the other signature kind refused); `bash -n` on both scripts.
- **Not verified:** `package.sh` and `release.sh` were not run, so `sign-release` with the keychain key, the upload of four assets and the long-notes branch against GitHub are untested.

## Episode 11 — 2026-12-10 — Refresh-interval tests and a shared temporary folder
- **Observation:** A test of the startup item index depended on the real clock and the refresh interval and failed under parallel load before it was changed. In the full run `CappedDownloadTests.fileDownloadIsCappedAndCleansUp` failed intermittently in the helpers' worktree runs, because it compares the shared temporary folder before and after the download, so any other test that creates or removes a temporary file in the meantime changes the comparison.
- **Correction:** Tests that depend on a refresh interval inject the clock and the interval (`LaunchJobWatch` takes folders, `now` and `interval`), never the real clock. The `CappedDownloadTests` comparison was not changed (unrelated to the day's work); it is a fragile pattern under parallel runs, and a test that wants to prove cleanup should use its own temporary subfolder.
- **Not verified:** the intermittent failure was not reproduced on purpose and its cause is read from the test's design, not from a trace.
