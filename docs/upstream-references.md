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

LuLu was added on 2026-12-07 at the owner's request as a source of ideas; nothing of it is in Paravan. It is a
separate project from the commercial firewall analysed in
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

_None._

### Review history

- **2026-12-07** — Tracking started for LuLu at `e6ebfb9` (2026-12-03, version 4.6.0, 659 commits on `master`). This
  commit is the tracking start, not a review: nothing before it was studied for Paravan, and `--check` lists what
  lands after it.

## Developer Workflow

```bash
./Scripts/sync_upstream.sh --check                  # what is new since the last review; no tracked file changes
./Scripts/sync_upstream.sh --pull                   # update the local copy and write docs/upstream-sync-report.md
./Scripts/sync_upstream.sh --mark-reviewed <sha>    # record a finished review
./Scripts/sync_upstream.sh --clean                  # delete the local copy
```
