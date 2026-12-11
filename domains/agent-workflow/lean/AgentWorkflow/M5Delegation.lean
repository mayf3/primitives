/-
M5-A delegation capability and result polarity (GOAL-M5-01 spec slice,
audit-fixed).

Audit fixes on top of ded2443b:
* `Verdict` distinguishes `positivePass` (a `mustAllow` probe was allowed)
  from `negativePass` (a `mustReject` probe was verifiably rejected); only a
  genuine polarity failure creates an assistance order.
* `GateState` carries the assistance-order list *and* its counter, and
  `negative_pass_creates_no_assistance` proves both are unchanged by a
  negative pass.
* Unauthorized capability requests are classified through the existing
  `ReflexiveAutonomy.InvestigationVerdict.authOrObsBoundary` verdict instead
  of a parallel taxonomy.

Authority is modeled as capability containment (`Allowed req held`), never as
participation status: a non-participant global auditor holds `read` while a
plain outsider holds nothing, which forbids the buggy encoding
`¬Participant → ¬Visible`. A delegated read is a *restricted projection*
bound to root / instance / visit / digest / recipient / purpose / epoch /
expiry.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.M5Evidence
import AgentWorkflow.ReflexiveAutonomy

namespace AgentWorkflow.M5

/-! ## Capability algebra -/

inductive CapToken where
  | read | advance | escalate | assist
deriving DecidableEq, Repr

abbrev CapSet := List CapToken

/-- `Allowed req held`: every required capability is held. -/
def Allowed (req held : CapSet) : Bool :=
  req.all (fun t => decide (t ∈ held))

/-- A delegated read requires exactly the `read` capability. -/
def reqCapDelegatedRead : CapSet := [CapToken.read]

/-- Authority follows the *role's capability set*, not participation:
    workers advance, global auditors (typically non-participants) may read,
    outsiders hold nothing. -/
inductive Principal where
  | participantWorker | globalAuditor | outsider
deriving DecidableEq, Repr

def effectiveCap : Principal → CapSet
  | .participantWorker => [.read, .advance]
  | .globalAuditor => [.read]
  | .outsider => []

/-- Positive witness: the non-participant auditor may perform the delegated
    read (participation is irrelevant to the capability check). -/
theorem non_participant_auditor_may_read :
    Allowed reqCapDelegatedRead (effectiveCap .globalAuditor) = true := rfl

/-- Counterexample witness: an outsider cannot obtain the delegated read. -/
theorem outsider_cannot_read :
    Allowed reqCapDelegatedRead (effectiveCap .outsider) = false := rfl

/-- Reuse of `ReflexiveAutonomy`: a denied capability check is exactly an
    `authOrObsBoundary` finding, not a new failure taxonomy. -/
def capabilityBoundary (req held : CapSet) :
    Option ReflexiveAutonomy.InvestigationVerdict :=
  if Allowed req held then none else some .authOrObsBoundary

theorem unauthorized_read_is_auth_or_obs_boundary :
    capabilityBoundary reqCapDelegatedRead (effectiveCap .outsider)
      = some ReflexiveAutonomy.InvestigationVerdict.authOrObsBoundary := by
  simp [capabilityBoundary, outsider_cannot_read]

/-! ## Restricted read-only projection -/

/-- A delegated read projection is bound to a concrete `Binding`, a content
    digest, a recipient, a purpose, the authority epoch it was minted at and
    an expiry. -/
structure ReadProjection where
  bind : Binding
  digest : String
  recipient : String
  purpose : String
  epoch : Nat
  expiresAt : Nat
deriving DecidableEq, Repr

/-- Disclosure guard: the projection must be bound to the *current* authority
    epoch and must not be expired at decision time. -/
def projectionAdmits (p : ReadProjection) (curEpoch now : Nat) : Bool :=
  decide (p.epoch = curEpoch) && decide (now ≤ p.expiresAt)

/-- Delegation grants exactly the read capability — never the delegator's
    broader authority: workers and auditors may exercise it, outsiders may
    not, and no advance/escalate capability ever flows through it. -/
def delegationGrants : CapSet := [CapToken.read]

theorem delegation_preserves_authority :
    Allowed delegationGrants (effectiveCap .participantWorker) = true ∧
    Allowed delegationGrants (effectiveCap .globalAuditor) = true ∧
    Allowed delegationGrants (effectiveCap .outsider) = false ∧
    ¬ Allowed [.advance, .escalate] delegationGrants = true := by
  constructor <;> decide

theorem delegation_ignores_delegator_base (_base : CapSet) :
    Allowed [.advance, .escalate] delegationGrants = false := rfl

theorem projection_disclosure_is_authorized (p : ReadProjection) (cur now : Nat)
    (he : p.epoch = cur) (hx : now ≤ p.expiresAt) :
    projectionAdmits p cur now = true := by
  simp [projectionAdmits, he, hx]

/-- Counterexample witness: a projection minted at another epoch is stale and
    cannot authorize disclosure. -/
theorem stale_projection_cannot_authorize (p : ReadProjection) (cur now : Nat)
    (he : p.epoch ≠ cur) :
    projectionAdmits p cur now = false := by
  simp [projectionAdmits, he]

theorem expired_projection_cannot_authorize (p : ReadProjection) (cur now : Nat)
    (hx : ¬ now ≤ p.expiresAt) :
    projectionAdmits p cur now = false := by
  simp [projectionAdmits, hx]

/-! ## Probe polarity -/

inductive TestIntent where
  | mustAllow | mustReject
deriving DecidableEq, Repr

inductive ObservedOutcome where
  | allowed | verifiedRejection | unknown
deriving DecidableEq, Repr

/-- Probe verdict with separate positive and negative passes. -/
inductive Verdict where
  | positivePass | negativePass | fail | inconclusive
deriving DecidableEq, Repr

/-- Polarity oracle: an expected rejection that is verifiably rejected is a
    *negative pass*; an allowed `mustAllow` probe is a *positive pass*. -/
def polarityVerdict : TestIntent → ObservedOutcome → Verdict
  | .mustAllow, .allowed => .positivePass
  | .mustAllow, .verifiedRejection => .fail
  | .mustAllow, .unknown => .inconclusive
  | .mustReject, .allowed => .fail
  | .mustReject, .verifiedRejection => .negativePass
  | .mustReject, .unknown => .inconclusive

/-- Gate state with the assistance-order list, its counter and the escalation
    bit, so a verdict's side effects are checked over the whole state. -/
structure GateState where
  created : Nat
  assistanceCases : List Nat := []
  escalated : Bool
  scanned : Nat
deriving DecidableEq, Repr

/-- Complete gate-transition function: only a genuine polarity failure creates
    an assistance order (append + counter) and escalates; both pass kinds and
    inconclusives never do. -/
def applyOutcome (s : GateState) (i : TestIntent) (o : ObservedOutcome) : GateState :=
  match polarityVerdict i o with
  | .positivePass => { s with scanned := s.scanned + 1 }
  | .negativePass => { s with scanned := s.scanned + 1 }
  | .fail =>
    { s with created := s.created + 1,
             assistanceCases := s.assistanceCases ++ [s.created],
             escalated := true, scanned := s.scanned + 1 }
  | .inconclusive => { s with scanned := s.scanned + 1 }

theorem expected_rejection_is_negative_pass :
    polarityVerdict .mustReject .verifiedRejection = .negativePass ∧
    polarityVerdict .mustReject .verifiedRejection ≠ .fail := by
  constructor <;> decide

theorem expected_rejection_is_not_fault :
    polarityVerdict .mustReject .verifiedRejection = .negativePass ∧
    polarityVerdict .mustReject .verifiedRejection ≠ .fail :=
  expected_rejection_is_negative_pass

/-- A negative pass — as a *complete state transition* — leaves the assistance
    list and its counter untouched and raises no escalation. -/
theorem negative_pass_creates_no_assistance (s : GateState) :
    (applyOutcome s .mustReject .verifiedRejection).assistanceCases = s.assistanceCases ∧
    (applyOutcome s .mustReject .verifiedRejection).created = s.created ∧
    (applyOutcome s .mustReject .verifiedRejection).escalated = s.escalated ∧
    (applyOutcome s .mustReject .verifiedRejection).scanned = s.scanned + 1 := by
  exact ⟨rfl, rfl, rfl, rfl⟩

/-- A positive pass likewise creates nothing. -/
theorem positive_pass_creates_no_assistance (s : GateState) :
    (applyOutcome s .mustAllow .allowed).assistanceCases = s.assistanceCases ∧
    (applyOutcome s .mustAllow .allowed).created = s.created ∧
    (applyOutcome s .mustAllow .allowed).scanned = s.scanned + 1 := by
  exact ⟨rfl, rfl, rfl⟩

/-- A genuine failure does append exactly one assistance case. -/
theorem failure_creates_one_assistance_case (s : GateState) :
    (applyOutcome s .mustAllow .verifiedRejection).created = s.created + 1 ∧
    (applyOutcome s .mustAllow .verifiedRejection).assistanceCases
      = s.assistanceCases ++ [s.created] := by
  exact ⟨rfl, rfl⟩

/-- Counterexample witness (class: expected 404 misjudged as fault). -/
def naiveFaultAlways : TestIntent → ObservedOutcome → Verdict := fun _ _ => .fail

theorem ce_naive_classifier_misjudges_expected_rejection :
    naiveFaultAlways .mustReject .verifiedRejection
      ≠ polarityVerdict .mustReject .verifiedRejection ∧
    polarityVerdict .mustReject .verifiedRejection = .negativePass := by
  constructor <;> decide

theorem ce_naive_classifier_fails_allowed_probe :
    naiveFaultAlways .mustAllow .allowed
      ≠ polarityVerdict .mustAllow .allowed ∧
    polarityVerdict .mustAllow .allowed = .positivePass := by
  constructor <;> decide

end AgentWorkflow.M5
