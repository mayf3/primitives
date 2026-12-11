import AgentWorkflow.M5CoreCases
import AgentWorkflow.M5DeliveryCases
import AgentWorkflow.M5GateCases
import AgentWorkflow.M5LedgerCases
import AgentWorkflow.M5SensorCases

/-! Named comparisons, separate from the original M5Oracle line protocol.
    Consumers must match both key sets and the gate fixture's input fields. -/
namespace AgentWorkflow.M5DistributedOracle

def vectors : List (String × List (String × String)) :=
  M5CoreCases.vectors ++ M5DeliveryCases.vectors ++ M5GateCases.vectors ++
    M5LedgerCases.vectors ++ M5SensorCases.vectors

theorem inventory :
    M5CoreCases.vectors.length = 16 ∧ M5DeliveryCases.vectors.length = 23 ∧
    M5GateCases.vectors.length = 14 ∧ M5LedgerCases.vectors.length = 16 ∧
    M5SensorCases.vectors.length = 23 ∧ vectors.length = 92 := by
  decide

/-- The fixed fixture labels and values contain no tabs or line breaks. -/
def emit : IO Unit := do
  for (name, fields) in vectors do
    for (key, value) in fields do
      IO.println (name ++ "\t" ++ key ++ "\t" ++ value)

end AgentWorkflow.M5DistributedOracle
