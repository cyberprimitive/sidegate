#!/usr/bin/env bash
# gate.sh -- the deterministic decision point (spec section 5, step 5).
# Reads the AI verdict(s) plus the permission hard rule and either lands the
# build into dist/ or holds it (status: pending_review) and notifies. The AI
# never lands anything and never notifies; only this script does.
#
# Usage:
#   gate.sh full-review <ledger> <versions.json> <name> <new_commit> \
#           <new_version> <perm-diff.json> <verdict.json> <staged_dir> \
#           <reports_dir> <second_verdict.json | ->
#   gate.sh build-only  <ledger> <versions.json> <name> <commit> <version> \
#           <staged_dir>
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

# --- helpers -----------------------------------------------------------------

rank() { # pass=0 review=1 fail=2; anything else counts as review
  case "$1" in pass) echo 0 ;; fail) echo 2 ;; *) echo 1 ;; esac
}

read_verdict() { # <verdict.json | -> -> "verdict<TAB>engine" (missing => review)
  if [[ "$1" == "-" || ! -s "$1" ]]; then
    printf 'review\t(missing verdict file)\n'
    return
  fi
  jq -r '[(.verdict // "review"), (.engine // "unknown")] | @tsv' "$1" 2>/dev/null \
    || printf 'review\t(unparseable verdict file)\n'
}

# ensure_manifest_key <staged_dir> <dist_dir>
# Injects a fixed "key" into the staged manifest so the extension ID stays
# stable and decoupled from the load path (spec section 8). The key is reused
# from the previous dist manifest; on first landing a fresh RSA public key is
# generated (the private half is discarded -- unpacked extensions never sign).
ensure_manifest_key() {
  local staged="$1" dist="$2" key=""
  if [[ -f "$dist/manifest.json" ]]; then
    key="$(jq -r '.key // ""' "$dist/manifest.json")"
  fi
  if [[ -z "$key" ]]; then
    key="$(openssl genrsa 2048 2>/dev/null | openssl rsa -pubout -outform DER 2>/dev/null | base64 -w0)"
    echo "gate: generated new manifest key (first landing)" >&2
  fi
  jq --arg key "$key" '.key = $key' "$staged/manifest.json" > "$staged/manifest.json.tmp"
  mv "$staged/manifest.json.tmp" "$staged/manifest.json"
}

# land <name> <commit> <version> <staged_dir> <ledger> <versions.json>
land() {
  local name="$1" commit="$2" version="$3" staged="$4" ledger="$5" versions="$6"
  local dist="dist/$name"
  ensure_manifest_key "$staged" "$dist"
  # Replace contents, never the path: unpacked-extension identity survives
  # via the injected key, and chrome.storage survives via the stable path.
  rm -rf "$dist"
  mkdir -p "$dist"
  cp -R "$staged/." "$dist/"
  jq --arg name "$name" --arg v "$version" --arg c "$commit" \
     '.[$name] = {version: $v, commit: $c}' "$versions" > "$versions.tmp"
  mv "$versions.tmp" "$versions"
  python3 "$HERE/update-ledger.py" "$ledger" "$name" \
    approved_version="$version" approved_commit="$commit" status=active
  echo "gate: landed $name $version into $dist" >&2
}

verdict_block() { # <label> <verdict.json> -> markdown fragment
  echo "### $1"
  echo
  if [[ ! -s "$2" ]]; then
    echo "_verdict file missing -- treated as \`review\`_"
    return
  fi
  jq -r '
    "- engine: `\(.engine // "unknown")`",
    "- verdict: **\(.verdict // "review")**" +
      (if .parse_failed then " _(fallback: engine output was unparseable)_" else "" end),
    "- summary: \(.summary // "-")",
    "",
    (if ((.findings // []) | length) == 0 then "_no findings_" else
      (.findings[] | "- **[\(.severity // "info")] \(.title // "untitled")** — \(.detail // "")" +
        (if .location then " _(\(.location))_" else "" end))
    end)' "$2"
}

# --- build-only mode ---------------------------------------------------------

MODE="$1"; shift
if [[ "$MODE" == "build-only" ]]; then
  LEDGER="$1"; VERSIONS="$2"; NAME="$3"; COMMIT="$4"; VERSION="$5"; STAGED="$6"
  echo "gate: build-only landing for $NAME $VERSION (human-approved)" >&2
  land "$NAME" "$COMMIT" "$VERSION" "$STAGED" "$LEDGER" "$VERSIONS"
  exit 0
fi
[[ "$MODE" == "full-review" ]] || { echo "gate.sh: unknown mode '$MODE'" >&2; exit 1; }

# --- full-review mode ----------------------------------------------------------

LEDGER="$1"; VERSIONS="$2"; NAME="$3"; NEW_COMMIT="$4"; NEW_VERSION="$5"
PERM_DIFF="$6"; VERDICT_FILE="$7"; STAGED="$8"; REPORTS_DIR="$9"
SECOND_VERDICT_FILE="${10:--}"
# Defensive: never let an empty version produce reports/<name>/.md
[[ -z "$NEW_VERSION" ]] && NEW_VERSION="${NEW_COMMIT:0:12}"

# 1) Permission hard rule (spec decision 5): any expansion of permissions /
#    host_permissions / content_scripts.matches forces manual review; the AI
#    verdict cannot override it.
EXPANDED="$(jq -r '.expanded // false' "$PERM_DIFF" 2>/dev/null || echo true)"

# 2) AI verdict(s); with a second opinion the STRICTER verdict wins.
IFS=$'\t' read -r V1 E1 <<<"$(read_verdict "$VERDICT_FILE")"
FINAL_RANK="$(rank "$V1")"
ENGINES="$E1"
if [[ "$SECOND_VERDICT_FILE" != "-" ]]; then
  IFS=$'\t' read -r V2 E2 <<<"$(read_verdict "$SECOND_VERDICT_FILE")"
  [[ "$(rank "$V2")" -gt "$FINAL_RANK" ]] && FINAL_RANK="$(rank "$V2")"
  ENGINES="$E1 + $E2"
fi
AI_VERDICT="$( [[ $FINAL_RANK -eq 0 ]] && echo pass || { [[ $FINAL_RANK -eq 2 ]] && echo fail || echo review; } )"

DECISION="$AI_VERDICT"
if [[ "$EXPANDED" == "true" && "$DECISION" == "pass" ]]; then
  DECISION="review"
fi
echo "gate: $NAME $NEW_VERSION: ai=$AI_VERDICT perm_expanded=$EXPANDED -> decision=$DECISION" >&2

# 3) Report -- written in ALL cases (spec section 5, step 5).
SAFE_VERSION="${NEW_VERSION//\//-}"
REPORT="$REPORTS_DIR/$NAME/$SAFE_VERSION.md"
mkdir -p "$(dirname "$REPORT")"
{
  echo "# Review report: $NAME $NEW_VERSION"
  echo
  echo "- date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "- new commit: \`$NEW_COMMIT\`"
  echo "- engines: $ENGINES"
  echo "- AI verdict: **$AI_VERDICT**"
  echo "- permission surface expanded: **$EXPANDED** (hard rule: expansion forces review)"
  echo "- gate decision: **$DECISION**"
  echo
  echo "## Permission diff"
  echo
  echo '```json'
  jq . "$PERM_DIFF" 2>/dev/null || echo "(perm-diff.json unreadable)"
  echo '```'
  echo
  echo "## New external endpoints"
  echo
  echo '```json'
  jq . "$(dirname "$VERDICT_FILE")/new-endpoints.json" 2>/dev/null || echo "(not available)"
  echo '```'
  echo
  verdict_block "Primary engine verdict" "$VERDICT_FILE"
  if [[ "$SECOND_VERDICT_FILE" != "-" ]]; then
    echo
    verdict_block "Second-opinion verdict" "$SECOND_VERDICT_FILE"
  fi
  echo
  echo "## Static scan artifacts"
  echo
  echo "Raw scanner output lived in the CI workspace (\`work/$NAME/material/scan-results/\`);"
  echo "notable findings are reflected in the engine verdicts above. Re-run the"
  echo "workflow with debug logging to regenerate them."
} > "$REPORT"
echo "gate: report written to $REPORT" >&2

# 4) Act on the decision.
if [[ "$DECISION" == "pass" ]]; then
  land "$NAME" "$NEW_COMMIT" "$NEW_VERSION" "$STAGED" "$LEDGER" "$VERSIONS"
else
  # dist/ and versions.json stay untouched: the browser keeps the approved
  # old version. Mark the ledger and notify (notification is unconditional
  # here -- spec decision 6).
  python3 "$HERE/update-ledger.py" "$LEDGER" "$NAME" status=pending_review
  bash "$HERE/notify.sh" issue "$LEDGER" "$NAME" "$NEW_VERSION" "$DECISION" "$REPORT"
fi
