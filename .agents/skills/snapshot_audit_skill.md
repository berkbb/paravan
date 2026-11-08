# Snapshot Audit Skill — Rule Document Schema & Backward Compatibility

> **Memory Category:** TencentDB Procedural Memory (Skill Asset)
> **Trigger:** Any change to `Rule`, `Profile`, `Blocklist`, `ProfileSwitching`, `RuleDocument` or `FilterConfiguration` stored properties.

---

## 1. Invariants
- `RuleDocument.currentVersion` only increases. Old documents must decode: every new stored property has a default in `init(from:)`; no key is removed or renamed.
- `.paravanrules` exports and `.paravanbackup` backups written by any earlier release must import without errors.
- Factory rule identifiers (`FactoryRules.id(seed)`) are deterministic; never change the seeds of existing factory rules, otherwise a user's disabled factory rule would reappear enabled.

## 2. Procedure
1. Add the property with a default; update `init(from:)` and the memberwise `init`.
2. Add a fixture in `RuleDocumentTests` that decodes a document written before the change (copy the JSON from a current export before editing).
3. Run `swift test`; `decodesMinimalLegacyRule` and `roundTrip` must stay green.
4. If the extension reads the property, update `ExtensionService` and `FilterConfiguration` together and bump nothing else: both ship in the same bundle.
5. Record the schema change in `CHANGELOG.md` under *Changed* and, when it affects agents, in `.agents/context/domain_wiki.md` §5.
