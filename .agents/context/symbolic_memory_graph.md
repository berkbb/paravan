# Symbolic Short-Term Memory Topo-Graph — Paravan

> **Memory Category:** TencentDB L2 Scenario Asset
> **Scope:** State graph of the filter, the alert flow and the monitor source; node identifiers for cross-references.

---

## 1. Extension & Monitor State

```mermaid
stateDiagram-v2
    [*] --> Unavailable: ad-hoc build / not bundled / outside Applications
    [*] --> NotInstalled: signed build
    NotInstalled --> Activating: installExtension()
    Activating --> NeedsApproval: requestNeedsUserApproval
    NeedsApproval --> Running: user allows in System Settings
    Activating --> Running: didFinishWithResult + enableFilter
    Running --> InstalledDisabled: setFilterEnabled(false)
    InstalledDisabled --> Running: setFilterEnabled(true)
    Running --> NotInstalled: uninstallExtension()
    Activating --> Failed: didFailWithError
    Failed --> Activating: retry

    state MonitorMode {
        Observation --> Filter: extension Running
        Filter --> Observation: XPC invalidated
    }
```

Node IDs: `ext.unavailable`, `ext.notInstalled`, `ext.activating`, `ext.needsApproval`, `ext.running`, `ext.installedDisabled`, `ext.failed`, `monitor.sampling`, `monitor.filter`, `monitor.off`.

## 2. Flow Decision

```mermaid
stateDiagram-v2
    [*] --> Evaluate: handleNewFlow
    Evaluate --> Allowed: rule allow
    Evaluate --> Denied: rule deny
    Evaluate --> Denied: no rule + unsigned + denyUnsigned
    Evaluate --> Allowed: no rule + Silent Allow
    Evaluate --> Denied: no rule + Silent Deny
    Evaluate --> Pending: no rule + Alert mode (pause)
    Pending --> Allowed: FlowDecision allow
    Pending --> Denied: FlowDecision deny
    Pending --> Allowed: timeout + action allow
    Pending --> Denied: timeout + action deny
    Pending --> Denied: filter stopped
```

Node IDs: `flow.evaluate`, `flow.pending`, `flow.allowed`, `flow.denied`.

## 3. Editing Lock

`lock.unlocked` ⇄ `lock.locked` (Settings › Security); `lock.locked` → `lock.unlockedUntilQuit` (LocalAuthentication) → `lock.locked` on quit.
