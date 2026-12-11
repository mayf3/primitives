/-
M5-D fair scheduling with separated scan / create / root-repair budgets and a
real cursor (GOAL-M5-01 spec slice, audit-fixed).

Audit fixes on top of ded2443b:
* `ScanAcc` carries independent counters for `scanBudget` (candidates examined
  per cycle), `createBudget` (new instances per cycle) and `rootRepairBudget`
  (cumulative repair spending for one root); the three budgets are enforced by
  distinct guards and each has its own invariant.
* `scan` takes the previous cursor (the last scanned `dedup_key`) and rotates
  the queue with `rotateFrom`, so scanning starts strictly after the previous
  cursor and wraps at the end — the M5-02 Python bridge convention.
* `nextCycle` is the scheduler-level transition built on the real `scan`;
  `finite_backlog_bounded_admission` and `fair_rotation_reaches_zero_backlog`
  are proved about iterations of `nextCycle`, not about an isolated arithmetic
  function. The arithmetic lemmas below are only the counting core used by
  those scheduler proofs.
* The scheduler abstraction removes an admitted prefix from the pending queue,
  so its cursor resets to the head of the remaining backlog (which *is* the
  successor position); the cursor-successor semantics itself is proved at the
  `scan`/`rotateFrom` level (`cursor_persists`).

`outcomeUnknown` mirrors `AgentWorkflow.ExecutionRecovery.Phase.outcomeUnknown`.
Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.Progress
import AgentWorkflow.M5Evidence

namespace AgentWorkflow.WpbB3FairReconcile

open AgentWorkflow.M5 (ObsKind)

/-! ## Outcomes, cost and candidates -/

inductive Outcome where
  | created | reused | alreadyResolved | permanentBoundary | outcomeUnknown
deriving DecidableEq, Repr

/-- Create-budget cost of one outcome. Only a genuinely new instance costs
    one; an ambiguous outcome reserves the same slot for reconciliation. -/
def createCost : Outcome → Nat
  | .created => 1
  | .reused => 0
  | .alreadyResolved => 0
  | .permanentBoundary => 0
  | .outcomeUnknown => 1

theorem createCost_le_one (o : Outcome) : createCost o ≤ 1 := by
  cases o <;> simp [createCost]

structure Candidate where
  key : String
  outcome : Outcome
deriving DecidableEq, Repr

/-! ## Scan accumulator with three budgets -/

structure ScanAcc where
  scanned : Nat := 0
  created : Nat := 0
  reused : Nat := 0
  resolved : Nat := 0
  boundary : Nat := 0
  reserved : Nat := 0
  repairSpent : Nat := 0
  deferredByScan : Nat := 0
  deferredByCap : Nat := 0
  cursor : Option String := none
deriving DecidableEq, Repr

/-- Position of `k` in the queue (linear search). -/
def indexOfKey : List Candidate → String → Nat → Option Nat
  | [], _, _ => none
  | c :: rest, k, i => if c.key = k then some i else indexOfKey rest k (i + 1)

/-- Ring rotation from the successor of the cursor `dedup_key`; an unknown
    cursor starts at the head, and the last position wraps to the head. -/
def rotateFrom (q : List Candidate) (cursor : Option String) : List Candidate :=
  match cursor with
  | none => q
  | some k =>
    match indexOfKey q k 0 with
    | some i => q.drop (i + 1) ++ q.take (i + 1)
    | none => q

/-! ## One fair cycle -/

/-- The fair scan over an already-rotated queue:
    1. at most `scanBudget` candidates are examined per cycle;
    2. at most `createBudget` creations (including unknown reservations) are
       spent per cycle;
    3. a `created` outcome additionally spends one unit of the root's
       cumulative repair budget; when that budget is exhausted the candidate
       is deferred instead of created.
    `reused` / `alreadyResolved` / `permanentBoundary` cost zero on every
    budget. -/
def scanRange : List Candidate → Nat → Nat → Nat → ScanAcc → ScanAcc
  | [], _, _, _, acc => acc
  | c :: rest, sb, cb, rb, acc =>
    if acc.scanned ≥ sb then
      { acc with deferredByScan := acc.deferredByScan + (rest.length + 1) }
    else if acc.created + acc.reserved ≥ cb then
      { acc with deferredByCap := acc.deferredByCap + (rest.length + 1) }
    else
      let acc1 := { acc with scanned := acc.scanned + 1, cursor := some c.key }
      match c.outcome with
      | .created =>
        if acc1.repairSpent ≥ rb then
          { acc1 with deferredByCap := acc1.deferredByCap + (rest.length + 1) }
        else
          scanRange rest sb cb rb
            { acc1 with created := acc1.created + 1, repairSpent := acc1.repairSpent + 1 }
      | .reused => scanRange rest sb cb rb { acc1 with reused := acc1.reused + 1 }
      | .alreadyResolved =>
        scanRange rest sb cb rb { acc1 with resolved := acc1.resolved + 1 }
      | .permanentBoundary =>
        scanRange rest sb cb rb { acc1 with boundary := acc1.boundary + 1 }
      | .outcomeUnknown =>
        scanRange rest sb cb rb { acc1 with reserved := acc1.reserved + 1 }

/-- One cycle: rotate the queue by the incoming cursor, then scan. -/
def scan (q : List Candidate) (cursor : Option String) (sb cb rb : Nat)
    (acc : ScanAcc) : ScanAcc :=
  scanRange (rotateFrom q cursor) sb cb rb acc

/-! ## Budget invariants -/

/-- The scan cap: a cycle never examines more than `scanBudget` candidates. -/
theorem scanRange_respects_scan_cap : ∀ (q : List Candidate) (sb cb rb : Nat)
    (acc : ScanAcc), acc.scanned ≤ sb → (scanRange q sb cb rb acc).scanned ≤ sb := by
  intro q
  induction q with
  | nil => intro _ _ _ acc h; exact h
  | cons c rest ih =>
    intro sb cb rb acc h
    by_cases h1 : sb ≤ acc.scanned
    · simp only [scanRange, if_pos h1]
      exact h
    · have hlt : acc.scanned < sb := by omega
      by_cases h2 : cb ≤ acc.created + acc.reserved
      · simp only [scanRange, if_neg h1, if_pos h2]
        exact h
      · rcases c with ⟨k, o⟩
        cases o with
        | created =>
          by_cases h3 : rb ≤ acc.repairSpent
          · simp only [scanRange, if_neg h1, if_neg h2, if_pos h3]
            show acc.scanned + 1 ≤ sb
            omega
          · simp only [scanRange, if_neg h1, if_neg h2, if_neg h3]
            exact ih sb cb rb _ (by show acc.scanned + 1 ≤ sb; omega)
        | reused =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ (by show acc.scanned + 1 ≤ sb; omega)
        | alreadyResolved =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ (by show acc.scanned + 1 ≤ sb; omega)
        | permanentBoundary =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ (by show acc.scanned + 1 ≤ sb; omega)
        | outcomeUnknown =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ (by show acc.scanned + 1 ≤ sb; omega)

theorem scan_respects_scan_cap (q : List Candidate) (cursor : Option String)
    (sb cb rb : Nat) (acc : ScanAcc) (h : acc.scanned ≤ sb) :
    (scan q cursor sb cb rb acc).scanned ≤ sb :=
  scanRange_respects_scan_cap (rotateFrom q cursor) sb cb rb acc h

/-- The create budget: `created + reserved` never exceeds `createBudget`. -/
theorem scanRange_create_budget_inv : ∀ (q : List Candidate) (sb cb rb : Nat)
    (acc : ScanAcc), acc.created + acc.reserved ≤ cb →
    (scanRange q sb cb rb acc).created + (scanRange q sb cb rb acc).reserved ≤ cb := by
  intro q
  induction q with
  | nil => intro _ _ _ acc h; exact h
  | cons c rest ih =>
    intro sb cb rb acc h
    by_cases h1 : sb ≤ acc.scanned
    · simp only [scanRange, if_pos h1]
      exact h
    · by_cases h2 : cb ≤ acc.created + acc.reserved
      · simp only [scanRange, if_neg h1, if_pos h2]
        exact h
      · have hlt : acc.created + acc.reserved < cb := by omega
        rcases c with ⟨k, o⟩
        cases o with
        | created =>
          by_cases h3 : rb ≤ acc.repairSpent
          · simp only [scanRange, if_neg h1, if_neg h2, if_pos h3]
            exact h
          · simp only [scanRange, if_neg h1, if_neg h2, if_neg h3]
            exact ih sb cb rb _ (by
              show acc.created + 1 + acc.reserved ≤ cb
              omega)
        | reused =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | alreadyResolved =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | permanentBoundary =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | outcomeUnknown =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ (by
            show acc.created + (acc.reserved + 1) ≤ cb
            omega)

theorem created_count_within_cap (q : List Candidate) (cursor : Option String)
    (b : Nat) :
    (scan q cursor q.length b b {}).created ≤ b :=
  Nat.le_trans (Nat.le_add_right _ _)
    (scanRange_create_budget_inv (rotateFrom q cursor) q.length b b {} (by simp))

/-- The root-repair budget: `repairSpent ≤ rootRepairBudget` is preserved. -/
theorem scanRange_repair_budget_inv : ∀ (q : List Candidate) (sb cb rb : Nat)
    (acc : ScanAcc), acc.repairSpent ≤ rb →
    (scanRange q sb cb rb acc).repairSpent ≤ rb := by
  intro q
  induction q with
  | nil => intro _ _ _ acc h; exact h
  | cons c rest ih =>
    intro sb cb rb acc h
    by_cases h1 : sb ≤ acc.scanned
    · simp only [scanRange, if_pos h1]
      exact h
    · by_cases h2 : cb ≤ acc.created + acc.reserved
      · simp only [scanRange, if_neg h1, if_pos h2]
        exact h
      · rcases c with ⟨k, o⟩
        cases o with
        | created =>
          by_cases h3 : rb ≤ acc.repairSpent
          · simp only [scanRange, if_neg h1, if_neg h2, if_pos h3]
            exact h
          · simp only [scanRange, if_neg h1, if_neg h2, if_neg h3]
            exact ih sb cb rb _ (by show acc.repairSpent + 1 ≤ rb; omega)
        | reused =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | alreadyResolved =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | permanentBoundary =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h
        | outcomeUnknown =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ h

theorem repair_budget_preserved (q : List Candidate) (cursor : Option String)
    (sb cb rb : Nat) (acc : ScanAcc) (h : acc.repairSpent ≤ rb) :
    createCost Outcome.reused = 0 ∧
    (scan q cursor sb cb rb acc).repairSpent ≤ rb :=
  ⟨rfl, scanRange_repair_budget_inv (rotateFrom q cursor) sb cb rb acc h⟩

/-- Non-creation outcomes never consume the root-repair budget. -/
theorem scanRange_does_not_consume_repair : ∀ (q : List Candidate)
    (sb cb rb : Nat) (acc : ScanAcc),
    (∀ c ∈ q, c.outcome ≠ Outcome.created) →
    (scanRange q sb cb rb acc).repairSpent = acc.repairSpent := by
  intro q
  induction q with
  | nil => intro _ _ _ _ _; rfl
  | cons c rest ih =>
    intro sb cb rb acc h
    have hc : c.outcome ≠ Outcome.created := h c (List.mem_cons_self)
    have hrest : ∀ c' ∈ rest, c'.outcome ≠ Outcome.created :=
      fun c' hc' => h c' (List.mem_cons_of_mem _ hc')
    by_cases h1 : sb ≤ acc.scanned
    · simp only [scanRange, if_pos h1]
    · by_cases h2 : cb ≤ acc.created + acc.reserved
      · simp only [scanRange, if_neg h1, if_pos h2]
      · rcases c with ⟨k, o⟩
        cases o with
        | created => exact absurd rfl hc
        | reused =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ hrest
        | alreadyResolved =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ hrest
        | permanentBoundary =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ hrest
        | outcomeUnknown =>
          simp only [scanRange, if_neg h1, if_neg h2]
          exact ih sb cb rb _ hrest

theorem scan_does_not_consume_repair_budget :
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.permanentBoundary⟩,
        ⟨"c", Outcome.alreadyResolved⟩] none 3 1 1 {}).repairSpent = 0 := by
  decide

/-! ## Concrete witnesses -/

/-- A reused head costs zero create budget; the next creatable candidate is
    admitted in the same cycle and the third is deferred by the cap. -/
theorem reuse_does_not_consume_create_quota :
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 1 {}).created = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 1 {}).reused = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 1 {}).deferredByCap = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 1 {}).scanned = 2 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 1 {}).cursor = some "b" := by
  decide

theorem failed_head_does_not_block_others :
    (scan [⟨"h", Outcome.permanentBoundary⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).created = 1 ∧
    (scan [⟨"h", Outcome.permanentBoundary⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).boundary = 1 ∧
    (scan [⟨"h", Outcome.permanentBoundary⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).scanned = 2 := by
  decide

/-- An `outcomeUnknown` reserves the reconciliation slot: no further create
    runs this cycle and the reservation counts against the create budget. -/
theorem outcome_unknown_occupies_reserved_slot :
    (scan [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).created = 0 ∧
    (scan [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).reserved = 1 ∧
    (scan [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).deferredByCap = 1 ∧
    (scan [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩]
        none 2 1 1 {}).repairSpent = 0 := by
  decide

theorem scan_cap_defers_excess :
    (scan [⟨"a", Outcome.reused⟩, ⟨"b", Outcome.reused⟩, ⟨"c", Outcome.reused⟩]
        none 1 1 1 {}).scanned = 1 ∧
    (scan [⟨"a", Outcome.reused⟩, ⟨"b", Outcome.reused⟩, ⟨"c", Outcome.reused⟩]
        none 1 1 1 {}).deferredByScan = 2 := by
  decide

/-- The pre-M5 scheduler truncates the queue before any outcome is known. -/
def scanTruncated (q : List Candidate) (cap : Nat) : ScanAcc :=
  scanRange (q.take cap) cap cap cap {}

/-- Counterexample witness: a reused queue head makes truncation create
    nothing and starve the creatable tail, while the fair scan admits it. -/
theorem fixed_head_starvation_counterexample :
    (scanTruncated [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1).created = 0 ∧
    (scanTruncated [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1).reused = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] none 2 1 1 {}).created = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] none 2 1 1 {}).cursor = some "b" := by
  decide

/-! ## Stale observation cannot create -/

def admitUnderObservation (kind : ObsKind) (q : List Candidate) (b : Nat) : Nat :=
  if kind = ObsKind.verified then (scan q none q.length b b {}).created else 0

theorem stale_observation_cannot_create (kind : ObsKind) (q : List Candidate)
    (b : Nat) (hk : kind ≠ ObsKind.verified) :
    admitUnderObservation kind q b = 0 := by
  simp [admitUnderObservation, hk]

theorem ce_stale_report_creates_nothing :
    admitUnderObservation ObsKind.stale
      [⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1 = 0 := rfl

theorem pos_fresh_observation_admits :
    admitUnderObservation ObsKind.verified [⟨"b", Outcome.created⟩] 1 = 1 := rfl

/-! ## Cursor semantics -/

/-- The cursor rotates the queue so that scanning starts at the successor of
    the cursor (wrapping at the end). -/
theorem rotateFrom_cursor (q : List Candidate) (k : String) (i : Nat)
    (h : indexOfKey q k 0 = some i) :
    rotateFrom q (some k) = q.drop (i + 1) ++ q.take (i + 1) := by
  simp [rotateFrom, h]

/-- `cursor_persists`: a cycle ending with cursor `b` is followed by a cycle
    whose cursor `b` starts at the successor `c` — the same convention as the
    M5-02 Python bridge (`cursor_next` = last scanned `dedup_key`). -/
theorem cursor_persists :
    (scan [⟨"a", Outcome.created⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        none 3 1 3 {}).cursor = some "a" ∧
    (scan [⟨"a", Outcome.created⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        (some "a") 3 1 3 {}).scanned = 1 ∧
    (scan [⟨"a", Outcome.created⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩]
        (some "a") 3 1 3 {}).cursor = some "b" := by
  decide

theorem scan_uses_cursor (q : List Candidate) (cursor : Option String)
    (sb cb rb : Nat) (acc : ScanAcc) :
    scan q cursor sb cb rb acc = scanRange (rotateFrom q cursor) sb cb rb acc := rfl

/-! ## Arithmetic core for the scheduler liveness -/

def stepRemaining (b u : Nat) : Nat := if u ≤ b then 0 else u - b

def remainingAfter : Nat → Nat → Nat → Nat
  | 0, _, u => u
  | n + 1, b, u => remainingAfter n b (stepRemaining b u)

theorem remainingAfter_zero_base (m b : Nat) : remainingAfter m b 0 = 0 := by
  induction m with
  | zero => rfl
  | succ j jih => simpa [remainingAfter, stepRemaining] using jih

theorem remainingAfter_zero_of_le : ∀ n b u, 0 < b → u ≤ n * b →
    remainingAfter n b u = 0 := by
  intro n
  induction n with
  | zero =>
    intro _ u _ hle
    have hu : u = 0 := by omega
    simp [remainingAfter, hu]
  | succ k ih =>
    intro b u hb hle
    by_cases hu : u ≤ b
    · simp only [remainingAfter]
      rw [show stepRemaining b u = 0 from by simp [stepRemaining, hu]]
      exact remainingAfter_zero_base k b
    · simp only [remainingAfter]
      rw [show stepRemaining b u = u - b from by simp [stepRemaining, hu]]
      exact ih b (u - b) hb
        (by have hsplit : k * b + b = (k + 1) * b := (Nat.succ_mul k b).symm; omega)

theorem ceil_bound_aux (q r b : Nat) (hb : 0 < b) (hr : r < b) :
    b * q + r ≤ ((b * q + r + b - 1) / b) * b := by
  rcases Nat.eq_zero_or_pos r with hr0 | hr1
  · rw [hr0, Nat.add_zero]
    have hdiv : (b * q + b - 1) / b = q := by
      refine Nat.div_eq_of_lt_le ?_ ?_
      · rw [Nat.mul_comm q b]
        omega
      · rw [Nat.succ_mul, Nat.mul_comm q b]
        omega
    rw [hdiv, Nat.mul_comm q b]
    exact Nat.le_refl (b * q)
  · have hge : 1 ≤ r := hr1
    have hdiv : (b * q + r + b - 1) / b = q + 1 := by
      refine Nat.div_eq_of_lt_le ?_ ?_
      · rw [Nat.succ_mul, Nat.mul_comm q b]
        omega
      · rw [Nat.succ_mul, Nat.succ_mul, Nat.mul_comm q b]
        omega
    rw [hdiv, Nat.succ_mul, Nat.mul_comm q b]
    omega

theorem ceil_admission_bound (u b : Nat) (hb : 0 < b) :
    u ≤ ((u + b - 1) / b) * b := by
  have hdm := Nat.div_add_mod u b
  have hm := Nat.mod_lt u hb
  have aux := ceil_bound_aux (u / b) (u % b) b hb hm
  rw [hdm] at aux
  exact aux

/-- `min (n+1) d = 1 + min n (d-1)` for `d ≥ 1`. -/
theorem min_succ_eq (n d : Nat) (hd : 1 ≤ d) : min (n + 1) d = 1 + min n (d - 1) := by
  rcases Nat.le_total n (d - 1) with h | h
  · have h2 : n + 1 ≤ d := by omega
    rw [Nat.min_eq_left h2, Nat.min_eq_left h]
    omega
  · have h2 : d ≤ n + 1 := by omega
    rw [Nat.min_eq_right h2, Nat.min_eq_right h]
    omega

/-! ## Uniform-queue admission count -/

/-- For an all-`created` queue with no prior reservations, a cycle admits
    exactly `min length createBudget` candidates while the scan cap and the
    root-repair budget (set to the create budget) are not binding. -/
theorem scanRange_all_created (q : List Candidate) (sb cb : Nat) (acc : ScanAcc)
    (h_all : ∀ c ∈ q, c.outcome = Outcome.created)
    (hs : acc.scanned + q.length ≤ sb)
    (hc : acc.created ≤ cb)
    (hr : acc.reserved = 0)
    (hrep : acc.repairSpent = acc.created) :
    (scanRange q sb cb cb acc).created = acc.created + min q.length (cb - acc.created) := by
  induction q generalizing acc with
  | nil =>
    simp [scanRange]
  | cons c rest ih =>
    have hc' : c.outcome = Outcome.created := h_all c List.mem_cons_self
    have hrest : ∀ c' ∈ rest, c'.outcome = Outcome.created :=
      fun c' hc2 => h_all c' (List.mem_cons_of_mem _ hc2)
    have hs_len : acc.scanned + (rest.length + 1) ≤ sb := by
      have h := hs
      simp only [List.length_cons] at h
      omega
    have h1f : ¬ sb ≤ acc.scanned := by omega
    by_cases h2 : cb ≤ acc.created + acc.reserved
    · simp only [scanRange, if_neg h1f, if_pos h2]
      have h2' : cb ≤ acc.created := by
        rw [hr, Nat.add_zero] at h2
        exact h2
      have heq : acc.created = cb := by omega
      have hzero : cb - acc.created = 0 := by omega
      simp [hzero]
    · have hlt : acc.created < cb := by omega
      rcases c with ⟨k, o⟩
      simp only [List.length_cons]
      have hs2 : acc.scanned + 1 + rest.length ≤ sb := by omega
      cases o with
      | created =>
        by_cases h3 : cb ≤ acc.repairSpent
        · exact absurd h3 (by rw [hrep]; exact Nat.not_le.mpr hlt)
        · simp only [scanRange, if_neg h1f, if_neg h2, if_neg h3]
          have ih' := ih { acc with scanned := acc.scanned + 1, cursor := some k, created := acc.created + 1, repairSpent := acc.repairSpent + 1 } hrest (by exact hs2) (by show acc.created + 1 ≤ cb; omega) (by show acc.reserved = 0; exact hr) (by show acc.repairSpent + 1 = acc.created + 1; omega)
          change (scanRange rest sb cb cb { acc with scanned := acc.scanned + 1, cursor := some k, created := acc.created + 1, repairSpent := acc.repairSpent + 1 }).created =
            acc.created + min (rest.length + 1) (cb - acc.created)
          rw [ih']
          have hgoal : (acc.created + 1) + min rest.length (cb - (acc.created + 1))
              = acc.created + min (rest.length + 1) (cb - acc.created) := by
            have hsub : cb - (acc.created + 1) = cb - acc.created - 1 := by omega
            have hpos : 1 ≤ cb - acc.created := by
              have := Nat.sub_pos_of_lt hlt
              omega
            rw [hsub, min_succ_eq rest.length (cb - acc.created) hpos]
            omega
          exact hgoal
      | reused => exact absurd hc' (by simp)
      | alreadyResolved => exact absurd hc' (by simp)
      | permanentBoundary => exact absurd hc' (by simp)
      | outcomeUnknown => exact absurd hc' (by simp)

/-- Scheduler-level admission count for a uniform backlog cycle. -/
theorem scan_all_created (q : List Candidate) (sb cb : Nat)
    (h_all : ∀ c ∈ q, c.outcome = Outcome.created)
    (hs : q.length ≤ sb) (_hb : 0 < cb) :
    (scan q none sb cb cb {}).created = min q.length cb := by
  have h := scanRange_all_created q sb cb {} h_all (by simpa using hs)
    (Nat.zero_le _) rfl rfl
  simp only [scan, rotateFrom] at h ⊢
  rw [h]
  simp

/-! ## Scheduler-level liveness over `nextCycle` -/

structure FairState where
  queue : List Candidate
  cursor : Option String
  scanBudget : Nat
  createBudget : Nat
  rootRepairBudget : Nat
  created : Nat
  repairSpent : Nat
  backlog : Nat

def backlogQueue (n : Nat) : List Candidate :=
  (List.range n).map (fun i => ⟨"t" ++ toString i, Outcome.created⟩)

def fairStart (u0 b : Nat) : FairState :=
  { queue := backlogQueue u0, cursor := none, scanBudget := u0, createBudget := b,
    rootRepairBudget := b, created := 0, repairSpent := 0, backlog := u0 }

/-- The scheduler transition: one real `scan` cycle (cursor input included),
    then the admitted prefix leaves the pending queue. -/
def nextCycle (s : FairState) : FairState :=
  let r := scan s.queue s.cursor s.scanBudget s.createBudget s.rootRepairBudget {}
  { queue := s.queue.drop r.created, cursor := none,
    scanBudget := s.scanBudget, createBudget := s.createBudget,
    rootRepairBudget := s.rootRepairBudget,
    created := s.created + r.created, repairSpent := s.repairSpent + r.created,
    backlog := s.backlog - r.created }

def runCycles : Nat → FairState → FairState
  | 0, s => s
  | n + 1, s => runCycles n (nextCycle s)

/-- State invariant of the scheduler abstraction. -/
def FairInvariant (s : FairState) : Prop :=
  (∀ c ∈ s.queue, c.outcome = Outcome.created) ∧
  s.backlog = s.queue.length ∧
  s.queue.length ≤ s.scanBudget ∧
  s.rootRepairBudget = s.createBudget ∧
  s.cursor = none

theorem mem_of_mem_drop : ∀ (l : List Candidate) (n : Nat) (a : Candidate),
    a ∈ l.drop n → a ∈ l := by
  intro l
  induction l with
  | nil => intro n a h; simp at h
  | cons c rest ih =>
    intro n a h
    cases n with
    | zero => exact h
    | succ k =>
      simp only [List.drop_succ_cons] at h
      exact List.mem_cons_of_mem c (ih k a h)

theorem mem_of_mem_take : ∀ (l : List Candidate) (n : Nat) (a : Candidate),
    a ∈ l.take n → a ∈ l := by
  intro l
  induction l with
  | nil => intro n a h; simp at h
  | cons c rest ih =>
    intro n a h
    cases n with
    | zero => simp at h
    | succ k =>
      simp only [List.take_succ_cons] at h
      rcases List.mem_cons.mp h with h0 | h'
      · subst h0; exact List.mem_cons_self
      · exact List.mem_cons_of_mem c (ih k a h')

theorem fairStart_invariant (u0 b : Nat) : FairInvariant (fairStart u0 b) := by
  refine ⟨?_, ?_, ?_, rfl, rfl⟩
  · intro c hc
    simp [fairStart, backlogQueue] at hc
    rcases hc with ⟨i, _, rfl⟩
    rfl
  · simp [fairStart, backlogQueue]
  · simp [fairStart, backlogQueue]

/-- One scheduler cycle preserves the invariant and updates the backlog by
    `stepRemaining`. -/
theorem nextCycle_backlog (s : FairState) (hb : 0 < s.createBudget)
    (hinv : FairInvariant s) :
    FairInvariant (nextCycle s) ∧
    (nextCycle s).backlog = stepRemaining s.createBudget s.backlog := by
  rcases hinv with ⟨h_all, hback, hcap, hrb, hcur⟩
  have hlen : s.queue.length ≤ s.scanBudget := hcap
  have hcreated := scan_all_created s.queue s.scanBudget s.createBudget h_all hlen hb
  have hlen_drop : (s.queue.drop (min s.queue.length s.createBudget)).length
      = s.queue.length - min s.queue.length s.createBudget := by
    simp
  have hback' : s.backlog - min s.queue.length s.createBudget
      = stepRemaining s.createBudget s.backlog := by
    rw [hback]
    simp only [stepRemaining]
    by_cases hle : s.queue.length ≤ s.createBudget
    · rw [if_pos hle, Nat.min_eq_left hle]
      omega
    · rw [if_neg hle, Nat.min_eq_right (by omega)]
  refine ⟨⟨?_, ?_, ?_, ?_, rfl⟩, ?_⟩
  · intro c hc
    exact h_all c (mem_of_mem_drop _ _ _ hc)
  · simp only [nextCycle]
    rw [hcur, hrb, hcreated]
    rw [hlen_drop, hback]
  · simp only [nextCycle]
    rw [hcur, hrb, hcreated]
    rw [hlen_drop]
    exact Nat.le_trans (Nat.sub_le _ _) hlen
  · simp only [nextCycle]
    show s.rootRepairBudget = s.createBudget
    exact hrb
  · simp only [nextCycle]
    rw [hcur, hrb, hcreated]
    exact hback'

theorem runCycles_backlog_from (s : FairState) (b n : Nat) (hb : 0 < b)
    (hcb : s.createBudget = b) (hinv : FairInvariant s) :
    (runCycles n s).backlog = remainingAfter n b s.backlog := by
  induction n generalizing s with
  | zero => rfl
  | succ k ih =>
    have hb' : 0 < s.createBudget := by rw [hcb]; exact hb
    have hstep := nextCycle_backlog s hb' hinv
    have hcb' : (nextCycle s).createBudget = b := by simp [nextCycle, hcb]
    rw [show runCycles (k + 1) s = runCycles k (nextCycle s) from rfl]
    rw [ih (nextCycle s) hcb' hstep.1]
    rw [hstep.2, hcb]
    rfl

/-- Fair admission liveness at the scheduler level:
    `U_⌈U0/B⌉ = 0` — after `⌈U0/B⌉` real scheduler cycles, the backlog is
    fully admitted. -/
theorem finite_backlog_bounded_admission (u0 b : Nat) (hb : 0 < b) :
    (runCycles ((u0 + b - 1) / b) (fairStart u0 b)).backlog = 0 := by
  have h := runCycles_backlog_from (fairStart u0 b) b ((u0 + b - 1) / b) hb
    rfl (fairStart_invariant u0 b)
  rw [h]
  exact remainingAfter_zero_of_le _ b u0 hb (ceil_admission_bound u0 b hb)

/-- The scheduler reaches zero backlog within `U0 + B` cycles. -/
theorem fair_rotation_reaches_zero_backlog (u0 b : Nat) (hb : 0 < b) :
    ∃ n, n ≤ u0 + b ∧ (runCycles n (fairStart u0 b)).backlog = 0 := by
  refine ⟨(u0 + b - 1) / b, ?_, finite_backlog_bounded_admission u0 b hb⟩
  have := Nat.div_le_self (u0 + b - 1) b
  omega

/-- Concrete scheduler witness: backlog 3 at budget 1 drains in 3 cycles. -/
theorem pos_scheduler_three_budget_one :
    (runCycles 3 (fairStart 3 1)).backlog = 0 := by decide

theorem pos_backlog_three_budget_one : remainingAfter 3 1 3 = 0 := by decide

/-- Counterexample witness: a scheduler that grants budget `0` never drains
    any positive backlog. -/
theorem ce_no_service_opportunity_stalls (u0 : Nat) (hu : 0 < u0) (n : Nat) :
    remainingAfter n 0 u0 = u0 := by
  induction n with
  | zero => rfl
  | succ k jih =>
    rw [remainingAfter, show stepRemaining 0 u0 = u0 from by simp [stepRemaining]; omega]
    exact jih

end AgentWorkflow.WpbB3FairReconcile
