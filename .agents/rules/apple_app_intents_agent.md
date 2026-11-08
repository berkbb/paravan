# Apple App Intents & Native macOS Integration Standard (`apple_app_intents_agent.md`)

> **Upstream Source:** <https://developer.apple.com/documentation/appintents> & <https://security.apple.com/documentation/private-cloud-compute>
> **Version / Date:** macOS 26 (Tahoe) / 2026
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Standardized native macOS system integration (NetworkExtension system extension through `OSSystemExtensionRequest` and `NEFilterManager`, `NEDNSSettingsManager`, `NSServices` Finder integration, `SMAppService`, and local on-device privacy). 2026-11-08: adapted to Paravan.

---

## Core Requirements

1. **100% Local On-Device Execution:** All flow decisions (`FilterDataProvider`), rule evaluation (`RuleEngine`), traffic history, `lsof`/`nettop` sampling, and code-signature identification (`CodeSignature`) execute strictly on-device with zero telemetry or cloud uploads. The only outbound requests are the HTTPS blocklist downloads the user subscribed to and the GitHub Releases update check the user consented to.
2. **Safe Finder Services (`NSServices`):** `FinderServices` (`blockWithParavan`, `showConnectionsWithParavan`) reads only file URLs from the pasteboard, identifies the application through `CodeSignature` before creating a deny rule or filtering the monitor, and never runs the dropped bundle. `ExtensionManager` installs or activates the system extension only on an explicit user action and the user's approval in System Settings.
