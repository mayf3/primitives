#!/usr/bin/env python3
"""Run the pinned Plausible sampling probe against a built agent-workflow model."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

PIN = "77e08eddc486491d7b9e470926b3dbe50319451a"
UPSTREAM = "https://github.com/leanprover-community/plausible.git"
CASES = [
    ("owner", "due-feed.owner-injective.negative-control", "NEGATIVE_CONTROL", "COUNTEREXAMPLE_FOUND"),
    ("visit", "due-feed.visit-isolation.sample", "RANDOM_PROPERTY_TEST", "NO_COUNTEREXAMPLE_WITHIN_BOUND"),
    ("empty", "due-feed.impossible-guard.control", "NEGATIVE_CONTROL", "NO_PREMISE_HIT_IN_SAMPLES"),
]


def run(args, cwd, env=None):
    proc = subprocess.run(args, cwd=cwd, env=env, capture_output=True, text=True, timeout=1200)
    if proc.returncode:
        raise ValueError(f"{args[0]} {args[1]} failed:\n{proc.stderr.strip()}\n{proc.stdout.strip()}")
    return proc.stdout


def probe(model_lib, cache):
    model_lib = model_lib.resolve(strict=True)
    if not (model_lib / "AgentWorkflow/DueFeedHandoff.olean").is_file():
        raise ValueError("missing AgentWorkflow/DueFeedHandoff.olean in --model-lib")
    source = str(cache.resolve(strict=True)) if cache is not None else UPSTREAM
    with tempfile.TemporaryDirectory(prefix="due-feed-plausible-") as d:
        work = Path(d)
        run(["git", "init", "--quiet"], work)
        run(["git", "fetch", "--depth=1", "--quiet", source, PIN], work)
        run(["git", "checkout", "--quiet", "--detach", "FETCH_HEAD"], work)
        if run(["git", "rev-parse", "HEAD"], work).strip() != PIN:
            raise ValueError("Plausible checkout differs from the pinned revision")
        env = os.environ.copy()
        env.pop("LEAN_PATH", None)
        version = run(["lean", "--version"], work, env)
        if not version.startswith("Lean (version 4.19.0,"):
            raise ValueError(f"expected Lean 4.19.0, observed {version.strip()}")
        run(["lake", "build", "Plausible"], work, env)
        env["LEAN_PATH"] = os.pathsep.join([str(work / ".lake/build/lib/lean"), str(model_lib)])
        model = work / "DueProbe.lean"
        model.write_bytes(Path(__file__).with_name("PlausibleDueFeed.lean.in").read_bytes())
        observed = json.loads(run(["lean", "--run", str(model)], work, env))

    checks = []
    for case, claim, kind, expected in CASES:
        details = observed[case]
        actual = details.pop("subjectOutcome")
        details["toolRevision"] = PIN
        checks.append({"claimId": claim, "evidenceClass": kind, "subjectOutcome": actual,
                       "expectedOutcome": expected, "gateVerdict": "PASS" if actual == expected else "FAIL",
                       "details": details})
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model-lib", required=True, type=Path)
    parser.add_argument("--plausible-cache", type=Path, help="local Git repository containing the pinned commit")
    args = parser.parse_args()
    try:
        checks = probe(args.model_lib, args.plausible_cache)
    except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as exc:
        print(f"Plausible probe could not complete: {exc}", file=sys.stderr)
        return 1
    print(json.dumps({"checks": checks}, indent=2))
    return int(any(row["gateVerdict"] != "PASS" for row in checks))


if __name__ == "__main__":
    raise SystemExit(main())
