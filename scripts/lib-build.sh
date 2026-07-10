#!/usr/bin/env bash
# lib-build.sh -- shared clone/checkout/build/stage helpers, sourced by
# prepare-material.sh and prepare-build-only.sh. Deterministic, no secrets.

# fetch_upstream <repo> <commit> <sources_dir> <name>
# Clones (or reuses) the upstream repo and checks out the exact commit SHA.
# Prints the checkout path.
fetch_upstream() {
  local repo="$1" commit="$2" sources_dir="$3" name="$4"
  local src="$sources_dir/$name"
  if [[ ! -d "$src/.git" ]]; then
    git clone --quiet "https://github.com/$repo.git" "$src" >&2
  fi
  git -C "$src" fetch --quiet --tags origin >&2
  git -C "$src" checkout --quiet --force "$commit" >&2
  echo "$src"
}

# build_and_stage <src_dir> <build_cmd> <build_output> <staged_dir>
# Runs the ledger's build command (if any) and copies the artifact directory
# to <staged_dir>. Fails loudly if the artifact has no manifest.json.
build_and_stage() {
  local src="$1" build="$2" build_output="$3" staged="$4"
  if [[ -n "$build" ]]; then
    echo "lib-build: running build: $build" >&2
    # Strict lockfile installs are the ledger author's job ("npm ci", not
    # "npm install"); we run the command verbatim in the checkout.
    (cd "$src" && bash -c "$build") >&2
  fi
  local artifact="$src"
  [[ -n "$build_output" ]] && artifact="$src/$build_output"
  if [[ ! -f "$artifact/manifest.json" ]]; then
    echo "lib-build: ERROR: no manifest.json in artifact dir '$artifact'" >&2
    echo "lib-build: check the 'build_output' field in extensions.yaml" >&2
    return 1
  fi
  rm -rf "$staged"
  mkdir -p "$staged"
  cp -R "$artifact/." "$staged/"
  # Never ship VCS metadata or node_modules into dist/.
  rm -rf "$staged/.git" "$staged/node_modules"
  echo "lib-build: staged artifact at $staged" >&2
}
