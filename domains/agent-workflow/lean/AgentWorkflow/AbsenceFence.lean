import AgentWorkflow.GovernanceTakeover

/-!
One way for an effect owner to justify verified absence. This is an optional
protocol model, not a claim that any existing service supplies the primitive.
For one immutable effect key, generation 0 has already been sent. Each issued
generation can arrive late or repeatedly. The receiver deduplicates *within*
a generation. There is deliberately no deduplication across generations.

Both closing an empty generation and accepting an arrival are serialized at
the same durable receiver. A local worker lease is not a generation. Safety
allows no progress and says nothing about whether a new send is authorized.
-/
namespace AgentWorkflow.AbsenceFence

open AgentWorkflow.GovernanceTakeover (State Lease Effect writeGate)

structure Receiver (key : Nat) where
  latest : Nat
  firstLive : Nat
  effects : List Nat
  deriving DecidableEq, Repr

inductive Event where
  | arrive (generation : Nat)
  | closeIfEmpty
  | issueNext
  | readOnly
  | restart
  deriving DecidableEq, Repr

variable {key : Nat}

def initial (k : Nat) : Receiver k := ⟨0, 0, []⟩

/-- The negative control stores the same absence marker but does not enforce
it on arrivals. It models a lookup that cannot exclude delayed writes. -/
def step (enforced : Bool) (s : Receiver key) : Event → Receiver key
  | .arrive g =>
    if g ≤ s.latest ∧ (enforced = false ∨ s.firstLive ≤ g) ∧ g ∉ s.effects then
      {s with effects := g :: s.effects}
    else s
  | .closeIfEmpty => if s.effects = [] then {s with firstLive := s.latest + 1} else s
  | .issueNext => if s.firstLive = s.latest + 1 then {s with latest := s.latest + 1} else s
  | .readOnly | .restart => s

def Safe (s : Receiver key) : Prop :=
  (s.firstLive = s.latest ∧ (s.effects = [] ∨ s.effects = [s.latest])) ∨
  (s.firstLive = s.latest + 1 ∧ s.effects = [])

theorem preserved (s : Receiver key) (e : Event) (h : Safe s) :
    Safe (step true s e) := by
  cases e with
  | readOnly | restart => exact h
  | closeIfEmpty =>
    simp only [step]
    split
    · exact Or.inr ⟨rfl, by assumption⟩
    · exact h
  | issueNext =>
    simp only [step]
    split
    · rename_i closed
      rcases h with ⟨live, _⟩ | ⟨_, empty⟩
      · omega
      · exact Or.inl ⟨closed, Or.inl empty⟩
    · exact h
  | arrive g =>
    simp only [step, Bool.true_eq_false, false_or]
    split
    · rename_i arrived
      obtain ⟨upper, lower, unseen⟩ := arrived
      rcases h with ⟨live, empty | prior⟩ | ⟨closed, _⟩
      · have same : g = s.latest := by omega
        exact Or.inl ⟨live, Or.inr (by simp [empty, same])⟩
      · have same : g = s.latest := by omega
        exact False.elim (unseen (by simp [same, prior]))
      · omega
    · exact h

theorem trace (s : Receiver key) (xs : List Event) (h : Safe s) :
    Safe (xs.foldl (step true) s) ∧ s.firstLive ≤ (xs.foldl (step true) s).firstLive := by
  induction xs generalizing s with
  | nil => exact ⟨h, Nat.le_refl _⟩
  | cons e xs ih =>
    obtain ⟨ok, le⟩ := ih (step true s e) (preserved s e h)
    refine ⟨ok, Nat.le_trans ?_ le⟩
    have bound : s.firstLive ≤ s.latest + 1 := by
      rcases h with ⟨a, _⟩ | ⟨a, _⟩ <;> omega
    cases e <;> simp only [step] <;> (repeat' split) <;> simp [bound]

theorem at_most_once (k : Nat) (xs : List Event) :
    (xs.foldl (step true) (initial k)).effects.length ≤ 1 := by
  have h := (trace (initial k) xs (Or.inl ⟨rfl, Or.inl rfl⟩)).1
  rcases h with ⟨_, e | e⟩ | ⟨_, e⟩ <;> simp [e]

/-- Project the authoritative receiver, using the generation as a synthetic
receipt number. An unanswered or empty read has no power to close a generation. -/
def view (s : Receiver key) : Effect :=
  match s.effects with
  | [] => if s.firstLive = s.latest + 1 then .verifiedAbsent else .unknown
  | g :: _ => .committed g

def Excluded (s : Receiver key) : Prop :=
  s.effects = [] ∧ ∀ (g : Nat), g ≤ s.latest → ∀ xs : List Event,
    let t := xs.foldl (step true) s
    step true t (.arrive g) = t

/-- Exact meaning of absence under the receiver invariant. If the latest
generation is still open, the empty suffix and one delayed arrival refute it. -/
theorem verified_absence_iff (s : Receiver key) (safe : Safe s) :
    view s = .verifiedAbsent ↔ Excluded s := by
  constructor
  · intro trusted
    have closed : s.effects = [] ∧ s.firstLive = s.latest + 1 := by
      cases he : s.effects with
      | cons g gs => simp [view, he] at trusted
      | nil => exact ⟨rfl, by simpa [view, he] using trusted⟩
    refine ⟨closed.1, ?_⟩
    intro g earlier xs
    have monotone := (trace s xs safe).2
    have late : ¬ (xs.foldl (step true) s).firstLive ≤ g := by omega
    simp [step, late]
  · rintro ⟨empty, stays⟩
    rcases safe with ⟨live, _⟩ | ⟨closed, _⟩
    · have impossible := congrArg Receiver.effects (stays s.latest (Nat.le_refl _) [])
      simp [step, live, empty] at impossible
    · simp [view, empty, closed]

/-- With no independent replay guarantee, the existing takeover gate can pass
only on sealed absence. Old deliveries then remain inert under any suffix. -/
theorem gate_excludes_late_writes (owner : State) (s : Receiver owner.binding.effectKey)
    (lease : Lease) (safe : Safe s)
    (allowed : writeGate {owner with effect := view s} owner.binding lease
      owner.binding.effectKey false = true) :
    Excluded s := by
  apply (verified_absence_iff s safe).mp
  cases h : view s with
  | verifiedAbsent => rfl
  | unknown | committed _ => simp [writeGate, h] at allowed

/-- Identical observation before the retry. Even with perfect per-generation
deduplication, a delayed generation 0 can make a second effect without a fence. -/
theorem late_write_example :
    let events : List Event :=
      [.closeIfEmpty, .restart, .issueNext, .arrive 1, .arrive 1, .arrive 0]
    view (step true (initial 7) .readOnly) = .unknown ∧
    view (step true (initial 7) .closeIfEmpty) = .verifiedAbsent ∧
    (events.foldl (step true) (initial 7)).effects = [1] ∧
    (events.foldl (step false) (initial 7)).effects = [0, 1] ∧
    ([.arrive 0, .closeIfEmpty, .issueNext, .arrive 1].foldl
      (step true) (initial 7)).effects = [0] := by decide

end AgentWorkflow.AbsenceFence
