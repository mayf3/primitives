import PrimitiveCore.Abstraction
import PrimitiveCore.Refinement

namespace PrimitiveCore.TaskBasis

open Abstraction
variable {S O A X : Type}

/-- A task may allow many answers. One common action must work for every
state in the actual fiber. No inhabitant is needed at impossible observations. -/
def CommonChoice (obs : S → O) (good : S → A → Prop) : Prop :=
  ∀ o : ObservedRange obs, ∃ a, ∀ s, obs s = o.val → good s a

theorem common_choice_iff_policy (obs : S → O) (good : S → A → Prop) :
    CommonChoice obs good ↔
      ∃ policy : ObservedRange obs → A, ∀ s, good s (policy (observed obs s)) := by
  constructor
  · intro h
    exact ⟨fun o => Classical.choose (h o), fun s =>
      Classical.choose_spec (h (observed obs s)) s rfl⟩
  · rintro ⟨policy, valid⟩ o
    refine ⟨policy o, ?_⟩
    intro s he
    have eq : observed obs s = o := Subtype.ext he
    rw [← eq]
    exact valid s

/-- Even all pairs having a common action is too weak. Each of three states
forbids a different action, and all three states have the same observation. -/
theorem pairwise_not_enough :
    (∀ x y : Fin 3, ∃ a : Fin 3, x ≠ a ∧ y ≠ a) ∧
    ¬ CommonChoice (fun _ : Fin 3 => ()) (fun x a : Fin 3 => x ≠ a) := by
  constructor
  · intro x y
    by_cases h0 : x ≠ 0 ∧ y ≠ 0
    · exact ⟨0, h0⟩
    by_cases h1 : x ≠ 1 ∧ y ≠ 1
    · exact ⟨1, h1⟩
    exact ⟨2, by omega, by omega⟩
  intro h
  obtain ⟨a, valid⟩ := h ⟨(), 0, rfl⟩
  exact valid a rfl rfl

/-- No amount of deterministic postprocessing of a lossy observation can
reconstruct a distinction it has already lost. New external inputs are excluded. -/
theorem no_repair_by_recoding (obs : S → O) (query : S → A) (x y : S)
    (same : obs x = obs y) (different : query x ≠ query y) (recode : O → X) :
    ¬ FactorsThrough (recode ∘ obs) query :=
  collision_prevents_query_factorization _ _ x y (congrArg recode same) different

/-- A reusable safety-transfer rule. Both relation simulation and reflection
of the actual safety predicate are required. No progress follows. -/
theorem transfer_safety (rel : X → S → Prop) (cstep : X → X → Prop) (astep : S → S → Prop)
    (safe : S → Prop) (ok : X → Prop)
    (sim : Refinement.StepSimulation rel cstep astep)
    (keeps : Contracts.Hoare safe astep safe)
    (reflects : ∀ x s, rel x s → safe s → ok x)
    {x y : X} {s : S} (init : rel x s) (start : safe s)
    (path : Contracts.Trace cstep x y) : ok y := by
  obtain ⟨t, run, last⟩ :=
    Refinement.finite_trace_refinement rel cstep astep sim path init
  apply reflects y t last
  have toTrace {u v : S} (p : Refinement.Trace astep u v) : Contracts.Trace astep u v := by
    induction p with
    | nil => exact .nil _
    | cons edge _ ih => exact .cons edge ih
  exact Contracts.trace_preserves_invariant astep safe keeps (toTrace run) start

/-- Finite adaptive yes/no tests on a fixed state. Leaves are constants.
No side channel, oracle or uncharged state inspection is available. -/
inductive Plan (Test Answer : Type) where
  | done (answer : Answer)
  | ask (test : Test) (yes no : Plan Test Answer)

variable {Test : Type}

def run (read : Test → S → Bool) (s : S) : Plan Test A → A
  | .done a => a
  | .ask t y n => if read t s then run read s y else run read s n

def uses (allow : Test → Prop) : Plan Test A → Prop
  | .done _ => True
  | .ask t y n => allow t ∧ uses allow y ∧ uses allow n

def depth : Plan Test A → Nat
  | .done _ => 0
  | .ask _ y n => 1 + max (depth y) (depth n)

theorem same_tests_same_output (read : Test → S → Bool) (allow : Test → Prop)
    (x y : S) (same : ∀ t, allow t → read t x = read t y)
    (p : Plan Test A) (legal : uses allow p) : run read x p = run read y p := by
  induction p with
  | done => rfl
  | ask t left right ihl ihr =>
    rcases legal with ⟨h,hl,hr⟩
    simp only [run, same t h, ihl hl, ihr hr]

theorem no_plan_after_deletion (read : Test → S → Bool) (allow : Test → Prop)
    (q : S → A) (x y : S) (same : ∀ t, allow t → read t x = read t y)
    (different : q x ≠ q y) :
    ¬ ∃ p, uses allow p ∧ ∀ s, run read s p = q s := by
  rintro ⟨p,h,c⟩
  exact different ((c x).symm.trans ((same_tests_same_output read allow x y same p h).trans (c y)))

end PrimitiveCore.TaskBasis
