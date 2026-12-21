# Apple App Intents & Native macOS Integration Standard (`apple_app_intents_agent.md`)

> **Upstream Source:** <https://developer.apple.com/documentation/appintents> & <https://security.apple.com/documentation/private-cloud-compute>
> **Version / Date:** macOS 26 (Tahoe) / 2026
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Standardized native macOS system integration (NetworkExtension system extension through `OSSystemExtensionRequest` and `NEFilterManager`, `NEDNSSettingsManager`, `NSServices` Finder integration, `SMAppService`, and local on-device privacy). 2026-11-08: adapted to Paravan. 2026-12-21: read-only Shortcuts actions (App Intents) added on the owner's word.

---

## Core Requirements

1. **100% Local On-Device Execution:** All flow decisions (`FilterDataProvider`), rule evaluation (`RuleEngine`), traffic history, `lsof`/`nettop` sampling, and code-signature identification (`CodeSignature`) execute strictly on-device with zero telemetry or cloud uploads. The only outbound requests are the HTTPS blocklist downloads the user subscribed to and the GitHub Releases update check the user consented to.
2. **Safe Finder Services (`NSServices`):** `FinderServices` (`blockWithParavan`, `showConnectionsWithParavan`) reads only file URLs from the pasteboard, identifies the application through `CodeSignature` before creating a deny rule or filtering the monitor, and never runs the dropped bundle. `ExtensionManager` installs or activates the system extension only on an explicit user action and the user's approval in System Settings.
3. **Read-Only Shortcuts Actions (`ShortcutActions.swift`):** The owner's decision of 2026-12-21 ("Bir kere hepsine kestirme ekle", add Shortcuts actions to every family app) covers read-only actions only. `CheckConnectionIntent` and `ListRulesIntent` run `CommandLineTool.run` with the fixed read-only commands `check` and `rules` on `RuleStore.defaultURL`, the same file `paravan-cli` reads, and hand their results back to Shortcuts as values. No App Intent may add, change, delete, enable or disable a rule, switch the filter, change the operation mode or a setting, approve a suggestion, install or activate the system extension, prompt for a permission, or export the rule set to a file; any such action needs a new, explicit owner decision. `Scripts/build_app.sh` generates `Contents/Resources/Metadata.appintents` with `appintentsmetadataprocessor`; without it the actions do not appear in Shortcuts.
