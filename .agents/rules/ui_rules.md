# UI Rules — Paravan

> **Memory Category:** Declarative Domain Rules (L3 Persona)
> **Source:** Project constitution (`AGENTS.md`) and the global trilingual localization mandate
> **Version / Last Review:** 1.0 / 2026-11-08
> **Change Summary:** 2026-11-08: initial version for Paravan.

---

## 1. Trilingual Localization

1. Every user-facing string is an `LKey` case in `Sources/ParavanCore/Localization.swift` and has an entry in `Resources/tr.lproj`, `en.lproj` and `ro.lproj` `Localizable.strings`. New keys land in all three tables in the same change.
2. Format specifiers (`%@`, `%ld`) and their order match across the three tables (`LocalizationTests.formatSpecifiersMatchEnglish`).
3. No English fallback copy in `tr` or `ro`; only product names, acronyms (DNS, PID) and format-only strings may be identical (`translationsAreNotEnglishFallbacks` lists them).
4. Views never contain literal user-facing text (`HardcodedTextGuardTests`). Placeholders that are not words (`https://…`, `example.com`, `203.0.113.5`) are the only allowed literals.
5. `InfoPlist.strings` and `ServicesMenu.strings` exist per language with identical keys; usage descriptions are localized.

## 2. Language Switch & System-Level Text

1. `AppSettings.language` writes `AppleLanguages` so AppKit menus and system panels follow on the next launch.
2. Changing the language shows the `restartWarningTitle` alert with `restartMenuBarNotice`, which is also the footer of the General tab.

## 3. Hardcoding Bans

1. No hardcoded dates, counts or version numbers in views; use `AppSettings.date`, `integer`, `bytes`, `rate` and `AppInfo`.
2. Rule summaries are built from localized fragments (`AppModel.ruleSummary`), never concatenated English.

## 4. Paravan Visual Language (`Theme`)

1. Colours come from `Theme`: `outbound` violet, `inbound` teal, `allow` jade, `deny` rose, `caution` amber, `shadow` orange. Never use raw `.red`/`.green`/`.blue` for verdicts or traffic.
2. Traffic is a mirrored area chart (`TrafficGraphView`), never bars; the menu bar icon is the same shape in miniature.
3. Verdicts are shown as a left `VerdictStripe` plus coloured text, destinations and qualifiers as `Chip`s; on/off filters are `ToggleChip`s in the verdict/traffic colours; operation modes are picked with `ModeDial`; numbers live in `StatTile`s.
4. The Overview section is the default screen; it must stay glanceable (no tables, no popups).
5. Settings is a fixed 940×660 window with Paravan's own sidebar (`SettingsCategory`), not a `TabView`; every pane starts with a `SettingsPaneHeader`.

6. The map is live: open connections get pulses along their arcs and a jade ring, new places ripple; when city data is in use the legend and the Settings pane show the DB-IP attribution (CC BY 4.0) via `CityDatabase.attributionText`, never a hardcoded copy.

## 5. Accessibility & Liquid Glass

1. Icon-only buttons carry `.accessibilityLabel`; row indicators that repeat visible text are `.accessibilityHidden(true)`.
2. Accessibility identifiers follow `paravan.<area>.<item>`.
3. Buttons use `.glass` / `.glassProminent`, cards use `glassEffect`, forms use `.formStyle(.grouped)`, the About window uses `.containerBackground(.thickMaterial, for: .window)`.
4. The connection alert is a non-activating floating `NSPanel` that never steals focus from the user's current app: it is ordered front without becoming key, and the first click makes it key and reaches the button. The only exception is while VoiceOver runs, when the panel becomes key so a screen-reader user can reach it. Decisions are ignored for `AlertInputGate.armingDelay` (0.8 s) after a panel appears. Pickers and the "once" checkbox accept a change without a real pointer or key event only while VoiceOver runs or while a menu opened by real input is still open (`AlertRealInput`, no grace period after it closes); a refused change must be shown reverted (`controlsRefresh`).

## 6. Safety Transparency

1. Every destructive action (delete rules, remove profile, remove blocklist, factory reset, restore backup, remove extension) asks for confirmation with a destructive button role.
2. Observation mode is always labelled as such (sidebar footer, status menu, settings); the UI never implies that connections are blocked when the extension is not running.
3. Denying a system process or a DNS lookup shows the consequences dialog unless the user turned it off for that process.
