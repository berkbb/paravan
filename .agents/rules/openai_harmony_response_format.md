# OpenAI Harmony Response Format Standard (`openai_harmony_response_format.md`)

> **Upstream Source:** <https://github.com/openai/harmony> (release record: repository tags and PyPI `openai-harmony`)
> **Version / Date:** `openai-harmony` 0.0.8, released 2025-11-05 (tag `v0.0.8`; GitHub Releases lists no entries)
> **Last Reviewed:** 2026-11-03
> **Change Summary:** 2026-11-03: initial adoption at the user's request. Recorded as out of scope: Harmony applies only to the open-weight gpt-oss models, and neither this repository nor `Paravan` uses them. 2026-11-08: adapted to Paravan.

---

## Upstream Summary

- Harmony is the response format for OpenAI's open-weight gpt-oss models. The README says gpt-oss should not be used without it, because the models will not work correctly. Inference providers such as Hugging Face, Ollama and vLLM apply the format for the caller.
- Messages carry the roles system, developer, user and assistant, each wrapped in `<|start|>` and `<|end|>` tokens.
- There are three channels: `analysis` (chain of thought), `commentary` (tool-calling preambles) and `final` (regular responses). Every message must name its channel.
- Tools are declared in the developer message under a namespace, using TypeScript-style definitions. Calls to them go to the `commentary` channel.
- The library renders and parses the format. Its core is written in Rust, it has Python bindings, and it is licensed Apache-2.0.

## Core Requirements

1. **Not Applicable to This Repository:** `Paravan` runs no model inference and renders no prompts. The agents working on this repository are not gpt-oss models. Do not add `openai-harmony` or any other Harmony renderer to `Package.swift` or `Scripts/`.
2. **Local Model Runtimes Are Just Processes:** A local inference server running gpt-oss models may appear in the monitor as a process that opens connections, and the user may write rules for it. `Paravan` never sends prompts to such a process and never parses model output; it only decides its flows.
3. **If a gpt-oss Agent Is Used Later:** Its `commentary` tool calls follow the same consent rules as any other tool call (`model_context_protocol.md`, `openai_model_spec.md`). Formatting is left to the inference provider.
