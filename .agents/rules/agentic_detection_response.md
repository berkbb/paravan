# Uber Agentic AI Detection and Response Standard (`agentic_detection_response.md`)

> **Upstream Source:** <https://github.com/uber/ADR>
> **Version / Date:** Tag `sensor-v1.0.0` (2026-07-31); GitHub Releases lists no entries. License: Apache License 2.0 (vendored `Detection/benchmark/agentdojo/` is MIT).
> **Last Reviewed:** 2026-11-03
> **Change Summary:** 2026-11-03: initial adoption at the user's request. Covers how agents behave in sessions on this repository. Product-side safeguards stay in `owasp_agentic_security.md` and `meta_purple_llama_safety.md`. `Paravan` does not ship or run ADR. 2026-11-08: adapted to Paravan.

---

## Upstream Summary

- ADR "secures enterprise AI agents through observability, security benchmarking, and threat detection". It is deployed at Uber.
- Discovery inventories the AI apps, CLI agents, IDE extensions, model runtimes and MCP servers on an endpoint. The Sensor collects and normalizes telemetry from Claude Code, Cursor, Codex, GitHub Copilot CLI and others.
- Detection has two tiers: high-recall triage, then deeper reasoning on suspicious sessions. ADR-Bench lists 300+ tasks, 134 MCP servers and all 17 agent attack techniques.
- The Explorer red-teaming engine "is not included here". Prevention "is not included in the current open-source release".

## Core Requirements

1. **Legible Sessions:** ADR detects threats from session telemetry, so agents keep their actions visible. That means no encoded or obfuscated commands, no disabling of hooks, shell history or logs, and no side effects hidden inside generated scripts.
2. **No Secrets in Sessions:** Agents never print, echo or paste tokens, SSH keys, API keys or passwords into commands, prompts, commits or logs. This complements the product-side credential firewall in `meta_purple_llama_safety.md`.
3. **The Monitor Is Not an ADR Sensor:** `MonitorView`, `TrafficHistory`, and the `lsof`/`nettop` sampling mode show which processes open connections and how many bytes they move; they look like ADR Discovery or Sensor telemetry, but they are a local network monitor for the user. Never describe or extend them as an agent-security detector, and never send connection records off the Mac.
4. **No Telemetry:** Adding a sensor, telemetry or upload path to `Paravan` breaks the 100% on-device rule in `apple_app_intents_agent.md` and needs an explicit user decision.
