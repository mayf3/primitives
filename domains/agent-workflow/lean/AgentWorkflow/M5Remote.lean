import AgentWorkflow.M5AnchoredDelivery

namespace AgentWorkflow.M5Remote
open AgentWorkflow.M5AnchoredDelivery

/-- Only ancestry is supplied by DeliveryAuthority in the frozen model. -/
theorem weak_snapshot_passes :
    CanAdvance demoAuthority {posAnchoredDelivery with
      repo := "", prId := "x", gateChecksRequired := [], gateChecksCandidate := []} = true := by
  decide

/-- One immutable intent per repo/PR. 'required' and 'passed' must come
    from independent policy and trusted checks respectively. -/
structure Snapshot where
  repo : String
  pr : String
  base : Nat
  head : Nat
  epoch : Nat
  required : List String
  passed : List String
  digest : Nat
  deriving DecidableEq, Repr

def anchor (a : DeliveryAuthority) (e : DeliveryEvidence) (s : Snapshot) : Bool :=
  CanAdvance a e && decide (s.repo ≠ "" ∧ s.repo = e.repo ∧ s.pr = e.prId ∧
    s.base = e.requiredBase ∧ s.head = e.candidateHead ∧ s.digest = e.artifactDigest ∧
    s.digest ≠ 0 ∧ s.required ≠ [] ∧ s.required = e.gateChecksRequired ∧
    s.passed = e.gateChecksCandidate)

def accepted : Snapshot := ⟨"primitives","PR-39",5,8,3,["ci","review"],["review","ci","docs"],42⟩

/-- An unbound URL can act on a new head. Even a head-only compare cannot
    detect base or policy changes. These are interference witnesses. -/
theorem stale_check_window :
    let newer := { accepted with head := 9 }
    let rebased := { accepted with base := 6 }
    anchor demoAuthority posAnchoredDelivery accepted = true ∧
    newer.head ≠ posAnchoredDelivery.testedHead ∧
    rebased.head = accepted.head ∧ anchor demoAuthority posAnchoredDelivery rebased = false := by
  decide

/-- Durable intent is a fixed parameter. Git fact and PG receipt are
    distinct; an RPC return, local log or workflow status creates neither.
    A receipt includes the merge OID (which may differ from the tested head). -/
structure Pair where
  intentId : Nat
  live : Snapshot
  fact : Option (Snapshot × Nat)
  receipt : Option (Snapshot × Nat)
  effects : Nat
  deriving DecidableEq, Repr

def fresh (s : Snapshot) (intentId : Nat := 0) : Pair := ⟨intentId, s, none, none, 0⟩

inductive Event where
  | move (s : Snapshot)
  | execute (oid : Nat)
  | readBack
  | crash
  | lostAck

/-- 'execute' specifies a host-side atomic precondition at the remote
    linearization point. This is an assumption, not a feature claim about gh.
    An operation can still execute after local timeout. -/
def advance (a : DeliveryAuthority) (e : DeliveryEvidence) (target : Snapshot)
    (p : Pair) : Event → Pair
  | .move s => {p with live := s}
  | .execute oid =>
    if p.fact = none ∧ p.live = target ∧ anchor a e p.live = true ∧ oid ≠ 0 then
      {p with fact := some (p.live, oid), effects := p.effects + 1}
    else p
  | .readBack => {p with receipt := p.fact}
  | .crash | .lostAck => p

def Sound (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot) (p : Pair) : Prop :=
  (p.fact = none ∧ p.effects = 0 ∨
    ∃ oid, oid ≠ 0 ∧ p.fact = some (t, oid) ∧ p.effects = 1 ∧ anchor a e t = true) ∧
  (p.receipt = none ∨ p.receipt = p.fact)

theorem preserved (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (p : Pair) (ev : Event) (h : Sound a e t p) : Sound a e t (advance a e t p ev) := by
  cases ev with
  | move | crash | lostAck => exact h
  | readBack => exact ⟨h.1, Or.inr rfl⟩
  | execute oid =>
    simp only [advance]
    split
    · rename_i ready
      obtain ⟨hn, hl, ha, ho⟩ := ready
      have hz : p.effects = 0 := by
        rcases h.1 with h0 | ⟨_, _, hf, _⟩
        · exact h0.2
        · simp [hn] at hf
      have hr : p.receipt = none := h.2.elim id (fun hr => hr.trans hn)
      subst t
      exact ⟨Or.inr ⟨oid, ho, rfl, by simp [hz], ha⟩, Or.inl hr⟩
    · exact h

theorem arbitrary_trace (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (xs : List Event) (p : Pair) (h : Sound a e t p) :
    Sound a e t (xs.foldl (advance a e t) p) := by
  induction xs generalizing p with
  | nil => exact h
  | cons x xs ih => exact ih _ (preserved a e t p x h)

theorem receipt_implies_one_effect (a : DeliveryAuthority) (e : DeliveryEvidence)
    (t start : Snapshot) (xs : List Event) (s : Snapshot) (oid : Nat)
    (h : (xs.foldl (advance a e t) (fresh start)).receipt = some (s, oid)) :
    let p := xs.foldl (advance a e t) (fresh start)
    p.fact = some (s, oid) ∧ s = t ∧ oid ≠ 0 ∧ p.effects = 1 ∧ anchor a e t = true ∧
      e.testedHead = s.head := by
  obtain ⟨hf, hr⟩ := arbitrary_trace a e t xs (fresh start) ⟨Or.inl ⟨rfl,rfl⟩, Or.inl rfl⟩
  rcases hr with hr | hr
  · simp [h] at hr
  rw [h] at hr
  rcases hf with ⟨hn, _⟩ | ⟨v, hv, hm, he, ha⟩
  · simp [hn] at hr
  have eq := Option.some.inj (hr.trans hm)
  cases eq
  have ha' := ha
  simp only [anchor, Bool.and_eq_true, decide_eq_true_eq] at ha'
  exact ⟨hm, rfl, hv, he, ha, (tested_head_matches_under_advance a e ha'.1).trans
    ha'.2.2.2.2.2.1.symm⟩

theorem changed_remote_blocks (a : DeliveryAuthority) (e : DeliveryEvidence) (s t : Snapshot)
    (h : s ≠ t) (oid : Nat) : advance a e t (fresh s) (.execute oid) = fresh s := by
  simp [advance, fresh, h]

theorem read_after_loss (a : DeliveryAuthority) (e : DeliveryEvidence) (t : Snapshot)
    (p : Pair) (f : Snapshot × Nat) (h : p.fact = some f) (oid : Nat) :
    let u := [Event.lostAck, .crash, .execute oid, .readBack].foldl (advance a e t) p
    u.receipt = some f ∧ u.effects = p.effects := by
  simp [List.foldl, advance, h]

def runExample (xs : List Event) :=
  xs.foldl (advance demoAuthority posAnchoredDelivery accepted) (fresh accepted)

/-- Durable local 'none' alone cannot distinguish these histories. -/
theorem indistinguishable_timeout :
    let u := runExample [.execute 12, .lostAck, .crash]
    let v := runExample [.lostAck, .crash]
    u.receipt = v.receipt ∧ u.effects = 1 ∧ v.effects = 0 ∧
    (runExample [.execute 12, .lostAck, .crash, .execute 13, .readBack]).receipt =
      some (accepted, 12) := by decide

/-- Equality at use does not establish an uninterrupted lease. A provider
    that recycles epochs permits ABA. The target epoch here is 3. -/
theorem epoch_reuse_aba :
    (runExample [.move {accepted with epoch := 4}, .execute 12]).effects = 0 ∧
    (runExample [.move {accepted with epoch := 4}, .move accepted, .execute 12]).effects = 1 := by
  decide

/-- A timeout observation cannot tell whether a non-idempotent operation
    committed. Blind retry risks two effects, abandoning risks zero. -/
theorem timeout_cannot_decide (retry : Option (Snapshot × Nat) → Bool) :
    let u := runExample [.execute 12, .lostAck, .crash]
    let v := runExample [.lostAck, .crash]
    ¬ (retry u.receipt = false ∧ retry v.receipt = true) := by
  change ¬ (retry none = false ∧ retry none = true)
  cases retry none <;> simp

end AgentWorkflow.M5Remote
