#!/usr/bin/env bash
# reject.sh <name>
#
# Reject the pending version of an extension: adds it to the entry's skip
# list, sets status back to active, commits and pushes. Thin wrapper around
# approve.sh (same confirmation prompt, same ledger mechanics).
set -euo pipefail
exec "$(dirname "$0")/approve.sh" "${1:?usage: reject.sh <name>}" reject
