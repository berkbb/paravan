# Upstream Reference (Developer-Only)

Paravan is a native Swift + SwiftUI application firewall built only on Apple frameworks. The app bundle contains no
source, asset, icon, translation or brand mark of any other project (`THIRD_PARTY_NOTICES.md` lists the one bundled
data file).

For the owner's periodic comparison, one open-source project is tracked as a read-only study reference. Its local copy
lives in a git-ignored folder, is downloaded on demand by `Scripts/sync_upstream.sh` and is never read by the build.
This file and the ledger are the record.

## Tracked Upstream

| Project | Repository URL | Local copy | Default branch | License | Review position |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **LuLu** | https://github.com/objective-see/LuLu.git | `lulu-master/` | `master` | GPL-3.0 | see `upstream-ledger.json` (`lulu`) |

LuLu was added on 2026-12-07 at the owner's request as a source of ideas. Paravan contains none of its code, assets,
icons or translations; the features modelled on its behaviour are listed in the review history below and
acknowledged in `THIRD_PARTY_NOTICES.md` and `README.md` (owner's decision, 2026-12-08). It is a separate project from the commercial firewall analysed in
[`reference-architecture-analysis.md`](reference-architecture-analysis.md), which stays unnamed
(`user_rejected_spec.md` redline 5) and is not tracked here.

## Clean-Room Rule

Nothing of the upstream is copied: no code, assets, icons, translations or brand marks. Every adopted item is written
fresh in Swift from its observable behaviour, with tests and `en` / `tr` / `ro` parity. Items recorded as rejected in
`.agents/context/user_rejected_spec.md` stay rejected. A review runs only when the owner asks for it.

## Review Ledger

The review position, the last upstream commit whose changes were checked for Paravan, is stored in
[`upstream-ledger.json`](upstream-ledger.json). `./Scripts/sync_upstream.sh --check` lists every commit after it and
changes no tracked file; `--mark-reviewed <sha>` moves it once a review is finished (the sha is the "Full tip" that
`--check` printed; the script refuses a commit that does not follow the previous one or is not on the upstream
branch). The local copy's own position is separate, so pulling never hides changes that were not reviewed. `--clean`
deletes the local copy; the next `--check` downloads it again as a partial clone (`--filter=blob:none`, complete
commit history, about 45 MB with the current files). A missing or unreadable ledger stops the script.
Agents follow [`.agents/skills/upstream_sync_skill.md`](../.agents/skills/upstream_sync_skill.md).

### Pending (approved, not yet implemented)

All five wait for a signed build (they act only inside the network extension or are shown only by signed builds; see
`.agents/context/roadmap.md` §4).
They come from the full comparison at `e6ebfb9`, not from a single upstream commit.

- **Block-everything mode** (approved 2026-12-08; redline 1 amended): one switch that denies every connection except
  those the factory rules allow.
- **Review of decisions made while the app was not running:** a reviewable, unapproved rule and a notice at the next
  launch instead of only a log line.
- **Resolver DNS exemption:** a deny rule for an app must not drop the lookup the system resolver makes on its behalf
  (upstream issue #920); verify on a signed build first.
- **Self-defence:** refusing termination by other programs (needs the Endpoint Security entitlement).
- **Move to Applications and reopen:** a button next to the location message, which only signed builds show.

### Review history

- **2026-12-07** — Tracking started for LuLu at `e6ebfb9` (2026-12-03, version 4.6.0, 659 commits on `master`). This
  commit is the tracking start, not a review: nothing before it was studied for Paravan, and `--check` lists what
  lands after it.
- **2026-12-08** — `--check`: no commit after `e6ebfb9`; the review position is unchanged. At the owner's request the
  whole upstream at `e6ebfb9` was compared with Paravan. **Implemented clean-room:** wildcard destinations (glob
  only; regular expressions declined), start–end address ranges, process arguments in the alert and monitor, rules
  that include started programs (ancestors matched by code signature, not by path), the general-purpose tool warning
  with an optional exclusion from blanket allow rules, folder rules (redline 2 amended) and a custom rule duration
  in minutes. **Pending:** the four items above and a "move to Applications and reopen" button (roadmap §4). **Declined:** reputation lookups (redline 6), plain-HTTP list sources (redline 4), automatic allow
  rules for already installed programs (Suggestions cover it with the owner's approval), client attribution through
  private API, Touch Bar, installer and donation screens. **Already in Paravan:** profiles, block and allow lists,
  silent modes, per-user rules, hiding the menu bar icon, alert defaults, identity-mismatch scope, pre-release
  updates, reverse DNS.

## Developer Workflow

```bash
./Scripts/sync_upstream.sh --check                  # what is new since the last review; no tracked file changes
./Scripts/sync_upstream.sh --pull                   # update the local copy and write docs/upstream-sync-report.md
./Scripts/sync_upstream.sh --mark-reviewed <sha>    # record a finished review
./Scripts/sync_upstream.sh --clean                  # delete the local copy
```
