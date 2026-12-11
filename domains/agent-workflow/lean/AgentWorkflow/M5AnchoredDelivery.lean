/-
M5-C remote-authority anchored delivery (GOAL-M5-01 spec slice).

Domain-boundary note: `HostingAndOps` and the `CommitId`/`Digest` identifiers
live in the workbench domain (`WorkbenchArtifact`), and this repository's
layout verifier (`tools/verify_lean.py`) forbids cross-domain imports. M5-C
therefore adds an agent-workflow incremental module that mirrors the
`HostingAndOps` ledger discipline (commit ids, digests, admission gated by an
explicit approving record, not by a version number) with local `Nat` abbrevs;
the consumer-side bridge to the workbench artifact remains an implementation
obligation, exactly as the cross-domain rule requires.
`DeliveryEvidence` binds repo / requiredBase / candidateHead /
observedRemoteHead / prId / gate policy / artifactDigest / testReceiptDigest
/ testedHead / candidate chain. `CanAdvance` enforces: the candidate is a
descendant of the required base, the observed remote head matches the
candidate head, a PR id exists, the gate policy is admitted by *relation*
(check containment — never a bare version-number comparison), the tested
head equals the PR head, and the artifact digest matches the test receipt
digest. Merging is recorded separately from deployment: a merged row stays
undeployed until an explicit deploy record carries the digest.

Model-level only: no claim of code refinement or runtime verification.
-/
namespace AgentWorkflow.M5AnchoredDelivery

/-- Commit identity mirror of the workbench-domain `CommitId` (domain import
    boundary, see the module note). -/
abbrev CommitId := Nat

/-- Artifact digest mirror of the workbench-domain `Digest`. -/
abbrev Digest := Nat

/-! ## Gate policy as an admission relation, not a version number -/

/-- A candidate gate policy is admitted when it contains every required
    check — a set-containment relation, deliberately not `version ≥`. -/
def gateAdmits (required candidate : List String) : Bool :=
  required.all (fun c => decide (c ∈ candidate))

/-- Counterexample witness: a higher version number with fewer checks is
    still not admitted — version comparison would wrongly pass it. -/
theorem ce_version_number_is_not_admission :
    gateAdmits ["ci"] ["docs"] = false ∧ decide ((99 : Nat) > 1) = true := by
  constructor <;> decide

/-- Positive witness: containment of every required check admits. -/
theorem pos_gate_policy_relation :
    gateAdmits ["ci", "review"] ["review", "ci", "misc"] = true := by decide

/-! ## Delivery evidence -/

/-- Delivery evidence for one anchored delivery attempt. `candidateChain` is
    the commit history of the candidate head, newest first (it contains the
    candidate head itself). -/
structure DeliveryEvidence where
  repo : String
  requiredBase : CommitId
  candidateHead : CommitId
  observedRemoteHead : CommitId
  prId : String
  gateChecksRequired : List String
  gateChecksCandidate : List String
  artifactDigest : Digest
  testReceiptDigest : Digest
  testedHead : CommitId
  candidateChain : List CommitId
deriving DecidableEq, Repr

/-- Advance guard: baseline ancestry, remote/head agreement, PR presence,
    admitted gate policy, digest agreement and PR/tested-head agreement. -/
def CanAdvance (e : DeliveryEvidence) : Bool :=
  decide (e.requiredBase ∈ e.candidateChain)
    && decide (e.observedRemoteHead = e.candidateHead)
    && decide (e.prId ≠ "")
    && gateAdmits e.gateChecksRequired e.gateChecksCandidate
    && decide (e.artifactDigest = e.testReceiptDigest)
    && decide (e.testedHead = e.candidateHead)

theorem advance_implies_required_baseline (e : DeliveryEvidence)
    (h : CanAdvance e = true) : e.requiredBase ∈ e.candidateChain := by
  simp only [CanAdvance, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.1.1.1.1.1

theorem gate_revision_must_be_admitted (e : DeliveryEvidence)
    (h : CanAdvance e = true) :
    gateAdmits e.gateChecksRequired e.gateChecksCandidate = true := by
  simp only [CanAdvance, Bool.and_eq_true] at h
  exact h.1.1.2

theorem tested_head_matches_under_advance (e : DeliveryEvidence)
    (h : CanAdvance e = true) : e.testedHead = e.candidateHead := by
  simp only [CanAdvance, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.2

/-- General counterexample guard: a candidate whose history does not contain
    the required base can never advance. -/
theorem local_only_commit_cannot_advance (e : DeliveryEvidence)
    (hmiss : ¬ (e.requiredBase ∈ e.candidateChain)) :
    CanAdvance e = false := by
  simp [CanAdvance, hmiss]

theorem pr_head_must_match_tested_head (e : DeliveryEvidence)
    (h : e.testedHead ≠ e.candidateHead) :
    CanAdvance e = false := by
  simp [CanAdvance, h]

theorem digest_mismatch_cannot_advance (e : DeliveryEvidence)
    (h : e.artifactDigest ≠ e.testReceiptDigest) :
    CanAdvance e = false := by
  simp [CanAdvance, h]

/-- Concrete counterexample witness (class: old-baseline false green): every
    signal except ancestry is green, but the chain `8 ← 6` does not contain
    the required base 5 — the advance must be refused. -/
def ceOldBaseline : DeliveryEvidence :=
  { repo := "primitives", requiredBase := 5, candidateHead := 8,
    observedRemoteHead := 8, prId := "PR-39",
    gateChecksRequired := ["ci"], gateChecksCandidate := ["ci"],
    artifactDigest := 42, testReceiptDigest := 42, testedHead := 8,
    candidateChain := [8, 6] }

theorem ce_old_baseline_false_green : CanAdvance ceOldBaseline = false := by decide

/-- Concrete positive witness: the chain descends from the required base and
    every guard agrees. -/
def posAnchoredDelivery : DeliveryEvidence :=
  { repo := "primitives", requiredBase := 5, candidateHead := 8,
    observedRemoteHead := 8, prId := "PR-39",
    gateChecksRequired := ["ci", "review"],
    gateChecksCandidate := ["review", "ci", "docs"],
    artifactDigest := 42, testReceiptDigest := 42, testedHead := 8,
    candidateChain := [8, 7, 6, 5] }

theorem pos_anchored_delivery_advances :
    CanAdvance posAnchoredDelivery = true := by decide

/-! ## Merged is not deployed -/

/-- Operations ledger row for one delivery. -/
structure OpsLedgerRow where
  prMerged : Bool
  deployed : Bool
  deployedDigest : Option Digest
deriving DecidableEq, Repr

def recordMerge (r : OpsLedgerRow) : OpsLedgerRow := { r with prMerged := true }

def recordDeploy (r : OpsLedgerRow) (d : Digest) : OpsLedgerRow :=
  { r with deployed := true, deployedDigest := some d }

/-- Merging flips only the merge flag: the merged row is still undeployed
    and carries no deployment digest until `recordDeploy` runs. -/
theorem merged_is_not_deployed (r : OpsLedgerRow) :
    (recordMerge r).prMerged = true ∧
    (recordMerge r).deployed = r.deployed ∧
    (recordMerge r).deployedDigest = r.deployedDigest := by
  exact ⟨rfl, rfl, rfl⟩

/-- Concrete counterexample witness: a merged-but-undeployed row is a
    reachable ledger state; deployment is a separate recorded step. -/
theorem ce_merged_but_undeployed :
    recordMerge ⟨false, false, none⟩ = ⟨true, false, none⟩ ∧
    (recordDeploy (recordMerge ⟨false, false, none⟩) 42) = ⟨true, true, some 42⟩ := by
  exact ⟨rfl, rfl⟩

end AgentWorkflow.M5AnchoredDelivery
