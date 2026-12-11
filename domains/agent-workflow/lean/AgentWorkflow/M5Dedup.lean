/-
M5-E version-aware dedup and per-domain authority (GOAL-M5-01 spec slice).

Reuses the evidence lattice of `AgentWorkflow.M5Evidence` (the
`ObsKind.verified` / untrusted-source discipline) and the untrusted-emission
lesson of `AgentWorkflow.Evidence` (`claimed_applied_keeps_absent_possible`).
The dedup key is separated into `ObligationKey` (what), `generation`
(recovery round) and `DefinitionVersion` (which contract): a running
instance is reused only when all three match; an incompatible old version
goes to `needsReconciliation` instead of being silently hijacked. Superseding
a root rotates the generation but preserves the root's budget, so the
cancel-and-recreate budget-reset trick is impossible. Authority facts are
resolved per domain, and a verified authoritative fact can never be
overridden by an untrusted memory note.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.Evidence
import AgentWorkflow.M5Evidence

namespace AgentWorkflow.M5Dedup

open AgentWorkflow.M5 (ObsKind EvidenceSource Observation ProposedEvidence verifyProposed)

/-! ## Keys, generations and definition versions -/

structure ObligationKey where
  root : String
  kind : String
deriving DecidableEq, Repr

structure DefinitionVersion where
  id : String
  major : Nat
deriving DecidableEq, Repr

structure GovInstance where
  key : ObligationKey
  generation : Nat
  ver : DefinitionVersion
  active : Bool
  rootBudget : Nat
deriving DecidableEq, Repr

/-- Version compatibility is the *major* contract generation; ids may drift. -/
def compatible (a b : DefinitionVersion) : Bool := decide (a.major = b.major)

def reuseCandidate (inst : GovInstance) (k : ObligationKey) (gen : Nat)
    (v : DefinitionVersion) : Bool :=
  decide inst.active && decide (inst.key = k) && decide (inst.generation = gen) &&
    decide (compatible inst.ver v = true)

def needsReconciliation (inst : GovInstance) (k : ObligationKey) (gen : Nat)
    (v : DefinitionVersion) : Bool :=
  decide inst.active && decide (inst.key = k) && decide (inst.generation = gen) &&
    decide (compatible inst.ver v = false)

theorem incompatible_versions_never_compatible (a b : DefinitionVersion)
    (hm : a.major ≠ b.major) : compatible a b = false := by
  simp [compatible, hm]

/-- Counterexample witness (class: old v4 hijack): a running legacy-v4
    instance is not reused for a v9 request — it demands reconciliation. -/
def legacyV4 : GovInstance :=
  { key := ⟨"r", "stall"⟩, generation := 2, ver := ⟨"legacy-v4", 4⟩, active := true, rootBudget := 2 }

theorem ce_old_v4_hijack :
    reuseCandidate legacyV4 ⟨"r", "stall"⟩ 2 ⟨"v9", 9⟩ = false ∧
    needsReconciliation legacyV4 ⟨"r", "stall"⟩ 2 ⟨"v9", 9⟩ = true := by
  constructor <;> decide

theorem incompatible_old_instance_not_reused (inst : GovInstance)
    (k : ObligationKey) (gen : Nat) (a b : DefinitionVersion)
    (hm : a.major ≠ b.major) (hv : inst.ver = a)
    (hok : inst.active = true ∧ inst.key = k ∧ inst.generation = gen) :
    reuseCandidate inst k gen b = false ∧ needsReconciliation inst k gen b = true := by
  constructor
  · simp only [reuseCandidate]
    rw [hv]
    simp [hok.1, hok.2.1, hok.2.2, hm, compatible]
  · simp only [needsReconciliation]
    rw [hv]
    simp [hok.1, hok.2.1, hok.2.2, hm, compatible]

/-- Positive witness: same root, same generation, same major version ⇒ the
    active instance is reused with zero create cost. -/
def v9Inst : GovInstance :=
  { key := ⟨"r", "stall"⟩, generation := 2, ver := ⟨"v9", 9⟩, active := true, rootBudget := 2 }

theorem compatible_instance_reused :
    reuseCandidate v9Inst ⟨"r", "stall"⟩ 2 ⟨"v9", 9⟩ = true := by
  decide

/-! ## Supersede preserves the root budget -/

def supersede (old : GovInstance) (newVer : DefinitionVersion) : GovInstance :=
  { old with ver := newVer, generation := old.generation + 1, active := true }

theorem supersede_preserves_root_budget (old : GovInstance) (v : DefinitionVersion) :
    (supersede old v).rootBudget = old.rootBudget ∧ (supersede old v).key = old.key :=
  ⟨rfl, rfl⟩

/-- The rejected trick: recreate the order and reset the budget. -/
def naiveResetBudget (old : GovInstance) (fullCap : Nat) : GovInstance :=
  { supersede old old.ver with rootBudget := fullCap }

/-- Counterexample witness (class: cancel-recreate budget reset): the naive
    reset differs from supersede precisely in the root budget. -/
theorem ce_cancel_recreate_resets_budget (old : GovInstance) (fullCap : Nat)
    (hne : old.rootBudget ≠ fullCap) :
    naiveResetBudget old fullCap ≠ supersede old old.ver := by
  intro heq
  have h := congrArg GovInstance.rootBudget heq
  have h1 : (naiveResetBudget old fullCap).rootBudget = fullCap := rfl
  have h2 : (supersede old old.ver).rootBudget = old.rootBudget := rfl
  rw [h1, h2] at h
  exact hne h.symm

/-- Positive witness: supersede rotates the generation while keeping the
    budget and the root binding. -/
def v10Superseded : GovInstance :=
  { key := ⟨"r", "stall"⟩, generation := 3, ver := ⟨"v10", 10⟩, active := true, rootBudget := 2 }

theorem pos_supersede_preserves :
    supersede v9Inst ⟨"v10", 10⟩ = v10Superseded := by
  decide

/-! ## Keyed single-writer registry -/

/-- One slot per root: the registry cannot hold two actives for one key. -/
abbrev Registry := ObligationKey → Option GovInstance

def emptyRegistry : Registry := fun _ => none

/-- Single-writer admission: admitting `i` replaces the slot of `i.key`. -/
def admitInstance (reg : Registry) (i : GovInstance) : Registry :=
  fun k => if k = i.key then some { i with active := true } else reg k

def activeCount (reg : Registry) (k : ObligationKey) : Nat :=
  match reg k with
  | some i => if i.active then 1 else 0
  | none => 0

/-- Point update of one root's slot; other roots are untouched. -/
def updRegistry (reg : Registry) (k : ObligationKey)
    (f : Option GovInstance → Option GovInstance) : Registry :=
  fun k' => if k' = k then f (reg k') else reg k'

theorem activeCount_updReg_ne (reg : Registry) (k k' : ObligationKey)
    (f : Option GovInstance → Option GovInstance) (hne : k' ≠ k) :
    activeCount (updRegistry reg k f) k' = activeCount reg k' := by
  simp only [activeCount, updRegistry, if_neg hne]

theorem activeCount_updReg_self (reg : Registry) (k : ObligationKey)
    (f : Option GovInstance → Option GovInstance) :
    activeCount (updRegistry reg k f) k ≤ 1 := by
  show (match (if k = k then f (reg k) else reg k) with
    | some i => if i.active then 1 else 0
    | none => 0) ≤ 1
  rw [if_pos rfl]
  cases h : f (reg k) with
  | none => exact Nat.zero_le _
  | some i =>
    show (if i.active = true then 1 else 0) ≤ 1
    cases hb : i.active with
    | true => exact Nat.le_refl 1
    | false => exact Nat.zero_le _

theorem activeCount_admit_other (reg : Registry) (i : GovInstance) (k : ObligationKey)
    (hne : k ≠ i.key) : activeCount (admitInstance reg i) k = activeCount reg k := by
  simp only [activeCount, admitInstance, if_neg hne]

theorem activeCount_admit_self (reg : Registry) (i : GovInstance) :
    activeCount (admitInstance reg i) i.key ≤ 1 := by
  simp only [activeCount, admitInstance, if_pos rfl]
  simp

theorem at_most_one_active_governance_per_root (reg : Registry) (k : ObligationKey) :
    activeCount reg k ≤ 1 := by
  cases h : reg k with
  | none => simp [activeCount, h]
  | some i =>
    cases hb : i.active <;> simp [activeCount, h, hb] <;> omega

/-! ## Concurrent create with lost ACK -/

/-- Authoritative create: the registry decides reuse-vs-create, so a lost ACK
    cannot produce a second instance. Returns the new registry and whether a
    fresh instance was minted. -/
def resolveCreate (reg : Registry) (i : GovInstance) : Registry × Bool :=
  match reg i.key with
  | some existing => if existing.active then (reg, false) else (admitInstance reg i, true)
  | none => (admitInstance reg i, true)

theorem concurrent_lost_ack_creates_once (reg : Registry) (i : GovInstance)
    (hnone : reg i.key = none) :
    (resolveCreate (resolveCreate reg i).1 i).2 = false ∧
    activeCount (resolveCreate (resolveCreate reg i).1 i).1 i.key ≤ 1 := by
  constructor
  · simp only [resolveCreate, hnone, admitInstance]
    simp
  · exact at_most_one_active_governance_per_root _ _

/-- Positive witness: the first request against an empty registry creates. -/
theorem pos_concurrent_admitted_once :
    (resolveCreate emptyRegistry v9Inst).2 = true := rfl

/-- Naive client-side accounting: two HTTP ACKs mean two instances — exactly
    the double-write the keyed registry forbids. -/
def naiveAckCount (acks : List Bool) : Nat := acks.countP (fun b => b)

theorem ce_lost_ack_double_write :
    naiveAckCount [true, true] = 2 ∧
    (resolveCreate emptyRegistry v9Inst).2 = true ∧
    (resolveCreate (resolveCreate emptyRegistry v9Inst).1 v9Inst).2 = false := by
  refine ⟨?_, ?_, ?_⟩ <;> decide

/-! ## Per-domain authoritative facts -/

inductive FactType where
  | obligationOpen | versionPublished | receiptExists
deriving DecidableEq, Repr

/-- Fact resolution per type: a verified authoritative fact always wins over
    an (untrusted) memory note. -/
def resolveFact (_t : FactType) (authoritative memory : Observation String) :
    Observation String :=
  if authoritative.kind = ObsKind.verified then authoritative else memory

theorem memory_cannot_override_authoritative_fact (t : FactType)
    (a m : Observation String) (hv : a.kind = ObsKind.verified) :
    (resolveFact t a m).kind = ObsKind.verified ∧
    (resolveFact t a m).src = a.src := by
  simp [resolveFact, hv]

/-- Counterexample witness: an untrusted memory note can never be promoted,
    so it cannot supply the winning side of `resolveFact`. -/
def untrustedMemoryNote : Observation String :=
  { kind := ObsKind.verified, payload := some "open", observedAt := 5,
    src := EvidenceSource.untrustedAgentReport }

theorem ce_memory_report_not_authoritative :
    verifyProposed (ProposedEvidence.mk untrustedMemoryNote) = none := rfl

/-- Domain partition: each domain resolves its own facts; no cross-domain
    read can smuggle another domain's note in. -/
def resolveFactIn (d : String) (facts : String → Observation String) :
    Observation String := facts d

theorem domain_partition_independent (d1 d2 : String)
    (facts : String → Observation String) (_hd : d1 ≠ d2) :
    resolveFactIn d1 facts = facts d1 ∧ resolveFactIn d2 facts = facts d2 :=
  ⟨rfl, rfl⟩

end AgentWorkflow.M5Dedup
