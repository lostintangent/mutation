#!/bin/bash
# Prints the id of the run that proves a commit for its release, and fails, naming what's missing, without one. That's
# the newest run of a workflow on main at or below the commit, which must have passed. With a TITLE it's a run that was
# dispatched under that title, and otherwise one that was pushed. The commits after the run may change only Markdown and
# images, which CI's push ignores. While that run is still going, it exits 75.
#   scripts/passed-run.sh WORKFLOW COMMIT [TITLE]
set -euo pipefail
[[ $# -ge 2 ]] || { echo "Usage: scripts/passed-run.sh WORKFLOW COMMIT [TITLE]" >&2; exit 2; }
workflow=$1 commit=$2 title=${3:-} event=push
[[ -z "$title" ]] || event=workflow_dispatch
repo=${GITHUB_REPOSITORY:-lostintangent/mutation}
missing() { echo "::error title=No passing ${title:-$workflow}::$1" >&2; exit "${2:-1}"; }

# The newest run on the commit or one of the 100 before it.
ancestors=$(gh api "repos/$repo/commits?sha=$commit&per_page=100" --jq '[.[].sha]')
run=$(gh run list -R "$repo" -w "$workflow" -b main -L 100 --json databaseId,headSha,status,conclusion,event,displayTitle |
    jq -r --arg event "$event" --arg title "$title" --argjson ancestors "$ancestors" \
        'first(.[] | select(.event == $event and (.displayTitle | startswith($title)) and (.headSha | IN($ancestors[]))))
            | "\(.databaseId) \(.headSha) \(if .status == "completed" then .conclusion else "going" end)"')
[[ -n "$run" ]] || missing "No $event run of $workflow on main is at or below ${commit:0:8}."
read -r id sha result <<< "$run"
changed=$(gh api "repos/$repo/compare/$sha...$commit" --jq 'first(.files[].filename | select(test("[.](md|png)$") | not))')
[[ -z "$changed" ]] ||
    missing "Run $id is on ${sha:0:8}, and the commits after it up to ${commit:0:8} change $changed, which it checks."
[[ "$result" != going ]] || missing "Run $id on ${sha:0:8} is still going." 75
[[ "$result" == success ]] || missing "Run $id on ${sha:0:8} ended $result."
echo "${title:-$workflow} passed on ${sha:0:8} in run $id." >&2
echo "$id"
