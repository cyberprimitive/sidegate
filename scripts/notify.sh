#!/usr/bin/env bash
# notify.sh -- the ONLY component that talks to notification channels.
# Always invoked by deterministic scripts (gate.sh), never by the AI
# (spec section 2, decision 6).
#
# Usage:
#   notify.sh issue <ledger> <name> <version> <verdict> <report_path>
#       Open a GitHub Issue (label: needs-review, assigned to the repo
#       owner) for a version held in manual review. Skipped gracefully
#       outside Actions. On `fail`, also sends a high-priority ntfy push.
#   notify.sh push <ledger> <title> <message>
#       Just the ntfy push (no-op when reviewer.notify.ntfy_topic is empty).
set -euo pipefail

# --- push channel: kept as one self-contained function so swapping ntfy for
# --- a Telegram/Slack/Discord webhook means editing only this function. -----
push() { # <ledger> <title> <message>
  local topic
  topic="$(python3 -c '
import sys, yaml
d = yaml.safe_load(open(sys.argv[1])) or {}
print(((d.get("reviewer") or {}).get("notify") or {}).get("ntfy_topic") or "")
' "$1")"
  if [[ -z "$topic" ]]; then
    echo "notify: ntfy_topic not configured, skipping push" >&2
    return 0
  fi
  curl -sS --max-time 30 \
    -H "Title: $2" \
    -H "Priority: high" \
    -H "Tags: rotating_light" \
    -d "$3" \
    "https://ntfy.sh/$topic" >/dev/null \
    || echo "notify: WARNING: ntfy push failed (non-fatal)" >&2
}

open_issue() { # <ledger> <name> <version> <verdict> <report_path>
  local ledger="$1" name="$2" version="$3" verdict="$4" report="$5"
  if [[ -z "${GITHUB_REPOSITORY:-}" ]] || ! command -v gh >/dev/null; then
    echo "notify: not in GitHub Actions / gh missing, skipping issue creation" >&2
    return 0
  fi
  local branch="${GITHUB_REF_NAME:-main}"
  local report_url="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY}/blob/${branch}/${report}"
  local title="[needs-review] ${name} ${version}: verdict ${verdict}"

  gh label create needs-review \
    --description "Sidegate: version held for manual review" \
    --color D93F0B 2>/dev/null || true

  # One issue per (name, version): do not spam on reruns.
  if gh issue list --state open --label needs-review \
      --search "\"${name} ${version}\" in:title" --json number --jq length \
      | grep -qv '^0$'; then
    echo "notify: open issue for ${name} ${version} already exists, skipping" >&2
    return 0
  fi

  # Non-fatal: if issue creation fails, the run must still commit the report
  # and ledger change; sync.sh's pending_review nag is the backup channel.
  gh issue create \
    --title "$title" \
    --label needs-review \
    --body "$(cat <<BODY
Sidegate held **${name} ${version}** for manual review (verdict: \`${verdict}\`).

The approved version currently in \`dist/\` is untouched; your browser keeps
running it.

- Report: [\`${report}\`](${report_url}) *(link works once this run's commit is pushed)*
- To **approve**: in \`extensions.yaml\`, set this entry's \`approved_commit\`
  to the new commit SHA (in the report), set \`approved_version\` to
  \`${version}\`, set \`status: active\`, then push. The next scheduled run
  builds and lands it without re-review.
- To **reject**: add \`${version}\` to the entry's \`skip\` list, set
  \`status: active\`, push, and close this issue.
BODY
)" >&2 && echo "notify: opened issue for ${name} ${version}" >&2 \
    || echo "notify: WARNING: issue creation failed (non-fatal); check pending_review entries manually" >&2
}

MODE="$1"; shift
case "$MODE" in
  issue)
    LEDGER="$1"; NAME="$2"; VERSION="$3"; VERDICT="$4"; REPORT="$5"
    open_issue "$LEDGER" "$NAME" "$VERSION" "$VERDICT" "$REPORT"
    if [[ "$VERDICT" == "fail" ]]; then
      push "$LEDGER" "Sidegate BLOCKED ${NAME} ${VERSION}" \
        "Verdict: fail (suspected malicious change). Blocked from dist/. See the needs-review issue."
    fi
    ;;
  push)
    push "$1" "$2" "$3"
    ;;
  *)
    echo "notify.sh: unknown mode '$MODE' (expected: issue | push)" >&2
    exit 1
    ;;
esac
