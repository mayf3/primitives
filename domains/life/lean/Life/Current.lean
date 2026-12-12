import Life.Commitments
import PrimitiveCore.Abstraction

/-!
Current applicability of an archived decision for a single replacement chain.
The log is read oldest first. Confirmations and withdrawals are trusted records
of the named person's own acts. Neither the log nor this query grants authority.
-/
namespace Life.Current

open Life.Commitments
open PrimitiveCore.Abstraction (FactorsThrough collision_prevents_query_factorization)

structure Scope where
  person : Nat
  subject : Nat
  deriving DecidableEq, Repr

inductive Kind where
  | confirm
  | suggest
  | adopt
  | withdraw
  deriving DecidableEq, Repr

structure Entry where
  scope : Scope
  version : Nat
  kind : Kind
  deriving DecidableEq, Repr

/-- One view per person and subject. The floor is inclusive. It does not
establish a commitment or say that a decision has already been recorded. -/
structure View (q : Scope) where
  history : State
  floor : Nat
  deriving DecidableEq, Repr

def initial (q : Scope) : View q := ⟨empty, 0⟩

/-- Historical registration remains possible even for a retired version. -/
def project (q : Scope) (e : Entry) : Option Event :=
  if e.scope = q then
    let k : Key := ⟨q.subject, e.version⟩
    match e.kind with
    | .confirm => some (.recordCommitment k)
    | .suggest => some (.suggest k)
    | .adopt => some (.adopt k)
    | .withdraw => none
  else none

/-- Confirming v supersedes strictly older versions. Withdrawing v closes
everything through v, including a delayed replay of the original confirmation. -/
def bound (q : Scope) (e : Entry) : Nat :=
  if e.scope = q then
    match e.kind with
    | .confirm => e.version
    | .withdraw => e.version + 1
    | _ => 0
  else 0

def advance (q : Scope) (s : View q) (e : Entry) : View q :=
  let h := match project q e with
    | some event => step s.history event
    | none => s.history
  ⟨h, max s.floor (bound q e)⟩

def replay (q : Scope) (es : List Entry) : View q := es.foldl (advance q) (initial q)

def current (q : Scope) (v : Nat) (es : List Entry) : Bool :=
  let s := replay q es
  decide (⟨q.subject, v⟩ ∈ s.history.decisions ∧ s.floor ≤ v)

/-- Independent trace specification. A later confirmation cannot retroactively
justify a previous adoption. -/
def Earlier (a b : Entry) (es : List Entry) : Prop :=
  ∃ xs ys, es = xs ++ b :: ys ∧ a ∈ xs

def Unretired (q : Scope) (v : Nat) (es : List Entry) : Prop :=
  ∀ e ∈ es, e.scope = q →
    (e.kind = .confirm → e.version ≤ v) ∧ (e.kind = .withdraw → e.version < v)

theorem fold_projects (q : Scope) (es : List Entry) (s : View q) :
    (es.foldl (advance q) s).history = run s.history (es.filterMap (project q)) := by
  induction es generalizing s with
  | nil => rfl
  | cons e es ih =>
      rw [List.foldl_cons, ih, List.filterMap_cons]
      cases h : project q e <;> simp only [advance, h, run]

theorem replay_supported (q : Scope) (es : List Entry) :
    Supported (replay q es).history := by
  rw [replay, fold_projects]
  exact every_recorded_decision_has_commitment _

theorem other_scope_ignored (q : Scope) (e : Entry) (other : e.scope ≠ q)
    (xs ys : List Entry) : replay q (xs ++ e :: ys) = replay q (xs ++ ys) := by
  simp [replay, List.foldl_append, advance, project, bound, other]

theorem earlier_cons (a b e : Entry) (es : List Entry) :
    Earlier a b (e :: es) ↔ (a = e ∧ b ∈ es) ∨ Earlier a b es := by
  constructor
  · rintro ⟨xs, ys, eq, mem⟩
    cases xs with
    | nil => simp at mem
    | cons x xs =>
        obtain ⟨rfl, rfl⟩ := List.cons.inj eq
        rcases List.mem_cons.mp mem with same | old
        · exact Or.inl ⟨same, List.mem_iff_append.mpr ⟨xs, ys, rfl⟩⟩
        · exact Or.inr ⟨xs, ys, rfl, old⟩
  · rintro (⟨rfl, mem⟩ | ⟨xs, ys, rfl, old⟩)
    · obtain ⟨xs, ys, rfl⟩ := List.mem_iff_append.mp mem
      exact ⟨a :: xs, ys, rfl, List.mem_cons_self⟩
    · exact ⟨e :: xs, ys, rfl, List.mem_cons_of_mem e old⟩

theorem commitment_step (q : Scope) (v : Nat) (s : View q) (e : Entry) :
    ⟨q.subject, v⟩ ∈ (advance q s e).history.commitments ↔
      ⟨q.subject, v⟩ ∈ s.history.commitments ∨ (⟨q, v, .confirm⟩ : Entry) = e := by
  rcases e with ⟨scope, w, kind⟩
  by_cases same : q = scope
  · subst scope
    cases kind <;> simp [advance, project, step, or_comm] <;> split <;> simp
  · simp [advance, project, same, Ne.symm same]

theorem decision_step (q : Scope) (v : Nat) (s : View q) (e : Entry) :
    ⟨q.subject, v⟩ ∈ (advance q s e).history.decisions ↔
      ⟨q.subject, v⟩ ∈ s.history.decisions ∨
        (⟨q.subject, v⟩ ∈ s.history.commitments ∧ (⟨q, v, .adopt⟩ : Entry) = e) := by
  rcases e with ⟨scope, w, kind⟩
  by_cases same : q = scope
  · subst scope
    cases kind <;> simp [advance, project, step]
    by_cases eq : v = w
    · subst w
      split <;> simp_all [or_comm]
    · split <;> simp [eq]
  · simp [advance, project, same, Ne.symm same]

theorem fold_decision (q : Scope) (v : Nat) (es : List Entry) (s : View q) :
    ⟨q.subject, v⟩ ∈ (es.foldl (advance q) s).history.decisions ↔
      ⟨q.subject, v⟩ ∈ s.history.decisions ∨
      (⟨q.subject, v⟩ ∈ s.history.commitments ∧ ⟨q, v, .adopt⟩ ∈ es) ∨
      Earlier ⟨q, v, .confirm⟩ ⟨q, v, .adopt⟩ es := by
  induction es generalizing s with
  | nil => simp [Earlier]
  | cons e es ih =>
      rw [List.foldl_cons, ih, decision_step, commitment_step, earlier_cons, List.mem_cons]
      simp only [or_and_right, and_or_left, or_assoc, or_comm, or_left_comm]

theorem fold_floor (q : Scope) (v : Nat) (es : List Entry) (s : View q) :
    (es.foldl (advance q) s).floor ≤ v ↔ s.floor ≤ v ∧ Unretired q v es := by
  induction es generalizing s with
  | nil => simp [Unretired]
  | cons e es ih =>
      rw [List.foldl_cons, ih]
      have hb : bound q e ≤ v ↔ (e.scope = q →
          (e.kind = .confirm → e.version ≤ v) ∧ (e.kind = .withdraw → e.version < v)) := by
        by_cases same : e.scope = q <;> cases kind : e.kind <;> simp [bound, same, kind]
        rfl
      simp only [advance, Nat.max_le, hb, and_assoc, Unretired, List.forall_mem_cons]

theorem current_iff (q : Scope) (v : Nat) (es : List Entry) :
    current q v es = true ↔
      Earlier ⟨q, v, .confirm⟩ ⟨q, v, .adopt⟩ es ∧ Unretired q v es := by
  simp only [current, replay, decide_eq_true_eq, fold_decision, fold_floor]
  simp [initial, empty]

theorem current_requires_confirmation (q : Scope) (v : Nat) (es : List Entry)
    (yes : current q v es = true) : ⟨q, v, .confirm⟩ ∈ es := by
  obtain ⟨⟨xs, ys, rfl, mem⟩, _⟩ := (current_iff q v es).mp yes
  exact List.mem_append.mpr (Or.inl mem)

theorem current_unique (q : Scope) (v w : Nat) (es : List Entry)
    (hv : current q v es = true) (hw : current q w es = true) : v = w := by
  apply Nat.le_antisymm
  · exact (((current_iff q w es).mp hw).2 _ (current_requires_confirmation q v es hv) rfl).1 rfl
  · exact (((current_iff q v es).mp hv).2 _ (current_requires_confirmation q w es hw) rfl).1 rfl

theorem recorded_stays_recorded (q : Scope) (v : Nat) (xs ys : List Entry)
    (recorded : ⟨q.subject, v⟩ ∈ (replay q xs).history.decisions) :
    ⟨q.subject, v⟩ ∈ (replay q (xs ++ ys)).history.decisions := by
  rw [replay, List.foldl_append, fold_decision]
  exact Or.inl recorded

/-- The suffix is arbitrary. Even withdrawing a newer commitment cannot bring
back a version it superseded. -/
theorem superseded_forever (q : Scope) (v w : Nat) (lt : v < w) (xs ys : List Entry) :
    current q v (xs ++ ⟨q, w, .confirm⟩ :: ys) = false := by
  apply Bool.eq_false_iff.mpr
  intro yes
  have valid := ((current_iff q v _).mp yes).2
  exact Nat.not_le.mpr lt ((valid ⟨q, w, .confirm⟩ (by simp) rfl).1 rfl)

/-- Includes a withdrawal arriving before any record of the commitment. -/
theorem withdrawn_forever (q : Scope) (v w : Nat) (le : v ≤ w) (xs ys : List Entry) :
    current q v (xs ++ ⟨q, w, .withdraw⟩ :: ys) = false := by
  apply Bool.eq_false_iff.mpr
  intro yes
  have valid := ((current_iff q v _).mp yes).2
  exact Nat.not_lt.mpr le ((valid ⟨q, w, .withdraw⟩ (by simp) rfl).2 rfl)

theorem suggestions_cannot_supersede (q : Scope) (v w : Nat) (xs : List Entry) :
    current q v (xs ++ [⟨q, w, .suggest⟩]) = current q v xs := by
  simp [current, replay, List.foldl_append, advance, project, bound, step]

/-- Confirming a replacement retires an old decision immediately. The new
one can be missing until registration, even when it has been confirmed. -/
theorem gap_before_registration (q : Scope) (v w : Nat) (lt : v < w) :
    ∀ u, current q u [⟨q, v, .confirm⟩, ⟨q, v, .adopt⟩, ⟨q, w, .confirm⟩] = false := by
  intro u
  simp [current, replay, initial, empty, advance, project, bound, step, Nat.max_le]
  omega

/-- A fresh confirmation can always be registered. -/
theorem confirm_then_adopt_iff (q : Scope) (v : Nat) (xs : List Entry) :
    current q v (xs ++ [⟨q, v, .confirm⟩, ⟨q, v, .adopt⟩]) = true ↔
      (replay q xs).floor ≤ v := by
  simp [current, replay, List.foldl_append, advance, project, bound, step, Nat.max_le]

/-- Re-registering an unretired commitment needs no new confirmation. -/
theorem reuse_commitment_iff (q : Scope) (v : Nat) (xs : List Entry)
    (known : ⟨q.subject, v⟩ ∈ (replay q xs).history.commitments) :
    current q v (xs ++ [⟨q, v, .adopt⟩]) = true ↔ (replay q xs).floor ≤ v := by
  unfold replay at known
  simp [current, replay, List.foldl_append, advance, project, bound, step, known]

/-- The old history projection alone, even with all of its lists intact,
admits no exact decoder for the current decision. -/
theorem history_cannot_decide_current (q : Scope) (v : Nat) :
    ¬ FactorsThrough (fun es => (replay q es).history) (current q v) := by
  let xs : List Entry := [⟨q, v, .confirm⟩, ⟨q, v, .adopt⟩]
  apply collision_prevents_query_factorization _ _ xs (xs ++ [⟨q, v, .withdraw⟩])
  · simp [replay, List.foldl_append, advance, project]
  · have yes : current q v xs = true :=
      (confirm_then_adopt_iff q v []).mpr (Nat.zero_le _)
    rw [yes, withdrawn_forever q v v (Nat.le_refl _) xs []]
    decide

/-- Same content but the adoption was attempted too early. -/
theorem early_adoption_does_not_count (q : Scope) (v : Nat) :
    current q v [⟨q, v, .adopt⟩, ⟨q, v, .confirm⟩] = false := by
  simp [current, replay, initial, empty, advance, project, step]

end Life.Current
