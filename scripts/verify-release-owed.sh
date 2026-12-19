#!/usr/bin/env bash
# Prove the release-owed reconcile's closure decision without touching GitHub.
#
# The workflow's own step is run against a real first-parent chain and a stub `gh`, in five
# worlds. Each world asserts what was written: which records were closed or recorded, and
# which were left alone. Nothing here talks to the network.
#
#   scripts/verify-release-owed.sh [workflow-file]
#
# The workflow file defaults to .github/workflows/release-owed.yml.
set -euo pipefail

WORKFLOW="${1:-.github/workflows/release-owed.yml}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }

# The step body, unindented, without needing a YAML parser on the machine running this.
python3 - "$WORKFLOW" "$WORK/step.sh" <<'PY'
import sys
src, out = sys.argv[1], sys.argv[2]
lines = open(src).read().splitlines()
start = None
for i, line in enumerate(lines):
    if line.strip() == 'run: |' and i > 0:
        indent = len(line) - len(line.lstrip())
        start = (i, indent)
        break
if start is None:
    sys.exit("no run block found in " + src)
i, indent = start
body = []
for line in lines[i + 1:]:
    if line.strip() and (len(line) - len(line.lstrip())) <= indent:
        break
    body.append(line[indent + 2:] if len(line) >= indent + 2 else line.lstrip())
open(out, 'w').write("\n".join(body) + "\n")
PY

# A stub gh: canned reads from $FX, and writes recorded in $FX/writes.log.
mkdir -p "$WORK/bin"
cat > "$WORK/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
FX="${FX:?}"
jq_or_cat() { if [[ -n "${1:-}" ]]; then jq -r "$1"; else cat; fi; }
case "$1" in
  api)
    shift; path="$1"; shift || true
    jqf=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --jq) jqf="$2"; shift 2;;
        --paginate|--slurp) shift;;
        *) shift;;
      esac
    done
    case "$path" in
      */releases*) jq_or_cat "$jqf" < "$FX/releases.json";;
      */issues\?*) jq_or_cat "$jqf" < "$FX/issues.json";;
      */issues/*) n="${path##*/}"; jq_or_cat "$jqf" < "$FX/issue-$n.json";;
      */commits\?*) echo "[]" | jq_or_cat "$jqf";;
      */commits/*) tag="${path##*/}"; jq -r --arg t "$tag" '.[$t] // ""' < "$FX/tag_shas.json";;
      */actions/workflows/*) sha="${path##*head_sha=}"; jq -c --arg s "$sha" '.[$s] // {workflow_runs: []}' < "$FX/runs_by_sha.json";;
      */actions/runs/*) id="${path##*/}"; jq -c --arg i "$id" '.[$i] // {jobs: []}' < "$FX/jobs_by_run.json";;
      *) echo '{}';;
    esac;;
  issue)
    sub="$2"; shift 2
    case "$sub" in
      view) n="$1"; jq -r '[.comments[]?.body] | join("\n")' < "$FX/issue-$n-comments.json";;
      comment) echo "COMMENT $1" >> "$FX/writes.log";;
      close) echo "CLOSE $1" >> "$FX/writes.log";;
      create) echo "CREATE" >> "$FX/writes.log"; echo "https://example.invalid/issues/999";;
      *) echo "stub gh: unsupported issue $sub" >&2; exit 1;;
    esac;;
  *) echo "stub gh: unsupported $*" >&2; exit 1;;
esac
STUB
chmod +x "$WORK/bin/gh"

# world <name> <ipa:yes|no> <release-at:tip|older> [omit-tip-record]
world() {
  local name="$1" ipa="$2" at="$3" omit="${4:-}" dir="$WORK/$1"
  rm -rf "$dir"; mkdir -p "$dir/repo" "$dir/run"
  (
    cd "$dir/repo"
    git init -q -b main .
    git config user.email fixture@example.invalid
    git config user.name fixture
    commit() { echo "$1" > "$1.txt"; git add "$1.txt"; git commit -q -m "$1"; git rev-parse HEAD; }
    C1=$(commit c1); C2=$(commit c2); C3=$(commit c3); C4=$(commit c4)
    git checkout -q -b side "$C2"; S1=$(commit s1)
    git checkout -q main; git merge -q --no-ff side -m m1
    C5=$(commit c5)
    printf 'C1=%s\nC2=%s\nC3=%s\nC4=%s\nS1=%s\nC5=%s\n' "$C1" "$C2" "$C3" "$C4" "$S1" "$C5" > "$dir/meta.env"
  )
  (
    # shellcheck disable=SC1091
    source "$dir/meta.env"
    local release_at="$C5"; [[ "$at" == older ]] && release_at="$C4"
    python3 - "$dir" "$ipa" "$release_at" "$C3" "$S1" "$C5" "$omit" <<'PY'
import json, sys, pathlib
dir_, ipa, release_at, c3, s1, tip, omit = sys.argv[1:8]
d = pathlib.Path(dir_) / 'run'
assets = [{"name": "account-v1.0.0.ipa", "state": "uploaded", "size": 1234}] if ipa == "yes" else []
json.dump([{"tag_name": "v1.0.0", "draft": False, "published_at": "2026-01-01T00:00:00Z", "assets": assets}],
          open(d / 'releases.json', 'w'))
json.dump({"v1.0.0": release_at}, open(d / 'tag_shas.json', 'w'))
def record(n, head, author="github-actions[bot]", kind="Bot", title=None):
    body = ("This head is merged to main and owes a release of its own.\n\n- Head: `%s`\n"
            "- What is recorded: fixture\n\nThis issue stays open until a release covers the head, "
            "and is closed by this workflow when that happens.\n") % head
    return {"number": n, "state": "open", "title": title or ("Release owed: " + head[:7]),
            "body": body, "user": {"login": author, "type": kind}, "pull_request": None}
issues = [record(10, c3), record(11, c3, author="someone", kind="User"),
          record(12, c3, title="Release owed: deadbee"), record(13, s1)]
if omit != "omit-tip-record":
    issues.append(record(14, tip))
json.dump(issues, open(d / 'issues.json', 'w'))
for issue in issues:
    json.dump(issue, open(d / ('issue-%d.json' % issue['number']), 'w'))
    json.dump({"comments": []}, open(d / ('issue-%d-comments.json' % issue['number']), 'w'))
json.dump({}, open(d / 'runs_by_sha.json', 'w'))
json.dump({}, open(d / 'jobs_by_run.json', 'w'))
PY
  )
}

# run <world> <live|dry|branch>; prints the writes the step made
run_world() {
  local name="$1" mode="$2" dir="$WORK/$1"
  export FX="$dir/run" PATH="$WORK/bin:$PATH"
  export GITHUB_REPOSITORY="owner/account" GITHUB_STEP_SUMMARY="$dir/summary.md"
  export RUNNER_TEMP="$dir/tmp" REQUESTED_HEAD=""
  case "$mode" in
    live)   export GITHUB_REF="refs/heads/main" GITHUB_EVENT_NAME="workflow_run" DRY_RUN="false";;
    dry)    export GITHUB_REF="refs/heads/main" GITHUB_EVENT_NAME="workflow_dispatch" DRY_RUN="true";;
    branch) export GITHUB_REF="refs/heads/some-branch" GITHUB_EVENT_NAME="workflow_dispatch" DRY_RUN="false";;
  esac
  mkdir -p "$RUNNER_TEMP"; : > "$GITHUB_STEP_SUMMARY"; : > "$FX/writes.log"
  ( cd "$dir/repo" && bash "$WORK/step.sh" > "$dir/stdout.log" 2>&1 ) || fail "$name ($mode) exited non-zero: $(tail -3 "$dir/stdout.log")"
  cat "$FX/writes.log"
}

expect() {  # expect <world> <mode> <expected writes, one per line or empty>
  local name="$1" mode="$2" want="$3" got
  got="$(run_world "$name" "$mode")"
  if [[ "$got" != "$want" ]]; then
    printf 'FAIL: %s (%s)\n  wanted: %s\n  got:    %s\n' "$name" "$mode" "${want:-<nothing>}" "${got:-<nothing>}" >&2
    exit 1
  fi
  pass "$name ($mode): ${want:-wrote nothing}"
}

world tip-ipa yes tip
world tip-no-ipa no tip
world unreleased-tip yes older
world unreleased-tip-no-record yes older omit-tip-record

# A release at the tip pays its own record and the earlier record it carries, and nothing else:
# not the title lookalike, not the head carried only by a merged side branch, not the human one.
expect tip-ipa live 'COMMENT 10
CLOSE 10
COMMENT 14
CLOSE 14'
# A dry run reports and writes nothing.
expect tip-ipa dry ''
# A dispatch from a branch stays read-only even with dry_run false.
expect tip-ipa branch ''
# A release with no uploaded IPA closes nothing.
expect tip-no-ipa live ''
# An unreleased tip owes a record. The dry run reports the close and the debt and writes nothing;
# the live run records the debt and pays the earlier record the release carries.
expect unreleased-tip dry ''
expect unreleased-tip live 'COMMENT 10
CLOSE 10'
# With no record for the tip yet, a dry run still writes nothing and a live run records the debt.
expect unreleased-tip-no-record dry ''
expect unreleased-tip-no-record live 'CREATE
COMMENT 10
CLOSE 10'

echo "all worlds passed"
