"""Check the type and transitive axioms of the declaration bound to each claim."""
import hashlib
import json
import os
import re
import subprocess

APPROVED_AXIOMS = {"Classical.choice", "propext", "Quot.sound"}


def compile_fixture(work, source):
    path = work / "BoundClaim.lean"
    path.write_text(source, encoding="utf-8")
    env = os.environ.copy()
    env.pop("LEAN_SYSROOT", None)
    env["LEAN_PATH"] = str(work / ".lake/build/lib/lean")
    return subprocess.run(
        ["lean", "-j1", "-DwarningAsError=true", str(path)],
        cwd=work, env=env, capture_output=True, text=True, timeout=180, check=False,
    )


def read_axioms(output):
    if "'AcceptedClaim' does not depend on any axioms" in output:
        return []
    audit = re.search(r"'AcceptedClaim' depends on axioms:\s*\[([^\]]*)\]", output)
    if not audit:
        raise ValueError("missing transitive axiom report for AcceptedClaim")
    axioms = sorted(x.strip() for x in audit[1].split(",") if x.strip())
    if not set(axioms) <= APPROVED_AXIOMS:
        raise ValueError(f"unapproved axioms: {axioms}")
    return axioms


def check_claim(work, claim):
    header = f"import {claim['module']}\nopen {claim['namespace']}\n"
    expected = claim["proposition"]
    name = claim["theorem"]
    witness = f"theorem AcceptedClaim : {expected} := @{name}\n"
    clean = compile_fixture(work, header + witness + "#print axioms AcceptedClaim\n")
    if clean.returncode:
        raise ValueError(f"failed to bind {claim['claimId']}: {clean.stdout}{clean.stderr}")
    details = {
        "bindingChecked": True, "axiomAuditPassed": True, "theorem": name,
        "axioms": read_axioms(clean.stdout + clean.stderr),
        "claimSha256": hashlib.sha256(expected.encode()).hexdigest(),
    }
    results = [observation(claim["claimId"], "KERNEL_PROOF", "PROOF_ESTABLISHED", details)]
    for suffix, proposition, wrong in [
        ("wrong-type", expected, "True.intro"),
        ("wrong-polarity", f"¬ ({expected})", "AcceptedClaim"),
    ]:
        # A baseline compilation above isolates the import and statement from the mutation.
        prefix = header + witness
        line = prefix.count("\n") + 1
        trial = compile_fixture(work, prefix + f"example : {proposition} := {wrong}\n")
        diagnostic = trial.stdout + trial.stderr
        errors = re.findall(r"BoundClaim\.lean:(\d+):\d+: error: ([^\n]*)", diagnostic)
        if trial.returncode != 1 or len(errors) != 1 or errors[0][0] != str(line) or "type mismatch" not in errors[0][1].lower():
            raise ValueError(f"expected a type rejection for {suffix}, got {diagnostic}")
        results.append(observation(claim["claimId"] + "." + suffix, "NEGATIVE_CONTROL",
                                   "EXPECTED_REJECTION", {"diagnostic": "type mismatch"}))
    return results


def observation(claim_id, kind, outcome, details):
    return {"claimId": claim_id, "evidenceClass": kind, "subjectOutcome": outcome,
            "expectedOutcome": outcome, "gateVerdict": "PASS", "details": details}


def run_claims(snapshot):
    claims = json.loads((snapshot / "assurance/claims.json").read_text(encoding="utf-8"))
    modules = {claim["module"] for claim in claims} | {"AgentWorkflow.DueFeedHandoff"}
    build = subprocess.run(["lake", "build", *("+" + name for name in sorted(modules))],
                           cwd=snapshot, capture_output=True, text=True, timeout=600)
    if build.returncode:
        raise ValueError(f"model build failed: {build.stdout[-4000:]} {build.stderr[-2000:]}")
    return [row for claim in claims for row in check_claim(snapshot, claim)]
