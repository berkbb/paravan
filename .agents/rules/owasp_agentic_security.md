# OWASP Top 10 for Agentic Applications Standard (`owasp_agentic_security.md`)

> **Upstream Source:** <https://genai.owasp.org/resource/owasp-top-10-for-agentic-applications-for-2026/> (ASI 2026 Edition, published 2025-12-09)
> **Version / Date:** ASI 2026
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Applied ASI02 (Tool Misuse), ASI03 (Identity & Privilege Abuse), ASI04 (Supply Chain), and ASI05 (Unexpected Code Execution) safeguards to `Paravan` process execution, blocklist downloads, the XPC boundary between app and extension, and release packaging. 2026-11-08: adapted to Paravan.

---

## Core Requirements

1. **ASI02 & ASI05 — Zero Shell Injection:** `CommandRunner` executes only the fixed system tools `/usr/sbin/lsof` and `/usr/bin/nettop` directly with explicit `[String]` argument arrays; there is no `sh -c`, and hostnames, process paths, and blocklist lines are never interpolated into a command.
2. **ASI03 — Least Privilege & Explicit Elevation:** `Paravan` runs as a standard user process; the system extension holds only the NetworkExtension entitlements it needs, the XPC listener accepts only clients that satisfy the code-signing requirement, and rule editing sits behind the `LocalAuthentication` editing lock (Touch ID or admin password). The app never silently escalates privileges: installing the system extension goes through `OSSystemExtensionRequest` and the user's approval in System Settings.
3. **ASI04 — Supply Chain Verification:** The repository vendors no third-party code. Blocklists are fetched over HTTPS only (`Blocklist.isAcceptableSource`) and parsed as data (`BlocklistParser`); the update checker reads only the public GitHub Releases JSON after the user's consent; `Scripts/verify_bundle.sh` checks the universal Mach-O architectures (`lipo -archs`) and the code signature (`codesign --verify --deep --strict`), and `Scripts/package.sh` writes `SHA256SUMS.txt` and signs the DMG with Ed25519 when the key exists. Releases are ad-hoc signed and observation-only by default; a signed build with provisioning profiles enables the filter.
