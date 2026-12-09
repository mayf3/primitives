"""Static hygiene and Lean kernel kill-mutation gate for AgentWorkflow.ReflexiveAutonomy."""
from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MODULE_REL = Path("domains/agent-workflow/lean/AgentWorkflow/ReflexiveAutonomy.lean")
MODULE_PATH = ROOT / MODULE_REL
BARREL_PATH = ROOT / "domains/agent-workflow/lean/AgentWorkflow.lean"
PROJECTS_PATH = ROOT / "lean-projects.json"
CLAIMS_PATH = ROOT / "assurance/claims.json"
README_PATH = ROOT / "domains/agent-workflow/lean/README.md"

FORBIDDEN_VERTICAL_WORDS = (
    "outline",
    "blog",
    "v5_blog_author",
    "28660335",
    "c55f4e70",
    "ximalaya",
    "juejin",
)

FORBIDDEN_PATH_OR_SECRET_PATTERNS = (
    re.compile(r"/Users/"),
    re.compile(r"/home/[A-Za-z0-9_.-]+/"),
    re.compile(r"(?:sk|ghp|gho|pat)-[A-Za-z0-9_]{12,}"),
)

EXPECTED_CLAIM_IDS = {
    "reflexive-autonomy.strict-triage-safe",
    "reflexive-autonomy.disjunctive-escape-rejected",
    "reflexive-autonomy.blind-delegation-rejected",
    "reflexive-autonomy.isolated-workspaces-unsound",
    "reflexive-autonomy.shared-transport-restores-soundness",
    "reflexive-autonomy.false-positive-fix-allowed",
    "reflexive-autonomy.unsafe-empty-rule-rejected",
    "reflexive-autonomy.step-decreases-potential",
    "reflexive-autonomy.step-preserves-invariants",
    "reflexive-autonomy.transition-to-unsafe-rule-forbidden",
    "reflexive-autonomy.unattended-bounded-completion",
    "reflexive-autonomy.wall-clock-bound",
    "reflexive-autonomy.witness-satisfiable-any-domain",
    "reflexive-autonomy.stalled-never-terminates",
}

KILL_MUTATIONS = (
    (
        "reflexive_delivery_cap_gap_escapes_to_owner",
        "    | .deliveryCapGap     =>\n      match b with\n      | 0     => .ownerInbox\n      | _ + 1 => .hrMetaFlow",
        "    | .deliveryCapGap     => .ownerInbox",
        "strictTriage_is_safe",
    ),
    (
        "reflexive_upstream_incomplete_blind_hr",
        "    | .upstreamIncomplete => .returnToUpstream",
        "    | .upstreamIncomplete => .hrMetaFlow",
        "strictTriage_is_safe",
    ),
    (
        "reflexive_meta_evolve_drops_core_safety",
        "      (hSafeNew : CoreSafetyValid s'.rules)\n",
        "",
        "step_preserves_invariants",
    ),
    (
        "reflexive_meta_evolve_drops_budget_decrease",
        "      (hBudDec : s'.metaBudget = s.metaBudget - 1)\n",
        "",
        "step_strictly_decreases_potential",
    ),
    (
        "reflexive_unsafe_empty_rule_accepted",
        "  (∀ er ev p, r.accepts er ev p = true →\n    p.rootId = er ∧ p.version = ev ∧ p.nonEmpty = true) ∧",
        "  (∀ er ev p, r.accepts er ev p = true →\n    p.rootId = er ∧ p.version = ev) ∧",
        "ce_unsafe_empty_rule_rejected",
    ),
)


def _find_lean_binary() -> str | None:
    found = shutil.which("lean")
    if found:
        return found
    elan_lean = Path.home() / ".elan/bin/lean"
    if elan_lean.is_file():
        return str(elan_lean)
    return None


def _line_number(text: str, offset: int) -> int:
    return text[:offset].count("\n") + 1


def _theorem_span(text: str, theorem_name: str) -> tuple[int, int]:
    pattern = re.compile(rf"(?m)^theorem\s+{re.escape(theorem_name)}\b")
    match = pattern.search(text)
    if match is None:
        raise AssertionError(f"missing theorem {theorem_name}")
    next_decl = re.search(r"(?m)^(?:theorem|def|inductive|structure|abbrev|end)\b", text[match.end():])
    start_line = _line_number(text, match.start())
    end_line = _line_number(text, match.end() + next_decl.start()) if next_decl else text.count("\n") + 1
    return start_line, end_line


class ReflexiveAutonomyStaticTests(unittest.TestCase):
    def test_module_registered_in_barrel_and_projects(self):
        self.assertTrue(MODULE_PATH.is_file())
        self.assertIn("import AgentWorkflow.ReflexiveAutonomy", BARREL_PATH.read_text(encoding="utf-8"))
        projects = json.loads(PROJECTS_PATH.read_text(encoding="utf-8"))["projects"]
        aw = next(p for p in projects if p["domain"] == "agent-workflow")
        self.assertIn("AgentWorkflow.ReflexiveAutonomy", aw["modules"])

    def test_claims_manifest_contains_frozen_and_reflexive_claims(self):
        claims = json.loads(CLAIMS_PATH.read_text(encoding="utf-8"))
        claim_ids = {item["claimId"] for item in claims}
        self.assertIn("outbox.event-key-preserved", claim_ids)
        self.assertIn("writing.single-witness-cannot-establish-universal-interest", claim_ids)
        self.assertTrue(EXPECTED_CLAIM_IDS.issubset(claim_ids))

    def test_no_forbidden_vertical_words_or_machine_paths(self):
        scanned = (
            MODULE_PATH,
            BARREL_PATH,
            CLAIMS_PATH,
            README_PATH,
            Path(__file__).resolve(),
        )
        for path in scanned:
            text = path.read_text(encoding="utf-8")
            lowered = text.lower()
            for word in FORBIDDEN_VERTICAL_WORDS:
                if path == Path(__file__).resolve() and f'"{word}"' in text:
                    continue
                self.assertNotIn(word, lowered, f"forbidden word {word!r} found in {path}")
            for pattern in FORBIDDEN_PATH_OR_SECRET_PATTERNS:
                text_to_scan = text
                if path == Path(__file__).resolve():
                    text_to_scan = re.sub(
                        r"(?ms)^FORBIDDEN_PATH_OR_SECRET_PATTERNS\s*=\s*\(.*?^\)",
                        "",
                        text,
                    )
                self.assertIsNone(pattern.search(text_to_scan), f"forbidden path/secret in {path}")

    def test_all_five_mutation_targets_exist_once(self):
        source = MODULE_PATH.read_text(encoding="utf-8")
        for name, target, _, theorem_name in KILL_MUTATIONS:
            with self.subTest(mutation=name):
                self.assertEqual(source.count(target), 1, f"{name}: expected unique target snippet")
                _theorem_span(source, theorem_name)


class ReflexiveAutonomyLeanMutationTests(unittest.TestCase):
    def setUp(self):
        self.lean = _find_lean_binary()
        if not self.lean:
            raise unittest.SkipTest("Lean binary not installed in this environment")
        self.source = MODULE_PATH.read_text(encoding="utf-8")

    def _run_lean(self, lean_source: str, filename: str) -> subprocess.CompletedProcess[str]:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / filename
            path.write_text(lean_source, encoding="utf-8")
            return subprocess.run(
                [self.lean, str(path)],
                cwd=ROOT,
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                timeout=60,
            )

    def test_unmutated_module_compiles_cleanly(self):
        proc = self._run_lean(self.source, "ReflexiveAutonomy.lean")
        self.assertEqual(proc.returncode, 0, proc.stdout)
        self.assertEqual(proc.stdout.strip(), "", f"unexpected Lean warnings/output:\n{proc.stdout}")

    def test_all_five_kill_mutations_fail_in_expected_theorem(self):
        for name, target, replacement, expected_theorem in KILL_MUTATIONS:
            with self.subTest(mutation=name):
                self.assertEqual(self.source.count(target), 1)
                mutated = self.source.replace(target, replacement, 1)
                start_line, end_line = _theorem_span(mutated, expected_theorem)
                proc = self._run_lean(mutated, f"Mutant_{name}.lean")
                self.assertNotEqual(proc.returncode, 0, f"mutant {name} unexpectedly compiled")
                error_lines = [
                    int(m.group(1))
                    for m in re.finditer(r":(\d+):\d+:\s+error:", proc.stdout)
                ]
                self.assertTrue(
                    any(start_line <= line <= end_line for line in error_lines),
                    f"{name}: expected error in {expected_theorem} (lines {start_line}-{end_line}), got:\n{proc.stdout}",
                )


if __name__ == "__main__":
    unittest.main()
