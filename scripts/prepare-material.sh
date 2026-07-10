#!/usr/bin/env bash
# prepare-material.sh <name> <repo> <build> <build_output> \
#                     <old_commit | ""> <new_commit> <old_dist | -> \
#                     <work_dir> <sources_dir>
#
# Spec section 5, steps 2-3: fetch upstream at the new commit, build the
# artifact, run the deterministic static scans, and assemble the review
# material package the AI adapters consume:
#
#   <work_dir>/staged/            built artifact (candidate dist content)
#   <work_dir>/material/
#     context.json                name/repo/commits/version metadata
#     diff.patch                  git diff approved..new (truncated if huge)
#     perm-diff.json              permission surface diff (hard-rule input)
#     new-endpoints.json          newly referenced external hostnames
#     scan-results/               semgrep / retire.js / audit / osv output
#
# No secrets are needed or used here.
set -euo pipefail

NAME="$1"; REPO="$2"; BUILD="$3"; BUILD_OUTPUT="$4"
OLD_COMMIT="$5"; NEW_COMMIT="$6"; OLD_DIST="$7"
WORK_DIR="$8"; SOURCES_DIR="$9"

# shellcheck source=lib-build.sh
source "$(dirname "$0")/lib-build.sh"

MATERIAL="$WORK_DIR/material"
SCANS="$MATERIAL/scan-results"
STAGED="$WORK_DIR/staged"
mkdir -p "$MATERIAL" "$SCANS"

SRC="$(fetch_upstream "$REPO" "$NEW_COMMIT" "$SOURCES_DIR" "$NAME")"
build_and_stage "$SRC" "$BUILD" "$BUILD_OUTPUT" "$STAGED"

# --- context ---------------------------------------------------------------
jq -n --arg name "$NAME" --arg repo "$REPO" \
      --arg old "$OLD_COMMIT" --arg new "$NEW_COMMIT" \
      '{name: $name, repo: $repo, old_commit: $old, new_commit: $new,
        initial_review: ($old == "")}' > "$MATERIAL/context.json"

# --- source diff (the core review object, spec decision 4) ------------------
DIFF_LIMIT_BYTES=400000
if [[ -n "$OLD_COMMIT" ]]; then
  if git -C "$SRC" cat-file -e "$OLD_COMMIT^{commit}" 2>/dev/null; then
    git -C "$SRC" diff "$OLD_COMMIT".."$NEW_COMMIT" -- . \
      ':(exclude)package-lock.json' ':(exclude)yarn.lock' ':(exclude)pnpm-lock.yaml' \
      > "$MATERIAL/diff.patch" || true
  else
    echo "WARNING: approved commit $OLD_COMMIT not found upstream (history rewritten?). Treat as initial full review." \
      > "$MATERIAL/diff.patch"
  fi
else
  echo "INITIAL FULL REVIEW: no previously approved commit; review the whole tree (see source/)." \
    > "$MATERIAL/diff.patch"
fi
if [[ "$(wc -c < "$MATERIAL/diff.patch")" -gt "$DIFF_LIMIT_BYTES" ]]; then
  head -c "$DIFF_LIMIT_BYTES" "$MATERIAL/diff.patch" > "$MATERIAL/diff.patch.tmp"
  {
    cat "$MATERIAL/diff.patch.tmp"
    echo
    echo "[TRUNCATED at ${DIFF_LIMIT_BYTES} bytes -- agent engines: read the full diff via 'git -C source diff ${OLD_COMMIT}..${NEW_COMMIT}']"
  } > "$MATERIAL/diff.patch"
  rm -f "$MATERIAL/diff.patch.tmp"
fi

# --- permission diff + endpoint extraction ----------------------------------
OLD_MANIFEST="-"
[[ "$OLD_DIST" != "-" && -f "$OLD_DIST/manifest.json" ]] && OLD_MANIFEST="$OLD_DIST/manifest.json"
python3 "$(dirname "$0")/perm-diff.py" "$OLD_MANIFEST" "$STAGED/manifest.json" "$MATERIAL/perm-diff.json"

OLD_ENDPOINT_DIR="-"
[[ "$OLD_DIST" != "-" && -d "$OLD_DIST" ]] && OLD_ENDPOINT_DIR="$OLD_DIST"
python3 "$(dirname "$0")/extract-endpoints.py" "$OLD_ENDPOINT_DIR" "$STAGED" "$MATERIAL/new-endpoints.json"

# --- static scanners (best effort: a scanner crashing must not kill the run,
# --- its absence is visible in the material and the report) ------------------
run_scan() {
  local label="$1"; shift
  echo "prepare-material: running $label" >&2
  if ! "$@" > "$SCANS/$label.json" 2> "$SCANS/$label.err"; then
    echo "prepare-material: $label exited non-zero (findings or error; kept output)" >&2
  fi
}
if command -v semgrep >/dev/null; then
  run_scan semgrep semgrep scan --config p/javascript --config p/security-audit \
    --json --quiet --metrics=off "$SRC"
fi
if command -v retire >/dev/null; then
  run_scan retire retire --path "$STAGED" --outputformat json
fi
if [[ -f "$SRC/package-lock.json" ]]; then
  run_scan npm-audit bash -c "cd '$SRC' && npm audit --json"
fi
if command -v osv-scanner >/dev/null; then
  run_scan osv-scanner osv-scanner scan --format json -r "$SRC"
fi

echo "prepare-material: material package ready at $MATERIAL" >&2
