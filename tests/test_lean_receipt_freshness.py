"""A committed Lean verification receipt passes only against the exact bytes it pins.

Every required non-bypass case from the Wave 0 gate: hash drift, dropped
modules, toolchain skew, failed commands marked PASS, and the real repository
receipt must stay current.
"""
import importlib.util
import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("verify_lean", ROOT / "tools/verify_lean.py")
verify = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(verify)

LEAN_VERSION = "Lean (version 4.19.0, arm64-apple-darwin23.6.0, commit 6caaee842e94, Release)"


class ReceiptFreshnessTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name) / "repo"
        shutil.copytree(ROOT, self.root,
                        ignore=shutil.ignore_patterns(".git", ".lake", "__pycache__"))

    # -- fixture construction -------------------------------------------------
    def full_receipt(self) -> dict:
        spec, inventory, paths = verify.read_layout(self.root)
        owners = verify.module_theorems(spec, self.root)
        return {
            "schema": verify.RECEIPT_SCHEMA,
            "status": "PASS_CONDITIONAL_MODEL_PROOFS",
            "selection": "all",
            "lean_version": LEAN_VERSION,
            "input_hashes_match_before_after": True,
            "source_sha256": verify.source_hashes(paths, self.root),
            "commands": [{"command": ["lake", "clean"], "exit_code": 0},
                         {"command": ["lake", "build"], "exit_code": 0}],
            "compiled_declarations": {name: {"module": module, "kind": "theorem", "axioms": []}
                                      for module, names in owners.items() for name in names},
        }

    def write_receipt(self, receipt: dict) -> Path:
        path = self.root / "lean-verification.json"
        path.write_text(json.dumps(receipt, indent=2) + "\n")
        return path

    def verdict_for(self, receipt: dict | None = None) -> dict:
        if receipt is not None:
            self.write_receipt(receipt)
        return verify.check_receipt(self.root)

    def codes(self, verdict: dict) -> set[str]:
        return {reason["code"] for reason in verdict["reasons"]}

    # -- required non-bypass cases --------------------------------------------
    def test_complete_receipt_over_unchanged_sources_is_current(self):
        verdict = self.verdict_for(self.full_receipt())
        self.assertEqual("RECEIPT_CURRENT", verdict["status"])
        self.assertEqual([], verdict["reasons"])

    def test_module_hash_mismatch_is_stale_not_pass(self):
        receipt = self.full_receipt()
        key = "domains/life/lean/Life.lean"
        receipt["source_sha256"][key] = "0" * 64
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("HASH_MISMATCH", self.codes(verdict))
        self.assertEqual([key], verdict["details"]["hash_mismatches"])

    def test_theorem_without_compiled_module_binding_is_stale(self):
        receipt = self.full_receipt()
        spec, inventory, _ = verify.read_layout(self.root)
        owners = verify.module_theorems(spec, self.root)
        victim = sorted(name for names in owners.values() for name in names)[0]
        del receipt["compiled_declarations"][victim]
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("THEOREM_MODULE_MISMATCH", self.codes(verdict))
        self.assertIn(victim, verdict["details"]["theorems_without_exact_module_binding"])

    def test_unregistered_refinement_module_cannot_stay_uncovered(self):
        receipt = self.full_receipt()
        del receipt["source_sha256"]["meta/lean/PrimitiveCore/Refinement.lean"]
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("UNCOVERED_VERIFICATION_INPUT", self.codes(verdict))
        self.assertIn("meta/lean/PrimitiveCore/Refinement.lean",
                      verdict["details"]["uncovered_verification_inputs"])

    def test_receipt_from_another_toolchain_is_stale(self):
        receipt = self.full_receipt()
        receipt["lean_version"] = "Lean (version 4.36.0, arm64-apple-darwin23.6.0, commit z, Release)"
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("TOOLCHAIN_MISMATCH", self.codes(verdict))

    def test_failed_command_cannot_be_marked_pass(self):
        receipt = self.full_receipt()
        receipt["commands"][1]["exit_code"] = 1
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("FAILED_COMMAND_MARKED_PASS", self.codes(verdict))

    def test_deleting_a_registered_module_cannot_rescue_an_old_receipt(self):
        receipt = self.full_receipt()
        (self.root / "meta/lean/PrimitiveCore/Refinement.lean").unlink()
        spec = json.loads((self.root / "lean-projects.json").read_text())
        core = next(p for p in spec["projects"] if p["domain"] == "meta")
        core["modules"] = [m for m in core["modules"] if m != "PrimitiveCore.Refinement"]
        (self.root / "lean-projects.json").write_text(json.dumps(spec))
        verdict = self.verdict_for(receipt)
        # The remaining core module still imports the deleted module, so the
        # layout gate refuses the tree before receipt comparison even runs.
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("LAYOUT_INVALID", self.codes(verdict))

    def test_deleting_only_the_manifest_entry_fails_the_layout_gate(self):
        spec = json.loads((self.root / "lean-projects.json").read_text())
        core = next(p for p in spec["projects"] if p["domain"] == "meta")
        core["modules"] = [m for m in core["modules"] if m != "PrimitiveCore.Refinement"]
        (self.root / "lean-projects.json").write_text(json.dumps(spec))
        verdict = verify.check_receipt(self.root)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("LAYOUT_INVALID", self.codes(verdict))

    def test_old_receipt_cannot_bind_new_source_versions(self):
        receipt = self.full_receipt()
        registry = json.loads((self.root / "registry.json").read_text())
        registry["version"] = registry["version"] + "-edited"
        (self.root / "registry.json").write_text(json.dumps(registry))
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("REGISTRY_DRIFT", self.codes(verdict))

    def test_edited_proof_file_makes_the_receipt_stale(self):
        receipt = self.full_receipt()
        path = self.root / "domains/life/lean/Life/Commitments.lean"
        path.write_text(path.read_text() + "\n-- reviewed later\n")
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("HASH_MISMATCH", self.codes(verdict))

    def test_build_command_must_cover_every_registered_library(self):
        receipt = self.full_receipt()
        receipt["commands"][1]["command"] = ["lake", "build", "PrimitiveCore"]
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("UNBUILT_LIBRARY", self.codes(verdict))

    def test_theorem_cannot_be_bound_to_an_unregistered_module(self):
        receipt = self.full_receipt()
        spec, _, _ = verify.read_layout(self.root)
        owners = verify.module_theorems(spec, self.root)
        victim = sorted(name for names in owners.values() for name in names)[0]
        receipt["compiled_declarations"][victim]["module"] = "Outside.Foreign"
        verdict = self.verdict_for(receipt)
        self.assertIn("THEOREM_MODULE_FOREIGN", self.codes(verdict))

    def test_missing_receipt_is_unknown_and_never_passes(self):
        verdict = verify.check_receipt(self.root, self.root / "absent-receipt.json")
        self.assertEqual("UNKNOWN", verdict["status"])
        self.assertEqual({"RECEIPT_MISSING"}, self.codes(verdict))

    def test_malformed_receipt_is_invalid(self):
        (self.root / "lean-verification.json").write_text("{not json")
        verdict = verify.check_receipt(self.root)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("RECEIPT_MALFORMED", self.codes(verdict))

    def test_partial_selection_is_rejected_at_the_root_receipt(self):
        receipt = self.full_receipt()
        receipt["selection"] = "video"
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("PARTIAL_ROOT_RECEIPT", self.codes(verdict))

    def test_unrecognized_status_vocabulary_is_stale(self):
        receipt = self.full_receipt()
        receipt["status"] = "PASS_EVERYTHING_ASSUMED"
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("UNKNOWN_STATUS", self.codes(verdict))

    def test_unattested_input_stability_is_stale(self):
        receipt = self.full_receipt()
        receipt["input_hashes_match_before_after"] = False
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("INPUT_STABILITY_UNVERIFIED", self.codes(verdict))

    def test_receipt_without_recorded_commands_is_invalid(self):
        receipt = self.full_receipt()
        receipt["commands"] = []
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("NO_RECORDED_COMMANDS", self.codes(verdict))

    def test_foreign_receipt_schema_is_invalid(self):
        receipt = self.full_receipt()
        receipt["schema"] = "primitives-lean-verification/v0"
        verdict = self.verdict_for(receipt)
        self.assertEqual("RECEIPT_INVALID", verdict["status"])
        self.assertIn("RECEIPT_SCHEMA_UNSUPPORTED", self.codes(verdict))

    # -- positive controls over the real repository ---------------------------
    def test_real_repository_receipt_is_current(self):
        verdict = verify.check_receipt(ROOT)
        self.assertEqual("RECEIPT_CURRENT", verdict["status"], msg=verdict["reasons"])
        self.assertGreater(verdict["details"]["verification_inputs_checked"], 0)

    def test_command_line_reports_stale_receipt_with_failure_exit(self):
        receipt = self.full_receipt()
        receipt["source_sha256"]["lean-toolchain"] = "f" * 64
        receipt_path = self.root / "lean-verification.json"
        receipt_path.write_text(json.dumps(receipt))
        result = subprocess.run([sys.executable, str(ROOT / "tools/verify_lean.py"),
                                 "--check-receipt", "--receipt", str(receipt_path)],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode, msg=result.stdout + result.stderr)
        verdict = json.loads(result.stdout)
        self.assertEqual("RECEIPT_STALE", verdict["status"])
        self.assertIn("REGISTRY_DRIFT", {reason["code"] for reason in verdict["reasons"]})

    def test_command_line_reports_current_receipt_with_zero_exit(self):
        receipt_path = self.root / "lean-verification.json"
        receipt_path.write_text(json.dumps(self.full_receipt()))
        result = subprocess.run([sys.executable, str(ROOT / "tools/verify_lean.py"),
                                 "--check-receipt", "--receipt", str(receipt_path)],
                                capture_output=True, text=True)
        self.assertEqual(0, result.returncode, msg=result.stdout + result.stderr)
        self.assertEqual("RECEIPT_CURRENT", json.loads(result.stdout)["status"])

    def test_command_line_rejects_conflicting_modes(self):
        result = subprocess.run([sys.executable, str(ROOT / "tools/verify_lean.py"),
                                 "--check-receipt", "--domain", "video"],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode)
        self.assertIn("cannot be combined", result.stderr)


if __name__ == "__main__":
    unittest.main()
