import AgentWorkflow.WpbB3FairReconcile

namespace AgentWorkflow.M5Fairness
open AgentWorkflow.WpbB3FairReconcile

def poison : Candidate := ⟨"x", .outcomeUnknown⟩
def healthy : Candidate := ⟨"h", .created⟩
def mixed : FairState := {fairStart 2 1 with queue := [poison, healthy]}

/-- This is not a counterexample to the all-created theorem. Its extension
    to arbitrary finite queues would be false, even with a positive cap. -/
theorem unknown_fixed_point (n : Nat) : runCycles n mixed = mixed := by
  induction n with
  | zero => rfl
  | succ n ih =>
    have fixed : nextCycle mixed = mixed := rfl
    rw [runCycles, fixed, ih]

theorem accumulated_spend_is_not_a_cycle_cap :
    let s := runCycles 2 (fairStart 2 1)
    s.repairSpent = 2 ∧ s.rootRepairBudget = 1 ∧ s.backlog = 0 := by decide

/-- Distinct keys and a committed successor cursor avoid this specific stall. -/
theorem distinct_cursor_progress :
    let q := [poison, healthy]
    let r := scan q none 2 1 2 {}
    r.reserved = 1 ∧ r.created = 0 ∧ r.cursor = some "x" ∧
      (scan q r.cursor 2 1 2 {}).created = 1 := by decide

/-- A cursor denotes its intended occurrence exactly when no earlier job
    shadows it. Full, unique identities discharge this prefix condition. -/
theorem cursor_position (pre post : List Candidate) (job : Candidate) (start : Nat)
    (h : job.key ∉ pre.map Candidate.key) :
    indexOfKey (pre ++ job :: post) job.key start = some (start + pre.length) := by
  induction pre generalizing start with
  | nil => simp [indexOfKey]
  | cons a pre ih =>
    simp only [List.map_cons, List.mem_cons, not_or] at h
    simp only [List.cons_append, indexOfKey, if_neg (Ne.symm h.1), ih (start + 1) h.2,
      List.length_cons]
    congr 1
    omega

theorem unique_cursor_position (pre post : List Candidate) (job : Candidate)
    (h : ((pre ++ job :: post).map Candidate.key).Nodup) :
    indexOfKey (pre ++ job :: post) job.key 0 = some pre.length := by
  have absent : job.key ∉ pre.map Candidate.key := by
    induction pre with
    | nil => simp
    | cons a pre ih =>
      rw [List.cons_append, List.map_cons, List.nodup_cons] at h
      rw [List.map_cons, List.mem_cons, not_or]
      refine ⟨?_, ih h.2⟩
      intro he
      exact h.1 (by simp [he])
  simpa using cursor_position pre post job 0 absent

def collision := [poison, poison, healthy]

/-- Persist the cursor, as in the bridge, unlike nextCycle. With two
    distinct jobs projected onto the same key even persistence is insufficient. -/
def walk : Nat → Option String → Nat
  | 0, _ => 0
  | n+1, c =>
    let r := scan collision c 3 1 3 {}
    r.created + walk n r.cursor

theorem duplicate_cursor_starves (n : Nat) (c : Option String)
    (h : c = none ∨ c = some "x") : walk n c = 0 := by
  induction n generalizing c with
  | zero => rfl
  | succ n ih =>
    have t := ih (some "x") (Or.inr rfl)
    rcases h with rfl | rfl <;> change 0 + walk n (some "x") = 0 <;> omega

/-- Mixed prefixes also invalidate 'drop the count created' as a way of
    removing exactly the admitted identities. -/
theorem reused_prefix_loses_identity :
    let s := nextCycle {mixed with queue := [⟨"z", .reused⟩, healthy]}
    s.created = 1 ∧ s.queue = [healthy] := by decide

/-! Candidate service rule. Queue entries are occurrences. Each committed
    turn pops exactly one entry for examination, even on an ambiguous result.
    Fresh arrivals and eligible retries go to the tail. A missed turn leaves
    the persistent order unchanged. No claim of success for the selected job. -/
inductive Turn where
  | pause
  | serve (arrivals : List Nat)

def opportunities : List Turn → Nat
  | [] => 0
  | .pause :: t => opportunities t
  | .serve _ :: t => opportunities t + 1

def examined : List Turn → List Nat → List Nat
  | [], _ => []
  | .pause :: ts, q => examined ts q
  | .serve arrivals :: ts, [] => examined ts arrivals
  | .serve arrivals :: ts, j :: rest => j :: examined ts (rest ++ arrivals)

/-- Arbitrary finite bursts, retries, and crash stutters. The occurrence
    initially at index k is examined at exactly the (k+1)-st service.
    No global bound on new arrivals is used. -/
theorem rank_bound (ts : List Turn) (before after : List Nat) (j : Nat)
    (h : before.length < opportunities ts) :
    (examined ts (before ++ j :: after))[before.length]? = some j := by
  induction ts generalizing before after with
  | nil => simp [opportunities] at h
  | cons event ts ih =>
    cases event with
    | pause => exact ih before after h
    | serve arrivals =>
      cases before with
      | nil => rfl
      | cons a rest =>
        simp only [opportunities, List.length_cons, Nat.succ_lt_succ_iff] at h
        simp only [List.cons_append, examined, List.length_cons, List.getElem?_cons_succ,
          List.append_assoc, List.cons_append]
        exact ih rest (after ++ arrivals) h

theorem no_wall_clock_bound (n j : Nat) :
    examined (List.replicate n .pause) [j] = [] := by
  induction n with
  | zero => rfl
  | succ n ih => rw [List.replicate_succ, examined, ih]

theorem service_controls :
    examined [.serve [1,4], .pause, .serve [2], .serve [5]] [1,2,3] = [1,2,3] := by
  decide

end AgentWorkflow.M5Fairness
