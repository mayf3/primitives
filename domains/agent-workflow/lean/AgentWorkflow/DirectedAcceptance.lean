import AgentWorkflow.OriginalObligation
import PrimitiveCore.Abstraction

/-!
One possible implementation of the original acceptance predicate for a task
requiring delivery to a designated beneficiary. Both input ledgers are *trusted
snapshots*. A receipt names one final decision. Subsequent withdrawals require
a fresh snapshot and are outside this finite-trace model.
-/
namespace AgentWorkflow.DirectedAcceptance

open AgentWorkflow.OriginalObligation
open PrimitiveCore.Abstraction (FactorsThrough collision_prevents_query_factorization)

structure Duty where
  original : Original
  debtor : Nat
  beneficiary : Nat
  operation : Nat
  deriving DecidableEq, Repr

structure Agreement where
  duty : Duty
  verifier : Nat
  deriving DecidableEq, Repr

/-- The executor may change on handoff. It need not be the debtor, beneficiary
or appointed verifier. The result identifies an immutable delivered version. -/
structure Delivery where
  duty : Duty
  terminalEvent : Nat
  executor : Nat
  result : Nat
  deriving DecidableEq, Repr

inductive Verdict where
  | accept
  | decline
  deriving DecidableEq, Repr

structure Review where
  receipt : AcceptanceReceipt
  delivery : Delivery
  verifier : Nat
  verdict : Verdict
  deriving DecidableEq, Repr

structure Records where
  deliveries : List Delivery
  reviews : List Review
  deriving DecidableEq, Repr

def Witness (p : Agreement) (log : Records) (ac : AcceptanceReceipt) (d : Delivery) : Prop :=
  d ∈ log.deliveries ∧ ac.original = p.duty.original ∧ d.duty = p.duty ∧
  d.terminalEvent = ac.terminalEvent ∧
  Review.mk ac d p.verifier .accept ∈ log.reviews ∧
  ∀ v ∈ log.reviews, v.receipt = ac → v = Review.mk ac d p.verifier .accept

/-- Identical readbacks are harmless. Two different decisions at the same
receipt identity block acceptance until their provenance is reconciled. -/
def check (p : Agreement) (log : Records) (ac : AcceptanceReceipt) : Bool :=
  log.deliveries.any fun d =>
    let want := Review.mk ac d p.verifier .accept
    decide (ac.original = p.duty.original ∧ d.duty = p.duty ∧
      d.terminalEvent = ac.terminalEvent ∧ want ∈ log.reviews) &&
    log.reviews.all fun v => decide (v.receipt = ac → v = want)

theorem check_iff (p : Agreement) (log : Records) (ac : AcceptanceReceipt) :
    check p log ac = true ↔ ∃ d, Witness p log ac d := by
  simp only [check, Witness, List.any_eq_true, Bool.and_eq_true, decide_eq_true_eq,
    List.all_eq_true, and_assoc]

/-- A receipt cannot be reused to certify two different beneficiaries, results,
or appointed verifiers in a single authoritative snapshot. -/
theorem unique_match {p q : Agreement} {log : Records} {ac : AcceptanceReceipt}
    {d e : Delivery} (left : Witness p log ac d) (right : Witness q log ac e) :
    p = q ∧ d = e := by
  obtain ⟨_, _, dp, _, _, exactReview⟩ := left
  obtain ⟨_, _, eq, _, recorded, _⟩ := right
  have same := exactReview _ recorded rfl
  have deliveries : d = e := (congrArg Review.delivery same).symm
  have verifiers : p.verifier = q.verifier := (congrArg Review.verifier same).symm
  have duties : p.duty = q.duty := dp.symm.trans ((congrArg Delivery.duty deliveries).trans eq)
  cases p
  cases q
  exact ⟨by simp_all, deliveries⟩

def authority (base : Authority) (p : Agreement) (log : Records) : Authority :=
  { base with acceptedAc := fun ac => base.acceptedAc ac ∧ check p log ac = true }

/-- The extra check can veto an otherwise accepted path, but cannot bypass a
requirement already enforced by the adopting domain. -/
theorem refines_runs {base : Authority} {p : Agreement} {log : Records} {s t : State}
    (path : Runs (authority base p log) s t) : Runs base s t := by
  induction path with
  | refl => exact .refl _
  | next step _ ih =>
    refine .next ?_ ih
    cases step with
    | idle => exact .idle _
    | observe => exact .observe _ _ _ _
    | follow vis committed lawful durable => exact .follow vis committed lawful durable
    | stageFinal vis committed bound last => exact .stageFinal vis committed bound last
    | finish ok => exact .finish ok.1

/-- Compose the existing transition system with the check. A final acceptance
needs both a committed terminal exit and a review of that very delivery. -/
theorem accepted_run {base : Authority} {p : Agreement} {log : Records}
    {q q' : Original} {first : Visit} {visibility : Visibility} {ac : AcceptanceReceipt}
    (run : Runs (authority base p log) ⟨q, .working first visibility⟩ ⟨q', .accepted ac⟩) :
    q' = q ∧ q = p.duty.original ∧ base.acceptedAc ac ∧
    ∃ r : ExitReceipt, ∃ d : Delivery,
      r.original = q ∧ r.source.instanceId = q.instanceId ∧ r.successor = none ∧
      base.committed r ∧ r.event = d.terminalEvent ∧ Witness p log ac d := by
  obtain ⟨same, orig, yes, r, bound, event, instanceEq, final, committed⟩ :=
    acceptance_from_working_has_original_ac_and_commit run
  obtain ⟨d, wd⟩ := (check_iff p log ac).mp yes.2
  exact ⟨same, orig.symm.trans wd.2.1, yes.1, r, d, bound, instanceEq, final, committed,
    event.trans wd.2.2.2.1.symm, wd⟩

/-- Construct an actual accepting path when the final two transitions are
enabled. This is reachability, not a claim that scheduling forces the path. -/
theorem final_path {base : Authority} {p : Agreement} {log : Records}
    {ac : AcceptanceReceipt} {d : Delivery} {r : ExitReceipt} (visibility : Visibility)
    (w : Witness p log ac d) (validBase : base.acceptedAc ac) (original : r.original = ac.original)
    (event : r.event = ac.terminalEvent) (committed : base.committed r)
    (bound : r.source.instanceId = r.original.instanceId) (last : r.successor = none) :
    Runs (authority base p log) ⟨r.original, .working r.source visibility⟩
      ⟨ac.original, .accepted ac⟩ := by
  refine .next (.stageFinal (r := r) visibility committed bound last) ?_
  rw [original, event]
  exact .next (.finish ⟨validBase, (check_iff p log ac).mpr ⟨d, w⟩⟩) (.refl _)

theorem same_receipt_different_beneficiary (p : Agreement) (b : Nat)
    (different : p.duty.beneficiary ≠ b) (event evidence executor result : Nat) :
    let ac : AcceptanceReceipt := ⟨p.duty.original, event, evidence⟩
    let d : Delivery := ⟨p.duty, event, executor, result⟩
    let log : Records := ⟨[d], [⟨ac, d, p.verifier, .accept⟩]⟩
    check p log ac = true ∧
    check { p with duty.beneficiary := b } log ac = false := by
  dsimp only
  constructor
  · simp [check]
  · apply Bool.eq_false_iff.mpr
    intro yes
    obtain ⟨d, member, _, duty, _⟩ := (check_iff ..).mp yes
    rw [List.mem_singleton] at member
    exact different (congrArg Duty.beneficiary ((congrArg Delivery.duty member.symm).trans duty))

/-- The receipt IDs, final event and delivery can all be present while the
review refers to a different result. A conflicting duplicate must also fail. -/
theorem incomplete_readback :
    let p : Agreement := ⟨⟨⟨1, 2, 3, 4⟩, 5, 6, 7⟩, 8⟩
    let ac : AcceptanceReceipt := ⟨p.duty.original, 9, 10⟩
    let d : Delivery := ⟨p.duty, 9, 11, 12⟩
    let good : Review := ⟨ac, d, 8, .accept⟩
    let other := { good with delivery.result := 13 }
    check p ⟨[d], [good, good]⟩ ac = true ∧
    check p ⟨[d], [other]⟩ ac = false ∧
    check p ⟨[d], [{ good with verifier := d.executor }]⟩ ac = false ∧
    check p ⟨[d], [good, { good with verdict := .decline }]⟩ ac = false ∧
    ¬ FactorsThrough (fun l : Records => (l.deliveries, l.reviews.map Review.receipt))
      (fun l => check p l ac) := by
  dsimp only
  refine ⟨by decide, by decide, by decide, by decide, ?_⟩
  let ac : AcceptanceReceipt := ⟨⟨1, 2, 3, 4⟩, 9, 10⟩
  let d : Delivery := ⟨⟨ac.original, 5, 6, 7⟩, 9, 11, 12⟩
  let good : Review := ⟨ac, d, 8, .accept⟩
  exact collision_prevents_query_factorization _ _ ⟨[d], [good]⟩
    ⟨[d], [{ good with delivery.result := 13 }]⟩ rfl (by decide)

end AgentWorkflow.DirectedAcceptance
