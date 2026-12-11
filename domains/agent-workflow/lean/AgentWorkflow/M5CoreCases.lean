import AgentWorkflow.M5Boundary

namespace AgentWorkflow.M5CoreCases
open AgentWorkflow.M5 AgentWorkflow.M5SystemSafe AgentWorkflow.M5Boundary

/-! In this fixture the source, workspace pair, allowlist and safety flag are
    fixed for the indistinguishability proof. The transport coordinate called
    version represents definitionVersion. The digest labels stand for SHA-256
    of the original and changed bytes. All times are seconds after Unix epoch. -/
def transportView (x : ReadAt) : String × String × String × Nat :=
  (x.binding.root, x.binding.definitionVersion, x.digest, x.now)

/-- With identical transport inputs a recipient change is invisible. This
    limits what a caller can infer from a successful transport validation. -/
theorem noExactDisclosureFromTransportFields :
    ¬ ∃ f : (String × String × String × Nat) → Bool,
      ∀ x : ReadAt, f (transportView x) = discloseAt goodProj x := by
  rintro ⟨f, h⟩
  have same : f (transportView auditRead) =
      f (transportView {auditRead with recipient := "other"}) := rfl
  rw [h, h] at same
  exact (by decide : discloseAt goodProj auditRead ≠
    discloseAt goodProj {auditRead with recipient := "other"}) same

def row (name : String) (x : ReadAt) : String × List (String × String) :=
  ("core." ++ name, [("accepted", toString (discloseAt goodProj x))])

def vectors : List (String × List (String × String)) :=
  let x := auditRead
  let b := x.binding
  -- For this comparison the disclosure grant is the conjunction of workspace
  -- eligibility (same source or legal downstream) and independent permission.
  [row "allowedDownstream" x,
   row "sameSource" x,
   row "beforeExpiry" {x with now := 8},
   row "atExpiry" {x with now := 9},
   row "afterExpiry" {x with now := 10},
   row "root" {x with binding := {b with root := "r2"}},
   row "version" {x with binding := {b with definitionVersion := "v10"}},
   row "hash" {x with digest := "d2"},
   row "unlistedDownstream" {x with disclosureGrant := false},
   -- Additional read-time context supplied only to the composed model.
   row "epoch" {x with binding := {b with authorityEpoch := 4}},
   row "recipient" {x with recipient := "other"},
   row "purpose" {x with purpose := "review"},
   row "independentGrant" {x with disclosureGrant := false},
   row "instance" {x with binding := {b with instanceId := "i2"}},
   row "visit" {x with binding := {b with visitId := "v2"}},
   row "stateVersion" {x with binding := {b with stateVersion := 4}}]

end AgentWorkflow.M5CoreCases
