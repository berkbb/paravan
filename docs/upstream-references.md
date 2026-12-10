# Upstream Reference (Developer-Only)

Paravan is a native Swift + SwiftUI application firewall built only on Apple frameworks. The app bundle contains no
source, asset, icon, translation or brand mark of any other project (`THIRD_PARTY_NOTICES.md` lists the one bundled
data file).

For the owner's periodic comparison, four open-source projects of one author are tracked as read-only study references.
Each local copy lives in a git-ignored folder, is downloaded on demand by `Scripts/sync_upstream.sh` and is never read
by the build. This file and the ledger are the record.

## Tracked Upstream

| Project | Repository URL | Local copy | Default branch | License | Review position |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **LuLu** | https://github.com/objective-see/LuLu.git | `lulu-master/` | `master` | GPL-3.0 | see `upstream-ledger.json` (`lulu`) |
| **DNSMonitor** | https://github.com/objective-see/DNSMonitor.git | `dnsmonitor-master/` | `main` | GPL-3.0 | see `upstream-ledger.json` (`dnsmonitor`) |
| **Netiquette** | https://github.com/objective-see/Netiquette.git | `netiquette-master/` | `master` | GPL-3.0 | see `upstream-ledger.json` (`netiquette`) |
| **KnockKnock** | https://github.com/objective-see/KnockKnock.git | `knockknock-master/` | `main` | GPL-3.0 | see `upstream-ledger.json` (`knockknock`) |

LuLu was added on 2026-12-07 at the owner's request as a source of ideas. Paravan contains none of its code, assets,
icons or translations; the features modelled on its behaviour are listed in the review history below and
acknowledged in `THIRD_PARTY_NOTICES.md` and `README.md` (owner's decision, 2026-12-08). It is a separate project from the commercial firewall analysed in
[`reference-architecture-analysis.md`](reference-architecture-analysis.md), which stays unnamed
(`user_rejected_spec.md` redline 5) and is not tracked here.

DNSMonitor, Netiquette and KnockKnock were added on 2026-12-10 at the owner's request, with the same script and ledger
as LuLu. Paravan contains none of their code, assets, icons or translations either.

- **DNSMonitor** is the reference for the planned own DNS proxy (`NEDNSProxyProvider`; roadmap §4, waits for a signed
  build).
- **Netiquette** is the closest relative of the monitor's observation mode; the JSON export of connections, the TCP
  state and the `pid:` and local-address search scopes are modelled on it.
- **KnockKnock**: its idea of listing what starts by itself and who signed it is the model for the "startup item" row
  in the alert and monitor details (launchd jobs only, with trigger and disabled state), the developer name and the
  system extension row.

## Clean-Room Rule

Nothing of the upstream is copied: no code, assets, icons, translations or brand marks. Every adopted item is written
fresh in Swift from its observable behaviour, with tests and `en` / `tr` / `ro` parity. Items recorded as rejected in
`.agents/context/user_rejected_spec.md` stay rejected. A review runs only when the owner asks for it.

## Review Ledger

The review position, the last upstream commit whose changes were checked for Paravan (one entry per tracked project), is stored in
[`upstream-ledger.json`](upstream-ledger.json). `./Scripts/sync_upstream.sh --check` lists every commit after it for
every project (`--project <key>` for one) and changes no tracked file; `--mark-reviewed <sha>` moves it once a review is finished (the sha is the "Full tip" that
`--check` printed; the script refuses a commit that does not follow the previous one or is not on the upstream
branch). The local copy's own position is separate, so pulling never hides changes that were not reviewed. `--clean`
deletes the local copy; the next `--check` downloads it again as a partial clone (`--filter=blob:none`, complete
commit history, about 45 MB for LuLu with its current files). A missing or unreadable ledger stops the script.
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

### Proposed (waiting for the owner's decision)

Candidates from the three comparisons of 2026-12-10. None of them is approved or planned; the owner decides which, if
any, become work. Each line says whether it can be exercised on an ad-hoc (observation mode) build. The candidates
the owner picked on 2026-12-10 (TCP state, `pid:` and local-address search, startup row refinements, developer name,
system extension line) are implemented and listed in the review history below.

**Netiquette** (all work on ad-hoc builds)

- **`paravan-cli` live connection listing:** a command that prints what is connected now (kernel socket list), with CSV
  or JSON output and an option to leave out Apple programs; must follow the CLI's exit codes and privacy rules.
- **"Hide Apple processes" toggle** in the monitor: one switch that shows only third-party programs.
- **Unscoped pid match:** a bare number in the search also matching the process id (the `pid:` scope is delivered and
  is deliberately the only way to search by pid).

**KnockKnock** (all work on ad-hoc builds)

- **`DYLD_INSERT_LIBRARIES` notice:** a warning when the program's startup job asks for an inserted library.
- **Notarization line:** whether a Developer ID program is notarized (low value; whether the check stays offline is
  unverified).

**DNSMonitor** (all need the signed build, the second system extension and the `dns-proxy` entitlement; design notes in
`.agents/context/roadmap.md` §4)

- **DNS cache as a name source:** the names a program asked for, with record lifetime and per-process attribution.
- **NXDOMAIN answer for a blocked query** instead of closing the flow, so the program fails at once.
- **DNS-level blocking driven by the existing blocklists,** with one switch for both layers.
- **Blocking a reply by answer address:** catches names that resolve to a listed address.
- **Explicit stop and health state of the proxy:** a visible "not answering" state and a way to switch it off from the
  app.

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
- **2026-12-10** — Tracking started for DNSMonitor at `87f748c` (2024-08-20, version 1.3.0, 38 commits on `main`).
  This commit is the tracking start, not a review: nothing before it was studied for Paravan, and `--check` lists what
  lands after it.
- **2026-12-10** — Tracking started for Netiquette at `cea0761` (2024-10-05, version 2.3.0, 59 commits on `master`).
  This commit is the tracking start, not a review: nothing before it was studied for Paravan, and `--check` lists what
  lands after it.
- **2026-12-10** — Tracking started for KnockKnock at `914f2c0` (2026-09-15, version 4.1.0, 143 commits on `main`).
  This commit is the tracking start, not a review: nothing before it was studied for Paravan, and `--check` lists what
  lands after it.
- **2026-12-10** — Full comparison of DNSMonitor at `87f748c` with Paravan. **Already in Paravan:** blocklists (at
  connection level), debug log, the "move to Applications" message. **Already planned:** the own DNS proxy (roadmap §4). **Proposed:** DNS
  cache, NXDOMAIN answer, DNS-level and answer-address blocking, proxy health state (list above). **Not applicable:** the
  command-line switches, log scraping through a private class, the signal-driven dump.
- **2026-12-10** — Full comparison of Netiquette at `cea0761` with Paravan. **Implemented clean-room:** JSON export of
  the visible connections (same 14 fields as the CSV, numbers as numbers, `null` for missing values). **Already in
  Paravan:** process tree, sorting, search, expand and collapse, listening sockets, CSV export, reverse DNS, observation
  without the extension. **Proposed:** TCP state, live connection listing in `paravan-cli`, hide Apple processes, `pid:`
  and local-address search. **Declined:** the private statistics framework it reads from (private API, as on
  2026-12-08). **Not applicable:** update check, support and about windows.
- **2026-12-10** — Full comparison of KnockKnock at `914f2c0` with Paravan. **Implemented clean-room:** the startup
  item row (launchd jobs in the three launch folders; information only). **Already in Paravan:** signature states,
  file hash, start at login, signed update check, trilingual tables. **Proposed:** startup row refinements, developer
  name, system extension line, inserted-library notice, notarization line. **Declined:** reputation lookups and file
  uploads (redlines 6 and 4). **Out of scope:** the other 17 scan categories (they need a subprocess, root or Full Disk
  Access, or do not belong to a connecting program).
- **2026-12-10** — Second pass on the same day, from the "Proposed" list of the two comparisons above (no new upstream
  commit; the review positions are unchanged). **Implemented clean-room (Netiquette):** TCP state of a connection in
  observation mode (inspector row, `state:` search scope, 15th export field `tcp_state`), the local address row and
  the `pid:` (exact) and `local:` search scopes; the three scopes are searched only when written. **Implemented
  clean-room (KnockKnock):** the startup item row names the trigger and says "disabled" (launchd's override files,
  else the plist's `Disabled` key); the developer name (certificate organisation, only for a valid Apple-anchored
  signature whose certificate carries the team); the system extension row (owning app from
  `/Library/SystemExtensions/db.plist`, "unknown" when it cannot be read). On the development Mac (macOS 27.2.1) the
  record file and both override files are world-readable, so no Full Disk Access is needed there; the rows themselves
  were not exercised on a running app. **Still proposed:** live connection listing in `paravan-cli`, hide Apple
  processes, unscoped pid match, inserted-library notice, notarization line, and every DNSMonitor item.

## Developer Workflow

```bash
./Scripts/sync_upstream.sh --check                                # every project: what is new since the last review
./Scripts/sync_upstream.sh --project knockknock --check           # one project (lulu | dnsmonitor | netiquette | knockknock)
./Scripts/sync_upstream.sh --project knockknock --pull            # update its local copy and write its report
./Scripts/sync_upstream.sh --project knockknock --mark-reviewed <sha>   # record a finished review
./Scripts/sync_upstream.sh --project knockknock --clean           # delete its local copy
```
