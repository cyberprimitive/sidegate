#!/usr/bin/env bash
# gemini-api.sh <material_dir> -> <material_dir>/verdict.json
#
# Single-shot review via one Google Gemini generateContent call (API
# metered; a free tier exists). The engine only sees the inlined material
# package; it cannot explore files.
set -euo pipefail

DIR="$(cd "$1" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
source "$HERE/lib-review.sh"

require_env GEMINI_API_KEY "Create one in Google AI Studio and store it as an Actions Secret."
MODEL="${GEMINI_MODEL:-gemini-3.5-flash}"

RAW="$DIR/raw-gemini-api.log"
INLINE="$DIR/inline-prompt.txt"
build_inline_prompt "$DIR" "$INLINE"

jq -n --rawfile prompt "$INLINE" '{
  contents: [{parts: [{text: $prompt}]}],
  generationConfig: {maxOutputTokens: 4096}
}' > "$DIR/request.json"

set +e
curl -sS --fail-with-body --max-time 600 \
  "https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:generateContent" \
  -H "x-goog-api-key: ${GEMINI_API_KEY}" \
  -H "content-type: application/json" \
  -d @"$DIR/request.json" > "$DIR/response.json" 2> "$DIR/raw-gemini-api.err"
STATUS=$?
set -e
rm -f "$DIR/request.json"

if [[ $STATUS -ne 0 ]]; then
  echo "gemini-api adapter: API call failed ($STATUS); extractor will fall back to review" >&2
  # Fold every clue into the raw log so the report's fallback finding can
  # show WHY the call failed (HTTP error body, curl error, or nothing).
  {
    echo "[adapter] curl exit status: $STATUS"
    echo "[adapter] response body:"; cat "$DIR/response.json" 2>/dev/null || echo "(none)"
    echo "[adapter] stderr:"; cat "$DIR/raw-gemini-api.err" 2>/dev/null || echo "(none)"
  } > "$RAW"
else
  jq -r '[.candidates[0].content.parts[]? | .text // ""] | join("\n")' \
    "$DIR/response.json" > "$RAW"
fi

python3 "$HERE/extract-verdict.py" "$RAW" "$DIR/verdict.json" "gemini-api"
