import AgentWorkflow.M5Ledger
import AgentWorkflow.M5Protocol

namespace AgentWorkflow.M5LedgerCases
open AgentWorkflow.M5Ledger AgentWorkflow.M5Dedup

abbrev Row := String × List (String × String)

/-- Admission inside one domain, serialized at the normalized obligation.
    It may replace inactive history but never substitutes a live generation. -/
def submit (r : Registry) (i : GovInstance) :=
  if activeCount r i.key = 0 then admitInstance r i else r

theorem submit_unique (r : Registry) (i : GovInstance) (h : UniqueActive r) :
    UniqueActive (submit r i) := by
  unfold submit
  split
  · exact admitInstance_unique r i h
  · exact h

theorem submit_live_unchanged (r : Registry) (i : GovInstance)
    (h : activeCount r i.key ≠ 0) : submit r i = r := by simp [submit, h]

def old : GovInstance := {v9Inst with ver := ⟨"v4", 4⟩}
def other : GovInstance := {v9Inst with key := ⟨"s", "stall"⟩}
def count (r : Registry) := activeCount r old.key + activeCount r other.key

def race (name : String) (a b : GovInstance) : Row :=
  let r := submit (submit [] a) b
  let roots := (r.filter (fun g => g.active)).map (fun g => g.key.root)
  ("ledger." ++ name, [("active", toString (count r)),
                         ("distinctRoots", toString roots.eraseDups.length)])

/-- Active counts are order independent for all racing pairs in this suite.
    The winning definition under contention is intentionally unspecified. -/
theorem race_order :
    count (submit (submit [] old) v9Inst) = count (submit (submit [] v9Inst) old) ∧
    count (submit (submit [] old) other) = count (submit (submit [] other) old) := by decide

def book (r : Registry) : Book := ⟨r, [], 0, .modern, true, 0, none, 2⟩

def reusable (r : Registry) (generation : Nat) (target : DefinitionVersion) : Bool :=
  match activeAt (book r) v9Inst.key with
  | none => false
  | some g => reuseCandidate g v9Inst.key generation target

def lookup (name : String) (r : Registry) (gen : Nat := 2)
    (target : DefinitionVersion := v9Inst.ver) : Row :=
  ("ledger." ++ name, [("reuse", toString (reusable r gen target))])

/-- Same lookup bytes and live row, two different expected generations.
    No function of those bytes and rows alone can decide both correctly. -/
theorem must_supply_generation :
    ¬ ∃ f : Registry → Bool, ∀ g, f [v9Inst] = reusable [v9Inst] g v9Inst.ver := by
  rintro ⟨f,h⟩
  have contra := (h 2).symm.trans (h 3)
  exact (by decide : reusable [v9Inst] 2 v9Inst.ver ≠ reusable [v9Inst] 3 v9Inst.ver) contra

/-- Observe only effect multiplicity. In this projection "deliver" is a
    commit and "pause" is local. Neither PG fencing nor a service-side hold
    is inferred from the projection. -/
def delayed : Row :=
  let step := AgentWorkflow.M5Protocol.applyOp AgentWorkflow.M5AnchoredDelivery.demoAuthority
    AgentWorkflow.M5AnchoredDelivery.posAnchoredDelivery AgentWorkflow.M5Remote.accepted 0
  let before := [AgentWorkflow.M5Protocol.Op.timeout, .pause 1].foldl step AgentWorkflow.M5Protocol.exampleStart
  let after := step before (.deliver 45)
  let last := [AgentWorkflow.M5Protocol.Op.observe, .settle 2, .deliver 45, .deliver 46].foldl step after
  ("handoff.delayedCommit", [("before", toString before.remote.effects),
     ("after", toString after.remote.effects), ("final", toString last.remote.effects)])

def vectors : List Row :=
  let history := [{old with active := false}, v9Inst]
  let target := v9Inst.ver
  let first := book [old]
  let rotated := cas first (0, .rotate old.key 2 target)
  let interrupted := cas rotated (1, .crash)
  let retiredRow := {v9Inst with active := false}
  [delayed, race "sameRef" old v9Inst, race "sameRequest" v9Inst v9Inst,
   race "alias" old v9Inst, race "nullRef" old v9Inst,
   race "twoRoots" old other, race "sharedRef" old other,
   lookup "identical" [v9Inst], lookup "clock" [v9Inst],
   -- Graph version numbers do not determine compatibility. These two cases
   -- intentionally vary the independent compatibility ruling for the same pair.
   lookup "compatible" [old] 2 ⟨"v9", 4⟩,
   lookup "incompatible" [old], lookup "stale" [v9Inst] 3,
   lookup "foreign" [],
   ("ledger.history", [("reuse", toString (reusable history 2 target)),
      ("pickedRetired", toString ((activeAt (book history) old.key).map
        (fun i => i.active) == some false))]),
   ("ledger.split", [("active", toString (activeCount interrupted.rows old.key))]),
   ("ledger.terminal", [("admitted", toString
     (decide (activeCount (submit [retiredRow] v9Inst) old.key = 1)))])]

end AgentWorkflow.M5LedgerCases
