#!/usr/bin/env python3
"""extract-verdict.py <raw_log> <output-verdict.json> <engine-name>

Shared post-processor for every review adapter. Scans the engine's raw output
for the LAST parseable JSON object that contains a "verdict" key, validates
and normalizes it, and writes the canonical verdict.json.

Fallback rule (spec section 2, decision 6): if nothing parseable is found,
write verdict="review" with a parse-failure finding -- the gate then holds
the version and the notification fires as usual. The pipeline never crashes
on garbage AI output.
"""
import json
import re
import sys

VALID = {"pass", "review", "fail"}


def candidate_objects(text: str):
    """Yield JSON objects found in text, last-first."""
    decoder = json.JSONDecoder()
    starts = [m.start() for m in re.finditer(r"\{", text)]
    for start in reversed(starts):
        try:
            obj, _ = decoder.raw_decode(text[start:])
        except json.JSONDecodeError:
            continue
        if isinstance(obj, dict):
            yield obj


def main() -> None:
    raw_log, out_path, engine = sys.argv[1], sys.argv[2], sys.argv[3]
    try:
        text = open(raw_log, errors="ignore").read()
    except OSError:
        text = ""

    verdict = None
    for obj in candidate_objects(text):
        if str(obj.get("verdict", "")).lower() in VALID:
            verdict = obj
            break

    if verdict is None:
        excerpt = " ".join(text.split())[-600:] or "(engine output was empty)"
        result = {
            "verdict": "review",
            "findings": [{
                "severity": "warning",
                "title": "Engine output could not be parsed",
                "detail": "No valid verdict JSON found in the engine output; "
                          "falling back to manual review per policy. "
                          f"Output tail: {excerpt}",
                "location": raw_log,
            }],
            "new_endpoints": [],
            "summary": "Automatic fallback: unparseable engine output.",
            "engine": engine,
            "raw_log": raw_log,
            "parse_failed": True,
        }
    else:
        findings = verdict.get("findings")
        result = {
            "verdict": str(verdict["verdict"]).lower(),
            "findings": findings if isinstance(findings, list) else [],
            "new_endpoints": verdict.get("new_endpoints") or [],
            "summary": str(verdict.get("summary", "")),
            "engine": engine,
            "raw_log": raw_log,
            "parse_failed": False,
        }

    with open(out_path, "w") as f:
        json.dump(result, f, indent=2)
    print(f"extract-verdict: engine={engine} verdict={result['verdict']}",
          file=sys.stderr)


if __name__ == "__main__":
    main()
