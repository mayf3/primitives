"""Technical evidence boundary checks for the local workbench reference kernel."""

import json
from pathlib import Path
import tempfile
import unittest

from domains.workbench.reference.artifact_kernel import ArtifactKernel, KernelError, version_ref
from domains.workbench.reference.trace_kernel import TraceKernel


class TechnicalEvidenceTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.kernel = ArtifactKernel(temporary.name)
        doc = self.kernel.create_artifact("document", "draft", "local", "fixture")
        self.version = self.kernel.add_version(doc["id"], b"draft", "text/plain")
        self.subject = version_ref(self.version)

    def evidence(self, result="PASS", level="TEST", **kwargs):
        return self.kernel.record_evidence(
            self.subject, "check", result, "fixture", level=level, **kwargs
        )["id"]

    def technical(self, ids, **kwargs):
        evaluation = self.kernel.compute_gates(self.subject, ids, "unrecorded", **kwargs)
        return next(g["status"] for g in evaluation["gates"]
                    if g["gate"] == "TECHNICAL_VERIFICATION")

    def test_caller_cannot_lower_test_floor(self):
        for level in ("DOC", "SRC", "TEST"):
            eid = self.evidence(level=level)
            for threshold in (None, "DOC", "SRC", "TEST"):
                with self.subTest(level=level, threshold=threshold):
                    self.assertEqual(self.technical([eid], min_evidence_level=threshold),
                                     "PASS" if level == "TEST" else "FAIL")

    def test_stricter_level_is_enforced_on_every_record(self):
        runtime = self.evidence(level="RUNTIME")
        test = self.evidence()
        self.assertEqual(self.technical([runtime], min_evidence_level="RUNTIME"), "PASS")
        self.assertEqual(self.technical([runtime, test], min_evidence_level="RUNTIME"), "FAIL")

    def test_invalid_level_is_rejected_before_recording_acceptance(self):
        ids = [self.evidence()]
        with self.assertRaises(KernelError):
            self.technical(ids, min_evidence_level="INVALID")
        with self.assertRaises(KernelError):
            self.kernel.record_acceptance(self.subject, "fixture", ids, "unrecorded",
                                          min_evidence_level="INVALID")
        self.assertEqual(self.kernel.state["acceptances"], [])

    def test_pass_cannot_mask_failed_unknown_low_or_unresolved_evidence(self):
        good = self.evidence()
        bad = [self.evidence("FAIL"), self.evidence("UNKNOWN"),
               self.evidence(level="DOC"), "ev_missing"]
        for eid in bad:
            for ids in ([good, eid], [eid, good]):
                with self.subTest(ids=ids):
                    self.assertEqual(self.technical(ids), "FAIL")

    def test_dependency_snapshot_must_match_full_version_ref(self):
        doc = self.kernel.create_artifact("document", "source", "local", "fixture")
        old, new = [version_ref(self.kernel.add_version(doc["id"], b"same", "text/plain"))
                    for _ in range(2)]
        key = f"{old['artifactId']}@{old['version']}"
        eid = self.evidence(dependencies=[old])
        self.assertEqual(self.technical([eid], current_dependencies={key: old}), "PASS")
        wrong_artifact = {**old, "artifactId": self.subject["artifactId"]}
        invalid = [None, {}, {key: new}, {key: wrong_artifact},
                   {key: {"digest": old["digest"]}}]
        for field, value in (("algorithm", "other"), ("bytes", 0), ("value", "0" * 64)):
            invalid.append({key: {**old, "digest": {**old["digest"], field: value}}})
        for snapshot in invalid:
            with self.subTest(snapshot=snapshot):
                self.assertEqual(self.technical([eid], current_dependencies=snapshot), "FAIL")

    def test_dependency_without_digest_cannot_be_registered(self):
        partial = {"artifactId": self.subject["artifactId"], "version": self.subject["version"]}
        with self.assertRaises(KernelError):
            self.evidence(dependencies=[partial])
        self.assertEqual(self.kernel.state["evidence"], [])

    def test_reloading_cannot_reassign_old_evidence_id(self):
        failed = self.evidence("FAIL")
        state = self.root / "saved.json"
        self.kernel.save(str(state))
        self.kernel = ArtifactKernel.load(str(state), content_root=str(self.root))
        passed = self.evidence()
        self.assertNotEqual(failed, passed)
        self.assertEqual(self.technical([failed]), "FAIL")
        self.assertEqual(self.technical([passed]), "PASS")

    def test_all_record_ids_survive_save_load_append(self):
        def append_records():
            k = self.kernel
            k.create_artifact("document", "draft", "copy", "fixture")
            k.add_version(self.subject["artifactId"], b"next", "text/plain")
            eid = self.evidence()
            action = "a" * 64
            decision = k.record_decision(self.subject, "tester", "HUMAN", "fixture",
                                         "APPROVE", action, "content_review", "fixture")
            k.record_grant(self.subject, action, "fixture", "tester")
            release = k.release(self.subject, decision["id"], "fixture")
            k.record_delivery(release["id"], self.subject, "fixture")
            k.record_acceptance(self.subject, "fixture", [eid], decision["id"])

        append_records()
        original = self.kernel.export_state()
        state = self.root / "saved.json"
        self.kernel.save(str(state))
        self.kernel = ArtifactKernel.load(str(state), content_root=str(self.root))
        append_records()
        updated = self.kernel.export_state()
        for name in ("artifacts", "versions", "evidence", "decisions", "acceptances",
                     "releases", "grants", "deliveryReceipts"):
            with self.subTest(collection=name):
                rows = updated[name]
                field = {"grants": "grantId", "deliveryReceipts": "deliveryId"}.get(name, "id")
                self.assertEqual(rows[:-1], original[name])
                self.assertEqual(len({row[field] for row in rows}), len(rows))

    def test_ambiguous_evidence_id_never_selects_one_of_two_records(self):
        shared = self.evidence("FAIL")
        self.evidence()
        records = self.kernel.state["evidence"]
        records[1]["id"] = shared
        for order in ("fail-first", "pass-first"):
            with self.subTest(order=order):
                self.assertEqual(self.technical([shared]), "FAIL")
            records.reverse()

    def use_trace_kernel(self):
        self.kernel = TraceKernel(str(self.root))
        doc = self.kernel.create_artifact("document", "trace", "local", "fixture")
        self.subject = version_ref(self.kernel.add_version(doc["id"], b"trace", "text/plain"))

    def test_trace_and_acceptance_keep_the_same_single_pass_evidence(self):
        self.use_trace_kernel()
        ids = [self.evidence(), self.evidence("FAIL")]
        trace = self.root / "trace.jsonl"
        for positional in (True, False):
            with self.subTest(positional=positional):
                if positional:
                    result = self.kernel.record_acceptance(self.subject, "fixture", iter(ids), "unrecorded")
                else:
                    result = self.kernel.record_acceptance(
                        subject_ref=self.subject, criteria="fixture",
                        evidence_ids=iter(ids), decision_id="unrecorded"
                    )
                self.kernel.dump_trace(str(trace))
                last = json.loads(trace.read_text().splitlines()[-1])
                self.assertEqual(last["op"], "record_acceptance")
                self.assertEqual(last["args"]["evidence_ids"], ids)
                self.assertEqual(result["evidenceRefs"], ids)
                self.assertEqual(result["gates"][0]["status"], "FAIL")

    def test_failed_iteration_has_serializable_failure_trace_and_no_acceptance(self):
        self.use_trace_kernel()
        eid = self.evidence()

        def interrupted():
            yield eid
            raise RuntimeError("stopped before the remaining IDs arrived")

        with self.assertRaises(RuntimeError):
            self.kernel.record_acceptance(self.subject, "fixture", evidence_ids=interrupted(),
                                          decision_id="unrecorded")
        self.assertEqual(self.kernel.state["acceptances"], [])
        trace = self.root / "trace.jsonl"
        self.kernel.dump_trace(str(trace))
        last = json.loads(trace.read_text().splitlines()[-1])
        self.assertEqual(last["op"], "record_acceptance")
        self.assertIsNone(last["result"])
        self.assertTrue(last["error"])

    def test_modified_evidence_payload_fails_even_with_another_pass(self):
        ids = [self.evidence(), self.evidence(payload={"checked": 1})]
        self.assertEqual(self.technical(ids), "PASS")
        self.kernel.state["evidence"][-1]["payload"]["checked"] = 2
        self.assertEqual(self.technical(ids), "FAIL")

    def test_content_is_rechecked_even_with_no_evidence(self):
        ids = [self.evidence()]
        self.assertEqual(self.technical(ids), "PASS")
        Path(self.version["contentRef"]).write_bytes(b"other")
        self.assertEqual(self.technical(ids), "FAIL")
        self.assertEqual(self.technical([]), "FAIL")

    def test_digest_metadata_matches_actual_bytes(self):
        eid = self.evidence()
        evidence = self.kernel.state["evidence"][0]
        self.assertEqual(self.technical([eid]), "PASS")
        evidence["evidenceDigest"]["bytes"] += 1
        self.assertEqual(self.technical([eid]), "FAIL")
        # No evidence is supplied here so only the current version can block the gate.
        self.assertEqual(self.technical([]), "PASS")
        for row in (self.version, self.version["digest"]):
            row["bytes"] += 1
            # Match the stored metadata so lookup succeeds and the content check runs.
            self.subject = version_ref(self.version)
            self.assertEqual(self.technical([]), "FAIL")
            row["bytes"] -= 1
            self.subject = version_ref(self.version)
            self.assertEqual(self.technical([]), "PASS")
