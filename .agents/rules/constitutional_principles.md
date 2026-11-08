# Anthropic Claude Constitution Standard (`constitutional_principles.md`)

> **Upstream Source:** <https://www.anthropic.com/constitution>
> **Version / Date:** January 2026 Revision (supersedes the 2023 principle list)
> **Last Reviewed:** 2026-10-31
> **Change Summary:** Adopted the January 2026 reasoning-based constitution for safe, reversible, and transparent system operations in `Paravan`. 2026-11-08: adapted to Paravan.

---

## Core Requirements

1. **Reasoning-Based Alignment:** Evaluate rule, operation mode, filter, system extension, and DNS changes by their reversibility, blast radius (a deny on a system process or on DNS can take the Mac offline), and respect for user autonomy rather than brittle keyword heuristics alone.
2. **Reversibility First:** Never make a change the user cannot undo from the app: factory rules are disabled rather than deleted, deleting rules or profiles and factory reset ask for confirmation, the rule document keeps a `.bak` fallback and can be exported before risky edits, and the alert timeout defaults to allow so a closed app never locks the Mac out.
