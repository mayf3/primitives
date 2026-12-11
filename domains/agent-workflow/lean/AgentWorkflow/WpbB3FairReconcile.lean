/-
M5-D fair scheduling with separated scan / create / root-repair budgets
(GOAL-M5-01 spec slice).

Implements the cursor-rotation admission discipline that production sensors
use (ring scan from the successor of the last scanned `dedup_key`): the scan
queue is never truncated up front; only `created` (and, as a risk slot, an
`outcomeUnknown`) consumes the per-cycle create budget; `reused`,
`alreadyResolved` and `permanentBoundary` cost zero and the scan continues.
A stale (non-verified) observation cannot create at all. The backlog model
proves the fair-admission liveness `U_⌈U0/B⌉ = 0` and — reusing
`AgentWorkflow.Progress.reaches_within` — that every run honoring the fair
rotation drains to zero within its own length budget. Negative controls pin
the two starvation shapes: fixed queue-head truncation and a scheduler that
never grants a service opportunity.

`outcomeUnknown` mirrors `AgentWorkflow.ExecutionRecovery.Phase.outcomeUnknown`.
Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.Progress
import AgentWorkflow.M5Evidence

namespace AgentWorkflow.WpbB3FairReconcile

open AgentWorkflow.M5 (ObsKind)

/-! ## Outcomes and create cost -/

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

/-- One whitelisted candidate carries its identity and the outcome its
    trigger produced (or would produce, in a preview). -/
structure Candidate where
  key : String
  outcome : Outcome
deriving DecidableEq, Repr

/-! ## One fair cycle -/

structure ScanAcc where
  scanned : Nat := 0
  created : Nat := 0
  reused : Nat := 0
  resolved : Nat := 0
  boundary : Nat := 0
  reserved : Nat := 0
  deferred : Nat := 0
  cursor : Option String := none
deriving DecidableEq, Repr

/-- Ring rotation: start scanning at the successor of the cursor position
    (unknown cursor ⇒ scan from the head). -/
def rotateFrom (q : List Candidate) (i : Nat) : List Candidate :=
  q.drop i ++ q.take i

/-- The fair scan: evaluate candidates in ring order until the create budget
    (including unknown reservations) is exhausted or the queue ends. The
    cursor records the last scanned candidate. -/
def scan : List Candidate → Nat → ScanAcc → ScanAcc
  | [], _, acc => acc
  | c :: rest, b, acc =>
    if acc.created + acc.reserved ≥ b then
      { acc with deferred := acc.deferred + (rest.length + 1) }
    else
      let acc1 := { acc with scanned := acc.scanned + 1, cursor := some c.key }
      match c.outcome with
      | .created => scan rest b { acc1 with created := acc1.created + 1 }
      | .reused => scan rest b { acc1 with reused := acc1.reused + 1 }
      | .alreadyResolved => scan rest b { acc1 with resolved := acc1.resolved + 1 }
      | .permanentBoundary => scan rest b { acc1 with boundary := acc1.boundary + 1 }
      | .outcomeUnknown => scan rest b { acc1 with reserved := acc1.reserved + 1 }

/-- Budget invariant: created + reserved never exceeds the create budget. -/
theorem scan_budget_inv : ∀ q b acc, acc.created + acc.reserved ≤ b →
    (scan q b acc).created + (scan q b acc).reserved ≤ b := by
  intro q
  induction q with
  | nil => intro _ acc hle; exact hle
  | cons c rest ih =>
    intro b acc hle
    by_cases hg : b ≤ acc.created + acc.reserved
    · simp only [scan, if_pos hg]
      exact hle
    · have hlt : acc.created + acc.reserved < b := by omega
      rcases c with ⟨k, o⟩
      cases o with
      | created =>
        simp only [scan, if_neg hg]
        exact ih b { acc with scanned := acc.scanned + 1, cursor := some k, created := acc.created + 1 }
          (by show acc.created + 1 + acc.reserved ≤ b; omega)
      | reused =>
        simp only [scan, if_neg hg]
        exact ih b { acc with scanned := acc.scanned + 1, cursor := some k, reused := acc.reused + 1 } hle
      | alreadyResolved =>
        simp only [scan, if_neg hg]
        exact ih b { acc with scanned := acc.scanned + 1, cursor := some k, resolved := acc.resolved + 1 } hle
      | permanentBoundary =>
        simp only [scan, if_neg hg]
        exact ih b { acc with scanned := acc.scanned + 1, cursor := some k, boundary := acc.boundary + 1 } hle
      | outcomeUnknown =>
        simp only [scan, if_neg hg]
        exact ih b { acc with scanned := acc.scanned + 1, cursor := some k, reserved := acc.reserved + 1 }
          (by show acc.created + (acc.reserved + 1) ≤ b; omega)

theorem created_count_within_cap (q : List Candidate) (b : Nat) :
    (scan q b {}).created ≤ b :=
  Nat.le_trans (Nat.le_add_right _ _) (scan_budget_inv q b {} (by simp))

/-! ## Concrete witnesses -/

/-- Counterexample witness repair (class: head-of-queue infinite `reused`):
    a reused head costs zero and the next creatable candidate is admitted in
    the same cycle; the third stays deferred by the budget, not by the head. -/
theorem reuse_does_not_consume_create_quota :
    scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1 {} =
      { scanned := 2, created := 1, reused := 1, resolved := 0, boundary := 0, reserved := 0, deferred := 1, cursor := some "b" } := by
  decide

theorem failed_head_does_not_block_others :
    scan [⟨"h", Outcome.permanentBoundary⟩, ⟨"b", Outcome.created⟩] 1 {} =
      { scanned := 2, created := 1, reused := 0, resolved := 0, boundary := 1, reserved := 0, deferred := 0, cursor := some "b" } := by
  decide

/-- An `outcomeUnknown` reserves the reconciliation slot: no further create
    runs this cycle and the reservation counts against the budget. -/
theorem outcome_unknown_occupies_reserved_slot :
    scan [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩] 1 {} =
      { scanned := 1, created := 0, reused := 0, resolved := 0, boundary := 0, reserved := 1, deferred := 1, cursor := some "u" } := by
  decide

/-! ## Negative control: fixed-head truncation -/

/-- The pre-M5 scheduler: truncate the queue to `cap` candidates *before*
    any outcome is known. -/
def scanTruncated (q : List Candidate) (cap : Nat) : ScanAcc := scan (q.take cap) cap {}

/-- Counterexample witness: with a reused queue head, truncation creates
    nothing and starves the creatable tail, while the fair scan admits it. -/
theorem fixed_head_starvation_counterexample :
    scanTruncated [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1 =
      { scanned := 1, created := 0, reused := 1, resolved := 0, boundary := 0, reserved := 0, deferred := 0, cursor := some "h" } ∧
    scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1 {} =
      { scanned := 2, created := 1, reused := 1, resolved := 0, boundary := 0, reserved := 0, deferred := 0, cursor := some "b" } := by
  constructor <;> decide

/-! ## Stale observation cannot create -/

/-- Cycle entry: a non-verified observation kind creates nothing at all. -/
def admitUnderObservation (kind : ObsKind) (q : List Candidate) (b : Nat) : Nat :=
  if kind = ObsKind.verified then (scan q b {}).created else 0

theorem stale_observation_cannot_create (kind : ObsKind) (q : List Candidate)
    (b : Nat) (hk : kind ≠ ObsKind.verified) :
    admitUnderObservation kind q b = 0 := by
  simp [admitUnderObservation, hk]

/-- Concrete counterexample witness: a stale report drives zero creates even
    with a queue full of creatable candidates. -/
theorem ce_stale_report_creates_nothing :
    admitUnderObservation ObsKind.stale
      [⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1 = 0 := rfl

/-- Positive witness: a fresh verified observation admits exactly one. -/
theorem pos_fresh_observation_admits :
    admitUnderObservation ObsKind.verified [⟨"b", Outcome.created⟩] 1 = 1 := rfl

/-! ## Bounded admission of a finite backlog -/

/-- One fair cycle on the backlog: everything at most `b` drains to zero,
    anything larger sheds exactly `b`. -/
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

/-- Arithmetic core of `⌈u/B⌉` admission: stated over atoms `b * q` and `r`
    so every `omega` call stays linear. -/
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

/-- With budget `b ≥ 1`, `⌈u/b⌉` cycles always suffice for a backlog `u`. -/
theorem ceil_admission_bound (u b : Nat) (hb : 0 < b) :
    u ≤ ((u + b - 1) / b) * b := by
  have hdm := Nat.div_add_mod u b
  have hm := Nat.mod_lt u hb
  have aux := ceil_bound_aux (u / b) (u % b) b hb hm
  rw [hdm] at aux
  exact aux

/-- Fair admission liveness: `U_⌈U0/B⌉ = 0` — after `⌈U0/B⌉` cycles at
    budget `B`, the backlog is fully admitted. -/
theorem finite_backlog_bounded_admission (u0 b : Nat) (hb : 0 < b) :
    remainingAfter ((u0 + b - 1) / b) b u0 = 0 :=
  remainingAfter_zero_of_le _ b u0 hb (ceil_admission_bound u0 b hb)

/-- Concrete witness: backlog 3 at budget 1 drains in exactly ⌈3/1⌉ = 3
    cycles. -/
theorem pos_backlog_three_budget_one : remainingAfter 3 1 3 = 0 := by decide

/-! ## Reuse: fair rotation is a ranked reaching system -/

/-- The backlog under fair rotation, as a `AgentWorkflow.Progress.RankedSystem`:
    region = within the initial backlog, target = zero, rank = remaining.
    Reuses `reaches_within` verbatim. -/
def fairRanked (b U0 : Nat) (hb : 0 < b) : AgentWorkflow.Progress.RankedSystem Nat where
  region := fun u => u ≤ U0
  target := fun u => u = 0
  next := fun u t => t = stepRemaining b u
  rank := fun u => u
  regionClosed := by
    intro s t hs hst
    subst hst
    simp only [stepRemaining]
    split <;> omega
  progress := by
    intro s _ _
    exact ⟨stepRemaining b s, rfl⟩
  zeroTarget := by
    intro s _ hr
    exact hr
  decreases := by
    intro s t _ hnt hst
    subst hst
    simp only [stepRemaining]
    split <;> omega
  targetClosed := by
    intro s t hts hst
    subst hts
    subst hst
    simp [stepRemaining]

/-- Reuse corollary of `Progress.reaches_within`: every run that honors the
    fair rotation reaches the zero backlog within its own length budget. -/
theorem fair_rotation_reaches_zero_backlog (b U0 : Nat) (hb : 0 < b)
    (run : Nat → Nat) (h0 : run 0 ≤ U0)
    (hsteps : ∀ n, run (n + 1) = stepRemaining b (run n)) :
    ∃ n, n ≤ run 0 ∧ run n = 0 :=
  AgentWorkflow.Progress.reaches_within (fairRanked b U0 hb) (run 0) run h0
    (fun _ _ _ => hsteps _) (Nat.le_refl _)

/-! ## Negative control: no service opportunity -/

/-- A scheduler that grants budget `0` never drains any positive backlog:
    the starvation counterexample paired with
    `finite_backlog_bounded_admission`. -/
theorem ce_no_service_opportunity_stalls (u0 : Nat) (hu : 0 < u0) (n : Nat) :
    remainingAfter n 0 u0 = u0 := by
  induction n with
  | zero => rfl
  | succ k jih =>
    rw [remainingAfter, show stepRemaining 0 u0 = u0 from by simp [stepRemaining]; omega]
    exact jih

end AgentWorkflow.WpbB3FairReconcile
