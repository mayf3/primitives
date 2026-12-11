import AgentWorkflow.M5Dedup

namespace AgentWorkflow.M5Ledger
open AgentWorkflow.M5Dedup

def retired : GovInstance := {v9Inst with generation := 1, rootBudget := 9, active := false}
def current : GovInstance := {v9Inst with generation := 7, rootBudget := 1}
def importedRows := [retired, current]

theorem imported_unique : UniqueActive importedRows := by
  intro k
  have ha : v9Inst.active = true := rfl
  by_cases h : v9Inst.key = k <;> simp [activeCount, importedRows, retired, current, h, ha]

/-- Imported history is representable. No assertion that the frozen Init
    generates this ordering. Both ends are UniqueActive. -/
theorem historical_shadow :
    UniqueActive importedRows ∧
    UniqueActive (supersedeAt importedRows current.key v10Superseded.ver) ∧
    supersedeAt importedRows current.key v10Superseded.ver =
      [{v10Superseded with generation := 2, rootBudget := 9}] ∧
    current.generation = 7 ∧ current.rootBudget = 1 := by
  exact ⟨imported_unique, supersedeAt_unique _ _ _ imported_unique, by decide, rfl, rfl⟩

/-- Two stale readers independently append from the same snapshot. -/
theorem two_unfenced_writers :
    let a := supersede current v10Superseded.ver
    let b := supersede current ⟨"other", 11⟩
    activeCount [a, b] current.key = 2 := by decide

/-- Model of one root's durable transaction domain. The registry may have
    different kinds for that root. The root ledger, not a historical row,
    is authoritative for spending. History here is an append-only archive
    of *old snapshots*, not another source of active work. -/
inductive Mode where
  | old | paused | modern
  deriving DecidableEq, Repr

structure Book where
  rows : Registry
  archive : List Registry
  revision : Nat
  mode : Mode
  sealed : Bool
  spent : Nat
  hold : Option Nat
  cap : Nat
  deriving DecidableEq, Repr

def atRisk (s : Book) : Nat := s.spent + (if s.hold.isSome then 1 else 0)
def Safe (s : Book) : Prop :=
  UniqueActive s.rows ∧ atRisk s ≤ s.cap ∧
  (s.sealed = true → s.mode ≠ .old) ∧ (s.mode = .modern → s.sealed = true)

inductive Action where
  | stop | cut | resumeOld | resumeNew
  | rotate (key : ObligationKey) (expectedGeneration : Nat) (target : DefinitionVersion)
  | reserve (writer : Mode)
  | confirmed (ticket : Nat)
  | absentAndFenced (ticket : Nat)
  | timeout | crash

def activeAt (s : Book) (k : ObligationKey) :=
  findKey? (s.rows.filter (fun g => g.active)) k

/-- Joint cutover + ledger. Every successful state change advances an
    unbounded revision. Confirmation and fenced absence are authoritative
    events; no timeout or caller assertion can manufacture either event. -/
def delta (s : Book) : Action → Option Book
  | .stop => some {s with mode := .paused}
  | .cut =>
    if s.mode = .paused ∧ s.hold = none then some {s with sealed := true} else none
  | .resumeOld =>
    if s.mode = .paused ∧ s.sealed = false then some {s with mode := .old} else none
  | .resumeNew =>
    if s.mode = .paused ∧ s.sealed = true then some {s with mode := .modern} else none
  | .rotate k gen v =>
    match activeAt s k with
    | none => none
    | some g =>
      if s.sealed = true ∧ s.hold = none ∧ g.generation = gen then
        some {s with rows := replaceInstance s.rows k (supersede g v),
                     archive := s.rows :: s.archive}
      else none
  | .reserve writer =>
    if writer ≠ .paused ∧ s.mode = writer ∧ s.hold = none ∧ s.spent < s.cap then
      some {s with hold := some s.revision}
    else none
  | .confirmed id =>
    if s.hold = some id then some {s with spent := s.spent + 1, hold := none} else none
  | .absentAndFenced id =>
    if s.hold = some id then some {s with hold := none} else none
  | .timeout | .crash => none

def cas (s : Book) (cmd : Nat × Action) : Book :=
  if cmd.1 = s.revision then
    match delta s cmd.2 with
    | none => s
    | some u => {u with revision := s.revision + 1}
  else s

/-- The central preservation proof covers arbitrary interleavings at
    transaction boundaries. Safety is deliberately violable for raw Books. -/
theorem delta_safe (s u : Book) (a : Action) (hs : Safe s) (hd : delta s a = some u) :
    Safe u ∧ s.spent ≤ u.spent ∧ u.cap = s.cap ∧ (s.sealed = true → u.sealed = true) := by
  obtain ⟨hu, hb, ho, hm⟩ := hs
  cases a with
  | crash | timeout => simp [delta] at hd
  | rotate k gen v =>
    cases hg : activeAt s k with
    | none => simp [delta, hg] at hd
    | some g =>
      have hk : g.key = k := findKey_sound _ _ _ hg
      simp only [delta, hg] at hd
      split at hd
      · cases hd
        exact ⟨⟨replaceInstance_unique _ _ _ rfl hk hu, hb, ho, hm⟩, Nat.le_refl _, rfl, id⟩
      · contradiction
  | stop =>
    cases hd
    exact ⟨⟨hu, hb, by simp, by simp⟩, Nat.le_refl _, rfl, id⟩
  | cut | resumeOld | resumeNew | reserve _ | confirmed _ | absentAndFenced _ =>
    simp only [delta] at hd
    split at hd
    · rename_i guard
      cases hd
      simp only [atRisk] at hb
      simp [Safe, atRisk, hu] <;> simp_all <;> omega
    · contradiction

theorem cas_preserves (s : Book) (cmd : Nat × Action) (hs : Safe s) :
    Safe (cas s cmd) ∧ s.spent ≤ (cas s cmd).spent ∧ (cas s cmd).cap = s.cap ∧
    (s.sealed = true → (cas s cmd).sealed = true) := by
  unfold cas
  split
  · cases hd : delta s cmd.2 with
    | none => exact ⟨hs, Nat.le_refl _, rfl, id⟩
    | some u => exact delta_safe s u cmd.2 hs hd
  · exact ⟨hs, Nat.le_refl _, rfl, id⟩

theorem all_interleavings (cmds : List (Nat × Action)) (s : Book) (hs : Safe s) :
    let u := cmds.foldl cas s
    Safe u ∧ s.spent ≤ u.spent ∧ u.cap = s.cap ∧ (s.sealed = true → u.sealed = true) := by
  induction cmds generalizing s with
  | nil => exact ⟨hs, Nat.le_refl _, rfl, id⟩
  | cons a rest ih =>
    obtain ⟨hi, hsp, hc, hb⟩ := cas_preserves s a hs
    obtain ⟨ht, hsp', hc', hb'⟩ := ih _ hi
    exact ⟨ht, Nat.le_trans hsp hsp', hc'.trans hc, hb' ∘ hb⟩

theorem no_legacy_after_seal (cmds : List (Nat × Action)) (s : Book)
    (hs : Safe s) (h : s.sealed = true) : (cmds.foldl cas s).mode ≠ .old := by
  obtain ⟨⟨_, _, ho, _⟩, _, _, hb⟩ := all_interleavings cmds s hs
  exact ho (hb h)

theorem revision_monotone (s : Book) (cmd : Nat × Action) :
    s.revision ≤ (cas s cmd).revision := by
  unfold cas
  split
  · cases delta s cmd.2 <;> simp
  · exact Nat.le_refl _

theorem stale_after_interleavings (s : Book) (n : Nat) (a : Action)
    (rest : List (Nat × Action)) (h : n < s.revision) :
    cas (rest.foldl cas s) (n, a) = rest.foldl cas s := by
  induction rest generalizing s with
  | nil => simp [cas, Nat.ne_of_lt h]
  | cons b t ih => exact ih _ (Nat.lt_of_lt_of_le h (revision_monotone s b))

/-- Covers two arbitrarily delayed contenders, including a lost-ACK retry. -/
theorem one_winner (s u : Book) (a b : Action) (rest : List (Nat × Action))
    (h : delta s a = some u) :
    let first := cas s (s.revision, a)
    cas (rest.foldl cas first) (s.revision, b) = rest.foldl cas first := by
  apply stale_after_interleavings
  simp [cas, h]

theorem rotate_exact (s : Book) (g : GovInstance) (v : DefinitionVersion)
    (hg : activeAt s g.key = some g) (hb : s.sealed = true) (hh : s.hold = none) :
    let u := cas s (s.revision, .rotate g.key g.generation v)
    u.archive = s.rows :: s.archive ∧ u.spent = s.spent ∧ u.hold = none ∧
    activeAt u g.key = some (supersede g v) ∧
    (supersede g v).generation = g.generation + 1 ∧
    (supersede g v).rootBudget = g.rootBudget := by
  simp [cas, delta, hg, hb, hh]
  simp [activeAt, replaceInstance, supersede, findKey?]

theorem pending_blocks_rotation (s : Book) (ticket : Nat) (k : ObligationKey) (g : Nat)
    (v : DefinitionVersion) (h : s.hold = some ticket) :
    cas s (s.revision, .rotate k g v) = s ∧ cas s (s.revision, .timeout) = s ∧
    cas s (s.revision, .crash) = s := by
  cases hg : activeAt s k <;> simp [cas, delta, hg, h]

theorem pending_blocks_cut (s : Book) (ticket : Nat) (h : s.hold = some ticket) :
    cas s (s.revision, .cut) = s := by
  simp [cas, delta, h]

theorem exhausted_rejects_reservation (s : Book) (w : Mode) (h : s.cap ≤ s.spent) :
    cas s (s.revision, .reserve w) = s := by
  simp [cas, delta, Nat.not_lt.mpr h]

def initial : Book := ⟨importedRows, [], 0, .old, false, 0, none, 1⟩
theorem initial_safe : Safe initial := ⟨imported_unique, by decide, by simp [initial], by simp [initial]⟩

def rollout : List (Nat × Action) :=
  [(0,.stop), (1,.cut), (2,.rotate current.key 7 v10Superseded.ver),
   (2,.rotate current.key 7 ⟨"race", 11⟩), (3,.resumeNew), (4,.reserve .modern),
   (5,.timeout), (5,.crash), (5,.confirmed 4), (5,.confirmed 4), (6,.stop), (7,.resumeOld)]

theorem rollout_control :
    let u := rollout.foldl cas initial
    u.mode = .paused ∧ u.revision = 7 ∧ u.spent = 1 ∧ u.hold = none ∧
    u.archive = [importedRows] ∧ u.rows = [{v10Superseded with generation := 8, rootBudget := 1}] := by
  decide

theorem reversible_before_seal :
    ([(0,Action.stop), (1,.resumeOld)].foldl cas initial).mode = .old := by decide

end AgentWorkflow.M5Ledger
