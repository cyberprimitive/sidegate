#!/usr/bin/env bash
# lib-review.sh -- helpers shared by the review adapters. Sourced, not run.

# build_inline_prompt <material_dir> <out_file>
# For single-shot API engines that cannot explore the repo: bundle the prompt
# template and the whole material package into one text blob (with per-section
# truncation so we stay within request limits).
build_inline_prompt() {
  local dir="$1" out="$2"
  local here; here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  {
    cat "$here/prompt.md"
    echo
    echo "NOTE: you cannot read files; the full material package is inlined below."
    section() { # <title> <file> <max_bytes>
      echo; echo "===== $1 ====="
      if [[ -f "$2" ]]; then
        head -c "$3" "$2"
        # NOTE: written as if/fi, not [[ ]] && { }: a false condition would
        # become the function's return status and kill callers under set -e.
        if [[ "$(wc -c < "$2")" -gt "$3" ]]; then
          echo; echo "[TRUNCATED at $3 bytes]"
        fi
      else
        echo "(not available)"
      fi
    }
    section "context.json"        "$dir/context.json"        4000
    section "perm-diff.json"      "$dir/perm-diff.json"      20000
    section "new-endpoints.json"  "$dir/new-endpoints.json"  20000
    local f
    for f in "$dir"/scan-results/*.json; do
      [[ -e "$f" ]] || continue
      section "scan-results/$(basename "$f")" "$f" 30000
    done
    section "diff.patch"          "$dir/diff.patch"          250000
  } > "$out"
}

# require_env <var> <hint>
require_env() {
  if [[ -z "${!1:-}" ]]; then
    echo "review adapter: ERROR: \$$1 is not set. $2" >&2
    exit 1
  fi
}
