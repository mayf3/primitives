/-
M5-A delegation capability and result polarity (GOAL-M5-01 spec slice).

Authority is modeled as capability containment (`Allowed req have`), never as
participation status: a non-participant global auditor holds `read` while a
plain outsider holds nothing, which forbids the buggy encoding
`¬Participant → ¬Visible`. A delegated read is a *restricted projection*
bound to root / instance / visit / digest / recipient / purpose / epoch /
expiry, and probe results are judged by an explicit polarity table that keeps
an expected verified rejection a pass — with the state-transition side
effects pinned down, not just the verdict enumeration.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.M5Evidence

namespace AgentWorkflow.M5

/-! ## Capability algebra -/

inductive CapToken where
  | read | advance | escalate | assist
deriving DecidableEq, Repr

abbrev CapSet := List CapToken

/-- `Allowed req have`: every required capability is held. -/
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

inductive Verdict where
  | pass | fail | inconclusive
deriving DecidableEq, Repr

/-- Polarity oracle: a verified rejection satisfies a `mustReject` intent. -/
def polarityVerdict : TestIntent → ObservedOutcome → Verdict
  | .mustAllow, .allowed => .pass
  | .mustAllow, .verifiedRejection => .fail
  | .mustAllow, .unknown => .inconclusive
  | .mustReject, .allowed => .fail
  | .mustReject, .verifiedRejection => .pass
  | .mustReject, .unknown => .inconclusive

/-- Gate state whose transitions pin the side effects of each verdict. -/
structure GateState where
  created : Nat
  escalated : Bool
  scanned : Nat
deriving DecidableEq, Repr

/-- Complete gate-transition function: only a genuine polarity failure
    creates assistance or escalates; passes and inconclusives never do. -/
def applyOutcome (s : GateState) (i : TestIntent) (o : ObservedOutcome) : GateState :=
  match polarityVerdict i o with
  | .pass => { s with scanned := s.scanned + 1 }
  | .fail => { s with created := s.created + 1, escalated := true, scanned := s.scanned + 1 }
  | .inconclusive => { s with scanned := s.scanned + 1 }

theorem expected_rejection_is_not_fault :
    polarityVerdict .mustReject .verifiedRejection = .pass ∧
    polarityVerdict .mustReject .verifiedRejection ≠ .fail := by
  constructor <;> decide

/-- An expected rejection that is actually observed as a verified rejection
    passes the gate and — as a *complete state transition* — creates no
    assistance order and changes no escalation bit. -/
theorem negative_pass_creates_no_assistance (s : GateState) :
    (applyOutcome s .mustReject .verifiedRejection).created = s.created ∧
    (applyOutcome s .mustReject .verifiedRejection).escalated = s.escalated ∧
    (applyOutcome s .mustReject .verifiedRejection).scanned = s.scanned + 1 := by
  exact ⟨rfl, rfl, rfl⟩

/-- Counterexample witness (class: expected 404 misjudged as fault): a naive
    classifier that treats every rejection as a fault disagrees with the
    polarity oracle exactly where it matters. -/
def naiveFaultAlways : TestIntent → ObservedOutcome → Verdict := fun _ _ => .fail

theorem ce_naive_classifier_misjudges_expected_rejection :
    naiveFaultAlways .mustReject .verifiedRejection
      ≠ polarityVerdict .mustReject .verifiedRejection ∧
    polarityVerdict .mustReject .verifiedRejection = .pass := by
  constructor <;> decide

theorem ce_naive_classifier_fails_allowed_probe :
    naiveFaultAlways .mustAllow .allowed
      ≠ polarityVerdict .mustAllow .allowed ∧
    polarityVerdict .mustAllow .allowed = .pass := by
  constructor <;> decide

end AgentWorkflow.M5
