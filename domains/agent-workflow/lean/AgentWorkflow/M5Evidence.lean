/-
M5 unified evidence foundation (GOAL-M5-01 spec slice).

Reuses `AgentWorkflow.Evidence`: there, `untrustedEmission` states that an
agent report never constrains the world, and `claimed_applied_keeps_absent_possible`
shows a "claims applied" report is consistent with an absent world. This
module re-states that discipline as a typed evidence lattice: a raw report is
*proposed* evidence and must pass an explicit verification gate (verified
kind + authoritative source + nonempty payload) before it becomes *verified*
evidence. It also fixes the M5 evidence `Binding` (root / instance / visit /
definitionVersion / stateVersion / authorityEpoch), mirroring the binding
discipline of `AgentWorkflow.GovernanceRecovery.Binding` and
`AgentWorkflow.GovernanceTakeover` (original ~ root, visit ~ visit,
generation ~ authorityEpoch, effectKey ~ digest) at M5 scope.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.Evidence
import AgentWorkflow.OriginalObligation

namespace AgentWorkflow.M5

/-! ## Binding -/

/-- The M5 evidence binding: everything an authorization, projection or
    dedup decision may depend on, pinned to one authority epoch. -/
structure Binding where
  root : String
  instanceId : String
  visitId : String
  definitionVersion : String
  stateVersion : Nat
  authorityEpoch : Nat
deriving DecidableEq, Repr

/-- Bridge to the reused original-obligation identity: the M5 binding's
    root/instance/visit strings are the string forms of the
    `OriginalObligation.Original`/`Visit` identifiers. -/
def Binding.ofOriginal (o : OriginalObligation.Original) (v : OriginalObligation.Visit)
    (definitionVersion : String) (authorityEpoch : Nat) : Binding :=
  { root := toString o.obligationId, instanceId := toString o.instanceId,
    visitId := toString v.visitId, definitionVersion := definitionVersion,
    stateVersion := v.version, authorityEpoch := authorityEpoch }

theorem binding_root_instance_preserved (o : OriginalObligation.Original)
    (v : OriginalObligation.Visit) (dv : String) (e : Nat) :
    (Binding.ofOriginal o v dv e).root = toString o.obligationId ∧
    (Binding.ofOriginal o v dv e).instanceId = toString o.instanceId ∧
    (Binding.ofOriginal o v dv e).visitId = toString v.visitId :=
  ⟨rfl, rfl, rfl⟩

/-! ## Five-valued observation -/

/-- Five-valued observation kind. `Effect` in `AgentWorkflow.GovernanceTakeover`
    distinguishes `unknown | verifiedAbsent | committed`; M5 splits the
    unknown side so that "confirmed absent" and "cannot observe" are never
    conflated, and adds the two failure shapes `stale` and `conflicting`. -/
inductive ObsKind where
  | verified | confirmedAbsent | unavailable | stale | conflicting
deriving DecidableEq, Repr

theorem confirmedAbsent_ne_unavailable :
    ObsKind.confirmedAbsent ≠ ObsKind.unavailable := by decide

inductive EvidenceSource where
  | authoritative | untrustedAgentReport
deriving DecidableEq, Repr

/-- An observation carries its kind, optional payload, observation time and —
    crucially — its source. -/
structure Observation (α : Type) where
  kind : ObsKind
  payload : Option α
  observedAt : Nat
  src : EvidenceSource
deriving Repr

/-- Shape required for promotion: a verified observation from an
    authoritative source that actually carries a payload. -/
def verifiedShape (o : Observation α) : Bool :=
  decide (o.kind = .verified) && decide (o.src = .authoritative) && o.payload.isSome

/-- Proposed evidence: what an agent — trusted or not — reports. -/
structure ProposedEvidence (α : Type) where
  raw : Observation α

/-- The only promotion path from proposed to verified evidence. -/
def verifyProposed (p : ProposedEvidence α) : Option (Observation α) :=
  if verifiedShape p.raw then some p.raw else none

theorem verifyProposed_some_fields {α : Type} {p : ProposedEvidence α}
    {v : Observation α} (h : verifyProposed p = some v) :
    v.kind = ObsKind.verified ∧ v.src = EvidenceSource.authoritative ∧
      v.payload.isSome = true := by
  simp only [verifyProposed] at h
  split at h
  · rename_i hs
    simp at h
    subst h
    simp only [verifiedShape, Bool.and_eq_true, decide_eq_true_eq] at hs
    exact ⟨hs.1.1, hs.1.2, hs.2⟩
  · exact absurd h (by simp)

theorem untrusted_report_cannot_be_verified {α : Type} (o : Observation α)
    (hu : o.src = EvidenceSource.untrustedAgentReport) :
    verifyProposed ⟨o⟩ = none := by
  simp [verifyProposed, verifiedShape, hu]

/-- Reuse bridge to `AgentWorkflow.Evidence`: because
    `Evidence.claimed_applied_keeps_absent_possible` shows a `claimsApplied`
    report is consistent with an absent world, an untrusted claimsApplied
    report can never be promoted on its own report shape. -/
theorem untrusted_claimsApplied_stays_proposed
    (o : Observation Evidence.EffectWorld)
    (hu : o.src = EvidenceSource.untrustedAgentReport)
    (_hp : o.payload = some Evidence.EffectWorld.applied) :
    verifyProposed ⟨o⟩ = none :=
  untrusted_report_cannot_be_verified o hu

end AgentWorkflow.M5
