#!/usr/bin/env python3
"""Produce evidence from the committed Git tree. No working-tree .olean files are consumed."""
import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def export_tree(revision, dest):
    with subprocess.Popen(["git", "-C", str(ROOT), "archive", revision], stdout=subprocess.PIPE) as archive:
        try:
            subprocess.run(["tar", "-xf", "-", "--exclude=.lake", "-C", str(dest)],
                           stdin=archive.stdout, check=True)
        finally:
            archive.stdout.close()
        if archive.wait():
            raise RuntimeError("could not export the pinned revision")


def run_json(script, root, *args):
    result = subprocess.run([sys.executable, "-B", str(root / script), *map(str, args)],
                            cwd=root, capture_output=True, text=True, timeout=1600)
    if result.returncode:
        raise ValueError(f"{script} failed: {result.stderr[-4000:]} {result.stdout[-1500:]}")
    rows = json.loads(result.stdout)["checks"]
    if not isinstance(rows, list) or not rows or any(row.get("gateVerdict") != "PASS" for row in rows):
        raise ValueError(f"empty or failing suite: {script}")
    return rows


def verify(source, cache):
    # Import from the export, so checker code and profiles share the recorded Git revision.
    sys.path.insert(0, str(source / "assurance"))
    from claim_checks import run_claims
    checks = run_claims(source)
    checks.extend(run_json("assurance/trace_search.py", source))
    options = ["--plausible-cache", cache] if cache else []
    checks.extend(run_json("assurance/plausible_probe.py", source, "--model-lib",
                           source / ".lake/build/lib/lean", *options))
    return checks


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--receipt", type=Path, required=True)
    parser.add_argument("--plausible-cache", type=Path, help="local Git objects for the pinned Plausible revision")
    args = parser.parse_args()
    revision = git("rev-parse", "--verify", "HEAD").decode().strip()
    # Avoid confusing an edited verifier with the one attested as the orchestrator.
    if git("show", revision + ":assurance/verify.py") != Path(__file__).read_bytes():
        raise ValueError("commit the runner before generating source-bound evidence")
    if not args.receipt.parent.is_dir():
        args.receipt.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="primitives-assurance-") as tmp:
        source = Path(tmp)
        export_tree(revision, source)
        checks = verify(source, args.plausible_cache.resolve() if args.plausible_cache else None)
    keys = [(row["claimId"], row["evidenceClass"]) for row in checks]
    if len(keys) != len(set(keys)):
        raise ValueError("duplicate evidence for the same claim and evidence class")
    receipt = {"schemaVersion": "verification-evidence/v1",
               "producer": {"repo": "mayf3/primitives", "revision": revision}, "checks": checks}
    data = (json.dumps(receipt, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()
    with tempfile.NamedTemporaryFile(dir=args.receipt.parent, delete=False) as handle:
        handle.write(data)
        temporary = Path(handle.name)
    try:
        os.replace(temporary, args.receipt)
    finally:
        temporary.unlink(missing_ok=True)
    print(f"{len(checks)} checks, revision {revision}, sha256 {hashlib.sha256(data).hexdigest()}")


if __name__ == "__main__":
    main()
