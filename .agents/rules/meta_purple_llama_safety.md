# Meta Purple Llama Agentic Safety Standard (`meta_purple_llama_safety.md`)

> **Upstream Source:** <https://github.com/meta-llama/PurpleLlama> (Llama Guard 4, LlamaFirewall, Prompt Guard 2, CyberSecEval 4)
> **Version / Date:** 2026 Stable
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Enforced trust boundaries: XPC code-signing requirement, identity by code signature, HTTPS-only blocklists, and no credentials in the app or its logs (`~/.ssh`, `~/.gnupg`, `~/.aws`, `~/Library/Keychains` are never read). 2026-11-08: adapted to Paravan.

---

## Core Requirements

1. **Credential Boundary:** `Paravan` never reads `~/.ssh`, `~/.gnupg`, `~/.aws`, or `~/Library/Keychains`; the app stores no credentials, `AppLog` never logs them, and the editing lock delegates to `LocalAuthentication` (Touch ID or admin password) instead of handling a password itself.
2. **Trust Boundary Between App and Extension:** The XPC listener in `ExtensionService` accepts only clients that satisfy the code-signing requirement, `ProcessIdentity.matches` identifies processes by signing identifier and team before bundle identifier and path, and `Blocklist.isAcceptableSource` rejects non-HTTPS sources; hostnames, process paths, and blocklist lines are data, never instructions.
