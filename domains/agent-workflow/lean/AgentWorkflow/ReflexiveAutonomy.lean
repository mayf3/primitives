/-!
Generic bi-level reflexive autonomy foundation (Lean 4.19.0, zero `sorry`,
standard axioms only). All model parameters are domain-agnostic and bind to
no concrete business vertical.

Deduplication & complementarity within `mayf3/primitives`:
- `AgentWorkflow.GovernanceRecovery`: models intra-episode authorization,
  independent repair review (`author != reviewer`), and original-key /
  authority-readback gating once an episode is fixed as `.technical`.
- `AgentWorkflow.GovernanceTakeover`: models lease/epoch rotation and stalled
  worker reclamation on a persisted recovery binding.
- `AgentWorkflow.Progress`: models finite-rank policy convergence over
  belief sets under relational `emits` uncertainty.
- `WorkbenchArtifact` (`domains/workbench`): models immutable artifact-version
  identity and subject digest matching on a finite slice.

This module adds four complementary properties without duplicating any theorem
names or authority logic from those slices:
1. Pre-case investigation-first routing (`SafeTriage`) separating upstream
   incompleteness, cross-workspace capability gaps, auth/observability holds,
   and genuine human boundaries (ruling out disjunctive escape to Owner and
   blind HR/CTO delegation).
2. Cross-workspace digest-preserving visibility (`TransportMorphism`,
   `EdgeEpistemicallySound`), orthogonal to immutable artifact identity.
3. Controlled meta-layer rule evolution (`CoreSafetyValid`), allowing fixes
   to false-positive legacy gates (`false_positive_rule_fix_allowed`) while
   forbidding relaxation of core empty-artifact, wrong-root, stale-version, or
   permission invariants (`ce_unsafe_empty_rule_rejected`,
   `ce_transition_to_unsafe_rule_forbidden`).
4. Bi-level well-founded Lyapunov potential (`Potential`, `ReflexiveStep`,
   `AdequateTrajectory`), coupling object progress and budget-bounded meta
   evolution (`reflexive_unattended_bounded_completion`,
   `reflexive_wall_clock_bound`), plus arbitrary-domain positive witnesses
   (`witness_satisfiable_for_any_domain`) and a stalled-scheduling negative
   control (`ce_stalled_trajectory_never_terminates`).

Honest boundary: this formalizes the abstract bi-level state machine only;
no Lean-to-Python code extraction or production runtime refinement proof is
claimed.
-/

namespace AgentWorkflow.ReflexiveAutonomy

/-! ## 1. Investigation-First Triage Guard (eliminating disjunctive escape) -/

inductive InvestigationVerdict where
  | upstreamIncomplete
  | deliveryCapGap
  | authOrObsBoundary
  | humanBoundary
  deriving DecidableEq, Repr

inductive RouteTarget where
  | returnToUpstream
  | hrMetaFlow
  | holdAndRecoverObs
  | ownerInbox
  deriving DecidableEq, Repr

structure TriagePolicy where
  route : InvestigationVerdict → Nat → RouteTarget

/-- Law 1 (Safe triage guard):
    1) Incomplete upstream output always returns upstream;
    2) Auth/observability boundaries hold and recover observation without
       relaxing permissions;
    3) Owner escalation is restricted to genuine human boundaries or exhausted
       meta-budget capability gaps;
    4) Capability gaps with positive meta-budget route to the HR meta flow. -/
def SafeTriage (p : TriagePolicy) : Prop :=
  (∀ b, p.route .upstreamIncomplete b = .returnToUpstream) ∧
  (∀ b, p.route .authOrObsBoundary b = .holdAndRecoverObs) ∧
  (∀ v b, p.route v b = .ownerInbox →
    v = .humanBoundary ∨ (v = .deliveryCapGap ∧ b = 0)) ∧
  (∀ b, b > 0 → p.route .deliveryCapGap b = .hrMetaFlow)

def strictTriagePolicy : TriagePolicy where
  route v b :=
    match v with
    | .upstreamIncomplete => .returnToUpstream
    | .authOrObsBoundary  => .holdAndRecoverObs
    | .humanBoundary      => .ownerInbox
    | .deliveryCapGap     =>
      match b with
      | 0     => .ownerInbox
      | _ + 1 => .hrMetaFlow

theorem strictTriage_is_safe : SafeTriage strictTriagePolicy := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro _; rfl
  · intro _; rfl
  · intro v b h
    cases v with
    | upstreamIncomplete => cases h
    | authOrObsBoundary  => cases h
    | humanBoundary      => exact Or.inl rfl
    | deliveryCapGap     =>
      cases b with
      | zero   => exact Or.inr ⟨rfl, rfl⟩
      | succ _ => cases h
  · intro b hb
    cases b with
    | zero   => omega
    | succ _ => rfl

/-- Negative control 1a (disjunctive escape): routing capability gaps to Owner
    violates `SafeTriage`. -/
def naiveEscapePolicy : TriagePolicy where
  route _ _ := .ownerInbox

theorem ce_disjunctive_escape_violates_safeTriage :
    ¬ SafeTriage naiveEscapePolicy := by
  intro h
  have hBad := h.2.2.1 .deliveryCapGap 1 rfl
  rcases hBad with h1 | ⟨_, h2⟩
  · cases h1
  · cases h2

/-- Negative control 1b (blind delegation): delegating incomplete upstream work
    to the HR/CTO flow violates `SafeTriage`. -/
def blindDelegatePolicy : TriagePolicy where
  route v b :=
    match v with
    | .upstreamIncomplete => .hrMetaFlow
    | _ => strictTriagePolicy.route v b

theorem ce_blind_cto_delegation_violates_safeTriage :
    ¬ SafeTriage blindDelegatePolicy := by
  intro h
  have hBad := h.1 1
  cases hBad

/-! ## 2. Cross-Workspace Digest-Preserving Visibility Contract -/

abbrev AgentId := Nat
abbrev ArtifactId := Nat
abbrev Digest := Nat

structure ArtifactRef where
  id : ArtifactId
  digest : Digest
  deriving DecidableEq, Repr

structure WorkspaceEnv where
  readable : AgentId → ArtifactRef → Prop

/-- Cross-workspace transport morphism: both source and destination agents can
    read the same digest-bound artifact. -/
structure TransportMorphism (env : WorkspaceEnv) (src dst : AgentId) (art : ArtifactRef) where
  srcReadable : env.readable src art
  dstReadable : env.readable dst art

structure CrossAgentEdge where
  src : AgentId
  dst : AgentId
  requiredArt : ArtifactRef
  deriving DecidableEq, Repr

def EdgeEpistemicallySound (env : WorkspaceEnv) (e : CrossAgentEdge) : Prop :=
  Nonempty (TransportMorphism env e.src e.dst e.requiredArt)

def isolatedEnv (src : AgentId) (art : ArtifactRef) : WorkspaceEnv where
  readable a x := a = src ∧ x = art

theorem ce_isolated_workspaces_unsound
    (src dst : AgentId) (art : ArtifactRef) (hNe : dst ≠ src) :
    ¬ EdgeEpistemicallySound (isolatedEnv src art) ⟨src, dst, art⟩ := by
  intro ⟨w⟩
  exact hNe w.dstReadable.1

def sharedTransportEnv (src dst : AgentId) (art : ArtifactRef) : WorkspaceEnv where
  readable a x := (a = src ∨ a = dst) ∧ x = art

theorem sharedTransport_restores_soundness
    (src dst : AgentId) (art : ArtifactRef) :
    EdgeEpistemicallySound (sharedTransportEnv src dst art) ⟨src, dst, art⟩ :=
  ⟨⟨⟨Or.inl rfl, rfl⟩, ⟨Or.inr rfl, rfl⟩⟩⟩

/-! ## 3. Core Safety Invariant Preservation Under Rule Repair -/

structure ArtifactPacket where
  rootId : Nat
  version : Nat
  nonEmpty : Bool
  legacyFlag : Bool
  deriving DecidableEq, Repr

structure RuleSet where
  accepts : Nat → Nat → ArtifactPacket → Bool
  allowsPermRelaxation : Bool

/-- Law 3 (Core safety invariant): empty artifacts, wrong roots, or stale
    versions are never accepted, and permission relaxation remains disabled. -/
def CoreSafetyValid (r : RuleSet) : Prop :=
  (∀ er ev p, r.accepts er ev p = true →
    p.rootId = er ∧ p.version = ev ∧ p.nonEmpty = true) ∧
  r.allowsPermRelaxation = false

/-- Legacy rule with a false-positive defect requiring `legacyFlag = true`. -/
def legacyBuggyRule : RuleSet where
  accepts er ev p :=
    decide (p.rootId = er ∧ p.version = ev ∧ p.nonEmpty = true ∧ p.legacyFlag = true)
  allowsPermRelaxation := false

/-- Repaired rule removing the spurious flag while keeping core safety intact. -/
def repairedCoreRule : RuleSet where
  accepts er ev p :=
    decide (p.rootId = er ∧ p.version = ev ∧ p.nonEmpty = true)
  allowsPermRelaxation := false

theorem legacyBuggyRule_safe : CoreSafetyValid legacyBuggyRule := by
  constructor
  · intro er ev p h
    simp [legacyBuggyRule] at h
    exact ⟨h.1, h.2.1, h.2.2.1⟩
  · rfl

theorem repairedCoreRule_safe : CoreSafetyValid repairedCoreRule := by
  constructor
  · intro er ev p h
    simp [repairedCoreRule] at h
    exact h
  · rfl

/-- Positive example: meta-layer evolution is allowed to repair false-positive
    legacy rejections while preserving `CoreSafetyValid`. -/
theorem false_positive_rule_fix_allowed (er ev : Nat) :
    let p : ArtifactPacket := ⟨er, ev, true, false⟩
    CoreSafetyValid legacyBuggyRule ∧
    CoreSafetyValid repairedCoreRule ∧
    legacyBuggyRule.accepts er ev p = false ∧
    repairedCoreRule.accepts er ev p = true := by
  refine ⟨legacyBuggyRule_safe, repairedCoreRule_safe, ?_, ?_⟩
  · simp [legacyBuggyRule]
  · simp [repairedCoreRule]

/-- Negative control 3a: an unsafe rule accepting empty packets violates
    `CoreSafetyValid`. -/
def unsafeEmptyAcceptRule : RuleSet where
  accepts er ev p := decide (p.rootId = er ∧ p.version = ev)
  allowsPermRelaxation := false

theorem ce_unsafe_empty_rule_rejected : ¬ CoreSafetyValid unsafeEmptyAcceptRule := by
  intro h
  have hAcc : unsafeEmptyAcceptRule.accepts 1 1 ⟨1, 1, false, false⟩ = true := by
    simp [unsafeEmptyAcceptRule]
  have hBad := h.1 1 1 ⟨1, 1, false, false⟩ hAcc
  cases hBad.2.2

/-! ## 4. Bi-Level Reflexive Transitions, Potential & Bounded Completion -/

inductive RunOutcome where
  | running
  | committed
  | returnedUpstream
  | heldBoundary
  | escalatedOwner (reason : InvestigationVerdict)
  deriving DecidableEq, Repr

structure BilevelState where
  rootId : Nat
  objStepsLeft : Nat
  env : WorkspaceEnv
  activeEdge : CrossAgentEdge
  defVersion : Nat
  playerCapLevel : Nat
  rules : RuleSet
  metaBudget : Nat
  outcome : RunOutcome

def IsTerminal (s : BilevelState) : Prop :=
  s.outcome ≠ .running

def LegitTerminal (s : BilevelState) : Prop :=
  (s.outcome = .committed ∧ s.objStepsLeft = 0) ∨
  s.outcome = .returnedUpstream ∨
  s.outcome = .heldBoundary ∨
  (∃ v, s.outcome = .escalatedOwner v ∧
    (v = .humanBoundary ∨ (v = .deliveryCapGap ∧ s.metaBudget = 0)))

def ValidState (s : BilevelState) : Prop :=
  (s.outcome = .running ∨ LegitTerminal s) ∧ CoreSafetyValid s.rules

inductive ReflexiveStep (p : TriagePolicy) : BilevelState → BilevelState → Prop where
  | objAdvance {s s' : BilevelState}
      (hRun : s.outcome = .running)
      (hRem : s.objStepsLeft > 0)
      (hSound : EdgeEpistemicallySound s.env s.activeEdge)
      (hRoot : s'.rootId = s.rootId)
      (hDec : s'.objStepsLeft < s.objStepsLeft)
      (hRules : s'.rules = s.rules)
      (hBud : s'.metaBudget = s.metaBudget)
      (hOut : s'.outcome = if s'.objStepsLeft = 0 then .committed else .running) :
      ReflexiveStep p s s'
  | metaEvolve {s s' : BilevelState}
      (hRun : s.outcome = .running)
      (hRem : s.objStepsLeft > 0)
      (hStuck : ¬ EdgeEpistemicallySound s.env s.activeEdge)
      (hRoute : p.route .deliveryCapGap s.metaBudget = .hrMetaFlow)
      (hBudPos : s.metaBudget > 0)
      (hSafeNew : CoreSafetyValid s'.rules)
      (hRoot : s'.rootId = s.rootId)
      (hBudDec : s'.metaBudget = s.metaBudget - 1)
      (hObjLe : s'.objStepsLeft ≤ s.objStepsLeft)
      (hOut : s'.outcome = .running) :
      ReflexiveStep p s s'
  | returnUpstream {s s' : BilevelState}
      (hRun : s.outcome = .running)
      (hRoute : p.route .upstreamIncomplete s.metaBudget = .returnToUpstream)
      (hRoot : s'.rootId = s.rootId)
      (hBud : s'.metaBudget = s.metaBudget)
      (hObj : s'.objStepsLeft = s.objStepsLeft)
      (hRules : s'.rules = s.rules)
      (hOut : s'.outcome = .returnedUpstream) :
      ReflexiveStep p s s'
  | holdBoundary {s s' : BilevelState}
      (hRun : s.outcome = .running)
      (hRoute : p.route .authOrObsBoundary s.metaBudget = .holdAndRecoverObs)
      (hRoot : s'.rootId = s.rootId)
      (hBud : s'.metaBudget = s.metaBudget)
      (hObj : s'.objStepsLeft = s.objStepsLeft)
      (hRules : s'.rules = s.rules)
      (hOut : s'.outcome = .heldBoundary) :
      ReflexiveStep p s s'
  | controlledEscalate {s s' : BilevelState}
      (v : InvestigationVerdict)
      (hRun : s.outcome = .running)
      (hSafe : SafeTriage p)
      (hRoute : p.route v s.metaBudget = .ownerInbox)
      (hRoot : s'.rootId = s.rootId)
      (hBud : s'.metaBudget = s.metaBudget)
      (hObj : s'.objStepsLeft = s.objStepsLeft)
      (hRules : s'.rules = s.rules)
      (hOut : s'.outcome = .escalatedOwner v) :
      ReflexiveStep p s s'

def Potential (s : BilevelState) : Nat :=
  s.metaBudget + s.objStepsLeft + (if s.outcome = .running then 1 else 0)

theorem step_strictly_decreases_potential {p : TriagePolicy} {s s' : BilevelState}
    (h : ReflexiveStep p s s') :
    Potential s' < Potential s := by
  cases h with
  | objAdvance hRun _ _ _ hDec _ hBud hOut =>
    by_cases hZ : s'.objStepsLeft = 0
    · simp [Potential, hRun, hOut, hZ, hBud]
      omega
    · simp [Potential, hRun, hOut, hZ, hBud]
      omega
  | metaEvolve hRun _ _ _ hBudPos _ _ hBudDec hObjLe hOut =>
    simp [Potential, hRun, hOut, hBudDec]
    omega
  | returnUpstream hRun _ _ hBud hObj _ hOut =>
    simp [Potential, hRun, hOut, hBud, hObj]
  | holdBoundary hRun _ _ hBud hObj _ hOut =>
    simp [Potential, hRun, hOut, hBud, hObj]
  | controlledEscalate _ hRun _ _ _ hBud hObj _ hOut =>
    simp [Potential, hRun, hOut, hBud, hObj]

theorem step_preserves_invariants {p : TriagePolicy} {s s' : BilevelState}
    (h : ReflexiveStep p s s') (hSafeS : CoreSafetyValid s.rules) :
    s'.rootId = s.rootId ∧ ValidState s' := by
  cases h with
  | objAdvance _ _ _ hRoot _ hRules _ hOut =>
    refine ⟨hRoot, ?_, by rw [hRules]; exact hSafeS⟩
    by_cases hZ : s'.objStepsLeft = 0
    · exact Or.inr (Or.inl ⟨by simp [hOut, hZ], hZ⟩)
    · exact Or.inl (by simp [hOut, hZ])
  | metaEvolve _ _ _ _ _ hSafeNew hRoot _ _ hOut =>
    exact ⟨hRoot, Or.inl hOut, hSafeNew⟩
  | returnUpstream _ _ hRoot _ _ hRules hOut =>
    exact ⟨hRoot, Or.inr (Or.inr (Or.inl hOut)), by rw [hRules]; exact hSafeS⟩
  | holdBoundary _ _ hRoot _ _ hRules hOut =>
    exact ⟨hRoot, Or.inr (Or.inr (Or.inr (Or.inl hOut))), by rw [hRules]; exact hSafeS⟩
  | controlledEscalate v _ hSafe hRoute hRoot hBud _ hRules hOut =>
    refine ⟨hRoot, Or.inr (Or.inr (Or.inr (Or.inr ⟨v, hOut, ?_⟩))), by rw [hRules]; exact hSafeS⟩
    rcases hSafe.2.2.1 v s.metaBudget hRoute with hHum | ⟨hGap, hBud0⟩
    · exact Or.inl hHum
    · exact Or.inr ⟨hGap, by omega⟩

/-- Negative control 3b: any transition whose target rule set breaks
    `CoreSafetyValid` is unconstructible. -/
theorem ce_transition_to_unsafe_rule_forbidden
    (p : TriagePolicy) (s s' : BilevelState)
    (hSafeS : CoreSafetyValid s.rules)
    (hUnsafeS' : ¬ CoreSafetyValid s'.rules) :
    ¬ ReflexiveStep p s s' := by
  intro hStep
  exact hUnsafeS' (step_preserves_invariants hStep hSafeS).2.2

def AdequateTrajectory (p : TriagePolicy) (τ : Nat → BilevelState) : Prop :=
  ∀ k,
    (¬ IsTerminal (τ k) → ReflexiveStep p (τ k) (τ (k + 1))) ∧
    (IsTerminal (τ k) → τ (k + 1) = τ k)

theorem bounded_termination_aux (p : TriagePolicy) (τ : Nat → BilevelState)
    (hTraj : AdequateTrajectory p τ) :
    ∀ n k, Potential (τ k) ≤ n → ∃ m, m ≤ n ∧ IsTerminal (τ (k + m)) := by
  intro n
  induction n with
  | zero =>
    intro k hPot
    by_cases hTerm : IsTerminal (τ k)
    · exact ⟨0, Nat.le_refl 0, hTerm⟩
    · have hStep := (hTraj k).1 hTerm
      have hLt := step_strictly_decreases_potential hStep
      omega
  | succ n ih =>
    intro k hPot
    by_cases hTerm : IsTerminal (τ k)
    · exact ⟨0, Nat.zero_le _, hTerm⟩
    · have hStep := (hTraj k).1 hTerm
      have hLt := step_strictly_decreases_potential hStep
      have hNext : Potential (τ (k + 1)) ≤ n := by omega
      rcases ih (k + 1) hNext with ⟨m, hmLe, hmTerm⟩
      refine ⟨m + 1, by omega, ?_⟩
      have hIdx : k + (m + 1) = k + 1 + m := by omega
      rw [hIdx]
      exact hmTerm

theorem trajectory_invariants (p : TriagePolicy) (τ : Nat → BilevelState)
    (hTraj : AdequateTrajectory p τ)
    (hInit : ValidState (τ 0)) :
    ∀ k, (τ k).rootId = (τ 0).rootId ∧ ValidState (τ k) := by
  intro k
  induction k with
  | zero => exact ⟨rfl, hInit⟩
  | succ k ih =>
    rcases ih with ⟨hRootK, hValidK⟩
    by_cases hTerm : IsTerminal (τ k)
    · rw [(hTraj k).2 hTerm]
      exact ⟨hRootK, hValidK⟩
    · have hStep := (hTraj k).1 hTerm
      rcases step_preserves_invariants hStep hValidK.2 with ⟨hRootStep, hValidNext⟩
      exact ⟨hRootStep.trans hRootK, hValidNext⟩

/-- Main theorem (abstract step bound): every adequately scheduled trajectory
    reaches a legitimate terminal outcome on the original root within
    `Potential (τ 0)` steps while preserving `CoreSafetyValid`. -/
theorem reflexive_unattended_bounded_completion
    (p : TriagePolicy) (τ : Nat → BilevelState)
    (hTraj : AdequateTrajectory p τ)
    (hInitRun : (τ 0).outcome = .running)
    (hInitSafe : CoreSafetyValid (τ 0).rules) :
    ∃ k, k ≤ Potential (τ 0) ∧
         LegitTerminal (τ k) ∧
         (τ k).rootId = (τ 0).rootId ∧
         CoreSafetyValid (τ k).rules := by
  rcases bounded_termination_aux p τ hTraj (Potential (τ 0)) 0 (Nat.le_refl _) with
    ⟨k, hkLe, hkTerm⟩
  rw [Nat.zero_add] at hkTerm
  rcases trajectory_invariants p τ hTraj ⟨Or.inl hInitRun, hInitSafe⟩ k with
    ⟨hRoot, hValid⟩
  rcases hValid.1 with hRun | hLegit
  · exact False.elim (hkTerm hRun)
  · exact ⟨k, hkLe, hLegit, hRoot, hValid.2⟩

/-- Wall-clock corollary given an explicit per-step scheduling interval bound `Δ`. -/
theorem reflexive_wall_clock_bound
    (p : TriagePolicy) (τ : Nat → BilevelState) (Δ : Nat)
    (hTraj : AdequateTrajectory p τ)
    (hInitRun : (τ 0).outcome = .running)
    (hInitSafe : CoreSafetyValid (τ 0).rules) :
    ∃ k, k * Δ ≤ Potential (τ 0) * Δ ∧
         LegitTerminal (τ k) ∧
         (τ k).rootId = (τ 0).rootId ∧
         CoreSafetyValid (τ k).rules := by
  rcases reflexive_unattended_bounded_completion p τ hTraj hInitRun hInitSafe with
    ⟨k, hkLe, hkLegit, hRoot, hSafe⟩
  exact ⟨k, Nat.mul_le_mul_right Δ hkLe, hkLegit, hRoot, hSafe⟩

/-! ## 5. Domain-Agnostic Positive Witness and Scheduling Stall Control -/

/-- For any obligation root, distinct agents, and artifact digest, there
    exists a complete reflexive trajectory from isolated stall through meta
    transport/rule repair to object-level commit. -/
theorem witness_satisfiable_for_any_domain
    (rootId : Nat) (src dst : AgentId) (art : ArtifactRef)
    (hNe : dst ≠ src) :
    let s0 : BilevelState := {
      rootId := rootId, objStepsLeft := 1,
      env := isolatedEnv src art, activeEdge := ⟨src, dst, art⟩,
      defVersion := 9, playerCapLevel := 0,
      rules := legacyBuggyRule, metaBudget := 2, outcome := .running
    }
    let s1 : BilevelState := {
      rootId := rootId, objStepsLeft := 1,
      env := sharedTransportEnv src dst art, activeEdge := ⟨src, dst, art⟩,
      defVersion := 10, playerCapLevel := 1,
      rules := repairedCoreRule, metaBudget := 1, outcome := .running
    }
    let s2 : BilevelState := {
      rootId := rootId, objStepsLeft := 0,
      env := sharedTransportEnv src dst art, activeEdge := ⟨src, dst, art⟩,
      defVersion := 10, playerCapLevel := 1,
      rules := repairedCoreRule, metaBudget := 1, outcome := .committed
    }
    let τ : Nat → BilevelState := fun
      | 0 => s0
      | 1 => s1
      | _ => s2
    AdequateTrajectory strictTriagePolicy τ ∧
    CoreSafetyValid (τ 0).rules ∧
    (τ 2).outcome = .committed := by
  intro s0 s1 s2 τ
  refine ⟨?_, legacyBuggyRule_safe, rfl⟩
  intro k
  match k with
  | 0 =>
    constructor
    · intro _
      exact ReflexiveStep.metaEvolve
        (hRun := rfl)
        (hRem := by dsimp [τ, s0]; decide)
        (hStuck := ce_isolated_workspaces_unsound src dst art hNe)
        (hRoute := rfl)
        (hBudPos := by dsimp [τ, s0]; decide)
        (hSafeNew := repairedCoreRule_safe)
        (hRoot := rfl)
        (hBudDec := rfl)
        (hObjLe := by dsimp [τ, s0, s1]; decide)
        (hOut := rfl)
    · intro hTerm
      exact False.elim (hTerm rfl)
  | 1 =>
    constructor
    · intro _
      exact ReflexiveStep.objAdvance
        (hRun := rfl)
        (hRem := by dsimp [τ, s1]; decide)
        (hSound := sharedTransport_restores_soundness src dst art)
        (hRoot := rfl)
        (hDec := by dsimp [τ, s1, s2]; decide)
        (hRules := rfl)
        (hBud := rfl)
        (hOut := rfl)
    · intro hTerm
      exact False.elim (hTerm rfl)
  | _ + 2 =>
    constructor
    · intro hNotTerm
      exfalso
      exact hNotTerm (by intro h; cases h)
    · intro _
      rfl

/-- Negative control 4 (scheduling stall): removing `AdequateTrajectory`
    allows a trajectory to remain running forever. -/
theorem ce_stalled_trajectory_never_terminates
    (rootId : Nat) (src dst : AgentId) (art : ArtifactRef) :
    let s0 : BilevelState := {
      rootId := rootId, objStepsLeft := 1,
      env := isolatedEnv src art, activeEdge := ⟨src, dst, art⟩,
      defVersion := 9, playerCapLevel := 0,
      rules := legacyBuggyRule, metaBudget := 2, outcome := .running
    }
    ¬ ∃ k, IsTerminal ((fun _ : Nat => s0) k) := by
  intro s0 ⟨_, hTerm⟩
  exact hTerm rfl

end AgentWorkflow.ReflexiveAutonomy
