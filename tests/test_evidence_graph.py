from __future__ import annotations
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "tools" / "evidence_graph.py"
sys.path.insert(0, str(SCRIPT.parent))
import assumption_freshness as freshness
from evidence_graph import adapted_field, assess, find_symbol


def node(**value):
    return "@evidence-node " + json.dumps(value, separators=(",", ":"))


def link(source, target, relation="supports"):
    return "@evidence-link " + json.dumps({"from": source, "to": target, "relation": relation}, separators=(",", ":"))


class EvidenceGraphCompilerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "src").mkdir()
        (self.root / "spec").mkdir()

    def put(self, path, text):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
        return target

    def run_cli(self, command="validate"):
        return subprocess.run([sys.executable, str(SCRIPT), command, "--project", str(self.root)],
                              text=True, capture_output=True, timeout=10)

    def coordinate(self, name, text, revision):
        return {"path": name, "revision": revision,
                "sha256": hashlib.sha256(self.put(name, text).read_bytes()).hexdigest()}

    @staticmethod
    def binding(coordinate):
        return {k: coordinate[k] for k in ("revision", "sha256")}

    def valid_fixture(self, *, bind_test_source=True,
                      test_text="def test_apply_transition():\n    assert True\n"):
        req = self.coordinate("spec.md", "# REQ-001", "spec-r1")
        model = self.coordinate("Model.lean", "namespace Model\ntheorem t : True := trivial\nend Model",
                                "model-r1")
        code = self.coordinate("src/service.py", "def apply_transition(state, event):\n    return state\n",
                               "code-r1")
        audit = {"schema": "primitives-lean-verification/v1", "status": "PASS_CONDITIONAL_MODEL_PROOFS",
                 "lean_version": "Lean 4.19.0",
                 "commands": [{"exit_code": 0}], "theorem_axioms": {"Model.t": []},
                 "compiled_declarations": {"Model.t": {"kind": "theorem", "axioms": []}},
                 "source_sha256": {"Model.lean": model["sha256"]}}
        lean = self.coordinate("lean-receipt.json", json.dumps(audit), "model-r1")
        test_src = self.coordinate("test/test_service.py", test_text, "code-r1")
        inputs = {"MODEL-001": self.binding(model), "CODE-001": self.binding(code)}
        if bind_test_source:
            inputs["CODE.TEST-001"] = self.binding(test_src)
        executed = {"status": "PASS", "exit_code": 0,
                    "toolchain": "pytest-8",
                    "executed_at": "2026-11-28T00:00:00Z",
                    "summary": {"tests": 1, "pass": 1, "fail": 0},
                    "evidence_bindings": inputs}
        tested = self.coordinate("test-run.json", json.dumps(executed), "code-r1")
        acceptance = {"status": "PASS", "exit_code": 0, "requirement_ids": ["REQ-001"],
                      "evidence_bindings": {"REQ-001": self.binding(req)}}
        accepted = self.coordinate("acceptance.json", json.dumps(acceptance), "spec-r1")
        self.put("spec/requirements.md", "\n".join([
            node(id="REQ-001", kind="REQ", critical=True, coordinate=req),
            node(id="MODEL-001", kind="MODEL", coordinate=model),
            node(id="PROP-001", kind="PROP", critical=True),
            node(id="THM-001", kind="THM", coordinate={**model, "symbol": "Model.t"}),
            node(id="LEAN-001", kind="LEAN", coordinate=lean, evidence_state="PASS",
                 bindings={"MODEL-001": self.binding(model), "THM-001": self.binding(model)}),
            node(id="TRANS-001", kind="TRANSITION", critical=True),
            node(id="CODE-001", kind="CODE", coordinate=code),
            *([node(id="CODE.TEST-001", kind="CODE", coordinate=test_src)] if bind_test_source else []),
            node(id="MAP-001", kind="MAP", coordinate={**code, "symbol": "apply_transition"}),
            node(id="TEST-001", kind="TEST", critical=True, coordinate=tested, evidence_state="PASS",
                 bindings=inputs,
                 test_source={"path": test_src["path"], "sha256": test_src["sha256"],
                              "revision": test_src["revision"]}),
            node(id="ACC-001", kind="ACCEPTANCE", critical=True, coordinate=accepted,
                 requirement_ids=["REQ-001"], evidence_state="PASS",
                 bindings={"REQ-001": self.binding(req)}),
            link("REQ-001", "MODEL-001"), link("REQ-001", "ACC-001"), link("PROP-001", "THM-001"),
            link("LEAN-001", "THM-001"), link("LEAN-001", "MODEL-001"), link("TRANS-001", "MAP-001"),
            link("TEST-001", "MODEL-001"), link("TEST-001", "CODE-001"),
            *([link("TEST-001", "CODE.TEST-001")] if bind_test_source else []),
        ]))

    def graph_nodes(self):
        graph = json.loads((self.root / ".evidence-graph/evidence-graph.json").read_text())
        return {n["id"]: n for n in graph["nodes"]}

    def stale_codes(self):
        stale = json.loads((self.root / ".evidence-graph/stale-evidence.json").read_text())
        return {d["code"] for d in stale["items"]}

    def test_valid_graph_builds_four_derived_reports(self):
        self.valid_fixture()
        result = self.run_cli("validate")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        out = self.root / ".evidence-graph"
        for name in ("evidence-graph.json","coverage-report.json","dangling-links.json","stale-evidence.json"):
            self.assertTrue((out/name).is_file(), name)
        graph = json.loads((out/"evidence-graph.json").read_text())
        self.assertEqual(graph["schema_version"], "evidence-graph/v1")
        self.assertEqual(len(graph["nodes"]), 11)
        for identifier in ("LEAN-001", "TEST-001", "ACC-001"):
            self.assertEqual(self.graph_nodes()[identifier]["evidence_status"], "VERIFIED")

    def test_duplicate_ids_are_rejected_not_silently_overwritten(self):
        self.put("a.md", node(id="REQ-001",kind="REQ") )
        self.put("b.md", node(id="REQ-001",kind="REQ") )
        result=self.run_cli()
        self.assertNotEqual(result.returncode,0)
        graph=json.loads((self.root/".evidence-graph/evidence-graph.json").read_text())
        self.assertTrue(any(x["code"]=="DUPLICATE_ID" for x in graph["diagnostics"]))

    def test_dangling_reference_is_reported(self):
        self.put("spec/a.md", node(id="REQ-001",kind="REQ")+ "\n"+link("REQ-001","MODEL-MISSING"))
        result=self.run_cli()
        self.assertNotEqual(result.returncode,0)
        data=json.loads((self.root/".evidence-graph/dangling-links.json").read_text())
        self.assertEqual(data["items"][0]["to"],"MODEL-MISSING")

    def test_critical_requirement_without_model_or_acceptance_is_uncovered(self):
        self.put("spec/a.md", node(id="REQ-001",kind="REQ",critical=True))
        result=self.run_cli()
        self.assertNotEqual(result.returncode,0)
        data=json.loads((self.root/".evidence-graph/coverage-report.json").read_text())
        self.assertEqual(data["summary"]["requirements"]["uncovered"],["REQ-001"])

    def test_explicit_deferred_property_is_visible_but_not_called_proven(self):
        self.put("spec/a.md", node(id="PROP-001",kind="PROP",critical=True,deferred_reason="No sound abstraction yet"))
        self.assertEqual(self.run_cli().returncode,1)
        data=json.loads((self.root/".evidence-graph/coverage-report.json").read_text())
        row=data["properties"][0]
        self.assertTrue(row["deferred"])
        self.assertFalse(row["covered"])
        self.assertFalse(bool(row["theorems"]))

    def test_mapping_requires_real_file_and_declared_symbol(self):
        self.put("spec/a.md", node(id="MAP-001",kind="MAP",coordinate={"path":"src/missing.py","symbol":"run"}))
        self.assertNotEqual(self.run_cli().returncode,0)
        data=json.loads((self.root/".evidence-graph/coverage-report.json").read_text())
        self.assertFalse(data["mappings"][0]["valid"])

    def test_model_revision_mismatch_and_expired_probe_are_stale(self):
        self.put("spec/a.md", "\n".join([
            node(id="MODEL-001",kind="MODEL",revision="model-new"),
            node(id="THM-001",kind="THM",model_revision="model-old"),
            node(id="PROBE-001",kind="PROBE",executed_at="2020-01-01T00:00:00Z",ttl_seconds=1),
            link("THM-001","MODEL-001")
        ]))
        self.run_cli("build")
        data=json.loads((self.root/".evidence-graph/stale-evidence.json").read_text())
        codes={row["code"] for row in data["items"]}
        self.assertIn("MODEL_REVISION_MISMATCH",codes)
        self.assertIn("PROBE_EXPIRED",codes)

    def test_receipt_schema_is_consumed_as_derived_input(self):
        payload={"schema_version":"evidence-receipt/v1","nodes":[{"id":"TRACE-001","kind":"TRACE"}],
                 "links":[]}
        self.put("receipts/run.json",json.dumps(payload))
        self.assertEqual(self.run_cli("build").returncode,0)
        graph=json.loads((self.root/".evidence-graph/evidence-graph.json").read_text())
        self.assertIn("TRACE-001",{n["id"] for n in graph["nodes"]})

    def test_symbol_reference_in_a_comment_is_not_an_implementation(self):
        self.valid_fixture()
        self.put("src/service.py", "# def apply_transition(state, event): return state")
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertIn("SYMBOL_NOT_FOUND", self.stale_codes())

    def test_weakened_same_name_theorem_invalidates_proof(self):
        self.valid_fixture()
        self.put("Model.lean", "namespace Model\ntheorem t : True := True.intro\nend Model")
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertEqual(self.graph_nodes()["LEAN-001"]["evidence_status"], "STALE")

    def test_code_and_receipt_deletion_are_invalidations(self):
        self.valid_fixture()
        (self.root / "src/service.py").unlink()
        (self.root / "test-run.json").unlink()
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertIn("COORDINATE_FILE_MISSING", self.stale_codes())
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "STALE")

    def test_wrong_original_requirement_is_not_reusable(self):
        self.valid_fixture()
        authority = self.root / "spec/requirements.md"
        text = authority.read_text().replace(link("REQ-001", "ACC-001"), link("REQ-002", "ACC-001"))
        authority.write_text(text + "\n" + node(id="REQ-002", kind="REQ"))
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertIn("ACCEPTANCE_REQUIREMENT_MISMATCH", self.stale_codes())

    def test_unknown_execution_stays_unknown_even_with_a_pass_artifact(self):
        self.valid_fixture()
        authority = self.root / "spec/requirements.md"
        authority.write_text(authority.read_text().replace(
            '"evidence_state":"PASS","bindings":{"MODEL-001"',
            '"evidence_state":"UNKNOWN","bindings":{"MODEL-001"'))
        self.assertEqual(self.run_cli("validate").returncode, 1)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")

    def test_failed_test_cannot_be_promoted_by_selecting_a_true_field(self):
        self.valid_fixture()
        path = self.root / "test-run.json"
        previous = hashlib.sha256(path.read_bytes()).hexdigest()
        raw = json.loads(path.read_text())
        raw.update(exit_code=1)
        replacement = self.coordinate("test-run.json", json.dumps(raw), "code-r1")
        authority = self.root / "spec/requirements.md"
        authority.write_text(authority.read_text().replace(previous, replacement["sha256"]))
        self.assertEqual(self.run_cli().returncode, 1)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")

    def test_rebinding_only_descriptor_to_new_revision_does_not_rebind_native_test(self):
        self.valid_fixture()
        authority = self.root / "spec/requirements.md"
        authority.write_text(authority.read_text().replace("code-r1", "code-r2"))
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertIn("RECEIPT_BINDING_MISMATCH", self.stale_codes())

    def test_generic_observation_is_not_a_lean_audit(self):
        self.valid_fixture()
        path = self.root / "lean-receipt.json"
        previous = hashlib.sha256(path.read_bytes()).hexdigest()
        replacement = self.coordinate("lean-receipt.json", '{"status":"PASS"}', "model-r1")
        authority = self.root / "spec/requirements.md"
        authority.write_text(authority.read_text().replace(previous, replacement["sha256"]))
        self.assertEqual(self.run_cli().returncode, 1)
        self.assertEqual(self.graph_nodes()["LEAN-001"]["evidence_status"], "UNKNOWN")

    def test_materialized_fixture_without_source_map_is_invalid(self):
        self.valid_fixture()
        self.put("fixture.evidence.json", json.dumps(
            {"schema_version":"evidence-receipt/v1", "nodes":[], "links":[]}))
        self.assertEqual(self.run_cli().returncode, 1)
        self.assertEqual(self.graph_nodes()["LEAN-001"]["evidence_status"], "STALE")

    def test_removed_single_material_entry_invalidates_dependent_evidence(self):
        self.valid_fixture()
        self.put("fixture.evidence.json", json.dumps(
            {"schema_version":"evidence-receipt/v1", "nodes":[], "links":[]}))
        files = {}
        for n in self.graph_fixture_nodes():
            coordinate = n.get("coordinate")
            if coordinate and coordinate["path"] != "src/service.py":
                files[coordinate["path"]] = self.binding(coordinate)
        self.put("fixture-sources.json", json.dumps({"schema_version":"evidence-sources/v1", "files":files}))
        self.assertEqual(self.run_cli("stale").returncode, 1)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "STALE")
        self.assertIn("SOURCE_MATERIAL_UNBOUND", self.stale_codes())

    def graph_fixture_nodes(self):
        prefix = "@evidence-node "
        return [json.loads(line[len(prefix):]) for line in
                (self.root / "spec/requirements.md").read_text().splitlines()
                if line.startswith(prefix)]

    def test_stale_theorem_model_revision_withdraws_dependent_audit(self):
        self.valid_fixture()
        authority = self.root / "spec/requirements.md"
        entries = authority.read_text().splitlines()
        index = next(i for i, value in enumerate(entries) if '"id":"THM-001"' in value)
        prefix = "@evidence-node "
        theorem = json.loads(entries.pop(index)[len(prefix):])
        theorem["model_revision"] = "older-model"
        # A proof may have been indexed before its theorem.
        entries.extend([node(**theorem), link("THM-001", "MODEL-001")])
        authority.write_text("\n".join(entries))
        self.assertEqual(self.run_cli().returncode, 1)
        nodes = self.graph_nodes()
        self.assertEqual(nodes["THM-001"]["evidence_status"], "STALE")
        self.assertEqual(nodes["LEAN-001"]["evidence_status"], "STALE")
        coverage = json.loads((self.root / ".evidence-graph/coverage-report.json").read_text())
        self.assertFalse(coverage["properties"][0]["covered"])

    def probe_fixture(self, current="PROBE-NOW", include_current_context=True, latest="PASS",
                      execution_missing=False, graph_revision_change=False, scope_change=False,
                      requires=True, pointer=True, bound_input=None):
        self.valid_fixture()
        now = datetime(2025, 9, 2, 12, 0, tzinfo=timezone.utc)
        authority = self.root / "spec/requirements.md"
        existing = self.graph_fixture_nodes()
        sources = {item["id"]: item["coordinate"] for item in existing
                   if item["id"] in {"REQ-001", "MODEL-001", "MAP-001", "CODE-001"}}
        runner = Path(freshness.__file__)
        runner_hash = freshness.digest(runner.read_bytes())
        sources["VERIFIER-001"] = self.coordinate("src/review.py", runner.read_text(), runner_hash)
        sources["ASM-001"] = self.coordinate("assumptions.md", "# Scoped ledger restart", "asm-v1")
        scope = {"runtime": "isolated-r1"}
        context = {
            "schema_version": freshness.CONTEXT, "assumption_id": "ASM-001",
            "proposition": "The original ledger is readable during this scoped restart",
            "owner": "workflow-review", "probe_id": "ledger-restart",
            "versions": {**{key: sources[identifier]["revision"] for key, identifier in {
                "spec": "REQ-001", "model": "MODEL-001", "code": "CODE-001",
                "mapping": "MAP-001", "verifier": "VERIFIER-001",
            }.items()}, "probe": "a" * 64},
            "ttl_seconds": 30, "environment_scope_hash": freshness.scope_hash(scope),
            "failure_behavior": {"condition_false": "FAIL", "timeout": "UNKNOWN"},
            "blind_spots": ["power loss"], "evidence_bindings": {
                key: self.binding(coord) for key, coord in sources.items()},
        }
        if bound_input:
            context["input_bindings"] = {"CODE-001": "artifact"}
        test_prefix = "@evidence-node "
        baseline = authority.read_text().splitlines()
        for i, row in enumerate(baseline):
            if row.startswith(test_prefix):
                item = json.loads(row[len(test_prefix):])
                if item["id"] == "TEST-001":
                    baseline[i] = node(**item, required_assumption_ids=["ASM-001"])
        probe_nodes = []
        for identifier, status, at in [
            ("PROBE-OLD", "PASS", now - timedelta(seconds=1)), ("PROBE-NOW", latest, now),
        ]:
            probe = {"id": identifier, "kind": "PROBE"}
            receipt = {
                **context, "schema_version": freshness.RECEIPT, "status": status,
                "execution_kind": "observed", "observed_result": status, "exit_code": freshness.RESULT_CODES[status],
                "evidence": {"restart_readable": status == "PASS"}, "executed_at": at.isoformat(),
                "expires_at": (at + timedelta(seconds=30)).isoformat(),
                "command": ["/isolated/runtime", "/isolated/probe"],
                "input_hashes": {"probe": context["versions"]["probe"], "runner": runner_hash},
                "environment_snapshot": scope,
            }
            if bound_input:
                receipt["input_paths"] = {"artifact": "/isolated/artifact"}
                receipt["command"].append("/isolated/artifact")
                receipt["input_hashes"]["artifact"] = sources["CODE-001"]["sha256"]
                if identifier == "PROBE-NOW":
                    if bound_input == "digest-missing":
                        receipt["input_hashes"].pop("artifact")
                    elif bound_input == "digest-mismatch":
                        receipt["input_hashes"]["artifact"] = "f" * 64
                    elif bound_input == "command-other":
                        receipt["command"][-1] = "/isolated/other"
            if identifier != "PROBE-NOW" or not execution_missing:
                probe["coordinate"] = self.coordinate(f"{identifier}.json", json.dumps(receipt), "probe-run")
            if identifier != "PROBE-NOW" or include_current_context:
                probe["probe_context"] = context
                if identifier == "PROBE-NOW" and scope_change:
                    probe["probe_context"] = {**context, "environment_scope_hash": "f" * 64}
            else:
                probe.update({"evidence_state": "PASS", "executed_at": receipt["executed_at"],
                              "expires_at": receipt["expires_at"], "ttl_seconds": 30,
                              "environment_scope_hash": context["environment_scope_hash"],
                              "expected_environment_scope_hash": context["environment_scope_hash"],
                              "bindings": context["evidence_bindings"]})
            probe_nodes.append(node(**probe))
            probe_nodes.extend(link(identifier, key, "probes" if key == "ASM-001" else "measures")
                               for key in sources)
        verifier = sources["VERIFIER-001"]
        if graph_revision_change:
            verifier = {**verifier, "revision": "v2"}
        entries = baseline + [
            node(id="VERIFIER-001", kind="VERIFIER", coordinate=verifier),
            node(id="ASM-001", kind="ASSUMPTION", coordinate=sources["ASM-001"],
                 **({"current_probe_id": current} if pointer else {})),
        ] + probe_nodes
        if requires:
            entries.append(link("TEST-001", "ASM-001", "requires"))
        authority.write_text("\n".join(entries))
        return now

    def probe_report(self, now):
        reports = assess(self.root, now=now)
        graph = {n["id"]: n for n in reports["evidence-graph.json"]["nodes"]}
        coverage = reports["coverage-report.json"]
        return graph, coverage["assumptions"][0], coverage["tests"][0]

    def test_probe_coverage_and_expiry_are_independent_of_original_test_and_lean(self):
        now = self.probe_fixture()
        graph, assumption, claim = self.probe_report(now)
        self.assertTrue(assumption["covered"])
        self.assertTrue(claim["covered"])
        self.assertEqual(graph["PROBE-NOW"]["probe_assessment"]["raw_status"], "PASS")
        graph, assumption, claim = self.probe_report(now + timedelta(seconds=30))
        self.assertEqual(assumption["status"], "STALE")
        self.assertEqual(claim["status"], "STALE")
        self.assertFalse(assumption["covered"] or claim["covered"])
        self.assertEqual(graph["PROBE-NOW"]["probe_assessment"]["raw_status"], "PASS")
        self.assertEqual(graph["TEST-001"]["execution_evidence_status"], "VERIFIED")
        self.assertEqual(graph["LEAN-001"]["evidence_status"], "VERIFIED")

    def test_bound_input_assessment_controls_required_assumption_coverage(self):
        for mode, expected in (("valid", "VERIFIED"), ("digest-missing", "UNKNOWN"),
                               ("digest-mismatch", "STALE"), ("command-other", "UNKNOWN")):
            with self.subTest(mode=mode):
                now = self.probe_fixture(bound_input=mode)
                graph, assumption, claim = self.probe_report(now)
                self.assertEqual(graph["PROBE-NOW"]["probe_context"]["input_bindings"],
                                 {"CODE-001": "artifact"})
                self.assertEqual(graph["PROBE-NOW"]["probe_assessment"]["raw_status"], "PASS")
                self.assertEqual(assumption["status"], expected)
                self.assertEqual(claim["status"], expected)
                self.assertEqual(assumption["covered"], mode == "valid")
                self.assertEqual(claim["covered"], mode == "valid")
                self.assertEqual(graph["TEST-001"]["execution_evidence_status"], "VERIFIED")
                self.assertEqual(graph["LEAN-001"]["evidence_status"], "VERIFIED")

    def test_current_fail_cannot_be_hidden_by_previous_unexpired_pass(self):
        now = self.probe_fixture(latest="FAIL")
        graph, assumption, claim = self.probe_report(now)
        self.assertEqual(assumption["status"], "FAIL")
        self.assertEqual(graph["PROBE-OLD"]["evidence_status"], "UNKNOWN")
        self.assertEqual(graph["PROBE-OLD"]["probe_assessment"]["raw_status"], "PASS")
        self.assertEqual(claim["status"], "UNKNOWN")
        self.assertFalse(claim["covered"])

    def test_probe_context_or_current_receipt_missing_leaves_assumption_unknown(self):
        for condition in ({"include_current_context": False}, {"execution_missing": True}, {"pointer": False}):
            with self.subTest(condition=condition):
                now = self.probe_fixture(**condition)
                graph, assumption, claim = self.probe_report(now)
                self.assertEqual(graph["PROBE-NOW"]["evidence_status"], "UNKNOWN")
                self.assertFalse(assumption["covered"] or claim["covered"])

    def test_environment_or_verifier_drift_withdraws_coverage(self):
        for condition in ({"graph_revision_change": True}, {"scope_change": True}):
            with self.subTest(condition=condition):
                now = self.probe_fixture(**condition)
                graph, assumption, claim = self.probe_report(now)
                self.assertEqual(graph["PROBE-NOW"]["probe_assessment"]["raw_status"], "PASS")
                self.assertEqual(assumption["status"], "STALE")
                self.assertEqual(claim["status"], "STALE")

    def test_probe_dependency_without_requires_edge_withdraws_claim_only(self):
        now = self.probe_fixture(requires=False)
        _, assumption, claim = self.probe_report(now)
        self.assertTrue(assumption["covered"])
        self.assertFalse(claim["covered"])


    def test_dart_and_kotlin_call_sites_are_not_declarations(self):
        self.assertFalse(find_symbol("void wrapper() {\n  return missing();\n}", "missing", ".dart"))
        self.assertFalse(find_symbol("void wrapper() {\n  yield missing();\n}", "missing", ".dart"))
        self.assertTrue(find_symbol("Future<void> present() async {\n}", "present", ".dart"))
        self.assertFalse(find_symbol("fun wrapper() {\n  return missing();\n}", "missing", ".kt"))
        self.assertTrue(find_symbol("fun present() {\n}", "present", ".kt"))

    def test_native_core_receipt_schema_adapts_frozen_fields(self):
        receipt = {"schema": "core-model-pilot-test-run/v1",
                   "node_version": "v26.7.0", "started_at": "2026-11-27T23:34:13Z"}
        self.assertEqual(adapted_field(receipt, "toolchain", (("core-model-pilot-test-run/v1", "node_version"),)),
                         ("v26.7.0", "node_version"))
        self.assertEqual(adapted_field(receipt, "executed_at", (("core-model-pilot-test-run/v1", "started_at"),)),
                         ("2026-11-27T23:34:13Z", "started_at"))

    def test_build_id_is_stable_when_multiple_receipt_bindings_are_missing(self):
        self.valid_fixture()
        receipt_path = self.root / "test-run.json"
        receipt = json.loads(receipt_path.read_text())
        receipt["evidence_bindings"].pop("CODE-001")
        receipt_path.write_text(json.dumps(receipt), encoding="utf-8")
        outcomes = []
        for seed in ("1", "3", "7", "12", "82"):
            result = subprocess.run(
                [sys.executable, str(SCRIPT), "validate", "--project", str(self.root)],
                env={**os.environ, "PYTHONHASHSEED": seed},
                text=True, capture_output=True, timeout=10)
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
            graph = json.loads((self.root / ".evidence-graph/evidence-graph.json").read_text())
            test_node = next(n for n in graph["nodes"] if n["id"] == "TEST-001")
            outcomes.append((graph["build_id"], test_node["unverified_reasons"]))
        self.assertTrue(all(item == outcomes[0] for item in outcomes))

    def test_stale_failure_codes_report_probe_scope_mismatch(self):
        self.probe_fixture(scope_change=True)
        result = self.run_cli("validate")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        output = json.loads(result.stdout)
        self.assertIn("PROBE_STALE", output["failure_codes"]["stale"])


    def test_compiler_revision_is_recorded_and_build_id_tracks_input(self):
        self.valid_fixture()
        first = assess(self.root)["evidence-graph.json"]
        self.assertTrue(first["compiler_revision"])
        self.assertEqual(len(first["compiler_revision"]), 32)
        code = self.root / "src/service.py"
        code.write_text("def apply_transition(state, event):\n    return 'changed'\n", encoding="utf-8")
        second = assess(self.root)["evidence-graph.json"]
        self.assertNotEqual(first["build_id"], second["build_id"])

    def test_missing_toolchain_keeps_passing_test_receipt_unknown(self):
        self.valid_fixture()
        receipt_path = self.root / "test-run.json"
        receipt = json.loads(receipt_path.read_text())
        receipt.pop("toolchain")
        receipt_path.write_text(json.dumps(receipt), encoding="utf-8")
        receipt_hash = hashlib.sha256(receipt_path.read_bytes()).hexdigest()
        authority = self.root / "spec/requirements.md"
        rows = authority.read_text().splitlines()
        for index, row in enumerate(rows):
            if row.startswith("@evidence-node "):
                item = json.loads(row[len("@evidence-node "):])
                if item["id"] == "TEST-001":
                    item["coordinate"]["sha256"] = receipt_hash
                    rows[index] = node(**item)
                    break
        authority.write_text("\n".join(rows), encoding="utf-8")
        result = self.run_cli("validate")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")

    def test_missing_bound_test_source_withdraws_test_coverage(self):
        self.valid_fixture()
        source = self.root / "test/test_service.py"
        source.unlink()
        result = self.run_cli("validate")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "STALE")
        self.assertIn("TEST_SOURCE_MISSING", self.stale_codes())
        report = json.loads((self.root / ".evidence-graph/coverage-report.json").read_text())
        row = next(item for item in report["tests"] if item["id"] == "TEST-001")
        self.assertFalse(row["covered"])

    def test_missing_test_source_binding_keeps_passing_test_receipt_unknown(self):
        self.valid_fixture()
        authority = self.root / "spec/requirements.md"
        rows = authority.read_text().splitlines()
        for index, row in enumerate(rows):
            if row.startswith("@evidence-node "):
                item = json.loads(row[len("@evidence-node "):])
                if item["id"] == "TEST-001":
                    item.pop("test_source", None)
                    rows[index] = node(**item)
                    break
        authority.write_text("\n".join(rows), encoding="utf-8")
        result = self.run_cli("validate")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")


    def update_fixture_nodes(self, updates):
        authority = self.root / "spec/requirements.md"
        rows = authority.read_text().splitlines()
        for index, row in enumerate(rows):
            if row.startswith("@evidence-node "):
                item = json.loads(row[len("@evidence-node "):])
                if item["id"] in updates:
                    item.update(updates[item["id"]])
                    rows[index] = node(**item)
        authority.write_text("\n".join(rows), encoding="utf-8")

    def execute_fixture_test(self):
        test = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")
        source = self.root / test["test_source"]["path"]
        command = [sys.executable, "-B", str(source)]
        before = source.read_bytes()
        observed = subprocess.run(command, cwd=self.root, env={"PATH": os.defpath},
                                  capture_output=True, timeout=5)
        self.assertEqual(source.read_bytes(), before)
        receipt_path = self.root / test["coordinate"]["path"]
        receipt = json.loads(receipt_path.read_text())
        receipt.update(status="PASS" if observed.returncode == 0 else "FAIL",
                       exit_code=observed.returncode, command=command,
                       toolchain="Python " + sys.version.split()[0],
                       executed_at=datetime.now(timezone.utc).isoformat(),
                       summary={"tests": 1, "pass": int(observed.returncode == 0),
                                "fail": int(observed.returncode != 0)})
        current = self.coordinate(test["coordinate"]["path"], json.dumps(receipt),
                                  test["coordinate"]["revision"])
        self.update_fixture_nodes({"TEST-001": {"coordinate": current}})
        return observed

    def test_changed_test_source_cannot_reuse_unbound_historical_pass(self):
        # Audit regression: the real passing A receipt never recorded the test
        # input, then only the descriptor is updated for a failing B source.
        self.valid_fixture(bind_test_source=False, test_text="raise SystemExit(0)\n")
        source = self.root / "test/test_service.py"
        command = [sys.executable, "-B", str(source)]
        self.assertEqual(self.execute_fixture_test().returncode, 0)
        receipt_path = self.root / "test-run.json"
        original_receipt = receipt_path.read_bytes()
        changed = self.coordinate("test/test_service.py", "raise SystemExit(1)\n", "test-r2")
        self.update_fixture_nodes({"TEST-001": {"test_source": changed}})
        result = self.run_cli("validate")
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")
        self.assertEqual(receipt_path.read_bytes(), original_receipt)
        self.assertEqual(subprocess.run(command, cwd=self.root, env={"PATH": os.defpath},
                                        capture_output=True, timeout=5).returncode, 1)

    def test_bound_test_source_keeps_real_positive_and_retires_changed_source(self):
        self.valid_fixture(test_text="raise SystemExit(0)\n")
        self.assertEqual(self.execute_fixture_test().returncode, 0)
        self.assertEqual(self.run_cli("validate").returncode, 0)
        self.assertEqual(self.graph_nodes()["TEST-001"]["test_source_binding_id"], "CODE.TEST-001")
        receipt_path = self.root / "test-run.json"
        original_receipt = receipt_path.read_bytes()
        changed = self.coordinate("test/test_service.py", "raise SystemExit(1)\n", "test-r2")
        test = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")
        test["bindings"]["CODE.TEST-001"] = self.binding(changed)
        self.update_fixture_nodes({"CODE.TEST-001": {"coordinate": changed},
                                   "TEST-001": {"test_source": changed, "bindings": test["bindings"]}})
        self.assertNotEqual(self.run_cli("validate").returncode, 0)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "STALE")
        self.assertIn("RECEIPT_BINDING_MISMATCH", self.stale_codes())
        self.assertEqual(receipt_path.read_bytes(), original_receipt)

    def test_invalid_test_source_fields_cannot_verify(self):
        self.valid_fixture()
        source = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")["test_source"]
        invalid = [None, False, [], "test.py", {},
                   *[{k: v for k, v in source.items() if k != absent}
                     for absent in ("path", "sha256")],
                   *[{**source, field: value} for field, value in (
                       ("path", []), ("path", 1), ("path", ""),
                       ("revision", []), ("revision", 1), ("revision", ""),
                       ("sha256", []), ("sha256", 1), ("sha256", "invalid"))]]
        for value in invalid:
            with self.subTest(test_source=value):
                self.update_fixture_nodes({"TEST-001": {"test_source": value}})
                reports = assess(self.root)
                test = next(n for n in reports["evidence-graph.json"]["nodes"] if n["id"] == "TEST-001")
                self.assertEqual(test["evidence_status"], "UNKNOWN")
                self.assertTrue(any("test_source" in r for r in test["unverified_reasons"]))
                self.assertFalse(reports["coverage-report.json"]["tests"][0]["covered"])

    def test_test_source_revision_can_resolve_from_existing_source_manifest(self):
        self.valid_fixture()
        source = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")["test_source"]
        self.put("fixture-sources.json", json.dumps({
            "schema_version": "evidence-sources/v1",
            "files": {source["path"]: self.binding(source)}}))
        self.update_fixture_nodes({"TEST-001": {"test_source": {
            "path": source["path"], "sha256": source["sha256"]}}})
        self.assertEqual(self.run_cli("validate").returncode, 0)
        test = self.graph_nodes()["TEST-001"]
        self.assertEqual(test["evidence_status"], "VERIFIED")
        self.assertEqual(test["resolved_test_source"], source)
        self.assertEqual(test["test_source_binding_id"], "CODE.TEST-001")

    def test_missing_observed_test_source_binding_is_unknown(self):
        self.valid_fixture()
        receipt_path = self.root / "test-run.json"
        receipt = json.loads(receipt_path.read_text())
        receipt["evidence_bindings"].pop("CODE.TEST-001")
        current = self.coordinate("test-run.json", json.dumps(receipt), "code-r1")
        self.update_fixture_nodes({"TEST-001": {"coordinate": current}})
        self.assertNotEqual(self.run_cli("validate").returncode, 0)
        test = self.graph_nodes()["TEST-001"]
        self.assertEqual(test["evidence_status"], "UNKNOWN")
        self.assertIn("execution receipt omitted observed binding CODE.TEST-001", test["unverified_reasons"])

    def test_test_source_match_includes_path_and_revision_not_just_digest(self):
        for condition in ("different-path", "different-revision"):
            with self.subTest(condition=condition):
                self.valid_fixture()
                source = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")["test_source"]
                if condition == "different-path":
                    source = self.coordinate("test/other_test.py", (self.root / source["path"]).read_text(),
                                             source["revision"])
                else:
                    source = {**source, "revision": "test-r2"}
                self.update_fixture_nodes({"TEST-001": {"test_source": source}})
                self.assertNotEqual(self.run_cli("validate").returncode, 0)
                self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")

    def test_ambiguous_test_source_targets_are_unknown(self):
        self.valid_fixture()
        test = next(n for n in self.graph_fixture_nodes() if n["id"] == "TEST-001")
        source = test["test_source"]
        receipt = json.loads((self.root / "test-run.json").read_text())
        receipt["evidence_bindings"]["CODE.TEST-ALIAS"] = self.binding(source)
        current = self.coordinate("test-run.json", json.dumps(receipt), "code-r1")
        test["bindings"]["CODE.TEST-ALIAS"] = self.binding(source)
        self.update_fixture_nodes({"TEST-001": {"coordinate": current, "bindings": test["bindings"]}})
        authority = self.root / "spec/requirements.md"
        authority.write_text(authority.read_text() + "\n" + "\n".join([
            node(id="CODE.TEST-ALIAS", kind="CODE", coordinate=source),
            link("TEST-001", "CODE.TEST-ALIAS")]), encoding="utf-8")
        self.assertNotEqual(self.run_cli("validate").returncode, 0)
        self.assertEqual(self.graph_nodes()["TEST-001"]["evidence_status"], "UNKNOWN")

if __name__=="__main__":
    unittest.main()
