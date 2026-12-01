"""Opt-in integration controls against the actual pinned, isolated Core pilot.

Set CORE_ASSUMPTION_REPOSITORIES and CORE_ASSUMPTION_CORE_REPO to local
repositories containing the fixture's Git objects. CORE_ASSUMPTION_OUTPUT may
name a new directory to retain receipts and reports; otherwise it is temporary.
These tests do not alter the source repositories or require a running service.
"""

from copy import deepcopy
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from assumption_freshness import assess_receipt, digest, run_probe
from check_core_assumption_freshness import (
    CLAIM, FIXTURE, PROBE, PROFILE, PROBE_SOURCE, RUNTIME_SOURCE,
    import_core, pilot, write_json,
)
from evidence_graph import assess
from evidence_graph_fixture import materialize


class CoreAssumptionFreshnessTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        repositories = os.environ.get("CORE_ASSUMPTION_REPOSITORIES")
        core_repo = os.environ.get("CORE_ASSUMPTION_CORE_REPO")
        if not repositories or not core_repo:
            raise unittest.SkipTest(
                "set CORE_ASSUMPTION_REPOSITORIES and CORE_ASSUMPTION_CORE_REPO "
                "to run the real isolated Core pilot")
        temporary = tempfile.TemporaryDirectory(prefix="core-input-binding-test-")
        cls.addClassCleanup(temporary.cleanup)
        cls.root = Path(temporary.name).resolve()
        cls.core = cls.root / "core"
        cls.core.mkdir()
        import_core(Path(core_repo), cls.core)
        cls.project = cls.root / "graph-project"
        materialize(FIXTURE, Path(repositories), cls.project,
                    {"dsh-agent-core": Path(core_repo)})
        cls.historical = {
            name: (cls.project / name).read_bytes()
            for name in json.loads(FIXTURE.read_bytes())["files"]
        }
        retained = os.environ.get("CORE_ASSUMPTION_OUTPUT")
        cls.output = Path(retained).resolve() if retained else cls.root / "results"
        cls.output.mkdir(parents=True, exist_ok=False)
        cls.result = pilot(SimpleNamespace(output=cls.output), cls.core, cls.project)
        write_json(cls.output / "core-assumption-freshness.json", cls.result)
        cls.contexts = json.loads((cls.output / "contexts.json").read_bytes())
        cls.scope = json.loads((cls.output / "environment.json").read_bytes())
        cls.receipts = {
            kind: json.loads((cls.output / name).read_bytes())
            for kind, name in {
                "ledger": "ledger-initial.json", "runtime": "runtime-initial.json",
                "router": "router-recovered.json",
            }.items()
        }
        cls.overlay = cls.project / "assumption-pilot.evidence.json"
        cls.original_overlay = cls.overlay.read_bytes()

    def test_real_pilot_binds_only_executable_and_entry_arguments(self):
        expected = {PROBE_SOURCE: "probe", RUNTIME_SOURCE: "runtime"}
        for kind, receipt in self.receipts.items():
            with self.subTest(kind=kind):
                context = self.contexts[kind]
                self.assertEqual(context["input_bindings"], expected)
                self.assertEqual(receipt["input_bindings"], expected)
                self.assertEqual(receipt["input_paths"], {
                    "runtime": receipt["command"][0], "probe": receipt["command"][1],
                })
                for source, name in expected.items():
                    path = Path(receipt["input_paths"][name])
                    self.assertTrue(path.is_absolute())
                    self.assertEqual(str(path.resolve()), str(path))
                    self.assertEqual(digest(path.read_bytes()),
                                     context["evidence_bindings"][source]["sha256"])
                    self.assertEqual(receipt["input_hashes"][name],
                                     context["evidence_bindings"][source]["sha256"])
                self.assertEqual(
                    assess_receipt(receipt, context, datetime.now(timezone.utc))["status"],
                    "PASS")
        runtime = self.receipts["runtime"]
        self.assertTrue(runtime["evidence"]["exact_loaded_sources"])
        self.assertEqual(runtime["evidence"]["loaded_source_count"], 3)
        self.assertEqual(runtime["evidence"]["node_executable_path_sha256"],
                         runtime["input_hashes"]["runtime"])
        self.assertEqual(self.result["router_http"], [200, 503, 200])
        self.assertEqual(self.result["snapshots"]["fresh"]["claim"], "VERIFIED")
        self.assertEqual(self.result["snapshots"]["recovered"]["claim"], "VERIFIED")
        # Only coordinates go into each report; the binary snapshot is temporary.
        self.assertTrue((self.project / "pinned-node-runtime.bin").is_file())
        self.assertFalse(list(self.output.rglob("*.bin")))

    def test_wrong_inputs_or_command_are_rejected_before_launch(self):
        receipt = self.receipts["runtime"]
        for condition in ("wrong-runtime", "wrong-probe", "wrong-command",
                          "missing-runtime", "rebound-runtime"):
            with self.subTest(condition=condition):
                context = deepcopy(self.contexts["runtime"])
                inputs = {"runtime": Path(receipt["command"][0]), "probe": self.core / PROBE}
                command = list(receipt["command"])
                other = self.core / PROFILE
                if condition == "wrong-runtime":
                    inputs["runtime"] = other
                    command[0] = str(other)
                elif condition == "wrong-probe":
                    inputs["probe"] = other
                    command[1] = str(other)
                elif condition == "wrong-command":
                    command[0] = str(other)
                elif condition == "missing-runtime":
                    inputs.pop("runtime")
                else:
                    context["input_bindings"][RUNTIME_SOURCE] = "profile"
                    inputs["profile"] = other
                    command[0] = str(other)
                with patch("assumption_freshness.subprocess.run") as child:
                    with self.assertRaises(ValueError):
                        run_probe(context, self.scope, inputs, command, cwd=self.core)
                    child.assert_not_called()

    def test_rebinding_or_removing_map_withdraws_dependent_coverage(self):
        snapshot = self.result["snapshots"]["input-binding-drift"]
        self.assertEqual(snapshot["probes"]["runtime"], "STALE")
        self.assertEqual(snapshot["claim"], "STALE")
        current = self.result["snapshots"]["recovered"]["current_probes"]["runtime"]
        receipt_before = (self.project / "runtime-initial.json").read_bytes()
        try:
            for change in ("rebind", "remove"):
                with self.subTest(change=change):
                    overlay = json.loads(self.original_overlay)
                    node = next(node for node in overlay["nodes"] if node["id"] == current)
                    context = node["probe_context"]
                    if change == "rebind":
                        context["input_bindings"][RUNTIME_SOURCE] = "another_runtime"
                    else:
                        context.pop("input_bindings")
                    write_json(self.overlay, overlay)
                    compiled = assess(self.project, self.project / ".evidence-graph")
                    graph = compiled["evidence-graph.json"]
                    self.assertEqual(graph["diagnostics"], [])
                    nodes = {node["id"]: node for node in graph["nodes"]}
                    self.assertEqual(nodes[current]["probe_assessment"]["status"], "STALE")
                    self.assertEqual(nodes[current]["probe_assessment"]["raw_status"], "PASS")
                    self.assertEqual(nodes[context["assumption_id"]]["assumption_coverage_status"],
                                     "STALE")
                    self.assertEqual(nodes[CLAIM]["evidence_status"], "STALE")
                    self.assertEqual(nodes[CLAIM]["execution_evidence_status"], "VERIFIED")
                    self.assertEqual(nodes["CORE.LEAN.KERNEL-CI"]["evidence_status"], "VERIFIED")
                    self.assertEqual((self.project / "runtime-initial.json").read_bytes(),
                                     receipt_before)
        finally:
            self.overlay.write_bytes(self.original_overlay)

    def test_historical_fixture_and_unrelated_evidence_keep_their_scope(self):
        for name, before in self.historical.items():
            with self.subTest(name=name):
                self.assertEqual((self.project / name).read_bytes(), before)
                self.assertEqual((FIXTURE.parent / name).read_bytes(), before)
        for label in self.result["snapshots"]:
            with self.subTest(snapshot=label):
                graph = json.loads((self.output / label / "evidence-graph.json").read_bytes())
                nodes = {node["id"]: node for node in graph["nodes"]}
                self.assertEqual(nodes["CORE.TEST.RECOVERY"]["evidence_status"], "VERIFIED")
                self.assertEqual(nodes["CORE.LEAN.KERNEL-CI"]["evidence_status"], "VERIFIED")
                self.assertEqual(nodes["CORE.TRACE.RESTART"]["evidence_status"], "UNKNOWN")
                self.assertTrue(all(node["evidence_status"] == "UNKNOWN"
                                    for node in nodes.values() if node["kind"] == "ACCEPTANCE"))
