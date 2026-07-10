#!/usr/bin/env bash
# openai-api.sh <material_dir> -> <material_dir>/verdict.json
#
# Single-shot review via one OpenAI Chat Completions call (per-token billing).
# The engine only sees the inlined material package; it cannot explore files.
set -euo pipefail

DIR="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/lib-review.sh"

require_env OPENAI_API_KEY "Store it as an Actions Secret."
MODEL="${OPENAI_MODEL:-gpt-4o}"
# Any OpenAI-compatible API works: point OPENAI_BASE_URL at its /v1 root
# (e.g. a proxy, or another provider's compatible endpoint).
BASE_URL="${OPENAI_BASE_URL:-https://api.openai.com/v1}"

RAW="$DIR/raw-openai-api.log"
INLINE="$DIR/inline-prompt.txt"
build_inline_prompt "$DIR" "$INLINE"

jq -n --rawfile prompt "$INLINE" --arg model "$MODEL" '{
  model: $model,
  messages: [{role: "user", content: $prompt}]
}' > "$DIR/request.json"

set +e
curl -sS --fail-with-body --max-time 600 \
  "$BASE_URL/chat/completions" \
  -H "Authorization: Bearer ${OPENAI_API_KEY}" \
  -H "content-type: application/json" \
  -d @"$DIR/request.json" > "$DIR/response.json" 2> "$DIR/raw-openai-api.err"
STATUS=$?
set -e
rm -f "$DIR/request.json"

if [[ $STATUS -ne 0 ]]; then
  echo "openai-api adapter: API call failed ($STATUS); extractor will fall back to review" >&2
  # Fold every clue into the raw log so the report's fallback finding can
  # show WHY the call failed (HTTP error body, curl error, or nothing).
  {
    echo "[adapter] curl exit status: $STATUS"
    echo "[adapter] response body:"; cat "$DIR/response.json" 2>/dev/null || echo "(none)"
    echo "[adapter] stderr:"; cat "$DIR/raw-openai-api.err" 2>/dev/null || echo "(none)"
  } > "$RAW"
else
  jq -r '.choices[0].message.content // ""' "$DIR/response.json" > "$RAW"
fi

python3 "$HERE/extract-verdict.py" "$RAW" "$DIR/verdict.json" "openai-api"
