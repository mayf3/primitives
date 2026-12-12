import Video.Temporal

/-!
# Completion-ledger feasibility on an integer clock

Each writer completion deposits one unit, each reader completion withdraws
one unit. Deposits at a tick are credited before withdrawals at the same tick.
This is aggregate completion accounting; it does not allocate a particular
text to a reader or verify availability when reading starts.
-/

namespace Video.Prefix

open Video.Temporal

/-- Check every cut of (lo, hi], including the empty prefix. -/
def NoOverdraft (lo hi : Int) (initial : Nat) (writers readers : List (Interval c)) : Prop :=
  ∀ t : Int, lo ≤ t → t ≤ hi →
    completedCount lo t readers ≤ initial + completedCount lo t writers

/-- Visit ticks in chronological order. All events ending at a tick form one
batch, regardless of their order in the two input lists. Reject any overdraft
before subtracting in Nat. -/
def replayTicks (writers readers : List (Interval c)) (lo : Int) (initial : Nat) :
    Nat → Option Nat
  | 0 => some initial
  | n + 1 =>
      let arrived := completedCount lo (lo + 1) writers
      let read := completedCount lo (lo + 1) readers
      if read ≤ initial + arrived then
        replayTicks writers readers (lo + 1) (remaining initial arrived read) n
      else none

/-- An empty window preserves the opening balance. Reversed bounds fail. -/
def replayWindow (lo hi : Int) (initial : Nat) (writers readers : List (Interval c)) :
    Option Nat :=
  if lo ≤ hi then replayTicks writers readers lo initial (hi - lo).toNat else none

theorem empty_count (lo : Int) (events : List (Interval c)) :
    completedCount lo lo events = 0 := by
  induction events with
  | nil => rfl
  | cons i rest ih =>
      have h : ¬ (lo < i.finish ∧ i.finish ≤ lo) := by omega
      simp [completedCount, h, ih]

/-- The endpoint shared by adjacent windows is counted exactly once. -/
theorem count_split (lo mid hi : Int) (h₁ : lo ≤ mid) (h₂ : mid ≤ hi)
    (events : List (Interval c)) :
    completedCount lo hi events = completedCount lo mid events + completedCount mid hi events := by
  induction events with
  | nil => rfl
  | cons i rest ih =>
      simp only [completedCount]
      split <;> split <;> split <;> omega

theorem prefix_step (lo hi : Int) (h : lo < hi) (initial : Nat)
    (writers readers : List (Interval c)) :
    NoOverdraft lo hi initial writers readers ↔
      completedCount lo (lo + 1) readers ≤ initial + completedCount lo (lo + 1) writers ∧
      NoOverdraft (lo + 1) hi
        (remaining initial (completedCount lo (lo + 1) writers) (completedCount lo (lo + 1) readers))
        writers readers := by
  constructor
  · intro safe
    have first := safe (lo + 1) (by omega) (by omega)
    refine ⟨first, ?_⟩
    intro t lower upper
    have budget := safe t (by omega) upper
    rw [count_split lo (lo + 1) t (by omega) lower readers,
        count_split lo (lo + 1) t (by omega) lower writers] at budget
    unfold remaining
    omega
  · rintro ⟨first, tail⟩ t lower upper
    by_cases eq : t = lo
    · rw [eq, empty_count, empty_count]
      omega
    · have budget := tail t (by omega) upper
      unfold remaining at budget
      rw [count_split lo (lo + 1) t (by omega) (by omega) readers,
          count_split lo (lo + 1) t (by omega) (by omega) writers]
      omega

theorem replay_ticks_iff (writers readers : List (Interval c)) (lo : Int)
    (initial final n : Nat) :
    replayTicks writers readers lo initial n = some final ↔
      NoOverdraft lo (lo + n) initial writers readers ∧
      final + completedCount lo (lo + n) readers = initial + completedCount lo (lo + n) writers := by
  induction n generalizing lo initial with
  | zero =>
      simp only [Int.ofNat_zero, Int.add_zero, replayTicks, Option.some.injEq, empty_count,
        Nat.add_zero]
      constructor
      · intro eq
        refine ⟨?_, eq.symm⟩
        intro t lower upper
        have et : t = lo := by omega
        rw [et, empty_count]
        omega
      · exact fun h => h.2.symm
  | succ n ih =>
      rw [show lo + (↑(n + 1) : Int) = lo + 1 + n by omega,
        prefix_step lo (lo + 1 + n) (by omega),
        count_split lo (lo + 1) (lo + 1 + n) (by omega) (by omega) readers,
        count_split lo (lo + 1) (lo + 1 + n) (by omega) (by omega) writers]
      simp only [replayTicks]
      split
      · rename_i first
        rw [ih, and_iff_right first]
        apply and_congr_right
        intro _
        unfold remaining
        omega
      · rename_i fail
        simp [fail]

/-- Replay is exact, including the returned balance. -/
theorem replay_window_iff (lo hi : Int) (initial final : Nat) (writers readers : List (Interval c)) :
    replayWindow lo hi initial writers readers = some final ↔
      lo ≤ hi ∧ NoOverdraft lo hi initial writers readers ∧
      final + completedCount lo hi readers = initial + completedCount lo hi writers := by
  unfold replayWindow
  split
  · rw [replay_ticks_iff, show lo + (↑(hi - lo).toNat : Int) = hi by omega]
    exact (and_iff_right ‹lo ≤ hi›).symm
  · rename_i fail
    simp [fail]

theorem replay_success_iff (lo hi : Int) (initial : Nat) (writers readers : List (Interval c)) :
    (∃ final, replayWindow lo hi initial writers readers = some final) ↔
      lo ≤ hi ∧ NoOverdraft lo hi initial writers readers := by
  constructor
  · rintro ⟨final, run⟩
    obtain ⟨bounds, safe, _⟩ := (replay_window_iff ..).mp run
    exact ⟨bounds, safe⟩
  · rintro ⟨bounds, safe⟩
    refine ⟨remaining initial (completedCount lo hi writers) (completedCount lo hi readers),
      (replay_window_iff ..).mpr ⟨bounds, safe, ?_⟩⟩
    exact queue_balance _ _ _ (safe hi bounds (Int.le_refl _))

/-! ## Changes of clock

A target tick need not be the image of a source tick. Pull every cut back
to the last source tick whose image has been reached, even before zero. -/

def pullback (m : Affine c d) (u : Int) : Int := (u - m.offset) / m.scale

theorem pullback_iff (m : Affine c d) (t u : Int) :
    m.at t ≤ u ↔ t ≤ pullback m u := by
  unfold pullback Affine.at
  rw [Int.le_ediv_iff_mul_le m.positive, Int.mul_comm t m.scale]
  omega

theorem count_at_cut (m : Affine c d) (lo u : Int) (events : List (Interval c)) :
    completedCount (m.at lo) u (events.map m.mapInterval) =
      completedCount lo (pullback m u) events := by
  induction events with
  | nil => rfl
  | cons i rest ih =>
      simp only [List.map_cons, completedCount, Affine.mapInterval,
        affine_lt_iff, pullback_iff, ih]

theorem affine_prefix_iff (m : Affine c d) (lo hi : Int) (initial : Nat)
    (writers readers : List (Interval c)) :
    NoOverdraft (m.at lo) (m.at hi) initial (writers.map m.mapInterval) (readers.map m.mapInterval) ↔
      NoOverdraft lo hi initial writers readers := by
  constructor
  · intro safe t lower upper
    have budget := safe (m.at t) ((affine_le_iff ..).mpr lower) ((affine_le_iff ..).mpr upper)
    rwa [affine_completed_count, affine_completed_count] at budget
  · intro safe u lower upper
    have reached : m.at (pullback m u) ≤ u := (pullback_iff ..).mpr (Int.le_refl _)
    rw [count_at_cut, count_at_cut]
    exact safe _ ((pullback_iff ..).mp lower)
      ((affine_le_iff ..).mp (Int.le_trans reached upper))

/-- The entire success/failure result and balance survive a shared positive
integer affine map, even when ticks are inserted between event endpoints. -/
theorem affine_replay (m : Affine c d) (lo hi : Int) (initial : Nat)
    (writers readers : List (Interval c)) :
    replayWindow (m.at lo) (m.at hi) initial (writers.map m.mapInterval) (readers.map m.mapInterval) =
      replayWindow lo hi initial writers readers := by
  apply Option.eq_of_eq_some
  intro final
  rw [replay_window_iff, replay_window_iff, affine_le_iff, affine_prefix_iff,
    affine_completed_count, affine_completed_count]

/-! ## Controls -/

/-- Identical totals hide a missing unit at tick 1. Reversing the order
of those two completions makes the same closing balance attainable. -/
theorem final_budget_misses_early_read :
    completedCount 0 2 ([⟨0, 1⟩] : List (Interval .schematic)) =
      completedCount 0 2 ([⟨1, 2⟩] : List (Interval .schematic)) ∧
    replayWindow 0 2 0 ([⟨1, 2⟩] : List (Interval .schematic)) [⟨0, 1⟩] = none ∧
    replayWindow 0 2 0 ([⟨0, 1⟩] : List (Interval .schematic)) [⟨1, 2⟩] = some 0 := by
  decide

/-- The left endpoint is excluded. Two distinct writers supply two units
at the right endpoint, credited before a simultaneous reader completion. -/
theorem same_tick_batch :
    replayWindow 0 1 0 ([⟨-1, 0⟩, ⟨0, 1⟩, ⟨0, 1⟩] : List (Interval .schematic))
      [⟨0, 1⟩] = some 1 := by
  decide

theorem four_window_replay :
    replayWindow 2 8 1 fourWriters firstReader = some 4 := by
  decide

end Video.Prefix
