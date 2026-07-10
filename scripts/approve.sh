#!/usr/bin/env bash
# approve.sh <name> [reject]
#
# Human approval helper (the manual-review exit, spec section 7). Run it
# AFTER reading the report in reports/<name>/ -- it automates the ledger
# edit, not the judgment.
#
#   scripts/approve.sh fluentread   # approve the pending version
#   scripts/reject.sh  fluentread   # reject it (adds to the skip list)
#
# Approve: sets approved_commit/approved_version from the latest report,
# sets status back to active, commits and pushes. The next CI run lands the
# build without re-review.
# Reject: appends the version to the entry's skip list, sets status active,
# commits and pushes. That version is never offered again.
set -euo pipefail

NAME="${1:?usage: approve.sh <name> [reject]}"
ACTION="${2:-approve}"
cd "$(dirname "$0")/.."

# Latest report for this extension = the pending version.
REPORT="$(ls -t "reports/$NAME"/*.md 2>/dev/null | head -1 || true)"
[[ -n "$REPORT" ]] || { echo "approve.sh: no report found in reports/$NAME/ (git pull first?)" >&2; exit 1; }

VERSION="$(basename "$REPORT" .md)"
COMMIT="$(grep -oE 'new commit: `[0-9a-f]+`' "$REPORT" | grep -oE '[0-9a-f]{7,40}' | head -1)"
[[ -n "$COMMIT" ]] || { echo "approve.sh: could not extract commit SHA from $REPORT" >&2; exit 1; }

echo "extension: $NAME"
echo "version:   $VERSION"
echo "commit:    $COMMIT"
echo "report:    $REPORT"
read -r -p "Have you read the report? Proceed with ${ACTION}? [y/N] " CONFIRM
[[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "aborted"; exit 1; }

if [[ "$ACTION" == "reject" ]]; then
  python3 - extensions.yaml "$NAME" "$VERSION" <<'PYEOF'
import re, sys
path, name, version = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(path).read().splitlines(keepends=True)
entry = re.compile(r'^(\s*)-\s+name:\s*["\']?' + re.escape(name) + r'["\']?\s*(#.*)?$')
start = indent = None
for i, l in enumerate(lines):
    m = entry.match(l.rstrip("\n"))
    if m:
        start, indent = i, len(m.group(1))
        break
assert start is not None, f"entry {name} not found"
pad = " " * (indent + 2)
# Append to an existing skip list, or create one.
for i in range(start + 1, len(lines)):
    m = re.match(r"^(\s*)skip:\s*\[(.*)\]\s*$", lines[i])
    if m:
        items = [x.strip() for x in m.group(2).split(",") if x.strip()]
        items.append(f'"{version}"')
        lines[i] = f'{m.group(1)}skip: [{", ".join(items)}]\n'
        break
    if re.match(r"^(\s*)(-\s|\S)", lines[i]) and len(re.match(r"^(\s*)", lines[i]).group(1)) <= indent and lines[i].strip():
        lines.insert(i, f'{pad}skip: ["{version}"]\n')
        break
else:
    lines.append(f'{pad}skip: ["{version}"]\n')
open(path, "w").writelines(lines)
PYEOF
  python3 scripts/update-ledger.py extensions.yaml "$NAME" status=active
  MSG="chore: reject $NAME $VERSION"
else
  python3 scripts/update-ledger.py extensions.yaml "$NAME" \
    approved_version="$VERSION" approved_commit="$COMMIT" status=active
  MSG="chore: approve $NAME $VERSION"
fi

git add extensions.yaml
git commit -m "$MSG"
git push
echo
echo "done. Trigger the workflow manually (or wait for the next scheduled run):"
if [[ "$ACTION" == "approve" ]]; then
  echo "  the run will build and land $NAME $VERSION into dist/ without re-review."
else
  echo "  $VERSION is now on the skip list; close the needs-review Issue."
fi
