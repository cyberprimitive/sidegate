#!/usr/bin/env bash
# local/sync.sh -- the entire local side of Sidegate (spec section 8).
# Pulls the curation repo (fast-forward only, never merges) and posts macOS
# notifications about updates and pending manual reviews. Runs via launchd
# at login and every 24h; it performs NO review logic.
set -u

REPO_DIR="${SIDEGATE_DIR:-$HOME/sidegate}"

# Fail fast instead of hanging: under launchd there is no TTY, so any
# credential prompt (git or ssh) would block forever. Force non-interactive
# mode -- if auth is unavailable, git errors out and we notify instead.
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND="ssh -oBatchMode=yes"

notify() { # <title> <message>
  /usr/bin/osascript -e "display notification \"$2\" with title \"$1\"" 2>/dev/null || true
  echo "$(date '+%F %T') $1: $2"
}

cd "$REPO_DIR" || { notify "Sidegate sync failed" "Repo not found at $REPO_DIR"; exit 1; }

BEFORE="$(cat versions.json 2>/dev/null || echo '{}')"

# Fast-forward only: local commits or edits mean something is wrong (the
# local machine must never write; spec decision 8). Refuse and tell the human.
if ! git pull --ff-only --quiet; then
  notify "Sidegate sync failed" "git pull --ff-only refused: local changes or diverged history in $REPO_DIR. Resolve manually."
  exit 1
fi

AFTER="$(cat versions.json 2>/dev/null || echo '{}')"

# Which extensions changed version?
CHANGED="$(python3 - "$BEFORE" "$AFTER" <<'PYEOF'
import json, sys
old, new = json.loads(sys.argv[1]), json.loads(sys.argv[2])
for name, info in new.items():
    if (old.get(name) or {}).get("version") != info.get("version"):
        print(f"{name} -> {info.get('version')}")
PYEOF
)"
if [[ -n "$CHANGED" ]]; then
  notify "Sidegate: extensions updated" "$(echo "$CHANGED" | tr '\n' '; ')Restart Chrome (or reload in chrome://extensions) to apply."
fi

# Keep nagging while anything waits on manual review (persistent reminder
# every login until the human acts on the GitHub Issue).
PENDING="$(grep -c 'status:[[:space:]]*pending_review' extensions.yaml 2>/dev/null || true)"
if [[ "${PENDING:-0}" -gt 0 ]]; then
  notify "Sidegate: review needed" "$PENDING extension update(s) waiting for your manual review. See the needs-review Issues on GitHub."
fi

echo "$(date '+%F %T') sync complete"
