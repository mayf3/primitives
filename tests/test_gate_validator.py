"""The gate non-bypass validator must refuse every pass that lacks real evidence.

Fixtures encode the three real failure shapes found in the Phase A audit
(verified status without a blocker register; an acceptance receipt whose count
was edited without a rerun; one releaseId published twice with different
bytes). They are test inputs only and imply nothing about those repositories.
"""
import hashlib
import json
import os
import subprocess
import unittest.mock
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


def copied_case(test: unittest.TestCase, name: str) -> Path:
    """A disposable copy of a shipped fixture: mutation tests must never write
    into the tracked fixture tree (shared workspace; a killed run would leave
    a sha-pinned fixture mutated)."""
    import shutil
    holder = Path(tempfile.mkdtemp()) / name
    shutil.copytree(FIXTURES / name, holder)
    test.addCleanup(shutil.rmtree, holder.parent, True)
    return holder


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
        probe = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=ROOT,
                               capture_output=True, text=True)
        if probe.returncode != 0:
            # Without repository context every file is "untracked" by
            # definition; the assertion is only meaningful in a real checkout.
            self.skipTest("not inside a git checkout")
        tracked = subprocess.run(["git", "ls-files", "tests/fixtures"], cwd=ROOT,
                                 capture_output=True, text=True, check=True).stdout.splitlines()
        tracked_set = set(tracked)
        for profile_path in sorted(FIXTURES.glob("*/profile.json")):
            profile = gv.load_json(profile_path)
            referenced = list(profile["checks"])
            for kind in ("negative_controls", "positive_controls"):
                referenced.extend({"type": "control_receipt", **control}
                                  for control in profile.get(kind) or [])
            for check in referenced:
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
        case = copied_case(self, "positive")
        (case / "docs/evidence.md").write_text("# 证据\n\nTODO。\n", encoding="utf-8")
        result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                 "--profile", str(case / "profile.json"), "--root", str(case)],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertIn("PLACEHOLDER_ONLY", codes(receipt))

    def test_evidence_bytes_that_change_break_the_pinned_digest(self):
        case = copied_case(self, "positive")
        evidence = case / "docs/evidence.md"
        evidence.write_text(evidence.read_text() + "\n追记：复测通过。\n", encoding="utf-8")
        result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                 "--profile", str(case / "profile.json"), "--root", str(case)],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode)
        self.assertIn("HASH_MISMATCH", codes(json.loads(result.stdout)))

    def test_missing_control_receipt_withdraws_the_pass(self):
        case = copied_case(self, "positive")
        (case / "controls/negative.json").unlink()
        result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                 "--profile", str(case / "profile.json"), "--root", str(case)],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode)
        receipt = json.loads(result.stdout)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertIn("CONTROL_NOT_EXECUTED", codes(receipt))

    def test_negative_control_claiming_success_is_rejected(self):
        case = copied_case(self, "positive")
        (case / "controls/negative.json").write_text(
            json.dumps({"control": "n1", "outcome": "passed"}))
        result = subprocess.run([sys.executable, str(ROOT / "tools/gate_validator.py"), "check",
                                 "--profile", str(case / "profile.json"), "--root", str(case)],
                                capture_output=True, text=True)
        self.assertEqual(1, result.returncode)
        # A bare outcome field proves nothing; it fails closed as malformed.
        self.assertIn("CONTROL_MALFORMED", codes(json.loads(result.stdout)))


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

    def test_external_reference_with_scope_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "data").mkdir()
            (root / "data/status.json").write_text(
                json.dumps({"evidence_ref": "https://example.com/missing"}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "ext-scope",
                       "checks": [{"id": "r", "type": "ref_resolves", "path": "data/status.json",
                                   "pointer": "/evidence_ref", "scope": "docs/"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("REF_OUT_OF_SCOPE", codes(receipt))

    def test_external_reference_is_unknown_not_pass(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "data").mkdir()
            (root / "data/status.json").write_text(
                json.dumps({"evidence_ref": "https://example.com/evidence"}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "ext-unknown",
                       "checks": [{"id": "r", "type": "ref_resolves", "path": "data/status.json",
                                   "pointer": "/evidence_ref"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            receipt = gv.evaluate(root / "profile.json", root)
            self.assertEqual("FAIL", receipt["overall"])
            self.assertIn("EXTERNAL_REF_UNVERIFIED", codes(receipt))

    def test_malformed_https_reference_is_rejected(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "data").mkdir()
            (root / "data/status.json").write_text(json.dumps({"evidence_ref": "https://"}))
            profile = {"schema": gv.PROFILE_SCHEMA, "project": "ext-malformed",
                       "checks": [{"id": "r", "type": "ref_resolves", "path": "data/status.json",
                                   "pointer": "/evidence_ref"}],
                       "gates": [{"id": "g", "checks": ["r"]}]}
            (root / "profile.json").write_text(json.dumps(profile))
            self.assertIn("REF_UNRESOLVED", codes(gv.evaluate(root / "profile.json", root)))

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


class PlaceholderDetectionTests(unittest.TestCase):
    """P0-B: Markdown structure must never swallow evidence words, and
    placeholder lists must still fail."""

    def evaluate_text(self, text: str) -> bool:
        return gv.is_placeholder(text, ["todo", "tbd", "待定", "尚未", "未实测"], 20)

    def test_bullet_list_of_real_evidence_is_substantive(self):
        text = ("- 2026-11-28 隔离环境完成 SIGKILL 前后 WAL 完整性实测\n"
                "- 丢 ACK 后重启未产生第二次投递\n")
        self.assertFalse(self.evaluate_text(text))

    def test_ordered_list_of_real_evidence_is_substantive(self):
        text = ("1. 记录原始字节 digest 并复核\n"
                "2. 用固定命令重放失败序列，exit code 保留\n")
        self.assertFalse(self.evaluate_text(text))

    def test_bold_paragraph_is_substantive(self):
        text = "**实测结论**：三组对照全部通过，原始回执见 docs/receipts/run.json。\n"
        self.assertFalse(self.evaluate_text(text))

    def test_chinese_list_is_substantive(self):
        text = ("- 中文证据同样按字计数：镜头位置、收音高度与续航数据都已实测。\n"
                "- 第二条：试录场景清单已由发起人确认。\n")
        self.assertFalse(self.evaluate_text(text))

    def test_todo_list_is_placeholder(self):
        self.assertTrue(self.evaluate_text("- TODO: 补充实测\n- TODO: 补充回执\n"))

    def test_empty_list_items_are_placeholder(self):
        self.assertTrue(self.evaluate_text("-\n-\n-\n"))

    def test_mixed_real_and_placeholder_content_is_substantive(self):
        text = ("- 已完成：WAL 完整性实测，回执见 docs/receipts/run.json\n"
                "- TODO: 复测掉电窗口\n")
        self.assertFalse(self.evaluate_text(text))

    def test_underscore_padding_cannot_fake_substance(self):
        self.assertTrue(self.evaluate_text("____\n____\n____\n"))

    def test_fullwidth_and_zero_width_placeholders_are_recognized(self):
        for text in ("ＴＯＤＯ 补充实测与回执说明即可满足字数门槛\n", "TO\u200bDO 补充实测与回执说明即可\n"):
            with self.subTest(text=text):
                self.assertTrue(self.evaluate_text(text))

    def test_placeholder_tokens_extend_defaults_not_replace_them(self):
        self.assertTrue(gv.is_placeholder("- TODO 补充实测\n", ["x"], 20))


class ControlReceiptBindingTests(unittest.TestCase):
    """P0-A/P0-C: expectations are typed, and controls carry real bindings.

    Every helper receipt binds the *evaluated* project's own bytes, so the
    only failure a test triggers is the one its mutation names.
    """

    @staticmethod
    def sha(path: Path) -> str:
        return hashlib.sha256(path.read_bytes()).hexdigest()

    def make_receipt(self, root: Path, **overrides) -> dict:
        receipt = {
            "schema": gv.CONTROL_SCHEMA, "control_id": "c1",
            "control_type": "negative", "expected_outcome": "detected",
            "actual_outcome": "detected",
            "command": ["python3", "tools/gate_validator.py", "check",
                        "--profile", "profile.json", "--root", "."],
            "exit_code": 1,
            "input_sha256": {"profile.json": self.sha(root / "profile.json"),
                             "docs/evidence.md": self.sha(root / "docs/evidence.md")},
            "code_revision": "unavailable-non-git-root",
            "verifier_revision": gv.self_revision(),
            "execution_identity": "test-runner",
            "executed_at": "2026-11-29T00:00:00+08:00",
        }
        receipt.update(overrides)
        return receipt

    def temp_control_project(self, expect_value="detected", mutate=None,
                             control_type="negative"):
        root = Path(tempfile.mkdtemp())
        # Validation runs inside evaluate(); callers that expect ProfileError
        # wrap this call in assertRaises.
        self.addCleanup(lambda: subprocess.run(["rm", "-rf", str(root)]))
        (root / "controls").mkdir()
        (root / "docs").mkdir()
        (root / "docs/evidence.md").write_text(
            "真实证据，内容充分，不是占位文本，共三十个字以上。" * 2, encoding="utf-8")
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "control-fixture",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "controls/ctl.json", "expect": expect_value,
                               "role": control_type}],
                   "gates": [{"id": "g", "checks": ["c1"]}],
                   "negative_controls": [{"id": "c1", "receipt": "controls/ctl.json"}]}
        (root / "profile.json").write_text(json.dumps(profile), encoding="utf-8")
        overrides = dict(mutate or {})
        if control_type != "negative":
            overrides.setdefault("control_type", control_type)
            overrides.setdefault("expected_outcome", "passed")
            overrides.setdefault("actual_outcome", "passed")
            overrides.setdefault("exit_code", 0)
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "control-fixture",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "controls/ctl.json", "expect": expect_value,
                               "role": control_type}],
                   "gates": [{"id": "g", "checks": ["c1"]}],
                   "negative_controls" if control_type == "negative" else "positive_controls":
                       [{"id": "c1", "receipt": "controls/ctl.json"}]}
        (root / "profile.json").write_text(json.dumps(profile), encoding="utf-8")
        receipt = self.make_receipt(root, **overrides)
        (root / "controls/ctl.json").write_text(json.dumps(receipt), encoding="utf-8")
        return root, root / "profile.json"

    # -- P0-A: null / malformed expectations fail closed ----------------------
    def test_expect_json_null_is_rejected_even_with_null_outcome_receipt(self):
        root, profile_path = self.temp_control_project(
            expect_value=None, mutate={"expected_outcome": None, "actual_outcome": None})
        with self.assertRaisesRegex(gv.ProfileError, "must be the string"):
            gv.evaluate(profile_path, root)

    def test_expect_null_with_empty_receipt_is_rejected(self):
        root, profile_path = self.temp_control_project(expect_value=None,
                                                       mutate={"actual_outcome": None})
        with self.assertRaisesRegex(gv.ProfileError, "must be the string"):
            gv.evaluate(profile_path, root)

    def test_expect_empty_string_is_rejected(self):
        root, profile_path = self.temp_control_project(expect_value="")
        with self.assertRaisesRegex(gv.ProfileError, "must be the string"):
            gv.evaluate(profile_path, root)

    def test_expect_non_string_is_rejected(self):
        root, profile_path = self.temp_control_project(expect_value=True)
        with self.assertRaisesRegex(gv.ProfileError, "must be the string"):
            gv.evaluate(profile_path, root)

    def test_legacy_bare_outcome_receipt_is_no_longer_sufficient(self):
        root, profile_path = self.temp_control_project()
        (root / "controls/ctl.json").write_text(json.dumps({"outcome": "detected"}))
        receipt = gv.evaluate(profile_path, root)
        self.assertEqual("FAIL", receipt["overall"])
        self.assertIn("CONTROL_MALFORMED", codes(receipt))

    def test_valid_detected_control_passes(self):
        root, profile_path = self.temp_control_project()
        receipt = gv.evaluate(profile_path, root)
        self.assertEqual("PASS", receipt["overall"], msg=receipt["controls"])

    def test_valid_positive_control_passes(self):
        root, profile_path = self.temp_control_project(expect_value="passed",
                                                       control_type="positive")
        receipt = gv.evaluate(profile_path, root)
        self.assertEqual("PASS", receipt["overall"], msg=receipt["controls"])

    def test_outcome_mismatch_is_rejected(self):
        root, profile_path = self.temp_control_project(mutate={"actual_outcome": "passed"})
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_OUTCOME_WRONG", codes(receipt))

    # -- P0-C: forged or stale bindings fail ----------------------------------
    def test_forged_verifier_revision_is_stale(self):
        root, profile_path = self.temp_control_project(
            mutate={"verifier_revision": "f" * 64})
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_STALE", codes(receipt))

    def test_drifted_control_input_is_detected(self):
        root, profile_path = self.temp_control_project()
        evidence = root / "docs/evidence.md"
        evidence.write_text(evidence.read_text(encoding="utf-8") + "追记。",
                            encoding="utf-8")
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_INPUT_DRIFT", codes(receipt))

    def test_control_id_mismatch_is_rejected(self):
        root, profile_path = self.temp_control_project(mutate={"control_id": "someone-else"})
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_ID_MISMATCH", codes(receipt))

    def test_control_type_mismatch_is_rejected(self):
        root, profile_path = self.temp_control_project(
            mutate={"control_type": "positive", "expected_outcome": "passed",
                    "actual_outcome": "passed"})
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_TYPE_MISMATCH", codes(receipt))

    def test_missing_execution_binding_is_incomplete(self):
        root, profile_path = self.temp_control_project(mutate={"execution_identity": ""})
        receipt = gv.evaluate(profile_path, root)
        self.assertIn("CONTROL_BINDING_INCOMPLETE", codes(receipt))

    def test_negative_role_with_passed_expectation_is_rejected(self):
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "role-expect",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "c.json", "expect": "passed", "role": "negative"}],
                   "gates": [{"id": "g", "checks": ["c1"]}]}
        with self.assertRaisesRegex(gv.ProfileError, "requires expect 'detected'"):
            gv.validate_profile(profile)

    def test_positive_role_with_detected_expectation_is_rejected(self):
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "role-expect2",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "c.json", "expect": "detected", "role": "positive"}],
                   "gates": [{"id": "g", "checks": ["c1"]}]}
        with self.assertRaisesRegex(gv.ProfileError, "requires expect 'passed'"):
            gv.validate_profile(profile)

    def test_check_level_role_guard_fails_closed_when_validation_is_bypassed(self):
        # Defence in depth: run_check must refuse a roleless or contradictory
        # control check even if a caller reaches it without validate_profile.
        # The receipt exists, so the guard itself is the branch under assertion.
        root, _ = self.temp_control_project()
        base = {"id": "c1", "type": "control_receipt", "path": "controls/ctl.json"}
        roleless = gv.run_check({**base, "expect": "detected"}, root)
        self.assertEqual("FAIL", roleless["status"])
        self.assertEqual("CONTROL_BINDING_INCOMPLETE", roleless["code"])
        contradictory = gv.run_check({**base, "expect": "passed", "role": "negative"}, root)
        self.assertEqual("FAIL", contradictory["status"])
        self.assertEqual("CONTROL_BINDING_INCOMPLETE", contradictory["code"])
        # The roleless guard must be pinned uniquely: with expect="passed" the
        # expect guard alone would let a null control_type through.
        roleless_passed = gv.run_check({**base, "expect": "passed"}, root)
        self.assertEqual("CONTROL_BINDING_INCOMPLETE", roleless_passed["code"])
        self.assertNotEqual("PASS", roleless_passed["status"])
        valid = gv.run_check({**base, "expect": "detected", "role": "negative"}, root)
        self.assertEqual("PASS", valid["status"], msg=valid)

    def test_control_check_without_role_is_rejected(self):
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "no-role",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "c.json", "expect": "detected"}],
                   "gates": [{"id": "g", "checks": ["c1"]}]}
        with self.assertRaisesRegex(gv.ProfileError, "role"):
            gv.validate_profile(profile)

    def test_repository_without_commits_fails_closed(self):
        repo = Path(tempfile.mkdtemp()) / "proj"
        repo.mkdir(parents=True)
        self.addCleanup(lambda: subprocess.run(["rm", "-rf", str(repo.parent)]))
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        (repo / "controls").mkdir()
        (repo / "docs").mkdir()
        (repo / "docs/evidence.md").write_text("真实证据，内容充分，不是占位文本，共三十个字以上。" * 2,
                                               encoding="utf-8")
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "no-commits",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "controls/ctl.json", "expect": "detected",
                               "role": "negative"}],
                   "gates": [{"id": "g", "checks": ["c1"]}],
                   "negative_controls": [{"id": "c1", "receipt": "controls/ctl.json"}]}
        (repo / "profile.json").write_text(json.dumps(profile))
        (repo / "controls/ctl.json").write_text(
            json.dumps(self.make_receipt(repo, code_revision="0" * 40)))
        result = gv.evaluate(repo / "profile.json", repo)
        self.assertEqual("FAIL", result["overall"])
        self.assertIn("CONTROL_BINDING_INCOMPLETE", codes(result))

    def test_git_unavailable_fails_closed_not_silently_disabled(self):
        repo = Path(tempfile.mkdtemp()) / "proj"
        repo.mkdir(parents=True)
        self.addCleanup(lambda: subprocess.run(["rm", "-rf", str(repo.parent)]))
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "-c", "user.email=t@t", "-c", "user.name=t",
                        "commit", "--allow-empty", "-q", "-m", "init"], check=True)
        (repo / "controls").mkdir()
        (repo / "docs").mkdir()
        (repo / "docs/evidence.md").write_text("真实证据，内容充分，不是占位文本，共三十个字以上。" * 2,
                                               encoding="utf-8")
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "git-missing",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "controls/ctl.json", "expect": "detected",
                               "role": "negative"}],
                   "gates": [{"id": "g", "checks": ["c1"]}],
                   "negative_controls": [{"id": "c1", "receipt": "controls/ctl.json"}]}
        (repo / "profile.json").write_text(json.dumps(profile))
        (repo / "controls/ctl.json").write_text(
            json.dumps(self.make_receipt(repo, code_revision="0" * 40)))
        with unittest.mock.patch.dict(os.environ, {"PATH": "/nonexistent"}):
            result = gv.evaluate(repo / "profile.json", repo)
        self.assertEqual("FAIL", result["overall"])
        self.assertIn("CONTROL_BINDING_INCOMPLETE", codes(result))

    def test_repo_root_control_survives_only_its_own_head(self):
        repo = Path(tempfile.mkdtemp()) / "proj"
        repo.mkdir(parents=True)
        self.addCleanup(lambda: subprocess.run(["rm", "-rf", str(repo.parent)]))
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(["git", "-C", str(repo), "-c", "user.email=t@t", "-c", "user.name=t",
                        "commit", "--allow-empty", "-q", "-m", "init"], check=True)
        head = subprocess.run(["git", "-C", str(repo), "rev-parse", "HEAD"],
                              capture_output=True, text=True, check=True).stdout.strip()
        (repo / "controls").mkdir()
        (repo / "docs").mkdir()
        (repo / "docs/evidence.md").write_text("真实证据，内容充分，不是占位文本，共三十个字以上。" * 2,
                                               encoding="utf-8")
        profile = {"schema": gv.PROFILE_SCHEMA, "project": "repo-root",
                   "checks": [{"id": "c1", "type": "control_receipt",
                               "path": "controls/ctl.json", "expect": "detected",
                               "role": "negative"}],
                   "gates": [{"id": "g", "checks": ["c1"]}],
                   "negative_controls": [{"id": "c1", "receipt": "controls/ctl.json"}]}
        (repo / "profile.json").write_text(json.dumps(profile))
        for revision, expected in ((head, "PASS"), ("0" * 40, "FAIL")):
            with self.subTest(bound=revision[:8]):
                receipt = self.make_receipt(repo, code_revision=revision)
                (repo / "controls/ctl.json").write_text(json.dumps(receipt))
                result = gv.evaluate(repo / "profile.json", repo)
                self.assertEqual(expected, result["overall"], msg=result["controls"])
                if expected == "FAIL":
                    self.assertIn("CONTROL_STALE", codes(result))


if __name__ == "__main__":
    unittest.main()
