/-
M5 executable differential oracle (GOAL-M5-01 spec slice, audit-fixed).

Audit fixes on top of ded2443b:
* the M5-B vector consumes the real gate `humanWaitCardFor` (via `.isSome`);
  `humanCardAdmissible_iff` locks the rendering to that gate, and a
  `technicalRecovery` scenario witnesses `none`;
* `Scenario` plus `vectorsFor` allow callers to build arbitrary batches, and
  `oracleStdin` accepts a lightweight line protocol so M5-02 (Python) and
  M5-03 (Rust) can drive real differential comparisons beyond the fixed
  default vectors;
* delivery vectors are evaluated against an explicit `DeliveryAuthority`
  graph, matching the fixed ancestry model.

Run:
  lake build
  # default deterministic vectors:
  lake env lean --run <runner importing AgentWorkflow.M5Oracle>
  # line protocol (one scenario per line on stdin):
  printf 'polarity|mustReject|verifiedRejection\n' | lake env lean --run <runner using main>

Model-level only: no claim of code refinement or runtime verification.
-/
import AgentWorkflow.M5SystemSafe

namespace AgentWorkflow.M5Oracle

open AgentWorkflow.M5 (TestIntent ObservedOutcome Verdict polarityVerdict)
open AgentWorkflow.DecisionEligibility (StallKind EscalationWitness HumanReason
  HumanTransition WellFormed NeedsHuman humanWaitCardFor)
open AgentWorkflow.M5AnchoredDelivery (DeliveryAuthority DeliveryEvidence CanAdvance
  demoAuthority ceOldBaseline posAnchoredDelivery)
open AgentWorkflow.WpbB3FairReconcile (Candidate Outcome ScanAcc scan scanTruncated)
open AgentWorkflow.M5Dedup (DefinitionVersion GovInstance compatible reuseCandidate
  needsReconciliation legacyV4 v9Inst)

/-! ## Scenario type -/

inductive Scenario where
  | scan (tag : String) (q : List Candidate) (scanBudget createBudget repairBudget : Nat)
  | truncated (tag : String) (q : List Candidate) (cap : Nat)
  | witness (tag : String) (kind : StallKind) (w : EscalationWitness)
  | polarity (intent : TestIntent) (observed : ObservedOutcome)
  | delivery (tag : String) (auth : DeliveryAuthority) (e : DeliveryEvidence)
  | supersede (tag : String) (inst : GovInstance) (v : DefinitionVersion)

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
  | .positivePass => "positivePass"
  | .negativePass => "negativePass"
  | .fail => "fail"
  | .inconclusive => "inconclusive"

def reasonLabel : HumanReason → String
  | .ownerDecision => "ownerDecision"
  | .sharedResource => "sharedResource"
  | .irreversibleAction => "irreversibleAction"

def candidateJson (c : Candidate) : String :=
  "{" ++ "\"key\":" ++ esc c.key ++ ",\"outcome\":\"" ++ outcomeLabel c.outcome ++ "\"}"

def scanJson (tag : String) (q : List Candidate) (sb cb rb : Nat) : String :=
  let r := scan q none sb cb rb {}
  "{" ++ "\"area\":\"M5-D\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"scanBudget\":" ++ natLabel sb
    ++ ",\"createBudget\":" ++ natLabel cb
    ++ ",\"rootRepairBudget\":" ++ natLabel rb
    ++ ",\"queue\":[" ++ String.intercalate "," (q.map candidateJson) ++ "]"
    ++ ",\"scanned\":" ++ natLabel r.scanned
    ++ ",\"created\":" ++ natLabel r.created
    ++ ",\"reused\":" ++ natLabel r.reused
    ++ ",\"unknownReserved\":" ++ natLabel r.reserved
    ++ ",\"repairSpent\":" ++ natLabel r.repairSpent
    ++ ",\"deferredByScan\":" ++ natLabel r.deferredByScan
    ++ ",\"deferredByCap\":" ++ natLabel r.deferredByCap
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

def humanCardAdmissible (kind : StallKind) (w : EscalationWitness) : Bool :=
  (humanWaitCardFor kind w).isSome

/-- The oracle's M5-B rendering IS the model's gate: admissibility is exactly
    `humanWaitCardFor … .isSome` (no parallel predicate). -/
theorem humanCardAdmissible_iff (kind : StallKind) (w : EscalationWitness) :
    humanCardAdmissible kind w =
      (match kind with
        | .technicalRecovery => false
        | .externalDependency => false
        | .humanWaiting => WellFormed w && NeedsHuman w) := by
  cases kind with
  | technicalRecovery => rfl
  | externalDependency => rfl
  | humanWaiting =>
    simp only [humanCardAdmissible, humanWaitCardFor]
    by_cases h : WellFormed w = true ∧ NeedsHuman w = true
    · rcases h with ⟨hw, hn⟩
      simp [hw, hn]
    · have hb : (WellFormed w && NeedsHuman w) = false := by
        cases hw : WellFormed w <;> cases hn : NeedsHuman w <;> simp_all
      have hnone : (if hwf : WellFormed w = true ∧ NeedsHuman w = true then
            some (HumanTransition.mk hwf.1 hwf.2) else none) = none := by
        rw [dif_neg h]
      simp [humanCardAdmissible, humanWaitCardFor, hnone, hb]

def witnessJson (tag : String) (kind : StallKind) (w : EscalationWitness) : String :=
  "{" ++ "\"area\":\"M5-B\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"kind\":\"" ++ (match kind with
        | .technicalRecovery => "technicalRecovery"
        | .externalDependency => "externalDependency"
        | .humanWaiting => "humanWaiting") ++ "\""
    ++ ",\"decisionId\":" ++ natLabel w.decisionId
    ++ ",\"epoch\":" ++ natLabel w.epoch
    ++ ",\"questionDigest\":" ++ natLabel w.questionDigest
    ++ ",\"optionsDigest\":" ++ natLabel w.optionsDigest
    ++ ",\"consequencesDigest\":" ++ natLabel w.consequencesDigest
    ++ ",\"evidenceDigest\":" ++ natLabel w.evidenceDigest
    ++ ",\"resumeConditionDigest\":" ++ natLabel w.resumeConditionDigest
    ++ ",\"expiresAt\":" ++ natLabel w.expiresAt
    ++ ",\"reason\":\"" ++ reasonLabel w.reason ++ "\""
    ++ ",\"automaticRecoveryPossible\":" ++ boolLabel w.automaticRecoveryPossible
    ++ ",\"priorAuthorizationValid\":" ++ boolLabel w.priorAuthorizationValid
    ++ ",\"wellFormed\":" ++ boolLabel (WellFormed w)
    ++ ",\"needsHuman\":" ++ boolLabel (NeedsHuman w)
    ++ ",\"humanCardAdmissible\":" ++ boolLabel (humanCardAdmissible kind w)
    ++ "}"

def polarityJson (i : TestIntent) (o : ObservedOutcome) : String :=
  "{" ++ "\"area\":\"M5-A\""
    ++ ",\"case\":\"polarity\""
    ++ ",\"intent\":\"" ++ intentLabel i ++ "\""
    ++ ",\"observed\":\"" ++ observedLabel o ++ "\""
    ++ ",\"verdict\":\"" ++ verdictLabel (polarityVerdict i o) ++ "\""
    ++ "}"

def deliveryJson (tag : String) (auth : DeliveryAuthority)
    (e : DeliveryEvidence) : String :=
  "{" ++ "\"area\":\"M5-C\"" ++ ",\"case\":" ++ esc tag
    ++ ",\"requiredBase\":" ++ natLabel e.requiredBase
    ++ ",\"candidateHead\":" ++ natLabel e.candidateHead
    ++ ",\"observedRemoteHead\":" ++ natLabel e.observedRemoteHead
    ++ ",\"testedHead\":" ++ natLabel e.testedHead
    ++ ",\"canAdvance\":" ++ boolLabel (CanAdvance auth e)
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

def scenarioJson : Scenario → String
  | .scan tag q sb cb rb => scanJson tag q sb cb rb
  | .truncated tag q cap => truncatedJson tag q cap
  | .witness tag kind w => witnessJson tag kind w
  | .polarity i o => polarityJson i o
  | .delivery tag auth e => deliveryJson tag auth e
  | .supersede tag inst v => supersedeJson tag inst v

/-- Batch entry point for arbitrary scenario lists (external drivers can build
    scenarios through the line protocol below). -/
def vectorsFor (scenarios : List Scenario) : String :=
  "[" ++ String.intercalate ",\n" (scenarios.map scenarioJson) ++ "]"

/-! ## Fixed regression vectors -/

def vacuumWitness : EscalationWitness :=
  { decisionId := 0, epoch := 5, questionDigest := 0, optionsDigest := 0,
    consequencesDigest := 0, evidenceDigest := 0, resumeConditionDigest := 0,
    expiresAt := 5, reason := HumanReason.ownerDecision,
    automaticRecoveryPossible := false, priorAuthorizationValid := false }

def authorizedWitness : EscalationWitness :=
  { decisionId := 9, epoch := 4, questionDigest := 11, optionsDigest := 12,
    consequencesDigest := 13, evidenceDigest := 14, resumeConditionDigest := 15,
    expiresAt := 5, reason := HumanReason.ownerDecision,
    automaticRecoveryPossible := false, priorAuthorizationValid := true }

def organicWitness : EscalationWitness :=
  { decisionId := 9, epoch := 4, questionDigest := 11, optionsDigest := 12,
    consequencesDigest := 13, evidenceDigest := 14, resumeConditionDigest := 15,
    expiresAt := 5, reason := HumanReason.ownerDecision,
    automaticRecoveryPossible := false, priorAuthorizationValid := false }

def defaultScenarios : List Scenario :=
  [ .truncated "head-reused-truncated"
      [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 1
  , .scan "head-reused-fair"
      [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩, ⟨"c", Outcome.created⟩] 3 1 1
  , .scan "unknown-reserved"
      [⟨"u", Outcome.outcomeUnknown⟩, ⟨"b", Outcome.created⟩] 2 1 1
  , .witness "vacuum-witness" .humanWaiting vacuumWitness
  , .witness "technical-no-card" .technicalRecovery organicWitness
  , .witness "authorized-reused" .humanWaiting authorizedWitness
  , .witness "well-formed-witness" .humanWaiting organicWitness
  , .polarity .mustReject .verifiedRejection
  , .polarity .mustAllow .verifiedRejection
  , .delivery "forged-chain" { ancestor := fun _ _ => false } ceOldBaseline
  , .delivery "anchored-delivery" demoAuthority posAnchoredDelivery
  , .supersede "legacy-v4-hijack" legacyV4 ⟨"v9", 9⟩
  , .supersede "compatible-v9-reuse" v9Inst ⟨"v9", 9⟩ ]

def vectors : String := vectorsFor defaultScenarios

/-! ## Line protocol (no JSON parser import) -/

def splitComma (s : String) : List String := s.splitOn ","

def splitColon (s : String) : List String := s.splitOn ":"

def parseNat (s : String) : Nat := (s.toNat?).getD 0

def parseBool (s : String) : Bool := s == "true" || s == "1"

def parseOutcome (s : String) : Outcome :=
  if s == "created" then .created
  else if s == "reused" then .reused
  else if s == "alreadyResolved" then .alreadyResolved
  else if s == "permanentBoundary" then .permanentBoundary
  else .outcomeUnknown

def parseCandidate (s : String) : Option Candidate :=
  match splitColon s with
  | [k, o] => some ⟨k, parseOutcome o⟩
  | _ => none

def parseCandidates (s : String) : List Candidate :=
  (splitComma s).filterMap parseCandidate

def parseIntent (s : String) : TestIntent :=
  if s == "mustReject" then .mustReject else .mustAllow

def parseObserved (s : String) : ObservedOutcome :=
  if s == "verifiedRejection" then .verifiedRejection
  else if s == "allowed" then .allowed
  else .unknown

def parseKind (s : String) : StallKind :=
  if s == "technicalRecovery" then .technicalRecovery
  else if s == "externalDependency" then .externalDependency
  else .humanWaiting

def parseReason (s : String) : HumanReason :=
  if s == "sharedResource" then .sharedResource
  else if s == "irreversibleAction" then .irreversibleAction
  else .ownerDecision

/-- `witness|tag|kind|decisionId,epoch,qD,oD,cD,eD,rD,expiresAt,reason,auto,prior` -/
def parseWitness (s : String) : EscalationWitness :=
  match splitComma s with
  | [d, e, q, o, c, ev, r, x, reason, auto, prior] =>
    { decisionId := parseNat d, epoch := parseNat e, questionDigest := parseNat q,
      optionsDigest := parseNat o, consequencesDigest := parseNat c,
      evidenceDigest := parseNat ev, resumeConditionDigest := parseNat r,
      expiresAt := parseNat x, reason := parseReason reason,
      automaticRecoveryPossible := parseBool auto,
      priorAuthorizationValid := parseBool prior }
  | _ => vacuumWitness

/-- `delivery|tag|base|head|remote|tested|digest|testDigest|ancestor` -/
def parseDelivery (tag base head remote tested digest testDigest ancestor : String) : Scenario :=
  let b := parseNat base
  let h := parseNat head
  let anc := parseBool ancestor
  let auth : DeliveryAuthority :=
    { ancestor := fun x y => decide (x = b ∧ y = h ∧ anc = true) }
  let e : DeliveryEvidence :=
    { repo := "primitives", requiredBase := b, candidateHead := h,
      observedRemoteHead := parseNat remote, prId := "PR-1",
      gateChecksRequired := ["ci"], gateChecksCandidate := ["ci"],
      artifactDigest := parseNat digest, testReceiptDigest := parseNat testDigest,
      testedHead := parseNat tested, claimedChain := [h, b] }
  .delivery tag auth e

/-- `supersede|tag|oldMajor|newMajor|active|budget` -/
def parseSupersede (tag oldMajor newMajor active budget : String) : Scenario :=
  let inst : GovInstance :=
    { key := ⟨"r", "stall"⟩, generation := 2,
      ver := ⟨"old", parseNat oldMajor⟩, active := parseBool active,
      rootBudget := parseNat budget }
  .supersede tag inst ⟨"new", parseNat newMajor⟩

/-- One scenario per line; `|` separates the fields. -/
def parseScenario (line : String) : Option Scenario :=
  match line.splitOn "|" with
  | ["scan", tag, qs, sb, cb, rb] =>
    some (.scan tag (parseCandidates qs) (parseNat sb) (parseNat cb) (parseNat rb))
  | ["truncated", tag, qs, cap] =>
    some (.truncated tag (parseCandidates qs) (parseNat cap))
  | ["witness", tag, kind, ws] => some (.witness tag (parseKind kind) (parseWitness ws))
  | ["polarity", i, o] => some (.polarity (parseIntent i) (parseObserved o))
  | ["delivery", tag, base, head, remote, tested, digest, testDigest, ancestor] =>
    some (parseDelivery tag base head remote tested digest testDigest ancestor)
  | ["supersede", tag, oldMajor, newMajor, active, budget] =>
    some (parseSupersede tag oldMajor newMajor active budget)
  | _ => none

def oracleLine (line : String) : String :=
  match parseScenario line with
  | some sc => scenarioJson sc
  | none => "{\"error\":\"unparsed-scenario\"}"

/-- Line-protocol entry point: reads every stdin line and prints one JSON
    difference line per scenario. -/
def oracleStdin : IO Unit := do
  let stdin ← IO.getStdin
  let mut go := true
  while go do
    let line ← stdin.getLine
    if line.isEmpty then
      go := false
    else
      let l := line.trim
      if !l.isEmpty then
        IO.println (oracleLine l)

def exportVectors : IO Unit := IO.println vectors

def main (args : List String) : IO Unit :=
  match args with
  | ["--stdin"] => oracleStdin
  | _ => exportVectors

/-- The oracle's polarity vector is the model polarity table. -/
theorem oracle_polarity_expected_rejection :
    polarityVerdict TestIntent.mustReject ObservedOutcome.verifiedRejection
      = Verdict.negativePass := rfl

/-- The oracle's head-reused vector prints the model's own scan accounting. -/
theorem oracle_head_reused_projection :
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] none 2 1 1 {}).created = 1 ∧
    (scan [⟨"h", Outcome.reused⟩, ⟨"b", Outcome.created⟩] none 2 1 1 {}).reused = 1 :=
  ⟨by decide, by decide⟩

theorem oracle_delivery_authority_gate :
    CanAdvance { ancestor := fun _ _ => false } ceOldBaseline = false := by decide

end AgentWorkflow.M5Oracle
