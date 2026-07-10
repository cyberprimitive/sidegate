#!/usr/bin/env python3
"""update-ledger.py <extensions.yaml> <extension-name> field=value [field=value ...]

Bot-side ledger editor for the fields the Actions bot owns
(approved_version, approved_commit, status). Works line-by-line so human
comments and formatting elsewhere in the file survive -- a yaml round-trip
would destroy them.
"""
import json
import re
import sys


def main() -> None:
    path, name = sys.argv[1], sys.argv[2]
    updates = dict(arg.split("=", 1) for arg in sys.argv[3:])

    lines = open(path).read().splitlines(keepends=True)

    # Locate the entry: a "- name: <name>" line (quoted or bare).
    entry_re = re.compile(
        r'^(\s*)-\s+name:\s*["\']?' + re.escape(name) + r'["\']?\s*(#.*)?$'
    )
    start = indent = None
    for i, line in enumerate(lines):
        m = entry_re.match(line.rstrip("\n"))
        if m:
            start, indent = i, len(m.group(1))
            break
    if start is None:
        sys.exit(f"update-ledger: entry '{name}' not found in {path}")

    # Entry block ends at the next list item / dedented key / EOF.
    end = len(lines)
    boundary = re.compile(r"^(\s*)(-\s|\S)")
    for i in range(start + 1, len(lines)):
        stripped = lines[i].strip()
        if not stripped or stripped.startswith("#"):
            continue
        m = boundary.match(lines[i])
        if m and len(m.group(1)) <= indent:
            end = i
            break

    field_indent = " " * (indent + 2)
    for field, value in updates.items():
        rendered = f"{field_indent}{field}: {json.dumps(value)}\n"
        field_re = re.compile(r"^\s*" + re.escape(field) + r":")
        for i in range(start + 1, end):
            if field_re.match(lines[i]):
                lines[i] = rendered
                break
        else:
            lines.insert(start + 1, rendered)
            end += 1

    with open(path, "w") as f:
        f.writelines(lines)
    print(f"update-ledger: {name}: set {', '.join(updates)}", file=sys.stderr)


if __name__ == "__main__":
    main()
