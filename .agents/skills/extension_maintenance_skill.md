# Extension Maintenance Skill — Network Extension, Entitlements & Signing

> **Memory Category:** TencentDB Procedural Memory (Skill Asset)
> **Trigger:** Any change to `Sources/ParavanExtension/`, `Sources/ParavanCore/ExtensionIPC.swift`, `Support/*.entitlements`, `Support/Extension-Info.plist` or `Scripts/build_app.sh`.

---

## 1. Facts to Keep in Mind
- The app and the extension ship in one bundle and must agree on `FilterConfiguration`, `FlowDecision` and `FilterEvent`; there is no version negotiation. Change both sides in the same commit.
- The mach service name is `<TEAM>.com.babadogantech.paravan.extension`; `build_app.sh` substitutes `TEAM_IDENTIFIER` in `Extension-Info.plist` and both entitlements when `TEAM_ID` is set.
- Ad-hoc builds get **no** restricted entitlements (macOS refuses to launch an app with unprovisioned NetworkExtension entitlements). They run in observation mode by design.
- The extension persists its configuration to `/Library/Application Support/Paravan/filter-configuration.json` (root-owned) so filtering works before the app connects.

## 2. Procedure for a Signed Build
```bash
SIGN_IDENTITY="Apple Development: Name (TEAMID)" TEAM_ID=TEAMID \
APP_PROFILE=/path/Paravan.provisionprofile EXT_PROFILE=/path/ParavanExtension.provisionprofile \
./Scripts/build_app.sh && ./Scripts/verify_bundle.sh
```
1. Copy `build/Paravan.app` to `/Applications` (or enable `systemextensionsctl developer on` for development).
2. Launch, choose **Install Network Filter…**, approve in System Settings › General › Login Items & Extensions › Network Extensions.
3. Check `systemextensionsctl list` and the Log window (category *Filter*) for "Filter started".
4. To remove: Settings › General › **Remove Network Extension…** or `systemextensionsctl uninstall <TEAM> com.babadogantech.paravan.extension`.

## 3. Review Checklist
- [ ] `handleNewFlow` never blocks; every path returns a verdict or pauses.
- [ ] Paused flows are always resumed (decision, timeout or `stopFilter`).
- [ ] `NEFilterSettings` default action stays `.allow` so a provider failure never cuts the Mac off.
- [ ] New XPC methods are added to the `@objc` protocols in `ExtensionIPC.swift` and to both `XPCClient` and `ExtensionService`.
- [ ] `swift test` passes; `ipcRoundTrip` covers new payload types.
