#!/usr/bin/env bash
# Developer-only upstream tracker for the study references (GitHub); never part of Paravan.app, never read by the
# build. A bare --check looks at every tracked project; every other command acts on one project: the first one by
# default, another with --project <key>.
# Run with --help for the commands. Works with macOS /bin/bash 3.2.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# The tracked projects, in the order the ledger lists them. select_project fills the UP_ values of the chosen one.
PROJECT_KEYS="lulu dnsmonitor netiquette knockknock"
UP_KEY="lulu"
PROJECT_GIVEN=0
UP_DIR=""
UP_URL=""
UP_BRANCH=""
UP_LABEL=""
REPORT_FILE=""
# Tracked record of the last upstream commit whose changes were reviewed for Paravan (see docs/upstream-references.md).
LEDGER_FILE="$ROOT_DIR/docs/upstream-ledger.json"
# A partial clone keeps the complete commit graph (so "not reviewed" lists are exact) while old file contents are
# fetched only when needed.
CLONE_FILTER="blob:none"
TRACKER_NAME="Paravan Upstream Tracker"

MODE="check"
TARGET_REF=""
MARK_COMMIT=""

usage() {
  cat <<'USAGE'
Usage: ./Scripts/sync_upstream.sh [--project <key>] <command>

  --project <key>          The tracked project: lulu (default; local copy lulu-master/), dnsmonitor
                           (dnsmonitor-master/), netiquette (netiquette-master/) or knockknock
                           (knockknock-master/).
  --check                  Fetch and list every upstream commit after the last reviewed commit recorded in
                           docs/upstream-ledger.json, without changing any tracked file. A missing local copy is
                           downloaded first. Without --project it checks every tracked project, one after the
                           other; with --project only that one.
  --pull                   Same list, then update the local copy to the upstream branch and refresh the
                           project's report (docs/upstream-sync-report.md; for
                           the other projects docs/upstream-sync-report-<key>.md).
  --pull <tag|sha>         Same at a tag or commit.
  --mark-reviewed <sha>    Record that the upstream is reviewed up to <sha> (use the "Full tip" printed by
                           --check). The commit must follow the previous one and be on the upstream branch.
  --clean                  Delete the local copy to free disk space; --check downloads it again. Refused when the
                           ledger has no reviewed commit.
  --audit                  Download a missing copy and refresh the project's report (no pull).

A folder downloaded as a ZIP ("Download code") has no git history. The first --check or --pull matches it to the
upstream commit it came from (same files, or the commit time stamped on every file) without changing any file.
USAGE
}

die() {
  echo "ERROR: $*" >&2
  exit 1
}

select_project() {
  case "$UP_KEY" in
    lulu)
      UP_DIR="$ROOT_DIR/lulu-master"
      UP_URL="https://github.com/objective-see/LuLu.git"
      UP_BRANCH="master"
      UP_LABEL="LuLu"
      REPORT_FILE="$ROOT_DIR/docs/upstream-sync-report.md"
      ;;
    dnsmonitor)
      UP_DIR="$ROOT_DIR/dnsmonitor-master"
      UP_URL="https://github.com/objective-see/DNSMonitor.git"
      UP_BRANCH="main"
      UP_LABEL="DNSMonitor"
      REPORT_FILE="$ROOT_DIR/docs/upstream-sync-report-dnsmonitor.md"
      ;;
    netiquette)
      UP_DIR="$ROOT_DIR/netiquette-master"
      UP_URL="https://github.com/objective-see/Netiquette.git"
      UP_BRANCH="master"
      UP_LABEL="Netiquette"
      REPORT_FILE="$ROOT_DIR/docs/upstream-sync-report-netiquette.md"
      ;;
    knockknock)
      UP_DIR="$ROOT_DIR/knockknock-master"
      UP_URL="https://github.com/objective-see/KnockKnock.git"
      UP_BRANCH="main"
      UP_LABEL="KnockKnock"
      REPORT_FILE="$ROOT_DIR/docs/upstream-sync-report-knockknock.md"
      ;;
    *)
      die "unknown project: $UP_KEY (known: $PROJECT_KEYS)."
      ;;
  esac
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check|--clean|--audit)
      MODE="${1#--}"
      ;;
    --project)
      [[ $# -gt 1 && ! "$2" =~ ^- ]] || die "--project needs a key: --project <key> (known: $PROJECT_KEYS)."
      UP_KEY="$2"
      PROJECT_GIVEN=1
      shift
      ;;
    --pull)
      MODE="pull"
      if [[ $# -gt 1 && ! "$2" =~ ^- ]]; then
        TARGET_REF="$2"
        shift
      fi
      ;;
    --mark-reviewed)
      MODE="mark"
      [[ $# -gt 1 && ! "$2" =~ ^- ]] || die "--mark-reviewed needs a commit: --mark-reviewed <sha>."
      MARK_COMMIT="$2"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

# A bare --check looks at every tracked project, each in its own run; a failing one does not hide the others.
if [[ "$MODE" == "check" && "$PROJECT_GIVEN" -eq 0 ]]; then
  status=0
  for key in $PROJECT_KEYS; do
    "$BASH" "${BASH_SOURCE[0]}" --project "$key" --check || status=1
    echo
  done
  exit "$status"
fi
select_project

# --- Ledger -------------------------------------------------------------------------------------------------

json_valid() {
  if command -v plutil >/dev/null 2>&1; then
    plutil -convert xml1 -o /dev/null "$LEDGER_FILE" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$LEDGER_FILE" 2>/dev/null
  else
    grep -q '"lastReviewedCommit"' "$LEDGER_FILE"
  fi
}

# Prints one string field of one project's object in the ledger (the file layout is fixed by ledger_write).
ledger_field() {
  awk -v key="$1" -v field="$2" '
    $0 ~ "^ *\"" key "\" *: *[{]" { inside = 1; next }
    inside && /^ *[}]/ { exit }
    inside && $0 ~ "^ *\"" field "\" *:" {
      line = $0
      sub(/^[^:]*: *"/, "", line)
      sub(/",?[ \t]*$/, "", line)
      print line
      exit
    }
  ' "$LEDGER_FILE"
}

# The same for the project of this run.
ledger_get() {
  ledger_field "$UP_KEY" "$1"
}

# A missing or unreadable ledger would look like "never reviewed" and hide changes, so it stops the script.
require_ledger() {
  [[ -f "$LEDGER_FILE" ]] || die "$LEDGER_FILE is missing; restore it with git checkout -- docs/upstream-ledger.json."
  json_valid || die "$LEDGER_FILE is not valid JSON (merge conflict?); fix it before running this script."
  local field
  for field in lastReviewedCommit lastReviewedDate; do
    [[ -n "$(ledger_get "$field")" ]] || die "$LEDGER_FILE has no $UP_KEY.$field."
  done
}

# Rewrites the whole ledger so its layout and key order never change between updates: the project of this run gets
# the new position, every other project keeps the one it has. The baseline note is dropped on the first reviewed
# commit: from then on the position is exact, not estimated.
ledger_write() {
  local commit="$1" date="$2"
  local tmp="$LEDGER_FILE.tmp"
  local key branch reviewed day separator=""
  {
    printf '{\n'
    for key in $PROJECT_KEYS; do
      if [[ "$key" == "$UP_KEY" ]]; then
        branch="$UP_BRANCH"; reviewed="$commit"; day="$date"
      else
        branch="$(ledger_field "$key" branch)"
        reviewed="$(ledger_field "$key" lastReviewedCommit)"
        day="$(ledger_field "$key" lastReviewedDate)"
      fi
      [[ -n "$reviewed" ]] || continue
      printf '%s  "%s" : {\n    "branch" : "%s",\n    "lastReviewedCommit" : "%s",\n    "lastReviewedDate" : "%s"\n  }' \
        "$separator" "$key" "$branch" "$reviewed" "$day"
      separator=$',\n'
    done
    printf '\n}\n'
  } > "$tmp"
  mv "$tmp" "$LEDGER_FILE"
}

# --- Local copy ---------------------------------------------------------------------------------------------

# Clones a missing copy as a partial clone, or turns a ZIP folder into a local snapshot commit for anchor_snapshot.
prepare_repo() {
  if [[ ! -d "$UP_DIR" ]]; then
    echo "Cloning $UP_LABEL from $UP_URL ($UP_BRANCH, --filter=$CLONE_FILTER)..."
    git clone -q --filter="$CLONE_FILTER" --single-branch --branch "$UP_BRANCH" "$UP_URL" "$UP_DIR"
  elif [[ ! -d "$UP_DIR/.git" ]]; then
    echo "Recording the ZIP folder $UP_DIR as a local snapshot..."
    git -C "$UP_DIR" init -q -b "$UP_BRANCH"
    git -C "$UP_DIR" remote add origin "$UP_URL"
    git -C "$UP_DIR" add -A
    git -C "$UP_DIR" -c user.name="$TRACKER_NAME" -c user.email="dev@babadogantech.local" \
      commit -q -m "Upstream $UP_LABEL baseline snapshot"
  fi
  if [[ "$(git -C "$UP_DIR" remote get-url origin 2>/dev/null || true)" != "$UP_URL" ]]; then
    git -C "$UP_DIR" remote remove origin 2>/dev/null || true
    git -C "$UP_DIR" remote add origin "$UP_URL"
  fi
  anchor_snapshot
}

file_mtime() {
  stat -f %m "$1" 2>/dev/null || stat -c %Y "$1"
}

# A ZIP snapshot has no upstream history: fetch the branch's full commit graph and point the local branch at the
# upstream commit the ZIP came from, without changing any file. First a commit with the same tree, then the commit
# whose time GitHub archives stamp on every file.
anchor_snapshot() {
  [[ "$(git -C "$UP_DIR" log -1 --format=%an HEAD 2>/dev/null || true)" == "$TRACKER_NAME" ]] || return 0

  git -C "$UP_DIR" config remote.origin.promisor true
  git -C "$UP_DIR" config remote.origin.partialclonefilter "$CLONE_FILTER"
  echo "Matching the $UP_LABEL ZIP snapshot to its upstream commit..."
  git -C "$UP_DIR" fetch -q --filter="$CLONE_FILTER" origin "+refs/heads/$UP_BRANCH:refs/remotes/origin/$UP_BRANCH"

  local tree stamp_file stamp match
  tree="$(git -C "$UP_DIR" rev-parse 'HEAD^{tree}')"
  match="$(git -C "$UP_DIR" log --format='%H %T' "origin/$UP_BRANCH" | awk -v t="$tree" '$2 == t { print $1; exit }' || true)"
  if [[ -z "$match" ]]; then
    stamp_file="$(git -C "$UP_DIR" ls-files | head -n 1 || true)"
    stamp="$(file_mtime "$UP_DIR/$stamp_file")"
    match="$(git -C "$UP_DIR" log --format='%H %ct' "origin/$UP_BRANCH" | awk -v s="$stamp" '$2 == s { print $1; exit }' || true)"
  fi
  [[ -n "$match" ]] || die "could not match the $UP_LABEL ZIP folder to an upstream commit; delete $UP_DIR and run --check."

  git -C "$UP_DIR" config core.autocrlf input
  git -C "$UP_DIR" reset -q "$match"
  git -C "$UP_DIR" update-index -q --refresh >/dev/null 2>&1 || true
  echo "$UP_LABEL ZIP snapshot is upstream $(git -C "$UP_DIR" log -1 --format='%h (%cs) %s' "$match")"
}

fetch_branch() {
  git -C "$UP_DIR" fetch -q origin "+refs/heads/$UP_BRANCH:refs/remotes/origin/$UP_BRANCH"
}

# --- Review listing -----------------------------------------------------------------------------------------

# The review starts at the ledger's last reviewed commit.
review_base() {
  local reviewed
  reviewed="$(ledger_get lastReviewedCommit)"
  if git -C "$UP_DIR" cat-file -e "${reviewed}^{commit}" 2>/dev/null; then
    echo "$reviewed"
  else
    die "the last reviewed commit ${reviewed:0:10} is not in $UP_DIR; run --clean and then --check."
  fi
}

# Lists every upstream commit after the review base up to <target>, without changing any file.
show_incoming() {
  local target="$1" target_name="$2"
  local base count merges licences
  base="$(review_base)"

  if ! git -C "$UP_DIR" merge-base --is-ancestor "$base" "$target"; then
    echo "WARNING: the reviewed commit ${base:0:10} is not an ancestor of $target_name; upstream history was" \
      "rewritten or the ref is older. Listing what $target_name has that the reviewed commit does not." >&2
  fi
  count="$(git -C "$UP_DIR" rev-list --count "$base..$target")"
  merges="$(git -C "$UP_DIR" rev-list --count --merges "$base..$target")"
  echo "== $UP_LABEL: $count upstream commit(s) not reviewed yet ($merges merges)" \
    "since $(git -C "$UP_DIR" log -1 --format='%h (%cs)' "$base");" \
    "fetched tip $target_name = $(git -C "$UP_DIR" log -1 --format='%h (%cs)' "$target")"
  echo "   Full tip for --mark-reviewed: $(git -C "$UP_DIR" rev-parse "$target")"
  if [[ "$(git -C "$UP_DIR" rev-parse HEAD)" != "$(git -C "$UP_DIR" rev-parse "$base")" ]]; then
    echo "   Local copy is at $(git -C "$UP_DIR" log -1 --format='%h (%cs)' HEAD)."
  fi
  [[ "$count" -gt 0 ]] || return 0

  licences="$(git -C "$UP_DIR" diff --name-only "$base" "$target" -- ':(glob)**/LICENSE*' | paste -sd ' ' -)"
  if [[ -n "$licences" ]]; then
    echo "!! A licence file changed in this range ($licences): read it before anything else; what may be read" \
      "can have changed."
  fi
  git -C "$UP_DIR" diff --shortstat "$base" "$target"
  echo "-- Changed areas:"
  git -C "$UP_DIR" diff --name-only "$base" "$target" \
    | awk -F/ '{ if (NF > 2 && $1 == "LuLu") print $1 "/" $2; else print $1 }' \
    | sort | uniq -c | sort -rn | head -n 20 || true
  echo "-- All $count commits, oldest first (merges also show the merged title):"
  git -C "$UP_DIR" log --reverse --format='%h%x1f%cs%x1f%s%x1f%b%x1e' "$base..$target" \
    | awk 'BEGIN { RS = "\036"; FS = "\037" }
           NF >= 3 {
             sub(/^\n+/, "", $1)
             title = ""
             if ($3 ~ /^Merge / && $4 != "") {
               n = split($4, lines, "\n")
               for (i = 1; i <= n; i++) if (lines[i] != "") { title = "  [" lines[i] "]"; break }
             }
             print $1 " " $2 " " $3 title
           }'
}

# --- Commands -----------------------------------------------------------------------------------------------

mark_reviewed() {
  local commit="$1"
  local sha date old
  [[ -d "$UP_DIR/.git" ]] || die "$UP_DIR is not downloaded; run --check first and review its list."
  git -C "$UP_DIR" rev-parse --verify -q "refs/remotes/origin/$UP_BRANCH" >/dev/null || die "no fetched origin/$UP_BRANCH in $UP_DIR; run --check."
  sha="$(git -C "$UP_DIR" rev-parse --verify -q "${commit}^{commit}")" || die "unknown commit: $commit"
  git -C "$UP_DIR" merge-base --is-ancestor "$sha" "origin/$UP_BRANCH" || die "$commit is not on upstream $UP_BRANCH."
  old="$(ledger_get lastReviewedCommit)"
  git -C "$UP_DIR" merge-base --is-ancestor "$old" "$sha" || die "$commit does not follow the last reviewed commit ${old:0:10}."
  date="$(git -C "$UP_DIR" log -1 --format=%cs "$sha")"
  ledger_write "$sha" "$date"
  echo "Reviewed up to $(git -C "$UP_DIR" log -1 --format='%h (%cs) %s' "$sha")"
}

pull_repo() {
  local ref="$1"
  local target target_name prev

  # Files a ZIP left out (export-ignore) are restored first; a pull rewrites the folder anyway.
  if [[ -n "$(git -C "$UP_DIR" ls-files --deleted)" ]]; then
    git -C "$UP_DIR" ls-files --deleted -z | xargs -0 git -C "$UP_DIR" checkout -q --
  fi
  [[ -z "$(git -C "$UP_DIR" status --porcelain)" ]] || die "$UP_DIR has local changes (git -C $UP_DIR status); run --clean to start over."

  echo "Fetching $UP_LABEL ($ref)..."
  fetch_branch
  if [[ "$ref" == "$UP_BRANCH" ]]; then
    target="origin/$UP_BRANCH"; target_name="origin/$UP_BRANCH"
  else
    git -C "$UP_DIR" fetch -q origin "$ref" || die "upstream $UP_LABEL has no ref $ref."
    target="$(git -C "$UP_DIR" rev-parse 'FETCH_HEAD^{commit}')"; target_name="$ref"
  fi
  show_incoming "$target" "$target_name"

  prev="$(git -C "$UP_DIR" rev-parse --short HEAD)"
  if [[ "$ref" == "$UP_BRANCH" ]]; then
    git -C "$UP_DIR" merge-base --is-ancestor HEAD "$target" || die "$UP_DIR is not behind origin/$UP_BRANCH; run --clean and --pull."
    git -C "$UP_DIR" checkout -q -B "$UP_BRANCH" "$target"
  else
    git -C "$UP_DIR" checkout -q --detach "$target"
  fi
  echo "$UP_LABEL local copy: $prev -> $(git -C "$UP_DIR" rev-parse --short HEAD)"
}

clean_repo() {
  local size
  [[ -n "$(ledger_get lastReviewedCommit)" ]] \
    || { echo "Keeping $UP_DIR: the ledger has no reviewed commit yet." >&2; return 0; }
  if [[ -d "$UP_DIR" ]]; then
    size="$(du -sh "$UP_DIR" | cut -f1)"
    rm -rf "$UP_DIR"
    echo "Deleted $UP_DIR ($size); --check downloads it again."
  fi
}

# Writes the generic review report: position, incoming commits, changed areas and diff summary.
write_report() {
  local target="origin/$UP_BRANCH"
  {
    echo "# Upstream Review Report"
    echo
    echo "Generated by \`Scripts/sync_upstream.sh\`; the review position is \`docs/upstream-ledger.json\`."
    echo
    echo "- **Upstream:** $UP_URL (\`$UP_BRANCH\`)"
    echo "- **Last reviewed commit:** \`$(ledger_get lastReviewedCommit)\` ($(ledger_get lastReviewedDate))"
    echo "- **Local copy:** \`$(git -C "$UP_DIR" rev-parse --short HEAD)\` ($(git -C "$UP_DIR" log -1 --format=%cs HEAD))"
    echo
    echo '```text'
    show_incoming "$target" "$target" 2>&1
    echo '```'
  } > "$REPORT_FILE"
  echo "Saved report to $REPORT_FILE"
}

require_ledger

case "$MODE" in
  clean)
    clean_repo
    ;;
  mark)
    mark_reviewed "$MARK_COMMIT"
    ;;
  check)
    prepare_repo
    fetch_branch
    show_incoming "origin/$UP_BRANCH" "origin/$UP_BRANCH"
    ;;
  pull)
    prepare_repo
    pull_repo "${TARGET_REF:-$UP_BRANCH}"
    fetch_branch
    write_report
    ;;
  audit)
    prepare_repo
    fetch_branch
    write_report
    ;;
esac
