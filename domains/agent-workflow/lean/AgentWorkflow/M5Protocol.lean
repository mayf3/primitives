import AgentWorkflow.M5Ledger
import AgentWorkflow.M5Remote

/-! One durable intent coupled to one remote effect. The protocol starts
    just after a reservation. Reservation identities are never reused.
    It is a generic risk-accounting example, not a charge for a Git merge. -/
namespace AgentWorkflow.M5Protocol
open AgentWorkflow.M5Ledger AgentWorkflow.M5Remote AgentWorkflow.M5AnchoredDelivery

structure World where
  book : Book
  remote : Pair

inductive Op where
  | deliver (oid : Nat)
  | change (view : Snapshot)
  | observe
  | settle (revision : Nat)
  | pause (revision : Nat)
  | crash
  | timeout

/-- A receipt only becomes visible after a host read. Delivery can be
    delayed past a local pause. No release on mere timeout or empty read. -/
def applyOp (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (ticket : Nat) (s : World) : Op → World
  | .deliver oid => {s with remote := advance a e t s.remote (.execute oid)}
  | .change view => {s with remote := advance a e t s.remote (.move view)}
  | .observe => {s with remote := advance a e t s.remote .readBack}
  | .settle rev =>
    if s.remote.intentId = ticket ∧ s.remote.receipt.isSome = true then {s with book := cas s.book (rev, .confirmed ticket)}
    else s
  | .pause rev => {s with book := cas s.book (rev, .stop)}
  | .crash | .timeout => s

/-- Cost relative to the already confirmed baseline. The disjunction
    excludes a free effect and a double charge, including in the unknown gap. -/
def Coupled (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (ticket baseline : Nat) (s : World) : Prop :=
  Safe s.book ∧ Sound a e t s.remote ∧
  ((s.book.hold = some ticket ∧ s.book.spent = baseline) ∨
   (s.book.hold = none ∧ s.book.spent = baseline + 1 ∧
    s.remote.receipt.isSome = true ∧ s.remote.effects = 1))

theorem receipt_effect {a : DeliveryAuthority} {e : DeliveryEvidence} {t : Snapshot} {p : Pair}
    (hs : Sound a e t p) (h : p.receipt.isSome = true) :
    p.effects = 1 ∧ p.receipt = p.fact := by
  obtain ⟨hf, hr | hr⟩ := hs
  · simp [hr] at h
  rcases hf with ⟨hn, _⟩ | ⟨_, _, _, he, _⟩
  · simp [hr, hn] at h
  exact ⟨he, hr⟩

theorem coupled_step (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (i b : Nat) (s : World) (op : Op) (hs : Coupled a e t i b s) :
    Coupled a e t i b (applyOp a e t i s op) := by
  obtain ⟨hb, hr, hc⟩ := hs
  cases op with
  | crash | timeout => exact ⟨hb, hr, hc⟩
  | change view => exact ⟨hb, preserved a e t _ (.move view) hr, hc⟩
  | pause rev =>
    refine ⟨(cas_preserves s.book (rev, .stop) hb).1, hr, ?_⟩
    by_cases h : rev = s.book.revision <;> simpa [applyOp, cas, delta, h] using hc
  | deliver oid =>
    refine ⟨hb, preserved a e t _ (.execute oid) hr, ?_⟩
    rcases hc with hold | ⟨hn, hsp, hrec, he⟩
    · exact Or.inl hold
    have hfact := (receipt_effect hr hrec).2
    have hf : s.remote.fact ≠ none := by
      intro hz
      simp [hfact, hz] at hrec
    exact Or.inr ⟨hn, hsp, by simpa [applyOp, advance, hf] using hrec,
      by simpa [applyOp, advance, hf] using he⟩
  | observe =>
    refine ⟨hb, preserved a e t _ .readBack hr, ?_⟩
    rcases hc with hold | ⟨hn, hsp, hrec, he⟩
    · exact Or.inl hold
    have hfact := (receipt_effect hr hrec).2
    exact Or.inr ⟨hn, hsp, by simpa [applyOp, advance, ← hfact] using hrec, he⟩
  | settle rev =>
    simp only [applyOp]
    split
    · rename_i matching
      have hrec := matching.2
      refine ⟨(cas_preserves s.book (rev, .confirmed i) hb).1, hr, ?_⟩
      by_cases hv : rev = s.book.revision
      · rcases hc with ⟨hh, hs'⟩ | ⟨hn, hsp, hrec', he⟩
        · exact Or.inr ⟨by simp [cas, hv, delta, hh], by simp [cas, hv, delta, hh, hs'],
            hrec, (receipt_effect hr hrec).1⟩
        · exact Or.inr ⟨by simp [cas, hv, delta, hn], by simp [cas, hv, delta, hn, hsp],
            hrec', he⟩
      · simpa [cas, hv] using hc
    · exact ⟨hb, hr, hc⟩

theorem coupled_trace (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (i b : Nat) (s : World) (ops : List Op) (hs : Coupled a e t i b s) :
    Coupled a e t i b (ops.foldl (applyOp a e t i) s) := by
  induction ops generalizing s with
  | nil => exact hs
  | cons o ops ih => exact ih _ (coupled_step a e t i b s o hs)

theorem actual_effects_covered {a : DeliveryAuthority} {e : DeliveryEvidence} {t : Snapshot}
    {i b : Nat} {s : World} (hs : Coupled a e t i b s) :
    b + s.remote.effects ≤ atRisk s.book ∧ atRisk s.book ≤ s.book.cap := by
  refine ⟨?_, hs.1.2.1⟩
  have bound : s.remote.effects ≤ 1 := by
    rcases hs.2.1.1 with ⟨_, he⟩ | ⟨_, _, _, he, _⟩ <;> omega
  rcases hs.2.2 with ⟨hh, hsp⟩ | ⟨hh, hsp, _, _⟩ <;> simp [atRisk, hh, hsp, bound]

/-- Reusable initial condition, linked to the actual reserve operation. -/
theorem reserve_starts (a : DeliveryAuthority) (e : DeliveryEvidence) (t start : Snapshot)
    (s : Book) (hs : Safe s) (hm : s.mode = .modern)
    (hh : s.hold = none) (hcap : s.spent < s.cap) :
    Coupled a e t s.revision s.spent
      ⟨cas s (s.revision, .reserve .modern), fresh start s.revision⟩ := by
  exact ⟨(cas_preserves s _ hs).1, ⟨Or.inl ⟨rfl, rfl⟩, Or.inl rfl⟩,
    Or.inl (by simp [cas, delta, hm, hh, hcap])⟩

theorem intent_trace (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (i : Nat) (s : World) (ops : List Op) :
    (ops.foldl (applyOp a e t i) s).remote.intentId = s.remote.intentId := by
  induction ops generalizing s with
  | nil => rfl
  | cons op xs ih =>
    rw [List.foldl_cons, ih]
    cases op <;> simp [applyOp, advance] <;> split <;> rfl

/-- End-to-end statement for an admitted reservation, not for arbitrarily
    spliced local and remote records. The remote intent stays the one issued
    here and the realized effect remains covered even without readback. -/
theorem reserved_trace_bound (a : DeliveryAuthority) (e : DeliveryEvidence)
    (t start : Snapshot) (s : Book) (ops : List Op) (hs : Safe s)
    (hm : s.mode = .modern) (hh : s.hold = none) (hcap : s.spent < s.cap) :
    let init : World := ⟨cas s (s.revision, .reserve .modern), fresh start s.revision⟩
    let u := ops.foldl (applyOp a e t s.revision) init
    u.remote.intentId = s.revision ∧ s.spent + u.remote.effects ≤ atRisk u.book ∧
      atRisk u.book ≤ u.book.cap ∧ u.book.cap = s.cap := by
  let init : World := ⟨cas s (s.revision, .reserve .modern), fresh start s.revision⟩
  have control := coupled_trace a e t s.revision s.spent init ops
    (reserve_starts a e t start s hs hm hh hcap)
  obtain ⟨hr, hb⟩ := actual_effects_covered control
  refine ⟨intent_trace a e t s.revision init ops, hr, hb, ?_⟩
  have same (w : World) (op : Op) : (applyOp a e t s.revision w op).book.cap = w.book.cap := by
    cases op with
    | settle rev =>
      by_cases h : w.remote.intentId = s.revision ∧ w.remote.receipt.isSome = true
      · by_cases hv : rev = w.book.revision <;> by_cases ht : w.book.hold = some s.revision <;>
          simp [applyOp, h, cas, hv, delta, ht]
      · simp only [applyOp, if_neg h]
    | pause rev =>
      by_cases h : rev = w.book.revision <;> simp [applyOp, cas, h, delta]
    | _ => rfl
  have along (w : World) (xs : List Op) :
      (xs.foldl (applyOp a e t s.revision) w).book.cap = w.book.cap := by
    induction xs generalizing w with
    | nil => rfl
    | cons o xs ih => rw [List.foldl_cons, ih, same]
  exact (along init ops).trans (cas_preserves s (s.revision, .reserve .modern) hs).2.2.1

theorem wrong_intent_cannot_settle (a : DeliveryAuthority) (e : DeliveryEvidence)
    (t : Snapshot) (i rev : Nat) (s : World) (h : s.remote.intentId ≠ i) :
    applyOp a e t i s (.settle rev) = s := by
  simp [applyOp, h]

def exampleStart : World :=
  ⟨cas {initial with mode := .modern, sealed := true} (0, .reserve .modern), fresh accepted⟩

theorem delayed_commit_control :
    let u := [Op.timeout, .pause 1, .crash, .deliver 45, .settle 2, .observe,
              .settle 1, .settle 2, .settle 3, .deliver 46].foldl
        (applyOp demoAuthority posAnchoredDelivery accepted 0) exampleStart
    u.book.spent = 1 ∧ u.book.hold = none ∧ u.book.mode = .paused ∧
      u.remote.effects = 1 ∧ u.remote.receipt = some (accepted, 45) := by decide

theorem misrouted_receipt_control :
    let p := runExample [.execute 45, .readBack]
    let v := {exampleStart with remote := {p with intentId := 97}}
    let u := applyOp demoAuthority posAnchoredDelivery accepted 0 v (.settle 1)
    u.remote.receipt = some (accepted, 45) ∧ u.book.spent = 0 ∧ u.book.hold = some 0 := by
  decide

end AgentWorkflow.M5Protocol
