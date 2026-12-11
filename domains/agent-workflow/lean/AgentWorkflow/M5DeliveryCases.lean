import AgentWorkflow.M5Remote

/-! The policy fixture labels the three successive governance Git commits
    5, 8 and 9. The remote / PR callback values are independently provided.
    All projections are computed from the strengthened model. -/
namespace AgentWorkflow.M5DeliveryCases
open AgentWorkflow.M5AnchoredDelivery AgentWorkflow.M5Remote

abbrev Row := String × List (String × String)

def dag : DeliveryAuthority :=
  ⟨fun base head => decide (head = 8 ∧ (base = 5 ∨ base = 8))⟩

def policy (name : String) (e : DeliveryEvidence) (trusted : Snapshot) : Row :=
  ("policy." ++ name, [("canAdvance", toString (anchor dag e trusted))])

def policyVectors : List Row :=
  let e := posAnchoredDelivery
  let incomplete := {accepted with passed := ["ci"]}
  [policy "good" e accepted,
   policy "nonAncestor" {e with requiredBase := 9} accepted,
   policy "weakerBase" {e with requiredBase := 8} accepted,
   policy "remoteMoved" {e with observedRemoteHead := 9} accepted,
   policy "prMoved" e {accepted with head := 9},
   policy "staleTests" {e with testedHead := 9} accepted,
   policy "missingCheck" {e with gateChecksCandidate := ["ci"]} incomplete,
   policy "weakerRequired" {e with gateChecksRequired := ["ci"], gateChecksCandidate := ["ci"]} incomplete,
   policy "emptyPolicy" {e with gateChecksRequired := [], gateChecksCandidate := []}
     {accepted with passed := []},
   policy "selfReportedChecks" e incomplete,
   policy "digestMismatch" {e with testReceiptDigest := 43} accepted,
   policy "digestSubstitution" {e with testReceiptDigest := 43, artifactDigest := 43} accepted]

/-- Separate repo/PR identities. For the closure fixture only the check named
    gate with conclusion SUCCESS is required. Both branches start on 8/5. -/
def replay (repo pr : String) (passed : List String) (trace : List Event) : Pair :=
  let t := {accepted with repo := repo, pr := pr, required := ["gate"], passed := passed}
  let e := {posAnchoredDelivery with
    repo := repo, prId := pr, gateChecksRequired := t.required, gateChecksCandidate := t.passed}
  trace.foldl (advance dag e t) (fresh t)

def joint (name : String) (a b : Pair) : Row :=
  ("closure." ++ name,
    [("reportedMerged", toString (a.receipt.isSome && b.receipt.isSome)),
     ("effectsA", toString a.effects), ("effectsB", toString b.effects),
     ("recordedA", toString a.receipt.isSome), ("recordedB", toString b.receipt.isSome)])

def both (name : String) (passed : List String) (head base : Nat) : Row :=
  let run := fun (repo pr : String) (oid : Nat) =>
    let live := {accepted with
      repo := repo, pr := pr, required := ["gate"], passed := passed, head := head, base := base}
    replay repo pr passed [.move live, .execute oid, .readBack]
  joint name (run "hybrid" "6" 12) (run "itops" "2" 13)

def closureVectors : List Row :=
  let pass := ["gate"]
  let a := replay "hybrid" "6" pass
  let b := replay "itops" "2" pass
  -- A completed before B timed out. Restart performs a read, without
  -- retrying an unconfirmed command. The late-commit trace adds B's fact.
  let recoverA := a [.execute 12, .readBack, .crash, .readBack]
  [both "green" pass 8 5,
   both "failedGate" [] 8 5,
   both "unrelatedSuccess" ["unrelated"] 8 5,
   both "unrelatedSkipped" [] 8 5,
   both "requiredSkipped" [] 8 5,
   both "headChanged" pass 9 5,
   both "baseChanged" pass 8 6,
   joint "openNoOid" (a [.readBack]) (b [.readBack]),
   joint "mergedNoOid" (a [.execute 12, .lostAck]) (b [.execute 13, .lostAck]),
   joint "partialRetry" recoverA (b [.lostAck, .crash, .readBack]),
   joint "lateCommitRetry" recoverA (b [.lostAck, .crash, .execute 13, .readBack])]

def vectors : List Row := policyVectors ++ closureVectors

/-- One successful repository must survive a crash. Completion still needs
    a second independent receipt, including when that effect has a lost ACK. -/
theorem pair_controls :
    let a := replay "hybrid" "6" ["gate"] [.execute 12, .readBack, .crash]
    let b := replay "itops" "2" ["gate"] [.execute 13, .lostAck]
    a.receipt.isSome = true ∧ b.receipt = none ∧ b.effects = 1 ∧
    (replay "itops" "2" ["gate"] [.execute 13, .lostAck, .readBack]).receipt.isSome = true := by
  decide

end AgentWorkflow.M5DeliveryCases
