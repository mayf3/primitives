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

    def test_every_file_a_shipped_profile_references_is_git_tracked(self):
        # Regression: primitives/.gitignore has a bare `data/` rule that once
        # silently dropped a fixture file from the commit, so the fixture was
        # green on disk and red on CI checkout. Guard against that class.
        tracked = subprocess.run(["git", "ls-files", "tests/fixtures"], cwd=ROOT,
                                 capture_output=True, text=True, check=True).stdout.splitlines()
        tracked_set = set(tracked)
        for profile_path in sorted(FIXTURES.glob("*/profile.json")):
            profile = gv.load_json(profile_path)
            for check in profile["checks"]:
                for field in ("path", "ledger_path", "declared_path", "actual_path",
                              "doc_path", "receipt"):
                    relative = check.get(field)
                    if not relative or relative.startswith("https://"):
                        continue
                    if check["type"] == "file_present" and field == "path":
                        # file_present targets MAY be absent: absence is exactly
                        # what negative fixtures demonstrate.
                        continue
                    with self.subTest(profile=str(profile_path.relative_to(FIXTURES)),
                                      check=check["id"], path=relative):
                        self.assertIn(f"{profile_path.parent.relative_to(ROOT)}/{relative}",
                                      tracked_set,
                                      "referenced file exists on disk but is not committed")

    def test_missing_referenced_document_is_a_gate_failure_not_input_error(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "missing-doc",
                       "checks": [{"id": "r", "type": "ref_resolves",
                                   "path": "gone/status.json", "pointer": "/evidence_ref"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)  # must not raise
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("DOCUMENT_MISSING", codes(receipt))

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

    def test_pointer_into_missing_member_is_unknown_not_pass(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "data").mkdir()
            (root / "data/status.json").write_text(json.dumps({"other": 1}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "missing-pointer",
                       "checks": [{"id": "r", "type": "ref_resolves", "path": "data/status.json",
                                   "pointer": "/evidence_ref"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("REF_TARGET_MISSING", codes(receipt))

    def test_empty_ledger_is_unknown_and_never_passes(self):
        # Regression for the adversarial review's vacuous-PASS finding: zero
        # records means zero-coverage evidence, not a binding integrity pass.
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "exports").mkdir()
            (root / "exports/ledger.jsonl").write_text("")
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "empty-ledger",
                       "checks": [{"id": "u", "type": "unique_key_hash",
                                   "ledger_path": "exports/ledger.jsonl",
                                   "key_pointer": "/releaseId", "hash_pointer": "/contentSha256"}],
                       "gates": [{"id": "g", "checks": ["u"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("LEDGER_EMPTY", codes(receipt))
            check = receipt["gates"][0]["checks"][0]
            self.assertEqual("UNKNOWN", check["status"])

    def test_boolean_count_target_is_not_countable(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "a.json").write_text(json.dumps({"declared": 1}))
            (root / "b.json").write_text(json.dumps({"actual": True}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "bool-count",
                       "checks": [{"id": "c", "type": "count_equals", "declared_path": "a.json",
                                   "declared_pointer": "/declared", "actual_path": "b.json",
                                   "actual_pointer": "/actual"}],
                       "gates": [{"id": "g", "checks": ["c"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("ACTUAL_COUNT_NOT_COUNTABLE", codes(receipt))

    def test_symlinked_evidence_cannot_leave_the_project(self):
        with tempfile.TemporaryDirectory() as outside:
            with tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root / "docs").mkdir()
                secret = Path(outside) / "secret.md"
                secret.write_text("密级材料" * 40, encoding="utf-8")
                (root / "docs/evidence.md").symlink_to(secret)
                profile = {"schema": gv.PROFILE_SCHEMA, "project": "symlink",
                           "checks": [{"id": "n", "type": "not_placeholder",
                                       "path": "docs/evidence.md"}],
                           "gates": [{"id": "g", "checks": ["n"]}]}
                (root / "profile.json").write_text(json.dumps(profile))
                with self.assertRaises(gv.ProfileError):
                    gv.evaluate(root / "profile.json", root)

    def test_min_substantive_chars_must_stay_positive(self):
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "zero-threshold",
                   "checks": [{"id": "n", "type": "not_placeholder", "path": "x.md",
                               "min_substantive_chars": 0}],
                   "gates": [{"id": "g", "checks": ["n"]}]}
        with self.assertRaisesRegex(gv.ProfileError, "positive integer"):
            gv.validate_profile(profile)

    def test_zero_gate_profile_fails_the_cli_with_input_error(self):
        with tempfile.TemporaryDirectory() as temp:
            profile = Path(temp) / "empty.json"
            profile.write_text(json.dumps({"schema": gv.PROFILE_SCHEMA, "project": "x",
                                           "checks": [{"id": "c", "type": "file_present",
                                                       "path": "README"}], "gates": []}))
            result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"),
                                     "check", "--profile", str(profile), "--root", temp],
                                    capture_output=True, text=True)
            self.assertEqual(2, result.returncode)
            self.assertIn("never a pass", result.stderr)

    def test_receipt_is_stable_and_leaves_no_partial_file(self):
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
            # The atomic tmp+replace write must not leave residue behind.
            self.assertEqual([], list(output.parent.glob("*.tmp")))


if __name__ == "__main__":
    unittest.main()
