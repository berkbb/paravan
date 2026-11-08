# Chain-of-Thought Prompting Standard (`chain_of_thought_prompting.md`)

> **Upstream Source:** <https://arxiv.org/abs/2201.11903> — "Chain-of-Thought Prompting Elicits Reasoning in Large Language Models", Jason Wei, Xuezhi Wang, Dale Schuurmans, Maarten Bosma, Brian Ichter, Fei Xia, Ed Chi, Quoc Le, Denny Zhou (Google Research, Brain Team)
> **Version / Date:** arXiv v6, 2023-01-10 (v1 2022-01-28); the v6 PDF carries the NeurIPS 2022 conference footer
> **Last Reviewed:** 2026-11-03
> **Change Summary:** 2026-11-03: initial adoption at the user's request. Adds written intermediate steps for byte arithmetic and data-safety decisions; the reasoning–action–observation loop stays in `react_agent_methodology.md`. 2026-11-08: adapted to Paravan.

---

## Upstream Summary

- A chain of thought is a series of intermediate reasoning steps. Giving a model a few chain-of-thought demonstrations as exemplars improved arithmetic, commonsense, and symbolic reasoning on three large language models.
- The authors report that this ability emerges in sufficiently large models. PaLM 540B with eight exemplars reached state-of-the-art accuracy on GSM8K, ahead of finetuned GPT-3 with a verifier.
- Limitation stated by the authors: nothing guarantees a correct reasoning path, so a chain can lead to a wrong answer as well as a right one.
- Not stated on the canonical page, so not adopted here: "intermediate verification practices". The paper elicits intermediate steps but defines no way to verify them; the checks below are this repository's own.

## Core Requirements

1. **Write Out Byte Arithmetic:** Traffic totals (`TrafficSummary`), `nettop` byte deltas between samples, transfer rates, and unit conversions are worked step by step with each intermediate value written down, using the helpers named in `math_rules.md`.
2. **Decompose Rule Decisions:** Before changing what `RuleEngine` allows or denies, write the chain for a sample flow: process identity (signing identifier and team, bundle identifier, path via `ProcessIdentity.matches`) → remote endpoint, hostname, port, protocol → matching rules and their specificity → tie resolution (deny wins) → operation mode fallback (Alert / Silent Allow / Silent Deny) → resulting `FlowDecision`. A step that cannot be filled in stops the change.
3. **A Chain Is Not Proof:** Each step a conclusion depends on is checked against the source, a test, or a read-only command (`react_agent_methodology.md`), and the result is confirmed with `swift test`, not by the chain reading well.
4. **Assumptions Are Labelled:** A step that rests on something not yet checked (an `NEFilterSocketFlow` property, an `lsof -F pcPn` or `nettop` output field, a blocklist line format) is marked as an assumption in the plan until it is verified.
