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
import AgentWorkflow.M5Evidence
import AgentWorkflow.OriginalObligation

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

/-- Bridge to the original-obligation identity: an `ObligationKey` root is the
    string form of the reused `OriginalObligation.Original.obligationId`. -/
def obligationKeyOf (o : OriginalObligation.Original) (kind : String) : ObligationKey :=
  { root := toString o.obligationId, kind := kind }

theorem obligationKey_root_preserved (o : OriginalObligation.Original) (kind : String) :
    (obligationKeyOf o kind).root = toString o.obligationId := rfl

/-- Version compatibility is the *major* contract generation; ids may drift.
    This is deliberately an equality of contract generations, not a
    `newMajor ≥ oldMajor` comparison. -/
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

/-! ## List registry with an explicitly violable invariant -/

/-- A registry can now hold several entries per root (so a violation is
    representable); uniqueness is a proof obligation, not a type trick. -/
abbrev Registry := List GovInstance

def emptyRegistry : Registry := []

def findKey? : List GovInstance → ObligationKey → Option GovInstance
  | [], _ => none
  | g :: rest, k => if g.key = k then some g else findKey? rest k

/-- Admission replaces every entry of the same root with the new active one. -/
def admitInstance (reg : Registry) (i : GovInstance) : Registry :=
  { i with active := true } :: reg.filter (fun g => !decide (g.key = i.key))

/-- Replacement keeps a single entry for root `k` with instance `g`. -/
def replaceInstance (reg : Registry) (k : ObligationKey) (g : GovInstance) : Registry :=
  g :: reg.filter (fun x => !decide (x.key = k))

/-- Active instances for one root, counted by linear recursion. -/
def activeCount : Registry → ObligationKey → Nat
  | [], _ => 0
  | g :: rest, k => (if g.active && decide (g.key = k) then 1 else 0) + activeCount rest k

/-- The violable invariant: at most one active entry per root. -/
def UniqueActive (reg : Registry) : Prop := ∀ k, activeCount reg k ≤ 1

theorem emptyRegistry_unique : UniqueActive emptyRegistry := by
  intro k
  simp [emptyRegistry, activeCount]

theorem activeCount_filter_ne_zero : ∀ (l : Registry) (k : ObligationKey),
    activeCount (l.filter (fun g => !decide (g.key = k))) k = 0 := by
  intro l
  induction l with
  | nil => intro k; rfl
  | cons g rest ih =>
    intro k
    by_cases h : g.key = k
    · have hp : (!decide (g.key = k)) = false := by simp [h]
      have hf : List.filter (fun g => !decide (g.key = k)) (g :: rest)
          = List.filter (fun g => !decide (g.key = k)) rest := by
        simp only [List.filter]
        rw [hp]
      rw [hf]
      exact ih k
    · have hp : (!decide (g.key = k)) = true := by simp [h]
      have hf : List.filter (fun g => !decide (g.key = k)) (g :: rest)
          = g :: List.filter (fun g => !decide (g.key = k)) rest := by
        simp only [List.filter]
        rw [hp]
      rw [hf]
      simp only [activeCount]
      have hpred : (g.active && decide (g.key = k)) = false := by simp [h]
      rw [hpred]
      simp [ih k]

theorem activeCount_filter_ne : ∀ (l : Registry) (k k' : ObligationKey),
    k' ≠ k →
    activeCount (l.filter (fun g => !decide (g.key = k))) k' = activeCount l k' := by
  intro l
  induction l with
  | nil => intro k k' _; rfl
  | cons g rest ih =>
    intro k k' hk
    by_cases h : g.key = k
    · have hp : (!decide (g.key = k)) = false := by simp [h]
      have hf : List.filter (fun g => !decide (g.key = k)) (g :: rest)
          = List.filter (fun g => !decide (g.key = k)) rest := by
        simp only [List.filter]
        rw [hp]
      rw [hf]
      rw [ih k k' hk]
      simp only [activeCount]
      have hk' : g.key ≠ k' := fun hc => hk (hc.symm.trans h)
      have hpred : (g.active && decide (g.key = k')) = false := by simp [hk']
      rw [hpred]
      simp
    · have hp : (!decide (g.key = k)) = true := by simp [h]
      have hf : List.filter (fun g => !decide (g.key = k)) (g :: rest)
          = g :: List.filter (fun g => !decide (g.key = k)) rest := by
        simp only [List.filter]
        rw [hp]
      rw [hf]
      simp only [activeCount]
      rw [ih k k' hk]

theorem activeCount_admit_self (reg : Registry) (i : GovInstance) :
    activeCount (admitInstance reg i) i.key = 1 := by
  simp [admitInstance, activeCount, activeCount_filter_ne_zero]

theorem activeCount_admit_other (reg : Registry) (i : GovInstance) (k : ObligationKey)
    (hne : k ≠ i.key) : activeCount (admitInstance reg i) k = activeCount reg k := by
  simp [admitInstance, activeCount, activeCount_filter_ne reg i.key k hne, hne, Ne.symm hne]

theorem activeCount_replace_self (reg : Registry) (k : ObligationKey) (g : GovInstance)
    (hg : g.active = true) (hkey : g.key = k) :
    activeCount (replaceInstance reg k g) k = 1 := by
  simp [replaceInstance, activeCount, hg, hkey, activeCount_filter_ne_zero]

theorem activeCount_replace_other (reg : Registry) (k : ObligationKey)
    (g : GovInstance) (k' : ObligationKey) (hne : k' ≠ k) (hkey : g.key = k) :
    activeCount (replaceInstance reg k g) k' = activeCount reg k' := by
  simp [replaceInstance, activeCount, activeCount_filter_ne reg k k' hne, hkey, Ne.symm hne]

theorem admitInstance_unique (reg : Registry) (i : GovInstance) (h : UniqueActive reg) :
    UniqueActive (admitInstance reg i) := by
  intro k
  by_cases hk : k = i.key
  · rw [hk, activeCount_admit_self]
    omega
  · rw [activeCount_admit_other reg i k hk]
    exact h k

theorem replaceInstance_unique (reg : Registry) (k : ObligationKey) (g : GovInstance)
    (hg : g.active = true) (hkey : g.key = k) (h : UniqueActive reg) :
    UniqueActive (replaceInstance reg k g) := by
  intro k'
  by_cases hk : k' = k
  · rw [hk, activeCount_replace_self reg k g hg hkey]
    omega
  · rw [activeCount_replace_other reg k g k' hk hkey]
    exact h k'

theorem findKey_sound : ∀ (reg : Registry) (k : ObligationKey) (g : GovInstance),
    findKey? reg k = some g → g.key = k := by
  intro reg
  induction reg with
  | nil => intro k g h; simp [findKey?] at h
  | cons x rest ih =>
    intro k g h
    by_cases hk : x.key = k
    · simp [findKey?, hk] at h
      subst h
      exact hk
    · simp only [findKey?, hk] at h
      exact ih k g h

/-- State-level root supersede on the list registry. -/
def supersedeAt (reg : Registry) (k : ObligationKey) (v : DefinitionVersion) : Registry :=
  match findKey? reg k with
  | some old => replaceInstance reg k (supersede old v)
  | none => reg

theorem supersedeAt_unique (reg : Registry) (k : ObligationKey)
    (v : DefinitionVersion) (h : UniqueActive reg) :
    UniqueActive (supersedeAt reg k v) := by
  unfold supersedeAt
  cases hslot : findKey? reg k with
  | none => simpa [hslot] using h
  | some old =>
    simp only [hslot]
    exact replaceInstance_unique reg k (supersede old v) rfl
      (findKey_sound reg k old hslot) h

theorem at_most_one_active_governance_per_root (reg : Registry) (k : ObligationKey)
    (h : UniqueActive reg) : activeCount reg k ≤ 1 :=
  h k

/-! ## Concurrent create with lost ACK -/

/-- Authoritative create: the registry decides reuse-vs-create, so a lost ACK
    cannot produce a second instance. -/
def resolveCreate (reg : Registry) (i : GovInstance) : Registry × Bool :=
  match findKey? reg i.key with
  | some existing => if existing.active then (reg, false) else (admitInstance reg i, true)
  | none => (admitInstance reg i, true)

theorem findKey_admit_self (reg : Registry) (i : GovInstance) :
    findKey? (admitInstance reg i) i.key = some { i with active := true } := by
  simp [admitInstance, findKey?]

theorem concurrent_lost_ack_creates_once (reg : Registry) (i : GovInstance)
    (hnone : findKey? reg i.key = none) :
    (resolveCreate (resolveCreate reg i).1 i).2 = false ∧
    activeCount (resolveCreate (resolveCreate reg i).1 i).1 i.key ≤ 1 := by
  have h1 : (resolveCreate reg i).1 = admitInstance reg i := by
    simp [resolveCreate, hnone]
  constructor
  · rw [h1]
    simp [resolveCreate, findKey_admit_self]
  · rw [h1]
    have h2 : (resolveCreate (admitInstance reg i) i).1 = admitInstance reg i := by
      simp [resolveCreate, findKey_admit_self]
    rw [h2, activeCount_admit_self]
    omega

theorem pos_concurrent_admitted_once :
    (resolveCreate emptyRegistry v9Inst).2 = true := rfl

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

def resolveFact (_t : FactType) (authoritative memory : Observation String) :
    Observation String :=
  if authoritative.kind = ObsKind.verified then authoritative else memory

theorem memory_cannot_override_authoritative_fact (t : FactType)
    (a m : Observation String) (hv : a.kind = ObsKind.verified) :
    (resolveFact t a m).kind = ObsKind.verified ∧
    (resolveFact t a m).src = a.src := by
  simp [resolveFact, hv]

def untrustedMemoryNote : Observation String :=
  { kind := ObsKind.verified, payload := some "open", observedAt := 5,
    src := EvidenceSource.untrustedAgentReport }

theorem ce_memory_report_not_authoritative :
    verifyProposed (ProposedEvidence.mk untrustedMemoryNote) = none := rfl

def resolveFactIn (d : String) (facts : String → Observation String) :
    Observation String := facts d

theorem domain_partition_independent (d1 d2 : String)
    (facts : String → Observation String) (_hd : d1 ≠ d2) :
    resolveFactIn d1 facts = facts d1 ∧ resolveFactIn d2 facts = facts d2 :=
  ⟨rfl, rfl⟩

end AgentWorkflow.M5Dedup
