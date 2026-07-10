#!/usr/bin/env bash
# check-upstream.sh <extensions.yaml> <versions.json> <output-actions.json>
#
# Deterministic monitoring step (spec section 5, step 1). For every ledger
# entry it decides one of:
#   - full_review: upstream has a version newer than the approved one
#   - build_only:  the ledger's approved_commit is ahead of what versions.json
#                  says was built (i.e. a human approved a pending_review
#                  version; land it without re-reviewing)
#   - nothing:     up to date, or status is pending_review (waiting on human)
#
# Emits a JSON array of action objects to <output-actions.json>.
# Requires: gh (authenticated via GH_TOKEN), python3 + pyyaml.
set -euo pipefail

LEDGER="$1"
VERSIONS="$2"
OUT="$3"

resolve_commit() { # <repo> <ref> -> commit SHA (dereferences tags)
  gh api "repos/$1/commits/$2" --jq .sha
}

latest_release_tag() { # <repo> -> tag_name of latest release
  gh api "repos/$1/releases/latest" --jq .tag_name
}

latest_tag() { # <repo> -> newest tag by commit date (fallback when no releases)
  gh api "repos/$1/tags?per_page=1" --jq '.[0].name'
}

export -f resolve_commit latest_release_tag latest_tag 2>/dev/null || true

python3 - "$LEDGER" "$VERSIONS" <<'PYEOF' > "${OUT}.entries"
import json, sys, yaml

ledger = yaml.safe_load(open(sys.argv[1])) or {}
versions = json.load(open(sys.argv[2]))
for ext in ledger.get("extensions") or []:
    built = versions.get(ext["name"]) or {}
    print(json.dumps({
        "name": ext["name"],
        "repo": ext["repo"],
        "track": ext.get("track", "releases"),
        "build": ext.get("build", "") or "",
        "build_output": ext.get("build_output", "") or "",
        "approved_version": str(ext.get("approved_version", "") or ""),
        "approved_commit": str(ext.get("approved_commit", "") or ""),
        "status": ext.get("status", "active"),
        "skip": [str(s) for s in (ext.get("skip") or [])],
        "built_commit": str(built.get("commit", "") or ""),
    }))
PYEOF

ACTIONS="$(mktemp)"
echo -n "" > "$ACTIONS"

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  name=$(jq -r .name <<<"$line")
  repo=$(jq -r .repo <<<"$line")
  track=$(jq -r .track <<<"$line")
  build=$(jq -r .build <<<"$line")
  build_output=$(jq -r .build_output <<<"$line")
  approved_version=$(jq -r .approved_version <<<"$line")
  approved_commit=$(jq -r .approved_commit <<<"$line")
  status=$(jq -r .status <<<"$line")
  built_commit=$(jq -r .built_commit <<<"$line")

  # Case b) ledger is ahead of what was built: a human approved a version
  # (or first onboarding pre-set approved_commit). Land it, skip review.
  if [[ -n "$approved_commit" && "$approved_commit" != "$built_commit" ]]; then
    echo "check-upstream: $name -> build_only (approved $approved_commit not yet built)" >&2
    jq -n --argjson e "$line" '{
      action: "build_only", name: $e.name, repo: $e.repo, track: $e.track,
      build: $e.build, build_output: $e.build_output,
      old_commit: $e.built_commit, new_commit: $e.approved_commit,
      new_version: $e.approved_version, approved_version: $e.approved_version
    }' >> "$ACTIONS"
    continue
  fi

  # A version is already sitting in manual review; do not start another one.
  if [[ "$status" == "pending_review" ]]; then
    echo "check-upstream: $name -> waiting on manual review, skipping" >&2
    continue
  fi

  # Case a) look upstream for something newer than approved.
  if [[ "$track" == branch:* ]]; then
    ref="${track#branch:}"
    new_version=""
  else
    ref="$(latest_release_tag "$repo" 2>/dev/null || true)"
    if [[ -z "$ref" || "$ref" == "null" ]]; then
      ref="$(latest_tag "$repo" 2>/dev/null || true)"
    fi
    if [[ -z "$ref" || "$ref" == "null" ]]; then
      echo "check-upstream: $name -> no releases or tags found upstream, skipping" >&2
      continue
    fi
    new_version="$ref"
  fi

  new_commit="$(resolve_commit "$repo" "$ref")"
  [[ -z "$new_version" ]] && new_version="${new_commit:0:12}"

  if [[ "$new_commit" == "$approved_commit" ]]; then
    echo "check-upstream: $name -> up to date ($new_version)" >&2
    continue
  fi
  if jq -e --arg v "$new_version" --arg c "$new_commit" \
      '.skip | index($v) != null or index($c) != null' <<<"$line" >/dev/null; then
    echo "check-upstream: $name -> $new_version is on the skip list" >&2
    continue
  fi

  echo "check-upstream: $name -> full_review ($approved_version -> $new_version)" >&2
  jq -n --argjson e "$line" --arg nc "$new_commit" --arg nv "$new_version" '{
    action: "full_review", name: $e.name, repo: $e.repo, track: $e.track,
    build: $e.build, build_output: $e.build_output,
    old_commit: $e.approved_commit, new_commit: $nc,
    new_version: $nv, approved_version: $e.approved_version
  }' >> "$ACTIONS"
done < "${OUT}.entries"

jq -s '.' "$ACTIONS" > "$OUT"
rm -f "$ACTIONS" "${OUT}.entries"
echo "check-upstream: $(jq length "$OUT") action(s) queued" >&2
