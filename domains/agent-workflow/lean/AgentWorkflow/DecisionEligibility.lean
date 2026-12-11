/-
M5-B human waiting witnesses and decision eligibility (GOAL-M5-01 spec
slice).

Reuses `AgentWorkflow.GovernanceRecovery.Blocker` (technical vs
humanDecision) and the epoch discipline of `AgentWorkflow.GovernanceTakeover`
(`older_epoch_cannot_mutate`, `human_decision_is_not_a_technical_claim`).
The stall taxonomy separates `technicalRecovery`, `externalDependency` and
`humanWaiting`; only the last may open a human wait, and only through the
dependent type `HumanTransition`, which can be built solely from a witness
that is provably `WellFormed ∧ NeedsHuman` — a vacuum wait (no decision id,
no payload) has no constructor. Replies are epoch-bound, and a duplicate
reply is a zero business delta on the whole wait state.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.GovernanceRecovery

namespace AgentWorkflow.DecisionEligibility

open AgentWorkflow.GovernanceRecovery (Blocker)

/-! ## Stall taxonomy -/

inductive StallKind where
  | technicalRecovery | externalDependency | humanWaiting
deriving DecidableEq, Repr

/-- Only a `humanWaiting` stall is a human-decision blocker; technical and
    external stalls stay in the `technical` blocker class (they must be
    repaired or awaited, never queued for a human). -/
def stallBlocker : StallKind → Blocker
  | .technicalRecovery => .technical
  | .externalDependency => .technical
  | .humanWaiting => .humanDecision

theorem stall_blocker_human_only_when_waiting (k : StallKind)
    (h : k ≠ StallKind.humanWaiting) :
    stallBlocker k = Blocker.technical := by
  cases k with
  | technicalRecovery => rfl
  | externalDependency => rfl
  | humanWaiting => exact absurd rfl h

/-! ## Escalation witnesses and the dependent transition type -/

/-- An escalation witness names a decision, carries an epoch and states
    whether a decision payload exists. `decisionId = 0` encodes the vacuum
    case ("no decision named"). -/
structure EscalationWitness where
  decisionId : Nat
  epoch : Nat
  hasPayload : Bool
deriving DecidableEq, Repr

/-- Well formed: a concrete decision is named *and* a payload exists. -/
def WellFormed (w : EscalationWitness) : Bool :=
  decide (w.decisionId ≠ 0) && w.hasPayload

/-- Needs human: a concrete decision request exists. -/
def NeedsHuman (w : EscalationWitness) : Bool := w.hasPayload

/-- Dependent transition: `HumanTransition.mk` can only be built from proofs
    `WellFormed w = true` and `NeedsHuman w = true`, so an ill-formed or
    vacuum witness has no human transition at all. -/
inductive HumanTransition (w : EscalationWitness) : Type where
  | mk : WellFormed w = true → NeedsHuman w = true → HumanTransition w

/-- Counterexample witness (class: empty decision wait): a vacuum witness
    admits no human transition. -/
theorem no_vacuum_human_wait (e : Nat) (hp : Bool) :
    HumanTransition ⟨0, e, hp⟩ → False := by
  intro h
  cases h with
  | mk hw _ => simp [WellFormed] at hw

theorem vacuum_witness_is_not_well_formed (e : Nat) (hp : Bool) :
    WellFormed ⟨0, e, hp⟩ = false := rfl

/-- A well-formed, human-needing witness *does* admit a transition — the
    positive witness for the same gate. -/
theorem well_formed_witness_has_transition :
    Nonempty (HumanTransition ⟨7, 3, true⟩) :=
  ⟨HumanTransition.mk (by decide) (by decide)⟩

/-! ## Route selection -/

/-- Which human card, if any, a stall kind may open. Only `humanWaiting`
    can open one, and even then only through the dependent type. -/
def humanWaitCardFor (kind : StallKind) (w : EscalationWitness) :
    Option (HumanTransition w) :=
  match kind with
  | .technicalRecovery => none
  | .externalDependency => none
  | .humanWaiting =>
    if hwf : WellFormed w = true ∧ NeedsHuman w = true then
      some (HumanTransition.mk hwf.1 hwf.2)
    else none

theorem technical_fault_does_not_imply_human_decision (w : EscalationWitness) :
    humanWaitCardFor StallKind.technicalRecovery w = none := rfl

theorem external_dependency_does_not_open_human_wait (w : EscalationWitness) :
    humanWaitCardFor StallKind.externalDependency w = none := rfl

theorem vacuum_witness_opens_no_card (e : Nat) (hp : Bool) :
    humanWaitCardFor StallKind.humanWaiting ⟨0, e, hp⟩ = none := by
  simp [humanWaitCardFor, WellFormed]

/-- Positive witness: a well-formed witness opens exactly one card. -/
theorem well_formed_witness_opens_human_wait :
    (humanWaitCardFor StallKind.humanWaiting ⟨9, 4, true⟩).isSome = true := rfl

/-! ## Epoch-bound replies -/

inductive LanePhase where
  | queued | waiting | reassess
deriving DecidableEq, Repr

structure Lane where
  decisionId : Nat
  epoch : Nat
  phase : LanePhase
deriving DecidableEq, Repr

structure Reply where
  replyId : Nat
  forDecision : Nat
  forEpoch : Nat
deriving DecidableEq, Repr

inductive ReplyEffect where
  | advance | noop
deriving DecidableEq, Repr

/-- A reply advances a lane only when decision, epoch and phase all match
    the lane's current state. -/
def replyEffect (lane : Lane) (r : Reply) : ReplyEffect :=
  if decide (r.forEpoch = lane.epoch) && decide (r.forDecision = lane.decisionId) &&
      decide (lane.phase = LanePhase.waiting) then .advance else .noop

def applyReply (lane : Lane) (r : Reply) : Lane :=
  match replyEffect lane r with
  | .advance => { lane with epoch := lane.epoch + 1, phase := LanePhase.reassess }
  | .noop => lane

/-- A reply minted at another epoch is a no-op: the whole lane is unchanged. -/
theorem human_reply_bound_to_current_epoch (lane : Lane) (r : Reply)
    (he : r.forEpoch ≠ lane.epoch) :
    replyEffect lane r = ReplyEffect.noop ∧ applyReply lane r = lane := by
  simp [replyEffect, applyReply, he]

/-- Positive witness: a current-epoch reply advances the lane exactly once
    (epoch +1, phase reassess). -/
theorem current_epoch_reply_advances_once (lane : Lane) (r : Reply)
    (hb : r.forEpoch = lane.epoch) (hd : r.forDecision = lane.decisionId)
    (hph : lane.phase = LanePhase.waiting) :
    replyEffect lane r = ReplyEffect.advance ∧
    (applyReply lane r).epoch = lane.epoch + 1 ∧
    (applyReply lane r).phase = LanePhase.reassess := by
  constructor
  · simp [replyEffect, hb, hd, hph]
  · simp [applyReply, replyEffect, hb, hd, hph]

/-! ## Duplicate replies are zero business delta -/

structure WaitState where
  lanes : List Lane
  consumed : List Nat
  cards : Nat
deriving DecidableEq, Repr

def laneAdvanced (lanes : List Lane) (r : Reply) : Bool :=
  lanes.any (fun l =>
    match replyEffect l r with | .advance => true | .noop => false)

/-- Consume a reply id at most once; only a reply that actually advances a
    lane is consumed and applied. -/
def deliverReply (s : WaitState) (r : Reply) : WaitState :=
  if decide (r.replyId ∈ s.consumed) then s
  else if laneAdvanced s.lanes r then
    { lanes := s.lanes.map (fun l => applyReply l r)
      consumed := r.replyId :: s.consumed
      cards := s.cards }
  else s

/-- General form: replaying a consumed reply leaves the whole wait state —
    lanes, consumed set and card count — untouched. -/
theorem duplicate_reply_zero_business_delta (s : WaitState) (r : Reply)
    (h : r.replyId ∈ s.consumed) :
    deliverReply s r = s := by
  simp [deliverReply, h]

/-- Concrete witness pair: the first valid reply advances exactly once; the
    replay of the same reply returns the identical state. -/
theorem reply_then_replay_advances_exactly_once :
    deliverReply ⟨[{ decisionId := 44, epoch := 3, phase := LanePhase.waiting }], [], 1⟩
        { replyId := 9001, forDecision := 44, forEpoch := 3 }
      = ⟨[{ decisionId := 44, epoch := 4, phase := LanePhase.reassess }], [9001], 1⟩ ∧
    deliverReply
        (deliverReply ⟨[{ decisionId := 44, epoch := 3, phase := LanePhase.waiting }], [], 1⟩
          { replyId := 9001, forDecision := 44, forEpoch := 3 })
        { replyId := 9001, forDecision := 44, forEpoch := 3 }
      = deliverReply ⟨[{ decisionId := 44, epoch := 3, phase := LanePhase.waiting }], [], 1⟩
          { replyId := 9001, forDecision := 44, forEpoch := 3 } := by
  constructor <;> decide

end AgentWorkflow.DecisionEligibility
