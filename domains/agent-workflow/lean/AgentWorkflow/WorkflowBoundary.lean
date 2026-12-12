import PrimitiveCore.Abstraction
import PrimitiveCore.Refinement
import AgentWorkflow.M5Evidence
import AgentWorkflow.Outbox

/-!
Two checks of model scope. The binding example ranges over raw input pairs,
without assuming that a caller can produce the mismatch in a running service.
The outbox trace freezes two historical edges on an enabled kick channel.
Neither example establishes an implementation failure.
-/
namespace AgentWorkflow.AuditBoundary

open OriginalObligation (Original Visit)
open M5 (Binding)
open PrimitiveCore.Abstraction (FactorsThrough collision_prevents_query_factorization)

def original : Original := ⟨41, 17, 3, 44⟩
def visit : Visit := ⟨10, 17, 11, 5, 2⟩

/-- The projection discards the visit's own instance identifier. -/
theorem no_instance_decision :
    ¬ FactorsThrough (fun v => Binding.ofOriginal original v "3" 1)
      (fun v => v.instanceId == original.instanceId) :=
  collision_prevents_query_factorization _ _ visit {visit with instanceId := 99} rfl (by decide)

/-- Candidate check before projection. The caller still supplies the definition
version and epoch. This test establishes neither their authority nor freshness. -/
def checkedBinding (o : Original) (v : Visit) (dv : String) (epoch : Nat) : Option Binding :=
  if v.instanceId = o.instanceId then some (Binding.ofOriginal o v dv epoch) else none

theorem checked_binding_iff (o : Original) (v : Visit) (dv : String) (epoch : Nat) (b : Binding) :
    checkedBinding o v dv epoch = some b ↔
      v.instanceId = o.instanceId ∧ b = Binding.ofOriginal o v dv epoch := by
  by_cases h : v.instanceId = o.instanceId <;> simp [checkedBinding, h, eq_comm]

theorem binding_controls :
    checkedBinding original visit "3" 1 = some (Binding.ofOriginal original visit "3" 1) ∧
    checkedBinding original {visit with instanceId := 99} "3" 1 = none := by decide

open PrimitiveCore.Refinement (Trace)

def pending (n : Nat) : Outbox.Row := ⟨7, .executionKick, .pending, none, n⟩
def claimed (n : Nat) : Outbox.Row := ⟨7, .executionKick, .claimed, some 5, n⟩
/-- The two edges used by the historical counterexample at primitives 5a389dc.
The mapping to that commit's Outbox.Step is checked separately (see README).
A future repair may disallow the second edge at the cap. -/
inductive LegacyKickStep : Outbox.Row → Outbox.Command → Outbox.Row → Prop where
  | claim (n : Nat) : LegacyKickStep (pending n) (.claim 5) (claimed n)
  | retry (n : Nat) : LegacyKickStep (claimed n) (.retry 5) (pending (n + 1))

def legacyRowStep (s t : Outbox.Row) : Prop :=
  ∃ cmd, LegacyKickStep s cmd t

/-- Repeating the two historical edges makes every pending count reachable. -/
theorem legacy_all_pending (n : Nat) : Trace legacyRowStep (pending 0) (pending n) := by
  induction n with
  | zero => exact .nil _
  | succ n ih =>
    have take : legacyRowStep (pending n) (claimed n) := ⟨.claim 5, .claim n⟩
    have retry : legacyRowStep (claimed n) (pending (n + 1)) := ⟨.retry 5, .retry n⟩
    exact ih.append (.cons take (.cons retry (.nil _)))

theorem legacy_claim_after_cap : Trace legacyRowStep (pending 0) (claimed 12) :=
  (legacy_all_pending 12).append (.cons ⟨.claim 5, .claim 12⟩ (.nil _))

/-- Historical ordinary retry vs. the live UNKNOWN rule at the same counter. -/
theorem twelfth_outcome_controls :
    LegacyKickStep (claimed 11) (.retry 5) (pending 12) ∧
    Outbox.Step (fun _ => true) (claimed 11) (.unknown 5)
      ⟨7, .executionKick, .deadLetter, none, 12⟩ :=
  ⟨.retry 11, .unknownKickDeadLetter rfl rfl rfl rfl (by decide)⟩

end AgentWorkflow.AuditBoundary
