/-
M5 composed system invariant, nine counterexample classes and positive
reachable witnesses (GOAL-M5-01 spec slice, audit-fixed).

Audit fixes on top of ded2443b:
* the fifth conjunct is now the *violable* `UniqueActive` invariant over a
  list registry (a duplicated active entry is representable and refuted by
  `ce_dup_active_not_safe`), and admission/supersede prove it preserved;
* delivery advancement is anchored to the authoritative `DeliveryAuthority`
  graph carried by the state (evidence-supplied chains are not trusted);
* the human-wait and polarity witnesses follow the structured
  `EscalationWitness`, `positivePass`/`negativePass` and the assistance-case
  list of the fixed area modules.

`SystemSafe` composes the six per-area guarantees as one conjunct: only
authorized projections are retained, only well-formed human waits are open,
only anchored deliveries advanced, the create budget is respected, at most
one active governance order per root, and only verified authoritative facts
are stored. Every guarded step preserves all six conjuncts
(`step_preserves_safe`) and the initial state is safe (`init_safe`).

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.M5Evidence
import AgentWorkflow.M5Delegation
import AgentWorkflow.DecisionEligibility
import AgentWorkflow.M5AnchoredDelivery
import AgentWorkflow.WpbB3FairReconcile
import AgentWorkflow.M5Dedup

namespace AgentWorkflow.M5SystemSafe

open AgentWorkflow.M5 (Binding ReadProjection projectionAdmits ObsKind EvidenceSource
  Observation Allowed reqCapDelegatedRead effectiveCap Principal naiveFaultAlways TestIntent
  ObservedOutcome Verdict polarityVerdict negative_pass_creates_no_assistance
  positive_pass_creates_no_assistance failure_creates_one_assistance_case
  expected_rejection_is_negative_pass ce_naive_classifier_misjudges_expected_rejection)
open AgentWorkflow.DecisionEligibility (StallKind EscalationWitness WellFormed NeedsHuman
  HumanTransition goodWitness no_vacuum_human_wait well_formed_witness_has_transition
  humanWaitCardFor prior_authorization_reused technical_fault_does_not_imply_human_decision)
open AgentWorkflow.M5AnchoredDelivery (DeliveryAuthority demoAuthority DeliveryEvidence
  CanAdvance ceOldBaseline posAnchoredDelivery ce_forged_chain_rejected
  pos_anchored_delivery_advances fork_heads_both_advance unpushed_local_commit_cannot_advance
  merged_is_not_deployed)
open AgentWorkflow.WpbB3FairReconcile (Candidate Outcome scan scanTruncated admitUnderObservation
  remainingAfter remainingAfter_zero_of_le ceil_admission_bound runCycles fairStart
  fixed_head_starvation_counterexample reuse_does_not_consume_create_quota
  failed_head_does_not_block_others outcome_unknown_occupies_reserved_slot
  ce_stale_report_creates_nothing pos_fresh_observation_admits
  ce_no_service_opportunity_stalls finite_backlog_bounded_admission pos_backlog_three_budget_one)
open AgentWorkflow.M5Dedup (ObligationKey DefinitionVersion GovInstance Registry emptyRegistry
  admitInstance replaceInstance activeCount UniqueActive emptyRegistry_unique admitInstance_unique
  replaceInstance_unique supersedeAt supersedeAt_unique supersede findKey? resolveCreate v9Inst
  legacyV4 v10Superseded naiveAckCount reuseCandidate needsReconciliation
  ce_old_v4_hijack compatible_instance_reused naiveResetBudget ce_cancel_recreate_resets_budget
  pos_supersede_preserves ce_lost_ack_double_write pos_concurrent_admitted_once)

/-! ## System state -/

structure SysState where
  epoch : Nat
  now : Nat
  projections : List (ReadProjection × Nat)
  waits : List EscalationWitness
  deliveries : List DeliveryEvidence
  created : Nat
  createBudget : Nat
  facts : List (Observation String)
  registry : Registry
  authority : DeliveryAuthority

def Init : SysState :=
  { epoch := 0, now := 0, projections := [], waits := [], deliveries := [],
    created := 0, createBudget := 1, facts := [], registry := emptyRegistry,
    authority := demoAuthority }

/-- The six composed safety conjuncts:
    1. every retained projection is epoch-stamped at admission,
    2. every open human wait is well formed and needs a human,
    3. every advanced delivery passed the anchored-advance guard *against the
       state's authoritative delivery graph*,
    4. the create count is within the create budget,
    5. `UniqueActive`: at most one active governance order per root — a
       genuinely violable property of the list registry,
    6. only verified authoritative facts are stored. -/
def SystemSafe (s : SysState) : Prop :=
  (∀ x : ReadProjection × Nat, x ∈ s.projections → x.1.epoch = x.2) ∧
  (∀ w ∈ s.waits, WellFormed w = true ∧ NeedsHuman w = true) ∧
  (∀ e ∈ s.deliveries, CanAdvance s.authority e = true) ∧
  s.created ≤ s.createBudget ∧
  UniqueActive s.registry ∧
  (∀ f ∈ s.facts, f.kind = ObsKind.verified ∧ f.src = EvidenceSource.authoritative)

/-! ## Guarded system step -/

inductive SysStep where
  | disclose (p : ReadProjection)
  | openWait (w : EscalationWitness)
  | advanceDelivery (e : DeliveryEvidence)
  | createGovernance (i : GovInstance)
  | supersedeRoot (k : ObligationKey) (v : DefinitionVersion)
  | recordFact (f : Observation String)
  | tick (epoch now : Nat)

def step (s : SysState) : SysStep → SysState
  | .disclose p =>
    if projectionAdmits p s.epoch s.now then
      { s with projections := (p, s.epoch) :: s.projections }
    else s
  | .openWait w =>
    if WellFormed w = true && NeedsHuman w = true then { s with waits := w :: s.waits } else s
  | .advanceDelivery e =>
    if CanAdvance s.authority e then { s with deliveries := e :: s.deliveries } else s
  | .createGovernance i =>
    if s.created < s.createBudget && activeCount s.registry i.key = 0 then
      { s with created := s.created + 1, registry := admitInstance s.registry i }
    else s
  | .supersedeRoot k v => { s with registry := supersedeAt s.registry k v }
  | .recordFact f =>
    if f.kind = ObsKind.verified && f.src = EvidenceSource.authoritative then
      { s with facts := f :: s.facts }
    else s
  | .tick e n => { s with epoch := e, now := n }

/-- Gate rejection is identity: a guard-failing step leaves the whole system
    state untouched (counterexample rejection witness at the system level). -/
theorem step_guard_rejects_is_identity (s : SysState) (p : ReadProjection)
    (hstale : p.epoch ≠ s.epoch) :
    step s (SysStep.disclose p) = s := by
  simp [step, projectionAdmits, hstale]

/-! ## Init and single-step preservation -/

theorem init_safe : SystemSafe Init := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
  · intro x hx; simp [Init] at hx
  · intro w hw; simp [Init] at hw
  · intro e he; simp [Init] at he
  · simp [Init]
  · exact emptyRegistry_unique
  · intro f hf; simp [Init] at hf

theorem step_preserves_safe (s : SysState) (a : SysStep) (h : SystemSafe s) :
    SystemSafe (step s a) := by
  rcases h with ⟨h1, h2, h3, h4, h5, h6⟩
  cases a with
  | tick e n => exact ⟨h1, h2, h3, h4, h5, h6⟩
  | disclose p =>
    by_cases hg : projectionAdmits p s.epoch s.now = true
    · simp only [step, if_pos hg]
      refine ⟨?_, h2, h3, h4, h5, h6⟩
      intro x hx
      rcases List.mem_cons.mp hx with hx0 | hx'
      · subst hx0
        simp only [projectionAdmits, Bool.and_eq_true, decide_eq_true_eq] at hg
        exact hg.1
      · exact h1 x hx'
    · simp only [step, if_neg hg]
      exact ⟨h1, h2, h3, h4, h5, h6⟩
  | openWait w =>
    by_cases hg : WellFormed w = true && NeedsHuman w = true
    · simp only [step, if_pos hg]
      refine ⟨h1, ?_, h3, h4, h5, h6⟩
      intro w' hw'
      rcases List.mem_cons.mp hw' with hw0 | hw'
      · subst hw0
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hg
        exact hg
      · exact h2 w' hw'
    · simp only [step, if_neg hg]
      exact ⟨h1, h2, h3, h4, h5, h6⟩
  | advanceDelivery e =>
    by_cases hg : CanAdvance s.authority e = true
    · simp only [step, if_pos hg]
      refine ⟨h1, h2, ?_, h4, h5, h6⟩
      intro e' he'
      rcases List.mem_cons.mp he' with he0 | he'
      · subst he0
        exact hg
      · exact h3 e' he'
    · simp only [step, if_neg hg]
      exact ⟨h1, h2, h3, h4, h5, h6⟩
  | createGovernance i =>
    by_cases hg : s.created < s.createBudget && activeCount s.registry i.key = 0
    · simp only [step, if_pos hg]
      have hgl : s.created < s.createBudget := by
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hg
        exact hg.1
      refine ⟨h1, h2, h3, ?_, ?_, h6⟩
      · show s.created + 1 ≤ s.createBudget
        omega
      · exact admitInstance_unique s.registry i h5
    · simp only [step, if_neg hg]
      exact ⟨h1, h2, h3, h4, h5, h6⟩
  | supersedeRoot k v =>
    simp only [step]
    refine ⟨h1, h2, h3, h4, ?_, h6⟩
    exact supersedeAt_unique s.registry k v h5
  | recordFact f =>
    by_cases hg : f.kind = ObsKind.verified && f.src = EvidenceSource.authoritative
    · simp only [step, if_pos hg]
      refine ⟨h1, h2, h3, h4, h5, ?_⟩
      intro f' hf'
      rcases List.mem_cons.mp hf' with hf0 | hf'
      · subst hf0
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hg
        exact hg
      · exact h6 f' hf'
    · simp only [step, if_neg hg]
      exact ⟨h1, h2, h3, h4, h5, h6⟩

/-! ## Reachability -/

def Reachable (s : SysState) : Prop := ∃ steps : List SysStep, steps.foldl step Init = s

/-! ## Positive reachable witnesses -/

def goodProj : ReadProjection :=
  { bind := { root := "r", instanceId := "i", visitId := "v", definitionVersion := "v9", stateVersion := 3, authorityEpoch := 3 },
    digest := "d", recipient := "auditor", purpose := "audit", epoch := 3, expiresAt := 9 }

theorem pos_reachable_disclosure :
    Reachable { Init with epoch := 3, now := 1, projections := [(goodProj, 3)] } := by
  have hguard : projectionAdmits goodProj 3 1 = true := by decide
  refine ⟨[SysStep.tick 3 1, SysStep.disclose goodProj], ?_⟩
  simp [step, hguard, Init]

theorem pos_reachable_human_wait :
    Reachable { Init with waits := [goodWitness] } := by
  have hwf : WellFormed goodWitness = true := by decide
  have hnh : NeedsHuman goodWitness = true := by decide
  refine ⟨[SysStep.openWait goodWitness], ?_⟩
  simp [step, hwf, hnh, Init]

theorem pos_reachable_anchored_advance :
    Reachable { Init with deliveries := [posAnchoredDelivery] } := by
  have hcan : CanAdvance demoAuthority posAnchoredDelivery = true :=
    pos_anchored_delivery_advances
  refine ⟨[SysStep.advanceDelivery posAnchoredDelivery], ?_⟩
  simp [step, hcan, Init]

theorem pos_reachable_fair_create :
    Reachable { Init with created := 1, registry := admitInstance emptyRegistry v9Inst } := by
  have hlt : Init.created < Init.createBudget := by simp [Init]
  have hzero : activeCount emptyRegistry v9Inst.key = 0 := by
    simp [activeCount, emptyRegistry]
  refine ⟨[SysStep.createGovernance v9Inst], ?_⟩
  simp [step, hlt, hzero, Init]

/-! ## System-level counterexample witnesses -/

/-- A budget-violating state is not `SystemSafe`. -/
def badState : SysState := { Init with created := 5, createBudget := 1 }

theorem ce_bad_state_not_safe : ¬ SystemSafe badState := by
  intro h
  rcases h with ⟨_, _, _, h4, _, _⟩
  simp only [badState] at h4
  omega

/-- Counterexample state with two active entries for the same root: the fifth
    conjunct is genuinely violable, not a keyed-map tautology. -/
def dupKey : ObligationKey := ⟨"r", "dup"⟩

def dupA : GovInstance :=
  { key := dupKey, generation := 1, ver := ⟨"v9", 9⟩, active := true, rootBudget := 1 }

def dupB : GovInstance :=
  { key := dupKey, generation := 2, ver := ⟨"v9", 9⟩, active := true, rootBudget := 1 }

def dupState : SysState := { Init with registry := [dupA, dupB] }

theorem ce_dup_active_not_safe : ¬ SystemSafe dupState := by
  intro h
  rcases h with ⟨_, _, _, _, h5, _⟩
  have hc : activeCount [dupA, dupB] dupKey = 2 := by decide
  have := h5 dupKey
  simp only [dupState, Init] at this
  omega

/-! ## The nine counterexample classes and their positives -/

/-- (1) unauthorized delegated read vs. non-participant auditor. -/
theorem ce1_unauthorized_delegated_read :
    Allowed reqCapDelegatedRead (effectiveCap Principal.outsider) = false ∧
    Allowed reqCapDelegatedRead (effectiveCap Principal.globalAuditor) = true := by
  exact ⟨by decide, by decide⟩

/-- (2) expected 404 misjudged as fault (negative pass). -/
theorem ce2_expected_404_misjudged_as_fault :
    naiveFaultAlways TestIntent.mustReject ObservedOutcome.verifiedRejection
      ≠ polarityVerdict TestIntent.mustReject ObservedOutcome.verifiedRejection ∧
    polarityVerdict TestIntent.mustReject ObservedOutcome.verifiedRejection
      = Verdict.negativePass :=
  ce_naive_classifier_misjudges_expected_rejection

/-- (3) empty decision wait cannot open a human transition; the structured
    good witness can. -/
theorem ce3_empty_decision_wait :
    (∀ w : EscalationWitness, w.questionDigest = 0 → HumanTransition w → False) ∧
    Nonempty (HumanTransition goodWitness) :=
  ⟨no_vacuum_human_wait, well_formed_witness_has_transition⟩

/-- (4) forged chain / old-baseline false green vs. authoritative advance. -/
theorem ce4_old_baseline_false_green :
    CanAdvance { ancestor := fun _ _ => false } ceOldBaseline = false ∧
    CanAdvance demoAuthority posAnchoredDelivery = true :=
  ⟨ce_forged_chain_rejected, pos_anchored_delivery_advances⟩

/-- (5) concurrent create with lost ACK. -/
theorem ce5_concurrent_lost_ack :
    naiveAckCount [true, true] = 2 ∧
    (resolveCreate emptyRegistry v9Inst).2 = true :=
  ⟨ce_lost_ack_double_write.1, pos_concurrent_admitted_once⟩

/-- (6) head-of-queue infinite `reused` starvation. -/
theorem ce6_head_infinite_reused :
    (scanTruncated [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1).created = 0 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] none 2 1 1 {}).created = 1 :=
  ⟨fixed_head_starvation_counterexample.1, fixed_head_starvation_counterexample.2.2.1⟩

/-- (7) old v4 hijack vs. compatible reuse. -/
theorem ce7_old_version_hijack :
    reuseCandidate legacyV4 ⟨"r", "stall"⟩ 2 ⟨"v9", 9⟩ = false ∧
    reuseCandidate v9Inst ⟨"r", "stall"⟩ 2 ⟨"v9", 9⟩ = true :=
  ⟨ce_old_v4_hijack.1, compatible_instance_reused⟩

/-- (8) cancel-recreate budget reset vs. supersede preservation. -/
theorem ce8_cancel_recreate_budget_reset :
    ∀ (old : GovInstance) (fullCap : Nat), old.rootBudget ≠ fullCap →
      naiveResetBudget old fullCap ≠ supersede old old.ver :=
  ce_cancel_recreate_resets_budget

/-- (9) no service opportunity stalls; bounded budget drains at the scheduler
    level. -/
theorem ce9_no_service_opportunity :
    (∀ (u0 : Nat), 0 < u0 → ∀ n : Nat, remainingAfter n 0 u0 = u0) ∧
    (∀ (u0 b : Nat), 0 < b → remainingAfter ((u0 + b - 1) / b) b u0 = 0) ∧
    (∀ (u0 b : Nat), 0 < b →
      (runCycles ((u0 + b - 1) / b) (fairStart u0 b)).backlog = 0) :=
  ⟨ce_no_service_opportunity_stalls,
   fun u0 b hb => remainingAfter_zero_of_le _ b u0 hb (ceil_admission_bound u0 b hb),
   fun u0 b hb => finite_backlog_bounded_admission u0 b hb⟩

end AgentWorkflow.M5SystemSafe
