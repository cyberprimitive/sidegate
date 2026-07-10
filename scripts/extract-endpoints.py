#!/usr/bin/env python3
"""extract-endpoints.py <old-dist-dir | -> <new-dist-dir> <output.json>

Extracts external network endpoints (hostnames) from an extension build:
  - URL literals (http/https/ws/wss) in .js/.mjs/.json/.html/.css files
  - hosts referenced by the manifest content_security_policy

then diffs new vs old and writes { "new_endpoints": [...], "all_endpoints":
[...] }. Pass "-" as the old dir on first review (everything counts as new).
Purely lexical and deterministic -- it will not catch dynamically assembled
URLs; that is what the AI review step is for.
"""
import json
import re
import sys
from pathlib import Path

URL_RE = re.compile(
    r"""(?:https?|wss?)://([a-z0-9](?:[a-z0-9\-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9\-]*[a-z0-9])?)+)""",
    re.IGNORECASE,
)
SCAN_SUFFIXES = {".js", ".mjs", ".json", ".html", ".htm", ".css"}
# Hosts that appear in virtually every extension and carry no signal.
BORING = {
    "www.w3.org", "schemas.android.com", "developer.chrome.com",
    "developer.mozilla.org", "github.com", "raw.githubusercontent.com",
    "example.com", "localhost",
}


def hosts_in_dir(root: str) -> set:
    hosts = set()
    for path in Path(root).rglob("*"):
        if not path.is_file() or path.suffix.lower() not in SCAN_SUFFIXES:
            continue
        try:
            text = path.read_text(errors="ignore")
        except OSError:
            continue
        for match in URL_RE.finditer(text):
            hosts.add(match.group(1).lower())
    return hosts


def main() -> None:
    old_dir, new_dir, out_path = sys.argv[1], sys.argv[2], sys.argv[3]

    new_hosts = hosts_in_dir(new_dir)
    old_hosts = set() if old_dir == "-" else hosts_in_dir(old_dir)

    interesting_new = sorted((new_hosts - old_hosts) - BORING)
    result = {
        "new_endpoints": interesting_new,
        "all_endpoints": sorted(new_hosts),
        "removed_endpoints": sorted(old_hosts - new_hosts),
        "initial": old_dir == "-",
    }
    with open(out_path, "w") as f:
        json.dump(result, f, indent=2)
    print(
        f"extract-endpoints: {len(interesting_new)} new / "
        f"{len(new_hosts)} total hostnames",
        file=sys.stderr,
    )


if __name__ == "__main__":
    main()
