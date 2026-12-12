import PrimitiveCore.Abstraction

/-!
Positive support for a single question. A row lists jointly required, scoped
facts. Rows are alternatives, already expanded to roots by the caller. An empty
row cannot stand in for evidence. This does not decide truth, adjudicate
conflicts, discover independent sources, or give permission to act.
-/
namespace PrimitiveCore.Justification

open PrimitiveCore.Abstraction (FactorsThrough collision_prevents_query_factorization)

variable {F L : Type}

abbrev Family (F : Type) := List (List F)

def Backs (live : F → Prop) (row : List F) : Prop :=
  row ≠ [] ∧ ∀ f ∈ row, live f

def Supported (rows : Family F) (live : F → Prop) : Prop :=
  ∃ row ∈ rows, Backs live row

def check (rows : Family F) (live : F → Bool) : Bool :=
  rows.any fun row => !row.isEmpty && row.all live

theorem check_iff (rows : Family F) (live : F → Bool) :
    check rows live = true ↔ Supported rows (fun f => live f = true) := by
  simp [check, Supported, Backs, List.any_eq_true, List.all_eq_true]

/-- Restrict availability without erasing a historical fact. -/
def withdraw (live drop : F → Prop) (f : F) : Prop := live f ∧ ¬drop f

theorem survives_iff (rows : Family F) (live drop : F → Prop) :
    Supported rows (withdraw live drop) ↔
      ∃ row ∈ rows, Backs live row ∧ ∀ f ∈ row, ¬drop f := by
  constructor
  · rintro ⟨r, hr, ne, h⟩
    exact ⟨r, hr, ⟨ne, fun f hf => (h f hf).1⟩, fun f hf => (h f hf).2⟩
  · rintro ⟨r, hr, ⟨ne, h⟩, keep⟩
    exact ⟨r, hr, ne, fun f hf => ⟨h f hf, keep f hf⟩⟩

theorem unsupported_iff (rows : Family F) (live drop : F → Prop) :
    ¬ Supported rows (withdraw live drop) ↔
      ∀ row ∈ rows, Backs live row → ∃ f ∈ row, drop f := by
  rw [survives_iff]
  constructor
  · intro none row member valid
    apply Classical.byContradiction
    intro miss
    exact none ⟨row, member, valid, fun f hf h => miss ⟨f, hf, h⟩⟩
  · rintro hit ⟨row, member, valid, untouched⟩
    obtain ⟨f, hf, gone⟩ := hit row member valid
    exact untouched f hf gone

/-- Adding an extra rejection cannot restore support. For a counterclaim,
apply this separately to its own family. -/
theorem withdrawal_cannot_create (rows : Family F) (live drop : F → Prop)
    (after : Supported rows (withdraw live drop)) : Supported rows live := by
  obtain ⟨r, m, h, _⟩ := (survives_iff rows live drop).mp after
  exact ⟨r, m, h⟩

/-- Which edits preserve a positive answer under every future availability
pattern? Test each nonempty old row as the entire set of live facts. -/
def Covers (replacement old : Family F) : Prop :=
  ∀ row ∈ old, row ≠ [] →
    ∃ next ∈ replacement, next ≠ [] ∧ ∀ f ∈ next, f ∈ row

theorem covers_iff (old replacement : Family F) :
    Covers replacement old ↔
      ∀ live, Supported old live → Supported replacement live := by
  constructor
  · rintro covers live ⟨r, hr, ne, ok⟩
    obtain ⟨n, hn, nne, sub⟩ := covers r hr ne
    exact ⟨n, hn, nne, fun f hf => ok f (sub f hf)⟩
  · intro preserve r hr ne
    exact preserve (fun f => f ∈ r) ⟨r, hr, ne, fun _ hf => hf⟩

theorem equivalent_iff (old replacement : Family F) :
    (∀ live, Supported old live ↔ Supported replacement live) ↔
      Covers replacement old ∧ Covers old replacement := by
  rw [covers_iff, covers_iff]
  exact ⟨fun h => ⟨fun l => (h l).mp, fun l => (h l).mpr⟩,
    fun h l => ⟨h.1 l, h.2 l⟩⟩

/-- Same source location, different assertions. Even access to the full
location list (before deduplication) may be insufficient. -/
theorem locator_loss (locate : F → L) (a b : F) (same : locate a = locate b)
    (live : F → Bool) (ha : live a = true) (hb : live b = false) :
    ¬ FactorsThrough (fun rows : Family F => rows.map (List.map locate))
        (fun rows => check rows live) := by
  apply collision_prevents_query_factorization _ _ [[a]] [[b]]
  · simp [same]
  · simp [check, ha, hb]

/-- All leaves coincide, but which of them are jointly needed matters. -/
theorem flatten_loss :
    ¬ FactorsThrough (fun rows : Family Nat => rows.flatten)
      (fun rows => check rows (fun n => n == 3)) := by
  exact collision_prevents_query_factorization _ _ [[1, 2], [3]] [[1, 2, 3]]
    rfl (by decide)

/-- Facts 1 and 2 are distinct. Copying 2 into a summary does not create
a new root. A separately established 3 can provide a genuine alternative. -/
theorem alternatives_example :
    let remaining := fun n : Nat => n != 2
    check [[1, 2], [2]] remaining = false ∧
    check [[1, 2], [3]] remaining = true ∧
    check [[], [2]] remaining = false ∧
    check [] remaining = false := by decide

/-- A separate query for the same subject, scope and time. Absence of a
counterargument is not permission or a truth guarantee. -/
def Unopposed (pos neg : Family F) (live : F → Prop) : Prop :=
  Supported pos live ∧ ¬ Supported neg live

theorem unopposed_after_iff (pos neg : Family F) (live drop : F → Prop) :
    Unopposed pos neg (withdraw live drop) ↔
      (∃ row ∈ pos, Backs live row ∧ ∀ f ∈ row, ¬drop f) ∧
      (∀ row ∈ neg, Backs live row → ∃ f ∈ row, drop f) := by
  rw [Unopposed, survives_iff, unsupported_iff]

/-- A support pair records none, positive only, negative only, or both.
Withdrawing counterevidence can change the label without creating a proof. -/
theorem two_sides_example :
    let status := fun live => (check [[1]] live, check [[2]] live)
    status (fun _ : Nat => false) = (false, false) ∧
    status (fun n => n == 1) = (true, false) ∧
    status (fun n => n == 2) = (false, true) ∧
    status (fun _ => true) = (true, true) := by decide

/-- Before expansion, a finite derivation must bottom out in supplied roots.
A circular link does not count as a root. Rules and roots are scoped by
the caller. All alternatives are positive and an empty premise list is inert. -/
inductive Grounded (rules : F → Family F) (root : F → Prop) : F → Prop where
  | seed {q} : root q → Grounded rules root q
  | derive {q row} : row ∈ rules q → row ≠ [] →
      (∀ f ∈ row, Grounded rules root f) → Grounded rules root q

/-- A set with no live roots and at least one blocked premise on every
possible route is a complete certificate of missing finite support. -/
def Blocked (rules : F → Family F) (root group : F → Prop) : Prop :=
  ∀ q, group q → ¬ root q ∧
    ∀ row ∈ rules q, row ≠ [] → ∃ f ∈ row, group f

theorem ungrounded_iff (rules : F → Family F) (root : F → Prop) (q : F) :
    ¬ Grounded rules root q ↔ ∃ group, group q ∧ Blocked rules root group := by
  constructor
  · intro missing
    refine ⟨fun x => ¬ Grounded rules root x, missing, ?_⟩
    intro x hx
    refine ⟨fun r => hx (.seed r), ?_⟩
    intro row m ne
    apply Classical.byContradiction
    intro all
    apply hx
    apply Grounded.derive m ne
    intro f hf
    exact Classical.byContradiction fun lack => all ⟨f, hf, lack⟩
  · rintro ⟨group, member, blocks⟩ proof
    induction proof with
    | seed h => exact (blocks _ member).1 h
    | derive m ne _ ih =>
      obtain ⟨f, hf, inside⟩ := (blocks _ member).2 _ m ne
      exact ih f hf inside

/-- Mutual citation cannot manufacture a fact. A genuinely supplied base
for one of the same rules permits a finite derivation. -/
theorem mutual_citation :
    let rules := fun q : Bool => [[!q]]
    ¬ Grounded rules (fun _ => False) true ∧ Grounded rules (fun q => q = false) true := by
  intro rules
  constructor
  · apply (ungrounded_iff ..).mpr
    exact ⟨fun _ => True, trivial, by simp [Blocked, rules]⟩
  · apply Grounded.derive (row := [false]) (by simp [rules]) (by decide)
    intro f hf
    exact .seed (List.mem_singleton.mp hf)

end PrimitiveCore.Justification
