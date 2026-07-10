#!/usr/bin/env python3
"""perm-diff.py <old-manifest.json | -> <new-manifest.json> <output.json>

Compares the permission surface of two extension manifests and reports
whether it EXPANDED. Expansion of any of `permissions`, `host_permissions`,
or the union of `content_scripts[].matches` triggers the hard rule (spec
section 2, decision 5): the gate sends the version to manual review no
matter what the AI verdict says.

Pass "-" as the old manifest for a first-time (initial) review: nothing to
compare against, so expanded=false and initial=true.
"""
import json
import sys


def perm_sets(manifest: dict) -> dict:
    def as_set(value):
        return set(map(str, value or []))

    matches = set()
    for cs in manifest.get("content_scripts") or []:
        matches |= as_set(cs.get("matches"))
    return {
        "permissions": as_set(manifest.get("permissions")),
        "host_permissions": as_set(manifest.get("host_permissions")),
        "content_scripts.matches": matches,
        # Informational only -- not part of the hard rule, but worth showing
        # in the report since optional permissions can be requested at runtime.
        "optional_permissions": as_set(manifest.get("optional_permissions")),
        "optional_host_permissions": as_set(manifest.get("optional_host_permissions")),
    }


HARD_RULE_KEYS = ("permissions", "host_permissions", "content_scripts.matches")


def main() -> None:
    old_path, new_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]

    new = perm_sets(json.load(open(new_path)))
    initial = old_path == "-"
    old = perm_sets({}) if initial else perm_sets(json.load(open(old_path)))

    added = {k: sorted(new[k] - old[k]) for k in new}
    removed = {k: sorted(old[k] - new[k]) for k in new}
    expanded = (not initial) and any(added[k] for k in HARD_RULE_KEYS)

    result = {
        "initial": initial,
        "expanded": expanded,
        "added": added,
        "removed": removed,
        "new": {k: sorted(v) for k, v in new.items()},
    }
    with open(out_path, "w") as f:
        json.dump(result, f, indent=2)
    print(
        f"perm-diff: initial={initial} expanded={expanded} "
        f"added={sum(len(v) for v in added.values())} "
        f"removed={sum(len(v) for v in removed.values())}",
        file=sys.stderr,
    )


if __name__ == "__main__":
    main()
