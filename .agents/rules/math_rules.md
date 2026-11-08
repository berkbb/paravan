# Math Rules — Paravan

> **Memory Category:** Declarative Domain Rules (L1 Atom invariants)
> **Source:** `RuleEngine`, `IPAddress`, `TrafficHistory`, `TrafficSummary`
> **Version / Last Review:** 1.0 / 2026-11-08
> **Change Summary:** 2026-11-08: initial version for Paravan. The probabilistic 3-6-9 invariants of the global instructions do not apply: Paravan is a deterministic application, not a simulation or forecasting system.

---

## 1. Rule Precedence

`specificity(rule)` = priority (1000) + specific process (100) + destination (host 50, address 45, domain 40, range 30, local/broadcast 20, any 0) + ports (single 8, range 5, any 0) + protocol (3 when not any) + direction (1 when not any). The matching rule with the highest score decides; an equal score resolves to deny. These weights are ordered so that no combination of lower-tier attributes can outrank a higher tier (the sum of all lower tiers is below the next tier's step). Change them only together with `RuleEngineTests`.

## 2. IP Address Mathematics

1. CIDR containment compares the first `prefix` bits byte by byte (`IPAddress.Range.contains`); IPv4-mapped IPv6 addresses (`::ffff:a.b.c.d`) are unwrapped before comparison.
2. Local ranges: 10/8, 172.16/12, 192.168/16, 169.254/16, 127/8, 100.64/10, fc00::/7, fe80::/10, ::1/128 plus user-defined ranges.
3. Multicast: IPv4 224–239 first octet or 255.255.255.255; IPv6 ff00::/8.
4. Zone suffixes (`%en0`) are stripped before parsing.

## 3. Traffic Aggregation

1. `TrafficHistory` is a ring buffer of per-second `TrafficSample`s (default capacity 600). Rates are averaged over the last 3 seconds; graph buckets sum samples into `count` equal windows of `window / count` seconds, oldest first.
2. In observation mode `nettop` byte counters are cumulative per process; deltas are clamped at zero (a restarted process resets its counter) and distributed equally across the process's open connections.
3. `TrafficSummary` counts a connection as *unconfirmed* when it was allowed without a rule (`decidedByRule == false`); observation-mode records are marked as decided so they never inflate this count.
4. Rates are shown in bytes/s (file-size style) or bits/s (SI prefixes, ×8) according to `AppSettings.trafficUnit`.

## 4. Time

1. Rule expiry is `createdAt + duration`; `isExpired(at:)` uses `<=`.
2. Time ranges are relative to `now` and evaluated at query time; nothing caches a cutoff date.
3. All tests pass explicit `now` values or relative offsets; no test depends on the wall clock date.
