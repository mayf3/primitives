import Design.Disclosure
import PrimitiveCore.TaskBasis

namespace Design.Basis
open Design.Disclosure PrimitiveCore.TaskBasis

inductive Field where
  | permission
  | accepted
  | expanded
  deriving DecidableEq

def read : Field → PageState → Bool
  | .permission => PageState.authorized
  | .accepted => PageState.acceptancePassed
  | .expanded => PageState.expanded

def solve : Plan Field NextAction :=
  .ask .permission (.ask .accepted (.done .proceed) (.done .repairOutput))
    (.done .obtainPermission)

theorem two_tests_suffice :
    uses (fun f => f ≠ .expanded) solve ∧ depth solve = 2 ∧
    ∀ s, run read s solve = nextAction s := by
  refine ⟨⟨by decide, ⟨by decide, trivial, trivial⟩, trivial⟩, rfl, ?_⟩
  intro s
  rfl

/-- Even repeated and adaptive use of all remaining tests cannot replace this one. -/
theorem permission_necessary :
    ¬ ∃ p, uses (fun f => f ≠ .permission) p ∧ ∀ s, run read s p = nextAction s := by
  apply no_plan_after_deletion read _ nextAction ⟨false,true,7,false⟩ ⟨true,true,7,false⟩
  · intro t ok
    cases t <;> first | rfl | exact False.elim (ok rfl)
  · decide

theorem acceptance_necessary :
    ¬ ∃ p, uses (fun f => f ≠ .accepted) p ∧ ∀ s, run read s p = nextAction s := by
  apply no_plan_after_deletion read _ nextAction ⟨true,false,7,false⟩ ⟨true,true,7,false⟩
  · intro t ok
    cases t <;> first | rfl | exact False.elim (ok rfl)
  · decide

/-- A single boolean observation, even if freely engineered, cannot give
three different answers under a deterministic decoder. -/
theorem no_single_bit (encode : PageState → Bool) (decode : Bool → NextAction) :
    ¬ ∀ s, decode (encode s) = nextAction s := by
  intro works
  have a := works ⟨false,false,7,false⟩
  have b := works ⟨true,false,7,false⟩
  have c := works ⟨true,true,7,false⟩
  change decode _ = .obtainPermission at a
  change decode _ = .repairOutput at b
  change decode _ = .proceed at c
  cases ha : encode ⟨false,false,7,false⟩ <;>
    cases hb : encode ⟨true,false,7,false⟩ <;>
    cases hc : encode ⟨true,true,7,false⟩ <;> simp_all

theorem every_solution_needs_two (p : Plan Field NextAction)
    (correct : ∀ s, run read s p = nextAction s) : 2 ≤ depth p := by
  apply Decidable.byContradiction
  intro h
  cases p with
  | done a => exact no_single_bit (fun _ => false) (fun _ => a) correct
  | ask t y n =>
    cases y with
    | ask _ _ _ => simp only [depth] at h; omega
    | done a =>
      cases n with
      | ask _ _ _ => simp only [depth] at h; omega
      | done b => exact no_single_bit (read t) (fun x => if x then a else b) correct

/-- Actual number of tests on one page state. Repeated tests count. -/
def queryCount (s : PageState) : Plan Field NextAction → Nat
  | .done _ => 0
  | .ask t y n => 1 + if read t s then queryCount s y else queryCount s n

theorem solve_cost_at_most_two (s : PageState) : queryCount s solve ≤ 2 := by
  simp [queryCount, solve]
  split <;> decide

/-- The lower bound is witnessed by an actual path, even with adaptive repeated tests. -/
theorem some_input_needs_two (p : Plan Field NextAction)
    (correct : ∀ s, run read s p = nextAction s) : ∃ s, 2 ≤ queryCount s p := by
  cases p with
  | done a => exact False.elim (no_single_bit (fun _ => false) (fun _ => a) correct)
  | ask t y n =>
    cases y with
    | ask _ _ _ =>
      refine ⟨⟨true,true,7,true⟩, ?_⟩
      cases t <;> simp [queryCount, read] <;> omega
    | done a =>
      cases n with
      | ask _ _ _ =>
        refine ⟨⟨false,false,7,false⟩, ?_⟩
        cases t <;> simp [queryCount, read] <;> omega
      | done b => exact False.elim (no_single_bit (read t) (fun x => if x then a else b) correct)

end Design.Basis
