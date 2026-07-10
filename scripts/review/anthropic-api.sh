#!/usr/bin/env bash
# anthropic-api.sh <material_dir> -> <material_dir>/verdict.json
#
# Single-shot review via one Anthropic Messages API call (per-token billing).
# The engine only sees the inlined material package; it cannot explore files.
set -euo pipefail

DIR="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/lib-review.sh"

require_env ANTHROPIC_API_KEY "Store it as an Actions Secret."
MODEL="${ANTHROPIC_MODEL:-claude-sonnet-4-5}"

RAW="$DIR/raw-anthropic-api.log"
INLINE="$DIR/inline-prompt.txt"
build_inline_prompt "$DIR" "$INLINE"

jq -n --rawfile prompt "$INLINE" --arg model "$MODEL" '{
  model: $model,
  max_tokens: 4096,
  messages: [{role: "user", content: $prompt}]
}' > "$DIR/request.json"

set +e
curl -sS --fail-with-body --max-time 600 \
  https://api.anthropic.com/v1/messages \
  -H "x-api-key: ${ANTHROPIC_API_KEY}" \
  -H "anthropic-version: 2023-06-01" \
  -H "content-type: application/json" \
  -d @"$DIR/request.json" > "$DIR/response.json" 2> "$DIR/raw-anthropic-api.err"
STATUS=$?
set -e
rm -f "$DIR/request.json"

if [[ $STATUS -ne 0 ]]; then
  echo "anthropic-api adapter: API call failed ($STATUS); extractor will fall back to review" >&2
  # Fold every clue into the raw log so the report's fallback finding can
  # show WHY the call failed (HTTP error body, curl error, or nothing).
  {
    echo "[adapter] curl exit status: $STATUS"
    echo "[adapter] response body:"; cat "$DIR/response.json" 2>/dev/null || echo "(none)"
    echo "[adapter] stderr:"; cat "$DIR/raw-anthropic-api.err" 2>/dev/null || echo "(none)"
  } > "$RAW"
else
  jq -r '[.content[] | select(.type == "text") | .text] | join("\n")' \
    "$DIR/response.json" > "$RAW"
fi

python3 "$HERE/extract-verdict.py" "$RAW" "$DIR/verdict.json" "anthropic-api"
