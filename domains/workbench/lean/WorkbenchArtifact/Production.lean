import PrimitiveCore.Abstraction

/-!
A production gate for commissions requiring either fresh execution or explicit
reuse with the same inputs and plan. V is an immutable version key, independent
of mutable file locations. Lists are authenticated snapshots of successful runs,
approved reuse and positive reviews. A Work identity is never reassigned.
-/
namespace WorkbenchArtifact.Production

open PrimitiveCore.Abstraction (FactorsThrough collision_prevents_query_factorization)

inductive Policy where
  | fresh
  | allowReuse
  deriving DecidableEq, Repr

structure Work (V : Type) where
  id : Nat
  inputs : List V
  plan : Nat
  criteria : Nat
  reviewer : Nat
  policy : Policy
  deriving DecidableEq, Repr

/-- Actual executed inputs and plan, not merely fields copied from a request. -/
structure Run (V : Type) where
  job : Nat
  execution : Nat
  attempt : Nat
  inputs : List V
  plan : Nat
  output : V
  deriving DecidableEq, Repr

/-- Embed the exact origin in each approval. An implementation using only IDs
must show that resolving the ID uniquely recovers the same record. -/
structure Review (V : Type) where
  job : Nat
  output : V
  criteria : Nat
  reviewer : Nat
  origin : Run V
  deriving DecidableEq, Repr

structure Records (V : Type) where
  runs : List (Run V)
  reuse : List (Work V × Run V)
  reviews : List (Review V)
  deriving DecidableEq, Repr

variable {V : Type}

def Matches (w : Work V) (o : V) (r : Run V) : Prop :=
  r.inputs = w.inputs ∧ r.plan = w.plan ∧ r.output = o

def Produced (w : Work V) (o : V) (log : Records V) : Prop :=
  ∃ r ∈ log.runs, Matches w o r ∧ r.job = w.id

def Approved (w : Work V) (o : V) (log : Records V) : Prop :=
  ∃ r ∈ log.runs, Matches w o r ∧
    Review.mk w.id o w.criteria w.reviewer r ∈ log.reviews ∧
    (r.job = w.id ∨ (w.policy = .allowReuse ∧ (w, r) ∈ log.reuse))

def check [DecidableEq V] (w : Work V) (o : V) (log : Records V) : Bool :=
  log.runs.any fun r =>
    decide (r.inputs = w.inputs ∧ r.plan = w.plan ∧ r.output = o) &&
    decide (Review.mk w.id o w.criteria w.reviewer r ∈ log.reviews) &&
    (decide (r.job = w.id) || (decide (w.policy = .allowReuse) && decide ((w, r) ∈ log.reuse)))

theorem check_iff [DecidableEq V] (w : Work V) (o : V) (log : Records V) :
    check w o log = true ↔ Approved w o log := by
  simp only [check, Approved, Matches, List.any_eq_true, Bool.and_eq_true, Bool.or_eq_true,
    decide_eq_true_eq, and_assoc]

theorem fresh_acceptance_has_bound_producer {w : Work V} {o : V} {log : Records V}
    (fresh : w.policy = .fresh) (ok : Approved w o log) :
    ∃ r ∈ log.runs, r.job = w.id ∧ r.inputs = w.inputs ∧ r.plan = w.plan ∧ r.output = o ∧
      Review.mk w.id o w.criteria w.reviewer r ∈ log.reviews := by
  obtain ⟨r, ran, ⟨inputs, plan, out⟩, pass, same | ⟨allow, _⟩⟩ := ok
  · exact ⟨r, ran, same, inputs, plan, out, pass⟩
  · rw [fresh] at allow
    contradiction

/-- A review without a local producer needs the exact authorized foreign
origin. A technical pass, a matching digest, or a separate run will not do. -/
theorem approval_without_production_iff {w : Work V} {o : V} {log : Records V}
    (absent : ¬ Produced w o log) :
    Approved w o log ↔ w.policy = .allowReuse ∧
      ∃ r ∈ log.runs, r.job ≠ w.id ∧ Matches w o r ∧ (w, r) ∈ log.reuse ∧
        Review.mk w.id o w.criteria w.reviewer r ∈ log.reviews := by
  constructor
  · rintro ⟨r, ran, valid, review, route⟩
    have other : r.job ≠ w.id := fun same => absent ⟨r, ran, valid, same⟩
    obtain ⟨allow, authorization⟩ := route.resolve_left other
    exact ⟨allow, r, ran, other, valid, authorization, review⟩
  · rintro ⟨allow, r, ran, _, valid, authorization, review⟩
    exact ⟨r, ran, valid, review, Or.inr ⟨allow, authorization⟩⟩

/-- Even the complete positive review can be copied while the successful
execution is missing. Looking up the source of the result is essential. -/
theorem output_and_review_insufficient :
    let w : Work Nat := ⟨2, [4], 6, 7, 8, .fresh⟩
    let run : Run Nat := ⟨2, 19, 1, [4], 6, 10⟩
    let review : Review Nat := ⟨2, 10, 7, 8, run⟩
    ¬ FactorsThrough (fun l : Records Nat => (l.runs.map Run.output, l.reviews))
        (fun l => check w 10 l) ∧
    check w 10 ⟨[run], [], [review]⟩ = true ∧
    check w 10 ⟨[{ run with job := 1 }], [], [review]⟩ = false ∧
    check w 10 ⟨[{ run with plan := 5 }], [], [review]⟩ = false := by
  intro w run review
  refine ⟨?_, by decide, by decide, by decide⟩
  exact collision_prevents_query_factorization _ _ ⟨[run], [], [review]⟩
    ⟨[{ run with job := 1 }], [], [review]⟩ rfl (by decide)

/-- Reuse can satisfy the commission without a new run. A release
for a different attempt cannot satisfy the review's reference. -/
theorem explicit_reuse_example :
    let w : Work Nat := ⟨2, [4], 6, 7, 8, .allowReuse⟩
    let old : Run Nat := ⟨1, 19, 1, [4], 6, 10⟩
    let next := { old with attempt := 2 }
    let review : Review Nat := ⟨2, 10, 7, 8, old⟩
    let log : Records Nat := ⟨[old], [(w, old)], [review]⟩
    check w 10 log = true ∧ ¬ Produced w 10 log ∧
    check w 10 { log with reuse := [] } = false ∧
    check w 10 ⟨[old, next], [(w, next)], [review]⟩ = false ∧
    check { w with policy := .fresh } 10 log = false := by
  intro w old next review log
  exact ⟨by decide, by simp [Produced, log, w, old], by decide, by decide, by decide⟩

/-- Even an authentic review of the actual run cannot compensate for a
different plan or input. Here every record in each case agrees with the run. -/
theorem reviewed_wrong_run :
    let w : Work Nat := ⟨2, [4], 6, 7, 8, .fresh⟩
    let run : Run Nat := ⟨2, 19, 1, [4], 6, 10⟩
    let review := fun r : Run Nat =>
      Records.mk [r] [] [⟨2, 10, 7, 8, r⟩]
    check w 10 (review run) = true ∧
    check w 10 (review {run with plan := 5}) = false ∧
    check w 10 (review {run with inputs := [3]}) = false ∧
    check w 10 (review {run with job := 1}) = false ∧
    check w 10 (review {run with output := 9}) = false ∧
    check {w with criteria := 3} 10 (review run) = false ∧
    check {w with reviewer := 3} 10 (review run) = false := by decide

end WorkbenchArtifact.Production
