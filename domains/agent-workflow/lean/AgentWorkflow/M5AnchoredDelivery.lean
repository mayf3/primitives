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

/-! ## Authoritative ancestry graph -/

/-- The authoritative delivery graph (e.g. the repository host's commit
    graph). `ancestor base head` is the *only* ancestry source; evidence's
    own claimed chain never counts. Forks are fine: many heads may descend
    from the same base. -/
structure DeliveryAuthority where
  ancestor : CommitId → CommitId → Bool

/-- Delivery evidence for one anchored delivery attempt. `claimedChain` is the
    evidence-supplied history claim; it is recorded for audit but never
    trusted for advancement. -/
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
  claimedChain : List CommitId
deriving DecidableEq, Repr

/-- Advance guard: authoritative ancestry, remote/head agreement, PR
    presence, admitted gate policy, digest agreement and tested-head
    agreement. -/
def CanAdvance (auth : DeliveryAuthority) (e : DeliveryEvidence) : Bool :=
  auth.ancestor e.requiredBase e.candidateHead
    && decide (e.observedRemoteHead = e.candidateHead)
    && decide (e.prId ≠ "")
    && gateAdmits e.gateChecksRequired e.gateChecksCandidate
    && decide (e.artifactDigest = e.testReceiptDigest)
    && decide (e.testedHead = e.candidateHead)

theorem advance_implies_required_baseline (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : CanAdvance auth e = true) :
    auth.ancestor e.requiredBase e.candidateHead = true := by
  simp only [CanAdvance, Bool.and_eq_true] at h
  exact h.1.1.1.1.1

theorem gate_revision_must_be_admitted (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : CanAdvance auth e = true) :
    gateAdmits e.gateChecksRequired e.gateChecksCandidate = true := by
  simp only [CanAdvance, Bool.and_eq_true] at h
  exact h.1.1.2

theorem tested_head_matches_under_advance (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : CanAdvance auth e = true) :
    e.testedHead = e.candidateHead := by
  simp only [CanAdvance, Bool.and_eq_true, decide_eq_true_eq] at h
  exact h.2

/-- A candidate whose authoritative graph does not contain the required base
    can never advance (the claimed chain is irrelevant). -/
theorem local_only_commit_cannot_advance (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (hmiss : auth.ancestor e.requiredBase e.candidateHead = false) :
    CanAdvance auth e = false := by
  simp [CanAdvance, hmiss]

/-- An unpushed local candidate (observed remote head differs) cannot
    advance. -/
theorem unpushed_local_commit_cannot_advance (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : e.observedRemoteHead ≠ e.candidateHead) :
    CanAdvance auth e = false := by
  simp [CanAdvance, h]

theorem pr_head_must_match_tested_head (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : e.testedHead ≠ e.candidateHead) :
    CanAdvance auth e = false := by
  simp [CanAdvance, h]

theorem digest_mismatch_cannot_advance (auth : DeliveryAuthority)
    (e : DeliveryEvidence) (h : e.artifactDigest ≠ e.testReceiptDigest) :
    CanAdvance auth e = false := by
  simp [CanAdvance, h]

/-- The demo authority graph: base 5 is an ancestor of both heads 8 and 9, so
    a legitimate development fork is allowed. -/
def demoAuthority : DeliveryAuthority :=
  { ancestor := fun b h => decide (b = 5 ∧ (h = 8 ∨ h = 9)) }

/-- Counterexample witness (class: forged chain / old-baseline false green):
    the evidence claims base 5 in its chain, but the authoritative graph does
    not know head 8 from base 5 — advancement is refused. -/
def ceOldBaseline : DeliveryEvidence :=
  { repo := "primitives", requiredBase := 5, candidateHead := 8,
    observedRemoteHead := 8, prId := "PR-39",
    gateChecksRequired := ["ci"], gateChecksCandidate := ["ci"],
    artifactDigest := 42, testReceiptDigest := 42, testedHead := 8,
    claimedChain := [8, 5] }

theorem ce_forged_chain_rejected :
    CanAdvance { ancestor := fun _ _ => false } ceOldBaseline = false := by decide

/-- Positive witness: the authoritative graph admits the anchored delivery. -/
def posAnchoredDelivery : DeliveryEvidence :=
  { repo := "primitives", requiredBase := 5, candidateHead := 8,
    observedRemoteHead := 8, prId := "PR-39",
    gateChecksRequired := ["ci", "review"],
    gateChecksCandidate := ["review", "ci", "docs"],
    artifactDigest := 42, testReceiptDigest := 42, testedHead := 8,
    claimedChain := [8, 7, 6, 5] }

theorem pos_anchored_delivery_advances :
    CanAdvance demoAuthority posAnchoredDelivery = true := by decide

/-- Fork tolerance: two heads descending from the same authoritative base both
    advance with the same guards. -/
def forkHead : DeliveryEvidence := { posAnchoredDelivery with candidateHead := 9, observedRemoteHead := 9, testedHead := 9, claimedChain := [9, 5] }

theorem fork_heads_both_advance :
    CanAdvance demoAuthority posAnchoredDelivery = true ∧
    CanAdvance demoAuthority forkHead = true := by decide

/-! ## Merged is not deployed -/

structure OpsLedgerRow where
  prMerged : Bool
  deployed : Bool
  deployedDigest : Option Digest
deriving DecidableEq, Repr

def recordMerge (r : OpsLedgerRow) : OpsLedgerRow := { r with prMerged := true }

def recordDeploy (r : OpsLedgerRow) (d : Digest) : OpsLedgerRow :=
  { r with deployed := true, deployedDigest := some d }

theorem merged_is_not_deployed (r : OpsLedgerRow) :
    (recordMerge r).prMerged = true ∧
    (recordMerge r).deployed = r.deployed ∧
    (recordMerge r).deployedDigest = r.deployedDigest := by
  exact ⟨rfl, rfl, rfl⟩

theorem ce_merged_but_undeployed :
    recordMerge ⟨false, false, none⟩ = ⟨true, false, none⟩ ∧
    (recordDeploy (recordMerge ⟨false, false, none⟩) 42) = ⟨true, true, some 42⟩ := by
  exact ⟨rfl, rfl⟩

end AgentWorkflow.M5AnchoredDelivery
