"""The gate non-bypass validator must refuse every pass that lacks real evidence.

Fixtures encode the three real failure shapes found in the Phase A audit
(verified status without a blocker register; an acceptance receipt whose count
was edited without a rerun; one releaseId published twice with different
bytes). They are test inputs only and imply nothing about those repositories.
"""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

from tools import gate_validator as gv

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests/fixtures/gate_validator"


def run_cli(case: str) -> subprocess.CompletedProcess[str]:
    case_dir = FIXTURES / case
    return subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                           "--profile", str(case_dir / "profile.json"), "--root", str(case_dir)],
                          capture_output=True, text=True)


def codes(receipt: dict) -> set[str]:
    found = {check["code"] for gate in receipt["gates"] for check in gate["checks"]}
    found |= {control["code"] for control in receipt["controls"]}
    return found


class ProfileValidationTests(unittest.TestCase):
    def test_every_shipped_fixture_profile_is_structurally_valid(self):
        for profile in sorted(FIXTURES.glob("*/profile.json")):
            with self.subTest(profile=str(profile.relative_to(FIXTURES))):
                gv.validate_profile(gv.load_json(profile))

    def test_profile_without_gates_is_an_input_error_never_a_pass(self):
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "x",
                   "checks": [{"id": "c", "type": "file_present", "path": "README"}],
                   "gates": []}
        with self.assertRaisesRegex(gv.ProfileError, "never a pass"):
            gv.validate_profile(profile)

    def test_unassigned_or_dangling_checks_are_profile_errors(self):
        checks = [{"id": "c", "type": "file_present", "path": "README"}]
        for gates in ([{"id": "g", "checks": ["missing"]}],
                      [{"id": "g", "checks": ["c"]}, {"id": "g2", "checks": ["c"]}]):
            with self.subTest(gates=gates):
                with self.assertRaises(gv.ProfileError):
                    gv.validate_profile({"schema": gv.PROFILE_SCHEMA, "project": "x",
                                         "checks": checks, "gates": gates})

    def test_unknown_check_type_is_rejected(self):
        with self.assertRaisesRegex(gv.ProfileError, "Unknown check type"):
            gv.validate_profile({"schema": gv.PROFILE_SCHEMA, "project": "x",
                                 "checks": [{"id": "c", "type": "vibes", "path": "x"}],
                                 "gates": [{"id": "g", "checks": ["c"]}]})


class FixtureNonBypassTests(unittest.TestCase):
    def test_positive_fixture_passes_with_controls(self):
        result = run_cli("positive")
        self.assertEqual(0, result.returncode, msg=result.stdout + result.stderr)
        receipt = json.loads(result.stdout)
        self.assertEqual("PASS", receipt["overall"])
        self.assertEqual(64, len(receipt["profile_sha256"]))

    def test_case_a_verified_status_without_evidence_fails_closed(self):
        result = run_cli("case-a-diy-style")
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertLessEqual({"REQUIRED_FILE_MISSING", "PLACEHOLDER_ONLY", "REF_UNRESOLVED"},
                             codes(receipt))

    def test_case_b_edited_receipt_count_is_detected(self):
        result = run_cli("case-b-receipt-count")
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertIn("RECEIPT_COUNT_MISMATCH", codes(receipt))
        detail = receipt["gates"][0]["checks"][0]["detail"]
        self.assertIn("116", detail)
        self.assertIn("76", detail)

    def test_case_c_duplicate_release_and_count_drift_are_detected(self):
        result = run_cli("case-c-release-integrity")
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        found = codes(receipt)
        self.assertIn("DUPLICATE_KEY_WITH_DIFFERENT_CONTENT", found)
        self.assertIn("COUNT_MISMATCH", found)
        mismatch = next(check for gate in receipt["gates"] for check in gate["checks"]
                        if check["code"] == "COUNT_MISMATCH")
        self.assertIn("declares 56", mismatch["detail"])
        self.assertIn("has 57", mismatch["detail"])

    def test_evidence_that_degrades_into_a_placeholder_loses_the_pass(self):
        case = FIXTURES / "positive"
        evidence = case / "docs/evidence.md"
        original = evidence.read_text()
        self.addCleanup(evidence.write_text, original, encoding="utf-8")
        evidence.write_text("# 证据\n\nTODO。\n", encoding="utf-8")
        result = run_cli("positive")
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertIn("PLACEHOLDER_ONLY", codes(receipt))

    def test_evidence_bytes_that_change_break_the_pinned_digest(self):
        case = FIXTURES / "positive"
        evidence = case / "docs/evidence.md"
        original = evidence.read_text()
        self.addCleanup(evidence.write_text, original, encoding="utf-8")
        evidence.write_text(original + "\n追记：复测通过。\n", encoding="utf-8")
        result = run_cli("positive")
        self.assertEqual(1, result.returncode)
        self.assertIn("HASH_MISMATCH", codes(json.loads(result.stdout)))

    def test_missing_control_receipt_withdraws_the_pass(self):
        case = FIXTURES / "positive"
        control = case / "controls/negative.json"
        backup = control.read_text()
        self.addCleanup(control.write_text, backup, encoding="utf-8")
        control.unlink()
        result = run_cli("positive")
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertIn("CONTROL_NOT_EXECUTED", codes(receipt))

    def test_negative_control_claiming_success_is_rejected(self):
        case = FIXTURES / "positive"
        control = case / "controls/negative.json"
        backup = control.read_text()
        self.addCleanup(control.write_text, backup, encoding="utf-8")
        control.write_text(json.dumps({"control": "n1", "outcome": "passed"}))
        result = run_cli("positive")
        self.assertEqual(1, result.returncode)
        self.assertIn("CONTROL_OUTCOME_WRONG", codes(json.loads(result.stdout)))


class CommandLineAndInputErrors(unittest.TestCase):
    def test_missing_profile_is_an_input_error(self):
        result = subprocess.run(
            [sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
             "--profile", str(FIXTURES / "absent.json"),
             "--root", str(FIXTURES / "positive")], capture_output=True, text=True)
        self.assertEqual(2, result.returncode)

    def test_missing_project_root_is_an_input_error(self):
        result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                 "--profile", str(FIXTURES / "positive/profile.json"),
                                 "--root", str(FIXTURES / "does-not-exist")],
                                capture_output=True, text=True)
        self.assertEqual(2, result.returncode)

    def test_reference_scope_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "other").mkdir()
            (root / "data").mkdir()
            (root / "other/evidence.md").write_text("真实证据，内容充分，不是占位文本，字数超过阈值线。" * 2,
                                                    encoding="utf-8")
            (root / "data/status.json").write_text(json.dumps({"evidence_ref": "other/evidence.md"}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "scope-fixture",
                       "checks": [{"id": "r", "type": "ref_resolves", "path": "data/status.json",
                                   "pointer": "/evidence_ref", "scope": "docs/"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("REF_OUT_OF_SCOPE", codes(receipt))

    def test_receipt_is_stable_and_written_atomically(self):
        with tempfile.TemporaryDirectory() as temp:
            output = Path(temp) / "receipts/gate.json"
            case = FIXTURES / "case-a-diy-style"
            result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                     "--profile", str(case / "profile.json"), "--root", str(case),
                                     "--output", str(output)], capture_output=True, text=True)
            self.assertEqual(1, result.returncode)
            stored = json.loads(output.read_text())
            again = gv.evaluate(case / "profile.json", case)
            self.assertEqual(stored["overall"], again["overall"])
            self.assertEqual({c["id"] for g in stored["gates"] for c in g["checks"]},
                             {c["id"] for g in again["gates"] for c in g["checks"]})


if __name__ == "__main__":
    unittest.main()
