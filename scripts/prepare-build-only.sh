#!/usr/bin/env bash
# prepare-build-only.sh <name> <repo> <build> <build_output> <commit> \
#                       <work_dir> <sources_dir>
#
# Used when a human already approved a version (ledger approved_commit is
# ahead of versions.json): rebuild the artifact at exactly that commit and
# stage it -- no review material, no AI.
set -euo pipefail

NAME="$1"; REPO="$2"; BUILD="$3"; BUILD_OUTPUT="$4"
COMMIT="$5"; WORK_DIR="$6"; SOURCES_DIR="$7"

# shellcheck source=lib-build.sh
source "$(dirname "$0")/lib-build.sh"

SRC="$(fetch_upstream "$REPO" "$COMMIT" "$SOURCES_DIR" "$NAME")"
build_and_stage "$SRC" "$BUILD" "$BUILD_OUTPUT" "$WORK_DIR/staged"
