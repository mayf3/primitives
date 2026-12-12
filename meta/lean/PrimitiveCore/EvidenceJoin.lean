import PrimitiveCore.Abstraction

/-!
What may two systems use as a join key? First resolve their local references
to scoped subjects in the intended population S. The caller owns that mapping
and the authenticity of each check. No shared business schema is assumed.
-/
namespace PrimitiveCore.EvidenceJoin

open PrimitiveCore.Abstraction (FiberConstant FactorsThrough fiberConstant_iff_factorsThrough)

variable {S K I : Type}

/-- The candidate and the evidence concern the same subject. -/
def Same (candidate valid : S → Prop) : Prop :=
  ∃ x, candidate x ∧ valid x

/-- A candidate and a possibly different subject pass on a common key. -/
def ByKey (key : S → K) (candidate valid : S → Prop) : Prop :=
  ∃ x, candidate x ∧ ∃ y, key y = key x ∧ valid y

theorem exact_iff (key : S → K) (valid : S → Prop) :
    (∀ candidate, ByKey key candidate valid ↔ Same candidate valid) ↔
      FactorsThrough key valid := by
  rw [← fiberConstant_iff_factorsThrough]
  constructor
  · intro exactFor
    have transport : ∀ x y, key x = key y → valid x → valid y := by
      intro x y eq vx
      obtain ⟨_, rfl, vy⟩ := (exactFor (fun z => z = y)).mp ⟨y, rfl, x, eq, vx⟩
      exact vy
    exact fun x y eq => propext ⟨transport x y eq, transport y x eq.symm⟩
  · intro uniform candidate
    constructor
    · rintro ⟨x, cx, y, eq, vy⟩
      exact ⟨x, cx, (uniform y x eq) ▸ vy⟩
    · rintro ⟨x, cx, vx⟩
      exact ⟨x, cx, x, rfl, vx⟩

/-- A key safe for all possible future predicates must distinguish all
subjects. This is stronger than what is needed for one specified predicate. -/
theorem universal_iff (key : S → K) :
    (∀ candidate valid, ByKey key candidate valid ↔ Same candidate valid) ↔
      ∀ x y, key x = key y → x = y := by
  constructor
  · intro all x y eq
    obtain ⟨_, rfl, same⟩ := (all (fun z => z = x) (fun z => z = y)).mp
      ⟨x, rfl, y, eq.symm, rfl⟩
    exact same
  · intro unique candidate valid
    apply (exact_iff key valid).mpr _ candidate
    exact (fiberConstant_iff_factorsThrough key valid).mp fun x y eq =>
      congrArg valid (unique x y eq)

/-- Fix a single anchor first. Each check may use its own sufficient
projection. Independent existential choices of the anchor would be unsound. -/
theorem anchored_iff {Keys : I → Type} (candidate : S → Prop)
    (key : (i : I) → S → Keys i) (valid : I → S → Prop)
    (enough : ∀ i, FiberConstant (key i) (valid i)) :
    (∃ x, candidate x ∧ ∀ i, ∃ y, key i y = key i x ∧ valid i y) ↔
      ∃ x, candidate x ∧ ∀ i, valid i x := by
  constructor
  · rintro ⟨x, cx, checks⟩
    refine ⟨x, cx, ?_⟩
    intro i
    obtain ⟨y, eq, vy⟩ := checks i
    exact (enough i y x eq) ▸ vy
  · rintro ⟨x, cx, all⟩
    exact ⟨x, cx, fun i => ⟨x, rfl, all i⟩⟩

theorem separate_passes_insufficient :
    (∀ i : Bool, ByKey id (fun _ => True) (fun x => x = i)) ∧
    ¬ ∃ x : Bool, ∀ i : Bool, x = i := by
  refine ⟨fun i => ⟨i, trivial, i, rfl, rfl⟩, ?_⟩
  rintro ⟨x, all⟩
  exact Bool.false_ne_true ((all false).symm.trans (all true))

end PrimitiveCore.EvidenceJoin
