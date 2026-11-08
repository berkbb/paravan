# OpenAI Agents SDK Guardrails & Tool Safety Standard (`openai_agents_sdk_safety.md`)

> **Upstream Source:** <https://github.com/openai/openai-agents-python> (Successor of the retired Swarm)
> **Version / Date:** 2026 Stable
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Applied input/output guardrails to tool invocations and external process execution (`CommandRunner`, `RuleEngine`, `FilterDataProvider`, `Blocklist.isAcceptableSource`). 2026-11-08: adapted to Paravan.

---

## Core Requirements

1. **Pre-Execution Tripwires:** Every flow passes `RuleEngine` before a `FlowDecision` is returned: factory rules are locked (disable-only), an allow/deny tie of equal specificity resolves to deny, unsigned processes are denied without asking while the setting is on, and a path-only rule for a signed process is flagged. Every rule edit passes the `LocalAuthentication` editing lock first, and `CommandRunner` runs only `/usr/sbin/lsof` and `/usr/bin/nettop` with explicit argument arrays.
2. **Post-Execution Validation:** After a rule document write, re-read it through `RuleStore` before reporting success and keep the `.bak` fallback; after the extension applies a `FilterConfiguration`, confirm that the persisted `/Library/Application Support/Paravan/filter-configuration.json` and the `FilterEvent` stream agree with the app's state; a blocklist is accepted only after `Blocklist.isAcceptableSource` (HTTPS) and `BlocklistParser` succeed.
