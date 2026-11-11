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

