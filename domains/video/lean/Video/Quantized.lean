import Video.Prefix

/-!
A single fractional clock conversion, followed by flooring each *absolute*
endpoint. The phase uses numerator units. Arbitrary signed timestamps and
phase are allowed. No independent clip offsets, floating point conversion,
nearest-tick rounding, frame insertion or frame dropping are assumed.
-/

namespace Video.Quantized

open Video.Temporal Video.Prefix

structure Grid (inputClock outputClock : Clock) where
  num : Int
  den : Int
  phase : Int
  numPos : 0 < num
  denPos : 0 < den

def Grid.tick (g : Grid c d) (t : Int) : Int :=
  (t * g.num + g.phase) / g.den

def Grid.mapInterval (g : Grid c d) (i : Interval c) : Interval d :=
  ⟨g.tick i.start, g.tick i.finish⟩

/-- Recover the exact integer model without changing clock tags. -/
def exactGrid (a : Affine c d) : Grid c d :=
  ⟨a.scale, 1, a.offset, a.positive, by decide⟩

theorem exact_grid_agrees (a : Affine c d) (i : Interval c) :
    (exactGrid a).mapInterval i = a.mapInterval i := by
  simp [Grid.mapInterval, Grid.tick, exactGrid, Affine.mapInterval, Affine.at, Int.mul_comm]

theorem tick_bounds (g : Grid c d) (t : Int) :
    g.tick t * g.den ≤ t * g.num + g.phase ∧
    t * g.num + g.phase < g.tick t * g.den + g.den := by
  exact ⟨(Int.le_ediv_iff_mul_le g.denPos).mp (Int.le_refl (g.tick t)),
    (Int.ediv_le_iff_le_mul g.denPos).mp (Int.le_refl (g.tick t))⟩

/-- The two endpoint errors subtract. Absolute duration error is strictly
less than one output tick, even for negative timestamps. -/
theorem duration_error (g : Grid c d) (i : Interval c) :
    let err := duration (g.mapInterval i) * g.den - duration i * g.num
    (-g.den < err ∧ err < g.den) := by
  have hs := tick_bounds g i.start
  have hf := tick_bounds g i.finish
  simp only [duration, Grid.mapInterval, Int.sub_mul]
  omega

theorem tick_mono (g : Grid c d) {x y : Int} (h : x ≤ y) :
    g.tick x ≤ g.tick y :=
  Int.ediv_le_ediv g.denPos
    (Int.add_le_add_right (Int.mul_le_mul_of_nonneg_right h (Int.le_of_lt g.numPos)) _)

theorem tick_strict_of_span (g : Grid c d) {x y : Int}
    (span : g.den ≤ (y - x) * g.num) : g.tick x < g.tick y := by
  have h := (duration_error g ⟨x, y⟩).1
  change -g.den < (g.tick y - g.tick x) * g.den - (y - x) * g.num at h
  rw [Int.sub_mul] at h
  exact Int.lt_of_mul_lt_mul_right (by omega : g.tick x * g.den < g.tick y * g.den)
    (Int.le_of_lt g.denPos)

theorem overlap_iff_ticks (g : Grid c d) (i j : Interval c) :
    overlaps (g.mapInterval i) (g.mapInterval j) ↔
      g.tick (max i.start j.start) < g.tick (min i.finish j.finish) := by
  have start : max (g.tick i.start) (g.tick j.start) = g.tick (max i.start j.start) := by
    rcases Int.le_total i.start j.start with h | h
    · rw [Int.max_eq_right h, Int.max_eq_right (tick_mono g h)]
    · rw [Int.max_eq_left h, Int.max_eq_left (tick_mono g h)]
  have finish : min (g.tick i.finish) (g.tick j.finish) = g.tick (min i.finish j.finish) := by
    rcases Int.le_total i.finish j.finish with h | h
    · rw [Int.min_eq_left h, Int.min_eq_left (tick_mono g h)]
    · rw [Int.min_eq_right h, Int.min_eq_right (tick_mono g h)]
  simp only [overlaps, Grid.mapInterval, start, finish]

theorem overlap_reflects (g : Grid c d) (i j : Interval c)
    (h : overlaps (g.mapInterval i) (g.mapInterval j)) : overlaps i j := by
  rw [overlap_iff_ticks] at h
  apply Int.lt_of_not_ge
  intro reversed
  have := tick_mono g reversed
  omega

/-- Exactly the spans that survive *every* alignment of the output grid.
For necessity align the left edge with tick zero. This also handles invalid
intervals and intervals meeting at a single endpoint. -/
theorem overlap_every_phase_iff (g : Grid c d) (i j : Interval c) :
    (∀ p : Int, let m : Grid c d := { g with phase := p }
                overlaps (m.mapInterval i) (m.mapInterval j)) ↔
    g.den ≤ (min i.finish j.finish - max i.start j.start) * g.num := by
  constructor
  · intro allPhases
    have h := allPhases (-(max i.start j.start * g.num))
    dsimp only at h
    rw [overlap_iff_ticks] at h
    simp only [Grid.tick, Int.add_right_neg, Int.zero_ediv] at h
    rw [Int.sub_mul]
    have h1 : 1 ≤ (min i.finish j.finish * g.num + -(max i.start j.start * g.num)) /
        g.den := by omega
    have := (Int.le_ediv_iff_mul_le g.denPos).mp h1
    rw [Int.one_mul] at this
    omega
  · intro span p
    exact (overlap_iff_ticks ({ g with phase := p } : Grid c d) i j).mpr
      (tick_strict_of_span _ span)

/-- Largest input tick mapping at or before the output cut u. It need
not map *to* u when the output grid has gaps. -/
def Grid.lastInput (g : Grid c d) (u : Int) : Int :=
  (u * g.den + g.den - 1 - g.phase) / g.num

theorem cut_iff (g : Grid c d) (t u : Int) :
    g.tick t ≤ u ↔ t ≤ g.lastInput u := by
  rw [Grid.tick, Grid.lastInput, Int.ediv_le_iff_le_mul g.denPos,
    Int.le_ediv_iff_mul_le g.numPos]
  omega

/-- Pull the output cuts back to the source clock. No injectivity or
surviving interval width is required for counts of completion endpoints. -/
theorem completed_count_pullback (g : Grid c d) (lo hi : Int)
    (events : List (Interval c)) :
    completedCount lo hi (events.map g.mapInterval) =
      completedCount (g.lastInput lo) (g.lastInput hi) events := by
  induction events with
  | nil => rfl
  | cons i rest ih =>
      have lower : lo < g.tick i.finish ↔ g.lastInput lo < i.finish := by
        have := cut_iff g i.finish lo
        omega
      simp only [List.map_cons, completedCount, Grid.mapInterval, lower, cut_iff, ih]

theorem last_input_mono (g : Grid c d) {u v : Int} (h : u ≤ v) :
    g.lastInput u ≤ g.lastInput v := by
  have reached := (cut_iff g (g.lastInput u) u).mpr (Int.le_refl _)
  exact (cut_iff g _ v).mp (Int.le_trans reached h)

/-- For the *pulled-back* source window, success and exact closing balance
survive flooring. The reverse implication does not hold if ticks coalesce. -/
theorem replay_survives (g : Grid c d) (lo hi : Int) (ordered : lo ≤ hi)
    (initial final : Nat) (writers readers : List (Interval c))
    (run : replayWindow (g.lastInput lo) (g.lastInput hi) initial writers readers = some final) :
    replayWindow lo hi initial (writers.map g.mapInterval) (readers.map g.mapInterval) =
      some final := by
  obtain ⟨_, safe, balance⟩ := (replay_window_iff ..).mp run
  apply (replay_window_iff ..).mpr
  rw [completed_count_pullback, completed_count_pullback]
  refine ⟨ordered, ?_, balance⟩
  intro t lower upper
  rw [completed_count_pullback, completed_count_pullback]
  exact safe _ (last_input_mono g lower) (last_input_mono g upper)

def half : Grid .source .presentation := ⟨1, 2, 0, by decide, by decide⟩

/-- Both clips remain nonempty. Their one-tick intersection disappears. -/
theorem thin_overlap_lost :
    let a : Interval .source := ⟨0, 3⟩
    let b : Interval .source := ⟨2, 4⟩
    overlaps a b ∧ half.mapInterval a = ⟨0, 1⟩ ∧ half.mapInterval b = ⟨1, 2⟩ ∧
      ¬ overlaps (half.mapInterval a) (half.mapInterval b) := by
  decide

/-- Simply mapping both cuts can both lose a completion at the open end
and admit a later one at the closed end, masking the change in a total. -/
theorem mapped_cuts_swap_events :
    let a : Interval .source := ⟨-2, 1⟩
    let b : Interval .source := ⟨0, 3⟩
    completedCount 0 2 [a] = 1 ∧ completedCount 0 2 [b] = 0 ∧
    completedCount (half.tick 0) (half.tick 2) [half.mapInterval a] = 0 ∧
    completedCount (half.tick 0) (half.tick 2) [half.mapInterval b] = 1 := by
  decide

/-- A reader finishing at 2 precedes the writer finishing at 3. Both
finish at output tick 1, where arrival-first batching hides the overdraft. -/
theorem merged_ticks_hide_overdraft :
    let writers : List (Interval .source) := [⟨0, 3⟩]
    let readers : List (Interval .source) := [⟨0, 2⟩]
    replayWindow (half.lastInput 0) (half.lastInput 1) 0 writers readers = none ∧
    replayWindow 0 1 0 (writers.map half.mapInterval) (readers.map half.mapInterval) = some 0 := by
  decide

end Video.Quantized
