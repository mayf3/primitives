import Life.Current
import PrimitiveCore.Justification

/-!
Conditional action basis, v1. Only for actions whose policy requires ALL of
a currently recorded personal decision, positive support for a question, and
a separate grant for this particular action. A positive answer is a snapshot
judgment, not an execution, a new decision, or a change to Life State.

The request is the index of the evidence basis and fixes the query.
Inputs are trusted, complete log prefixes at one observation time. The caller
binds IDs to immutable meanings (including action arguments), authenticates
issuance and revocation, resolves counterevidence, expands roots and checks
their applicability. Time is in common ticks. Within a request a serial names
one grant. Revocation closes that serial, even before delayed delivery. Equal
copies are harmless, conflicting copies fail closed. An independent new grant
needs a fresh serial. No single-use, cross-log ordering, concurrency or
check-to-use guarantee is implied.
-/

namespace Life.ActionBasis

open Life.Current
open PrimitiveCore

structure Request where
  scope : Scope
  version : Nat
  action : Nat
  deriving DecidableEq, Repr

structure GrantId where
  request : Request
  serial : Nat
  deriving DecidableEq, Repr

structure Grant where
  id : GrantId
  starts : Nat
  expires : Nat
  deriving DecidableEq, Repr

inductive Authority where
  | issue (grant : Grant)
  | revoke (id : GrantId)
  deriving DecidableEq, Repr

/-- One positive question already scoped to r. Both availability and
withdrawal concern the same roots, including those shared between rows. -/
structure Basis (r : Request) (F : Type) where
  rows : Justification.Family F
  live : F → Bool
  drop : F → Bool

variable {r : Request} {F G : Type}

def Basis.available (b : Basis r F) (f : F) : Bool := b.live f && !b.drop f

def Basis.survives (b : Basis r F) : Prop :=
  ∃ row ∈ b.rows, Justification.Backs (fun f => b.live f = true) row ∧
    ∀ f ∈ row, b.drop f ≠ true

theorem support_iff (b : Basis r F) :
    Justification.check b.rows b.available = true ↔ b.survives := by
  rw [Justification.check_iff]
  have eq : (fun f => b.available f = true) =
      Justification.withdraw (fun f => b.live f = true) (fun f => b.drop f = true) := by
    funext f
    simp [Basis.available, Justification.withdraw]
  rw [eq]
  exact Justification.survives_iff _ _ _

def compatible (p : Grant) : Authority → Bool
  | .issue g => decide (g.id = p.id → g = p)
  | .revoke id => decide (id ≠ p.id)

def Clear (p : Grant) (log : List Authority) : Prop :=
  .revoke p.id ∉ log ∧ ∀ g, .issue g ∈ log → g.id = p.id → g = p

theorem compatible_iff (p : Grant) (log : List Authority) :
    log.all (compatible p) = true ↔ Clear p log := by
  rw [List.all_eq_true]
  constructor
  · intro all
    refine ⟨fun bad => ?_, fun g mem => ?_⟩
    · simpa [compatible] using all (.revoke p.id) bad
    · simpa only [compatible, decide_eq_true_eq] using all (.issue g) mem
  · rintro ⟨unrevoked, unique⟩ e mem
    cases e with
    | issue g => exact decide_eq_true (unique g mem)
    | revoke id =>
        exact decide_eq_true (show id ≠ p.id from fun eq => unrevoked (eq ▸ mem))

/-- The presented grant must itself be in the independent authority log. -/
def authorized (q : Request) (p : Grant) (now : Nat) (log : List Authority) : Bool :=
  decide (p.id.request = q ∧ p.starts ≤ now ∧ now < p.expires ∧ .issue p ∈ log) &&
    log.all (compatible p)

def eligible (b : Basis r F) (p : Grant) (now : Nat) (ds : List Entry)
    (log : List Authority) : Bool :=
  current r.scope r.version ds && Justification.check b.rows b.available &&
    authorized r p now log

/-- Independent log and root witnesses, without replay or Boolean checks. -/
theorem eligible_iff (b : Basis r F) (p : Grant) (now : Nat) (ds : List Entry)
    (log : List Authority) :
    eligible b p now ds log = true ↔
      (Earlier ⟨r.scope, r.version, .confirm⟩ ⟨r.scope, r.version, .adopt⟩ ds ∧
        Unretired r.scope r.version ds) ∧ b.survives ∧
      p.id.request = r ∧ p.starts ≤ now ∧ now < p.expires ∧ .issue p ∈ log ∧ Clear p log := by
  simp only [eligible, authorized, Bool.and_eq_true, current_iff, support_iff,
    decide_eq_true_eq, compatible_iff, and_assoc]

theorem clear_append (p : Grant) (xs ys : List Authority) :
    Clear p (xs ++ ys) ↔ Clear p xs ∧ Clear p ys := by
  rw [← compatible_iff, ← compatible_iff, ← compatible_iff, List.all_append,
    Bool.and_eq_true]

/-- Once eligible, only the suffix's retirement and veto events, the upper
time bound and the *new* support need checking. The replacement may even
use a different type of root. No condition on the order of the suffix. -/
theorem eligible_after_iff (b : Basis r F) (next : Basis r G) (p : Grant)
    (now later : Nat) (ds more : List Entry) (log extra : List Authority)
    (initially : eligible b p now ds log = true) (forward : now ≤ later) :
    eligible next p later (ds ++ more) (log ++ extra) = true ↔
      Unretired r.scope r.version more ∧ next.survives ∧
        later < p.expires ∧ Clear p extra := by
  obtain ⟨⟨order, active⟩, _, boundTo, started, _, issued, clean⟩ :=
    (eligible_iff ..).mp initially
  rw [eligible_iff, clear_append]
  constructor
  · rintro ⟨⟨_, kept⟩, support, _, _, time, _, _, ok⟩
    exact ⟨fun e mem => kept e (List.mem_append_right ds mem), support, time, ok⟩
  · rintro ⟨kept, support, time, ok⟩
    refine ⟨⟨?_, ?_⟩, support, boundTo, Nat.le_trans started forward, time,
      List.mem_append_left extra issued, clean, ok⟩
    · obtain ⟨xs, ys, eq, mem⟩ := order
      exact ⟨xs, ys ++ more, by simp [eq], mem⟩
    · intro e mem
      rcases List.mem_append.mp mem with old | added
      · exact active e old
      · exact kept e added

/-- Arbitrary replacement evidence, grants, and delayed confirmations
cannot undo a withdrawal of this decision or a higher version. -/
theorem withdrawn_decision_blocks (b : Basis r F) (p : Grant) (now w : Nat)
    (le : r.version ≤ w) (xs ys : List Entry) (log : List Authority) :
    eligible b p now (xs ++ ⟨r.scope, w, .withdraw⟩ :: ys) log = false := by
  simp [eligible, withdrawn_forever r.scope r.version w le xs ys]

/-- Even an altered time window with the same request and serial cannot
revive a revoked grant, regardless of the evidence or decision history. -/
theorem revoked_grant_blocks (b : Basis r F) (p : Grant) (now : Nat)
    (ds : List Entry) (xs ys : List Authority) :
    eligible b p now ds (xs ++ .revoke p.id :: ys) = false := by
  apply Bool.eq_false_iff.mpr
  intro yes
  obtain ⟨_, _, _, _, _, _, absent, _⟩ := (eligible_iff ..).mp yes
  exact absent (by simp)

theorem expired_grant_blocks (b : Basis r F) (p : Grant) (now : Nat)
    (expired : p.expires ≤ now) (ds : List Entry) (log : List Authority) :
    eligible b p now ds log = false := by
  apply Bool.eq_false_iff.mpr
  intro yes
  obtain ⟨_, _, _, _, time, _⟩ := (eligible_iff ..).mp yes
  exact Nat.not_lt.mpr expired time

theorem wrong_request_blocks (b : Basis r F) (p : Grant) (now : Nat)
    (mismatch : p.id.request ≠ r) (ds : List Entry) (log : List Authority) :
    eligible b p now ds log = false := by
  simp [eligible, authorized, mismatch]

/-- A further withdrawal starts from the surviving roots, so it cannot
silently undo a previous withdrawal. It keeps the same alternatives. -/
def Basis.remove (b : Basis r F) (cut : F → Bool) : Basis r F :=
  ⟨b.rows, b.available, cut⟩

/-- At the same instant, with unchanged logs, removing evidence turns a
positive answer negative exactly when it hits every previously usable row. -/
theorem removal_blocks_iff (b : Basis r F) (p : Grant) (now : Nat)
    (ds : List Entry) (log : List Authority) (cut : F → Bool)
    (before : eligible b p now ds log = true) :
    eligible (b.remove cut) p now ds log = false ↔
      ∀ row ∈ b.rows, Justification.Backs (fun f => b.available f = true) row →
        ∃ f ∈ row, cut f = true := by
  simp only [eligible, Bool.and_eq_true] at before
  rw [Bool.eq_false_iff, Ne, eligible, before.1.1, before.2, Bool.true_and, Bool.and_true,
    support_iff]
  have result := Justification.unsupported_iff b.rows
    (fun f => b.available f = true) (fun f => cut f = true)
  rw [Justification.survives_iff] at result
  exact result

/-- A different grant for the same request can still exist. A positive
answer after revocation necessarily exhibits a distinct, independently
issued serial, not necessarily an issuance later than the revocation. -/
theorem other_serial_required (b : Basis r F) (p : Grant) (now serial : Nat)
    (ds : List Entry) (xs ys : List Authority)
    (yes : eligible b p now ds (xs ++ .revoke ⟨r, serial⟩ :: ys) = true) :
    p.id.serial ≠ serial ∧ .issue p ∈ xs ++ ys := by
  obtain ⟨_, _, boundTo, _, _, issued, absent, _⟩ := (eligible_iff ..).mp yes
  constructor
  · intro eq
    have same : p.id = ⟨r, serial⟩ := by
      rw [← boundTo, ← eq]
    exact absent (by simp [same])
  · simpa using issued

/-! Synthetic observations and records only. -/

def task : Request := ⟨⟨7, 3⟩, 2, 11⟩

def recorded : List Entry :=
  [⟨task.scope, 2, .confirm⟩, ⟨task.scope, 2, .adopt⟩]

def permit : Grant := ⟨⟨task, 1⟩, 4, 9⟩

def original : Basis task Nat := ⟨[[1, 2], [2]], fun _ => true, fun _ => false⟩

def alternative : Basis task Nat := ⟨[[1, 2], [3]], fun _ => true, fun n => n == 2⟩

/-- A suggestion followed by attempted adoption cannot replace confirmation.
An unissued grant and an empty row each fail independently. Check both time cuts. -/
theorem independent_conditions_example :
    let log := [Authority.issue permit]
    eligible original permit 4 recorded log = true ∧
    eligible original permit 3 recorded log = false ∧
    eligible original permit 9 recorded log = false ∧
    eligible original permit 4 [⟨task.scope, 2, .suggest⟩, ⟨task.scope, 2, .adopt⟩] log = false ∧
    eligible original permit 4 recorded [] = false ∧
    eligible ({ original with rows := [[]] } : Basis task Nat) permit 4 recorded log = false := by
  decide

/-- All four wrong grants are independently issued and in their windows.
Only the binding to the requested person, subject, version or action fails. -/
theorem mismatched_grants_example :
    let test := fun q : Request =>
      let g : Grant := ⟨⟨q, 1⟩, 4, 9⟩
      eligible original g 5 recorded [.issue g]
    test task = true ∧
    test ⟨⟨8, 3⟩, 2, 11⟩ = false ∧ test ⟨⟨7, 4⟩, 2, 11⟩ = false ∧
    test ⟨⟨7, 3⟩, 1, 11⟩ = false ∧ test ⟨⟨7, 3⟩, 2, 12⟩ = false := by
  decide

/-- Losing root 2 invalidates both original rows. Independent root 3
repairs just the evidence. An old decision and an old grant each stay
retired under replay. A fresh grant works with the unretired decision. -/
theorem replacement_and_replay_example :
    let issued := [Authority.issue permit]
    let revoked := issued ++ [.revoke permit.id, .issue permit]
    let retired := recorded ++ [⟨task.scope, 2, .withdraw⟩] ++ recorded
    let fresh : Grant := ⟨⟨task, 2⟩, 5, 10⟩
    eligible (original.remove (fun n => n == 2)) permit 5 recorded issued = false ∧
    eligible alternative permit 5 recorded issued = true ∧
    eligible alternative permit 5 retired issued = false ∧
    eligible alternative permit 5 recorded revoked = false ∧
    eligible alternative fresh 5 recorded (revoked ++ [.issue fresh]) = true ∧
    eligible alternative fresh 5 retired (revoked ++ [.issue fresh]) = false := by
  decide

/-- Duplicates cannot extend a window by changing the payload of a grant. -/
theorem conflicting_reissue_example :
    let altered : Grant := { permit with expires := 12 }
    let conflict := [Authority.issue permit, .issue altered]
    eligible original permit 5 recorded [.issue permit, .issue permit] = true ∧
    eligible original permit 5 recorded conflict = false ∧
    eligible original altered 10 recorded conflict = false ∧
    eligible original permit 5 recorded [.revoke permit.id, .issue permit] = false := by
  decide

end Life.ActionBasis
