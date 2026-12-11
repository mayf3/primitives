/-
M5 executable differential oracle (GOAL-M5-01 spec slice).

Pure functions render the model decisions as JSON differential test vectors
for the Python/Rust side: one vector per area case, with the model-computed
fields an implementation must reproduce. The oracle itself is executable —
`AgentWorkflow.M5Oracle.main` prints the whole vector array to stdout.

Run it with:
  `lake env lean --run <this-file>`              (after `lake build`)
or call `AgentWorkflow.M5Oracle.vectors` from a scratch runner.

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.M5SystemSafe

namespace AgentWorkflow.M5Oracle

open AgentWorkflow.M5 (TestIntent ObservedOutcome Verdict polarityVerdict)
open AgentWorkflow.DecisionEligibility (EscalationWitness WellFormed NeedsHuman)
open AgentWorkflow.M5AnchoredDelivery (DeliveryEvidence CanAdvance ceOldBaseline
  posAnchoredDelivery)
open AgentWorkflow.WpbB3FairReconcile (Candidate Outcome ScanAcc scan scanTruncated)
open AgentWorkflow.M5Dedup (DefinitionVersion GovInstance compatible reuseCandidate
  needsReconciliation legacyV4 v9Inst)

/-! ## JSON helpers -/

def esc (s : String) : String := "\"" ++ s ++ "\""

def boolLabel : Bool → String
  | true => "true"
  | false => "false"

def natLabel (n : Nat) : String := toString n

def outcomeLabel : Outcome → String
  | .created => "created"
  | .reused => "reused"
  | .alreadyResolved => "alreadyResolved"
  | .permanentBoundary => "permanentBoundary"
  | .outcomeUnknown => "outcomeUnknown"

def intentLabel : TestIntent → String
  | .mustAllow => "mustAllow"
  | .mustReject => "mustReject"

def observedLabel : ObservedOutcome → String
  | .allowed => "allowed"
  | .verifiedRejection => "verifiedRejection"
  | .unknown => "unknown"

def verdictLabel : Verdict → String
  | .pass => "pass"
  | .fail => "fail"
  | .inconclusive => "inconclusive"

def candidateJson (c : Candidate) : String :=
  "{" ++ "\"key\":" ++ esc c.key ++ ",\"outcome\":\"" ++ outcomeLabel c.outcome ++ "\"}"

def scanJson (tag : String) (q : List Candidate) (b : Nat) : String :=
  let r := scan q b {}
  "{" ++ "\"area\":\"M5-D\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"budget\":" ++ natLabel b
    ++ ",\"queue\":[" ++ String.intercalate "," (q.map candidateJson) ++ "]"
    ++ ",\"scanned\":" ++ natLabel r.scanned
    ++ ",\"created\":" ++ natLabel r.created
    ++ ",\"reused\":" ++ natLabel r.reused
    ++ ",\"unknownReserved\":" ++ natLabel r.reserved
    ++ ",\"deferredByCap\":" ++ natLabel r.deferred
    ++ ",\"cursorNext\":" ++ (match r.cursor with
        | some k => esc k
        | none => "null") ++ "}"

def truncatedJson (tag : String) (q : List Candidate) (cap : Nat) : String :=
  let r := scanTruncated q cap
  "{" ++ "\"area\":\"M5-D\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"cap\":" ++ natLabel cap
    ++ ",\"queue\":[" ++ String.intercalate "," (q.map candidateJson) ++ "]"
    ++ ",\"created\":" ++ natLabel r.created
    ++ ",\"reused\":" ++ natLabel r.reused
    ++ ",\"cursorNext\":" ++ (match r.cursor with
        | some k => esc k
        | none => "null") ++ "}"

def witnessJson (tag : String) (w : EscalationWitness) : String :=
  "{" ++ "\"area\":\"M5-B\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"decisionId\":" ++ natLabel w.decisionId
    ++ ",\"epoch\":" ++ natLabel w.epoch
    ++ ",\"hasPayload\":" ++ boolLabel w.hasPayload
    ++ ",\"wellFormed\":" ++ boolLabel (WellFormed w)
    ++ ",\"needsHuman\":" ++ boolLabel (NeedsHuman w)
    ++ ",\"humanCardAdmissible\":" ++ boolLabel (WellFormed w && NeedsHuman w)
    ++ "}"

def polarityJson (i : TestIntent) (o : ObservedOutcome) : String :=
  "{" ++ "\"area\":\"M5-A\""
    ++ ",\"case\":\"polarity\""
    ++ ",\"intent\":\"" ++ intentLabel i ++ "\""
    ++ ",\"observed\":\"" ++ observedLabel o ++ "\""
    ++ ",\"verdict\":\"" ++ verdictLabel (polarityVerdict i o) ++ "\""
    ++ "}"

def deliveryJson (tag : String) (e : DeliveryEvidence) : String :=
  "{" ++ "\"area\":\"M5-C\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"requiredBase\":" ++ natLabel e.requiredBase
    ++ ",\"candidateHead\":" ++ natLabel e.candidateHead
    ++ ",\"observedRemoteHead\":" ++ natLabel e.observedRemoteHead
    ++ ",\"testedHead\":" ++ natLabel e.testedHead
    ++ ",\"canAdvance\":" ++ boolLabel (CanAdvance e)
    ++ "}"

def supersedeJson (tag : String) (inst : GovInstance) (v : DefinitionVersion) : String :=
  "{" ++ "\"area\":\"M5-E\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"oldVersion\":" ++ esc inst.ver.id
    ++ ",\"oldMajor\":" ++ natLabel inst.ver.major
    ++ ",\"newVersion\":" ++ esc v.id
    ++ ",\"newMajor\":" ++ natLabel v.major
    ++ ",\"compatible\":" ++ boolLabel (compatible inst.ver v)
    ++ ",\"reuseAllowed\":" ++ boolLabel (reuseCandidate inst inst.key inst.generation v)
    ++ ",\"needsReconciliation\":"
    ++ boolLabel (needsReconciliation inst inst.key inst.generation v)
    ++ "}"

/-! ## The vector array -/

def vectors : String :=
  "[" ++ String.intercalate ",\n"
    [ -- M5-D: head reused queue evolution (truncated vs fair)
      truncatedJson "head-reused-truncated" [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1
    , scanJson "head-reused-fair" [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1
    , scanJson "unknown-reserved" [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩] 1
      -- M5-B: empty and full human-decision witness
    , witnessJson "vacuum-witness" ⟨0, 5, false⟩
    , witnessJson "well-formed-witness" ⟨9, 4, true⟩
      -- M5-A: expected 404 polarity (mustReject + verifiedRejection is a pass)
    , polarityJson .mustReject .verifiedRejection
    , polarityJson .mustAllow .verifiedRejection
      -- M5-C: old baseline intercepted vs anchored positive
    , deliveryJson "old-baseline-false-green" ceOldBaseline
    , deliveryJson "anchored-delivery" posAnchoredDelivery
      -- M5-E: legacy v4 not reused for v9; compatible v9 reused
    , supersedeJson "legacy-v4-hijack" legacyV4 ⟨"v9", 9⟩
    , supersedeJson "compatible-v9-reuse" v9Inst ⟨"v9", 9⟩
    ] ++ "]"

/-- The oracle's polarity vector is the model polarity table: an expected
    verified rejection renders as `pass`. -/
theorem oracle_polarity_expected_rejection :
    polarityVerdict TestIntent.mustReject ObservedOutcome.verifiedRejection
      = Verdict.pass := rfl

/-- The oracle's head-reused vector prints the model's own scan accounting:
    a reused head costs zero and the following creatable is admitted. -/
theorem oracle_head_reused_projection :
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1 {}).created = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] 1 {}).reused = 1 :=
  ⟨rfl, rfl⟩

def exportVectors : IO Unit := IO.println vectors

def main : IO Unit := exportVectors

end AgentWorkflow.M5Oracle
