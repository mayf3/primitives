from copy import deepcopy
from datetime import datetime, timedelta, timezone
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from assumption_freshness import (CONTEXT, assess_receipt, digest, run_probe, scope_hash)
import assumption_freshness


class AssumptionFreshnessTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.probe = self.root / "probe.py"
        self.scope = {"profile": "unit-fixture", "instance": "one"}
        self.verifier = digest(Path(assumption_freshness.__file__).read_bytes())

    def prepare_sample(self, text):
        self.probe.write_text(text, encoding="utf-8")
        self.context = {"schema_version": CONTEXT, "assumption_id": "ASM.TEST", "proposition": "Test condition",
                        "owner": "unit-tests", "probe_id": "PROBE.TEST", "ttl_seconds": 60,
                        "versions": {"spec": "s", "model": "m", "code": "c", "mapping": "map",
                                     "verifier": self.verifier, "probe": digest(self.probe.read_bytes())},
                        "environment_scope_hash": scope_hash(self.scope),
                        "failure_behavior": {"condition_false": "FAIL", "timeout": "UNKNOWN"},
                        "blind_spots": ["This is a unit fixture."],
                        "evidence_bindings": {"MODEL": {"revision": "m", "sha256": "0" * 64}}}

    def run_sample(self, text, *, timeout=3):
        self.prepare_sample(text)
        receipt = run_probe(self.context, self.scope, {"probe": self.probe},
                            [sys.executable, str(self.probe)], cwd=self.root, timeout=timeout)
        self.now = datetime.now(timezone.utc)
        return receipt

    def test_observation_and_exact_expiry(self):
        receipt = self.run_sample('print(\'{"result":"PASS","evidence":{"loaded":true}}\')')
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "PASS")
        expire = datetime.fromisoformat(receipt["expires_at"])
        self.assertEqual(assess_receipt(receipt, self.context, expire)["status"], "STALE")
        self.assertEqual(assess_receipt(receipt, self.context, self.now - timedelta(days=1))["status"], "UNKNOWN")
        self.assertEqual(receipt["status"], "PASS")

    def test_not_executed_timeout_and_arbitrary_output_are_unknown(self):
        receipt = self.run_sample("import time; time.sleep(15)", timeout=0.1)
        self.assertEqual(receipt["execution_kind"], "timeout")
        self.assertIsNone(receipt["exit_code"])
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "UNKNOWN")
        self.assertEqual(assess_receipt(None, self.context, self.now)["status"], "UNKNOWN")
        extra = 'print(\'{"result":"PASS","evidence":{"loaded":true}}\' + " "*9000)'
        receipt = self.run_sample(extra)
        self.assertEqual(receipt["evidence"], {})
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "UNKNOWN")

    def test_scope_and_all_revision_changes_retire_the_old_observation(self):
        receipt = self.run_sample('print(\'{"result":"PASS","evidence":{"loaded":true}}\')')
        for key in self.context["versions"]:
            with self.subTest(key=key):
                changed = deepcopy(self.context)
                changed["versions"][key] = "1" * 64
                self.assertEqual(assess_receipt(receipt, changed, self.now)["status"], "STALE")
        changed = {**self.context, "environment_scope_hash": scope_hash({**self.scope, "instance": "two"})}
        self.assertEqual(assess_receipt(receipt, changed, self.now)["status"], "STALE")

    def test_failure_and_malformed_status_are_distinct(self):
        receipt = self.run_sample('print(\'{"result":"FAIL","evidence":{"loaded":false}}\')\nraise SystemExit(1)')
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "FAIL")
        self.assertEqual(assess_receipt({**receipt, "status": []}, self.context, self.now)["status"], "UNKNOWN")
        self.assertEqual(assess_receipt({**receipt, "exit_code": 0}, self.context, self.now)["status"], "UNKNOWN")

    def prepare_bound_sample(self, after_read=""):
        self.artifact = self.root / "artifact A.txt"
        self.other = self.root / "artifact B.txt"
        self.artifact.write_text("intended-artifact-A", encoding="utf-8")
        self.other.write_text("actually-observed-artifact-B", encoding="utf-8")
        self.prepare_sample(
            "import hashlib, json, sys\n"
            "from pathlib import Path\n"
            "path = Path(sys.argv[1])\n"
            "observed = hashlib.sha256(path.read_bytes()).hexdigest()\n"
            'Path(__file__).with_suffix(".ran").write_text("executed")\n'
            + after_read +
            '\nprint(json.dumps({"result": "PASS", "evidence": {"artifact_digest": observed}}))\n')
        self.context["evidence_bindings"]["CODE.ARTIFACT"] = {
            "revision": "artifact-r1", "sha256": digest(self.artifact.read_bytes())}
        self.context["input_bindings"] = {"CODE.ARTIFACT": "artifact"}
        self.inputs = {"probe": self.probe, "artifact": self.artifact}
        self.command = [sys.executable, str(self.probe), str(self.artifact)]

    def run_bound_sample(self):
        receipt = run_probe(self.context, self.scope, self.inputs, self.command, cwd=self.root)
        self.now = datetime.now(timezone.utc)
        return receipt

    def test_bound_input_has_actual_bytes_and_complete_argument(self):
        self.prepare_bound_sample()
        receipt = self.run_bound_sample()
        expected = self.context["evidence_bindings"]["CODE.ARTIFACT"]["sha256"]
        self.assertEqual(receipt["evidence"]["artifact_digest"], expected)
        self.assertEqual(receipt["input_hashes"]["artifact"], expected)
        self.assertEqual(receipt["input_paths"], {"artifact": str(self.artifact)})
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "PASS")
        # Reassessment checks the historical receipt, not the live file or future instance.
        self.artifact.unlink()
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "PASS")

    def test_wrong_artifact_or_missing_input_never_executes_probe(self):
        for condition in ("wrong-artifact", "missing-input"):
            with self.subTest(condition=condition):
                self.prepare_bound_sample()
                if condition == "wrong-artifact":
                    self.inputs["artifact"] = self.other
                    self.command[-1] = str(self.other)
                else:
                    self.inputs.pop("artifact")
                with self.assertRaises(ValueError):
                    self.run_bound_sample()
                self.assertFalse(self.probe.with_suffix(".ran").exists())

    def test_bound_input_a_cannot_be_replaced_by_b_or_embedded_argument(self):
        for argument in ("other", "embedded", "relative", "unnormalized"):
            with self.subTest(argument=argument):
                self.prepare_bound_sample()
                self.command[-1] = {
                    "other": str(self.other),
                    "embedded": "--artifact=" + str(self.artifact),
                    "relative": self.artifact.name,
                    "unnormalized": str(self.root) + "/./" + self.artifact.name,
                }[argument]
                with self.assertRaises(ValueError):
                    self.run_bound_sample()
                self.assertFalse(self.probe.with_suffix(".ran").exists())

    def test_missing_or_invalid_binding_declarations_fail_closed(self):
        for declared in ({}, None, [], {"MISSING.SOURCE": "artifact"}, {"CODE.ARTIFACT": ""}):
            with self.subTest(declared=declared):
                self.prepare_bound_sample()
                self.context["input_bindings"] = declared
                with self.assertRaises(ValueError):
                    self.run_bound_sample()
                self.assertEqual(
                    assess_receipt(None, self.context, datetime.now(timezone.utc))["status"], "UNKNOWN")

    def test_added_removed_or_changed_input_binding_retires_receipt(self):
        self.prepare_bound_sample()
        receipt = self.run_bound_sample()
        changed = deepcopy(self.context)
        changed["input_bindings"]["CODE.ARTIFACT"] = "other"
        removed = {k: v for k, v in self.context.items() if k != "input_bindings"}
        legacy_receipt = {k: v for k, v in receipt.items() if k not in {"input_bindings", "input_paths"}}
        for recorded, current in ((receipt, changed), (receipt, removed), (legacy_receipt, self.context)):
            with self.subTest(current=current.get("input_bindings"), recorded=recorded.get("input_bindings")):
                result = assess_receipt(recorded, current, self.now)
                self.assertEqual(result["status"], "STALE")
                self.assertEqual(result["raw_status"], "PASS")

    def test_receipt_rechecks_mapped_digest_path_and_argument(self):
        self.prepare_bound_sample()
        receipt = self.run_bound_sample()
        for condition in ("digest-missing", "digest-mismatch", "path-missing", "path-extra",
                          "path-relative", "command-other", "command-embedded"):
            with self.subTest(condition=condition):
                changed = deepcopy(receipt)
                if condition == "digest-missing":
                    changed["input_hashes"].pop("artifact")
                elif condition == "digest-mismatch":
                    changed["input_hashes"]["artifact"] = digest(self.other.read_bytes())
                elif condition == "path-missing":
                    changed.pop("input_paths")
                elif condition == "path-extra":
                    changed["input_paths"]["unmapped"] = str(self.other)
                elif condition == "path-relative":
                    changed["input_paths"]["artifact"] = self.artifact.name
                    changed["command"][-1] = self.artifact.name
                elif condition == "command-other":
                    changed["command"][-1] = str(self.other)
                else:
                    changed["command"][-1] = "--artifact=" + str(self.artifact)
                result = assess_receipt(changed, self.context, self.now)
                self.assertEqual(result["status"], "STALE" if condition == "digest-mismatch" else "UNKNOWN")
                self.assertEqual(result["raw_status"], "PASS")

    def test_persistent_input_change_during_actual_probe_withdraws_pass(self):
        for after_read in ('path.write_text("changed during execution")', "path.unlink()"):
            with self.subTest(after_read=after_read):
                self.prepare_bound_sample(after_read)
                receipt = self.run_bound_sample()
                self.assertTrue(self.probe.with_suffix(".ran").exists())
                self.assertEqual(receipt["execution_kind"], "inputs-changed")
                self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "UNKNOWN")

    def test_bound_input_does_not_bypass_scope_check(self):
        self.prepare_bound_sample()
        wrong_scope = {**self.scope, "instance": "two"}
        with self.assertRaises(ValueError):
            run_probe(self.context, wrong_scope, self.inputs, self.command, cwd=self.root)
        receipt = self.run_bound_sample()
        receipt["environment_snapshot"] = wrong_scope
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "STALE")

    def test_legacy_context_keeps_bounded_unmapped_semantics(self):
        self.prepare_bound_sample()
        self.context.pop("input_bindings")
        self.inputs["artifact"] = self.other
        self.command[-1] = str(self.other)
        receipt = self.run_bound_sample()
        self.assertNotEqual(receipt["evidence"]["artifact_digest"],
                            self.context["evidence_bindings"]["CODE.ARTIFACT"]["sha256"])
        self.assertNotIn("input_paths", receipt)
        self.assertEqual(assess_receipt(receipt, self.context, self.now)["status"], "PASS")
