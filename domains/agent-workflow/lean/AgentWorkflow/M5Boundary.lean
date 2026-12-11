import AgentWorkflow.M5SystemSafe
import AgentWorkflow.M5Classification

/-! Counterexamples use the actual frozen step. The proposed guards below are
    research predicates, not authorization to change the service. -/
namespace AgentWorkflow.M5Boundary
open AgentWorkflow.M5 AgentWorkflow.M5SystemSafe AgentWorkflow.DecisionEligibility
open AgentWorkflow.M5Classification

theorem trace_safe (xs : List SysStep) (s : SysState) (hs : SystemSafe s) :
    SystemSafe (xs.foldl step s) := by
  induction xs generalizing s with
  | nil => exact hs
  | cons a xs ih => exact ih _ (step_preserves_safe s a hs)

def wrongEpoch : ReadProjection := { goodProj with epoch := 0 }
def emptyFact : Observation String := ⟨.verified, none, 0, .authoritative⟩
def suspect : List SysStep :=
  [.disclose wrongEpoch, .tick 7 10, .openWait goodWitness, .recordFact emptyFact]

/-- Safe in the original sense, yet all three stronger properties fail.
    Time advances BEFORE the wait opens. The projection mismatch is already
    present at issuance. No malformed starting state is needed. -/
theorem safe_does_not_imply_fresh_or_verified :
    let s := suspect.foldl step Init
    Reachable s ∧ SystemSafe s ∧
    (wrongEpoch, 0) ∈ s.projections ∧ wrongEpoch.bind.authorityEpoch ≠ 0 ∧
    goodWitness ∈ s.waits ∧ goodWitness.expiresAt < s.now ∧ goodWitness.epoch ≠ s.epoch ∧
    emptyFact ∈ s.facts ∧ verifyProposed ⟨emptyFact⟩ = none := by
  exact ⟨⟨suspect, rfl⟩, trace_safe suspect Init init_safe,
    List.mem_cons_self, by decide, List.mem_cons_self, by decide, by decide,
    List.mem_cons_self, rfl⟩

/-- The current binding, scope and digest come from an independent verifier.
    Use the conservative half-open lifetime for this candidate contract. -/
structure ReadAt where
  binding : Binding
  recipient : String
  purpose : String
  digest : String
  now : Nat
  -- Separate authorization for this disclosure, not full instance access.
  disclosureGrant : Bool

def discloseAt (p : ReadProjection) (x : ReadAt) : Bool :=
  projectionAdmits p x.binding.authorityEpoch x.now &&
  decide (p.bind = x.binding) && decide (p.recipient = x.recipient) &&
  decide (p.purpose = x.purpose) && decide (p.digest = x.digest) &&
  decide (x.now < p.expiresAt) && x.disclosureGrant

theorem disclosure_bound {p : ReadProjection} {x : ReadAt} (h : discloseAt p x = true) :
    p.epoch = x.binding.authorityEpoch ∧ p.bind = x.binding ∧
    p.recipient = x.recipient ∧ p.purpose = x.purpose ∧ p.digest = x.digest ∧
    x.now < p.expiresAt ∧ x.disclosureGrant = true := by
  simp only [discloseAt, projectionAdmits, Bool.and_eq_true, decide_eq_true_eq] at h
  obtain ⟨⟨⟨⟨⟨⟨⟨he, _⟩, hb⟩, hr⟩, hp⟩, hd⟩, ht⟩, hg⟩ := h
  exact ⟨he, hb, hr, hp, hd, ht, hg⟩

theorem revoked_use_rejected (p : ReadProjection) (x : ReadAt)
    (h : p.epoch ≠ x.binding.authorityEpoch) : discloseAt p x = false := by
  simp [discloseAt, projectionAdmits, h]

def auditRead : ReadAt := ⟨goodProj.bind, "auditor", "audit", "d", 3, true⟩

theorem disclosure_controls :
    discloseAt goodProj auditRead = true ∧
    discloseAt goodProj {auditRead with recipient := "other"} = false ∧
    discloseAt goodProj {auditRead with now := 9} = false ∧
    projectionAdmits goodProj 3 9 = true := by decide

/-- A suggestion may select a proposed action. It cannot supply the writer's
    capability, current version or independently confirmed action digest. -/
structure WriteAt where
  current : Binding
  actor : Principal
  owner : Bool
  confirmed : Option String

def applySuggestion (x : WriteAt) (expected : Binding) (suggestion : String) : Bool :=
  x.owner && Allowed [.advance] (effectiveCap x.actor) &&
    decide (x.current = expected) && decide (x.confirmed = some suggestion)

theorem suggestion_never_grants (x : WriteAt) (b : Binding) (suggestion : String)
    (h : x.owner = false ∨ Allowed [.advance] (effectiveCap x.actor) = false ∨
      x.current ≠ b ∨ x.confirmed ≠ some suggestion) :
    applySuggestion x b suggestion = false := by
  rcases h with h | h | h | h <;> simp [applySuggestion, h]

theorem write_controls :
    applySuggestion ⟨goodProj.bind, .participantWorker, true, some "ok"⟩ goodProj.bind "ok" = true ∧
    applySuggestion ⟨goodProj.bind, .globalAuditor, true, some "ok"⟩ goodProj.bind "ok" = false := by
  decide

/-- Other business preconditions held fixed. HTTP skips T7 if its first
    lookup is true. The write transaction skips classification if its own
    lookup is false. -/
def splitGate (first second t7 classification : Bool) : Bool :=
  (first || t7) && (!second || classification)

theorem split_gate_gap (first second : Bool) :
    splitGate first second false false = true ↔ first = true ∧ second = false := by
  cases first <;> cases second <;> decide

def pinnedGate (birth : Option Bool) (t7 classification : Bool) : Bool :=
  match birth with
  | none => false
  | some true => classification
  | some false => t7

theorem no_double_skip (birth : Option Bool) : pinnedGate birth false false = false := by
  cases birth with
  | none => rfl
  | some b => cases b <;> rfl

/-- 'attested' is an independent, currently authorized question for this case.
    The classifier and witness are compared against the same transaction input. -/
structure WaitAt where
  binding : Binding
  now : Nat
  packet : ClassificationPacket
  lawfulOwner : Bool
  kind : StallKind
  attested : Option (Binding × Person × Reason × EscalationWitness)

def card (x : WaitAt) (w : EscalationWitness) : Bool :=
  match composedEscalationRoute .pureInternal 0 1 true x.packet x.lawfulOwner with
  | .stayOwnerPending _ => false
  | .escalateToPersonalCard who reason =>
    WellFormed w && NeedsHumanFor x.kind w &&
      decide (x.attested = some (x.binding, who, reason, w)) &&
      decide (w.epoch = x.binding.authorityEpoch) && decide (x.now < w.expiresAt)

theorem card_requires_current_witness (x : WaitAt) (w : EscalationWitness)
    (h : card x w = true) :
    WellFormed w = true ∧ NeedsHumanFor x.kind w = true ∧
    w.epoch = x.binding.authorityEpoch ∧ x.now < w.expiresAt ∧ x.lawfulOwner = true ∧
    ∃ who r, classifyPacket x.packet = .ask who r ∧ x.attested = some (x.binding, who, r, w) := by
  unfold card composedEscalationRoute at h
  cases hc : classifyPacket x.packet <;> cases ho : x.lawfulOwner <;>
    simp [hc, ho] at h
  obtain ⟨⟨⟨⟨hw, hn⟩, ha⟩, he⟩, ht⟩ := h
  exact ⟨hw, hn, he, ht, rfl, _, _, rfl, ha⟩

theorem authorized_repair_issues_no_card (x : WaitAt) (w : EscalationWitness)
    (h : x.packet.authorizedRepair = true) : card x w = false := by
  obtain ⟨d, hroute⟩ := technical_failure_stays_owner_pending_despite_kmax_or_outage
    .pureInternal 0 1 true x.lawfulOwner x.packet h
  simp [card, hroute]

def question : WaitAt :=
  let b := { goodProj.bind with authorityEpoch := 4 }
  ⟨b, 4, ⟨true, true, true, false, .verifiedGap, false, false, false,
    some ⟨.newChoice, some 1, true⟩⟩, true, .humanWaiting, some (b, 1, .newChoice, goodWitness)⟩

theorem card_controls :
    card question goodWitness = true ∧ card {question with now := 5} goodWitness = false ∧
    card {question with attested := none} goodWitness = false ∧
    card {question with kind := .technicalRecovery} goodWitness = false := by decide

/-- In the frozen reason taxonomy, technical feasibility and an authorized
    ordinary repair are different inputs. Neither implies the other here. -/
theorem feasibility_is_not_authorization :
    let w := {goodWitness with reason := .sharedResource, automaticRecoveryPossible := true}
    let x := {question with attested := some (question.binding, 1, .newChoice, w)}
    card x w = true ∧ card {x with packet := {x.packet with authorizedRepair := true}} w = false := by
  decide

/-- Gate only the *new escalation*. Missing historical evidence must not
    become a new precondition on an already-lawful read or governance exit. -/
inductive Route where
  | inspect | cancel | escalate

def permit (r : Route) (lawful : Bool) (birth : Option Bool)
    (legacyT7 : Bool) (x : WaitAt) (w : EscalationWitness) : Bool :=
  match r with
  | .inspect | .cancel => lawful
  | .escalate => lawful && pinnedGate birth legacyT7 (card x w)

theorem legacy_exits_independent (lawful t7 : Bool) (birth : Option Bool)
    (x : WaitAt) (w : EscalationWitness) :
    permit .inspect lawful birth t7 x w = lawful ∧
    permit .cancel lawful birth t7 x w = lawful ∧
    permit .escalate lawful none t7 x w = false := by
  simp [permit, pinnedGate]

theorem managed_commit (lawful t7 : Bool) (x : WaitAt) (w : EscalationWitness)
    (h : permit .escalate lawful (some true) t7 x w = true) :
    lawful = true ∧ card x w = true := by
  simpa [permit, pinnedGate] using h

end AgentWorkflow.M5Boundary
