import AgentWorkflow.M5Boundary

/-! Observable escalation fixtures for the ordinary Domain Owner route.
    The two switch readings describe the interleaving only. The corrected
    oracle selects its rule once, by the setting at case creation. -/
namespace AgentWorkflow.M5GateCases
open AgentWorkflow.M5Boundary AgentWorkflow.DecisionEligibility

private structure Fixture where
  birth : Bool := true
  first : Bool := true
  second : Bool := true
  t7 : Bool := false
  lawful : Bool := true
  classification : String := "MISSING"
  evidenceCount : Nat := 0
  active : Bool := false
  revisionOK : Bool := false
  digestOK : Bool := false

private def missing : Fixture := {}
private def valid : Fixture :=
  { classification := "PERSONAL_DECISION", evidenceCount := 1,
    active := true, revisionOK := true, digestOK := true }
private def legacy : Fixture :=
  { birth := false, first := false, second := false, t7 := true }

private def fixtures : List (String × Fixture) :=
  [ ("managed_ok", valid),
    ("managed_missing", missing),
    ("managed_technical", { classification := "TECHNICAL", evidenceCount := 1,
                             revisionOK := true }),
    ("managed_wrong_actor", { valid with lawful := false }),
    ("managed_revoked", { valid with active := false }),
    ("managed_stale", { valid with revisionOK := false }),
    ("managed_empty_evidence", { valid with evidenceCount := 0 }),
    ("managed_wrong_digest", { valid with digestOK := false }),
    ("legacy_allow", legacy),
    ("legacy_deny", { legacy with t7 := false }),
    ("managed_disabled", { legacy with birth := true }),
    ("legacy_enrolled", { legacy with first := true, second := true }),
    ("flip_off", { missing with second := false }),
    ("flip_on", { legacy with second := true }) ]

/-- An empty reference set supplies no independent witness. For the positive
    control, a synthetic nonempty reference and a valid current binding stand
    in for a fully verified question. We cannot infer provenance from length.
    A stale revision, wrong digest or revoked designation invalidates the
    attestation. No hash or authorization implementation is proved here. -/
private def waitFor (f : Fixture) : WaitAt :=
  let personal := f.classification == "PERSONAL_DECISION"
  let evidence := f.evidenceCount != 0
  let attested := personal && evidence && f.active && f.revisionOK && f.digestOK
  { question with
    lawfulOwner := f.lawful
    packet := { question.packet with
      basis := evidence
      authorizedRepair := f.classification == "TECHNICAL"
      human := if personal then question.packet.human else none }
    attested := if attested then question.attested else none }

private def count (b : Bool) : String := if b then "1" else "0"

/-- Only acceptance comes from permit. In this isolated, otherwise valid
    command, the remaining output fields are additional observable contracts:
    one escalation event and version increment on commit, one linked 24-hour
    question for managed commits, and no snapshot change on same-key replay.
    Status/error codes on replay remain raw observations. -/
private def vector (id : String) (f : Fixture) : String × List (String × String) :=
  let x := waitFor f
  let accepted := permit .escalate f.lawful (some f.birth) f.t7 x goodWitness
  let createsQuestion := accepted && f.birth
  let personal := card { x with lawfulOwner := true } goodWitness
  ("gate." ++ id, [
    ("input_birth", toString f.birth), ("input_first", toString f.first),
    ("input_second", toString f.second), ("input_t7", toString f.t7),
    ("input_lawful", toString f.lawful), ("input_classification", f.classification),
    ("input_evidence_count", toString f.evidenceCount), ("input_active", toString f.active),
    ("input_revision_ok", toString f.revisionOK), ("input_digest_ok", toString f.digestOK),
    ("input_personal", toString personal),
    ("accepted", toString accepted),
    ("case_status", if accepted then "HUMAN_REQUIRED" else "OWNER_PENDING"),
    ("questions", count createsQuestion), ("linked_deadlines", count createsQuestion),
    ("events", count accepted), ("version_delta", count accepted),
    ("replay_changes", "false") ])

def vectors : List (String × List (String × String)) :=
  fixtures.map fun (id, f) => vector id f

/-- A case keeps its creation-time rule across both later switch readings. -/
theorem flip_controls :
    permit .escalate true (some true) true (waitFor {missing with second := false}) goodWitness = false ∧
    permit .escalate true (some false) true (waitFor {legacy with second := true}) goodWitness = true := by
  decide

end AgentWorkflow.M5GateCases
