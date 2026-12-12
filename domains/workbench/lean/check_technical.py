#!/usr/bin/env python3
"""Check synthetic acceptance records against pinned outcomes and Lean techCheck.

The synthetic version references below omit paths. The fixture supplies verified bytes
and evidence records, with no dependencies. Other digest and snapshot checks
are exercised separately by the Python regression suite.
"""
import argparse
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "domains/workbench/reference"))
from artifact_kernel import ArtifactKernel, sha256_hex, version_ref


# The whole supplied list is required. A missing ID must remain a slot.
# Empty inputs retain the content-only policy (requireEvidence = false).
CASES = (
    ("current", ("good",), True),
    ("failed", ("failed",), False),
    ("doc_only", ("doc",), False),
    ("old", ("old",), False),
    ("same_bytes", ("same_bytes",), False),
    ("other_artifact", ("other",), False),
    ("mixed", ("good", "failed"), False),
    ("missing", ("missing",), False),
    ("iterator_fail", ("failed",), False),
    ("empty", (), True),
    ("mixed_old", ("good", "old"), False),
    ("mixed_missing", ("good", "missing"), False),
    ("mixed_unknown", ("unknown", "good"), False),
    ("mixed_doc", ("doc", "good"), False),
)


def exercise(name, entries, expected, store):
    kernel = ArtifactKernel(store)
    doc = kernel.create_artifact("document", "draft", "local", "fixture")
    other = kernel.create_artifact("document", "other", "local", "fixture")

    def versions(artifact, initial):
        return [version_ref(kernel.add_version(artifact["id"], data, "text/plain"))
                for data in (initial, b"current")]

    old, current = versions(doc, b"current" if name == "same_bytes" else b"old")
    _, unrelated = versions(other, b"old")
    digest = sha256_hex(b"synthetic command")

    # Populate the other five gates independently in memory.
    def approval(scope):
        return kernel.record_decision(current, "fixture", "HUMAN", "fixture", "APPROVE",
                                      digest, scope, "synthetic", actor_source="AUTHENTICATED_IDENTITY")

    review = approval("content_review")
    approval("business_acceptance")
    kernel.record_grant(current, digest, "fixture", "fixture")
    release = kernel.release(current, review["id"], "fixture")
    kernel.record_delivery(release["id"], current, "fixture")

    ids, slots = [], []
    for entry in entries:
        if entry == "missing":
            ids.append("ev_missing")
            slots.append("none")
            continue
        ref = {"old": old, "same_bytes": old, "other": unrelated}.get(entry, current)
        result = {"failed": "FAIL", "unknown": "UNKNOWN"}.get(entry, "PASS")
        level = "DOC" if entry == "doc" else "TEST"
        ids.append(kernel.record_evidence(ref, "test", result, "fixture", level=level)["id"])
        # Only fixture constants enter Lean. Bind the actual version reference
        # to its finite identity and digest class, independently of the gate.
        artifact = 1 if ref["artifactId"] == current["artifactId"] else 2
        content = 1 if ref["digest"] == current["digest"] else 2
        version = f'⟨⟨{artifact}⟩, {ref["version"]}, ⟨{content}⟩, ⟨""⟩⟩'
        passed = str(result == "PASS").lower()
        qualified = str(level == "TEST").lower()
        slots.append(f"some ⟨⟨{version}, {passed}⟩, true, {qualified}, true⟩")

    record = kernel.record_acceptance(current, "test", iter(ids) if name == "iterator_fail" else ids,
                                      review["id"], expected_action_digest=digest)
    gate = "TECHNICAL_VERIFICATION"
    statuses = [item["status"] for item in record["gates"]]
    next_action = record["nextRequiredAction"]
    action_ok = (next_action is None if expected else
                 isinstance(next_action, dict) and next_action.get("gate") == gate)
    if (record["evidenceRefs"] != ids or record["gates"][0]["gate"] != gate
            or statuses != ["PASS" if expected else "FAIL"] + ["PASS"] * 5
            or record["overallStatus"] != ("PASS" if expected else "BLOCKED")
            or record["blockedBy"] != ([] if expected else [gate])
            or not action_ok):
        raise ValueError(f"{name}: unexpected Python acceptance {record}")
    return (f"-- {name}\nexample : techCheck target true false [{', '.join(slots)}] = "
            f"{str(expected).lower()} := by decide")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lake", default="lake")
    args = parser.parse_args()
    lines = ["import WorkbenchArtifact", "open WorkbenchArtifact",
             'def target : ArtifactVersion := ⟨⟨1⟩, 2, ⟨1⟩, ⟨""⟩⟩']
    for name, entries, expected in CASES:
        with TemporaryDirectory() as store:
            lines.append(exercise(name, entries, expected, store))
    subprocess.run([args.lake, "env", "lean", "-DwarningAsError=true", "--stdin"],
                   input="\n".join(lines) + "\n", text=True, cwd=ROOT, check=True)
    print(f"PASS: {len(CASES)} synthetic technical gate comparisons")


if __name__ == "__main__":
    main()
