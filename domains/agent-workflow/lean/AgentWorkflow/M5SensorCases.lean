import AgentWorkflow.M5Fairness
import AgentWorkflow.M5Ledger

/-! The queue tracks full occurrences A/B/H, independently of display scope.
    Only the ledger CAS can permit a fresh attempt. The adapter treats the
    underlying service identity as one root and the per-finding cursor as a
    separate operation. No claim of end-to-end idempotency of the remote. -/
namespace AgentWorkflow.M5SensorCases
open AgentWorkflow.M5Fairness AgentWorkflow.M5Ledger

abbrev Row := String × List (String × String)
def label (n : Nat) := if n = 0 then "A" else if n = 1 then "B" else "H"

def queueVector (id : String) (q : List Nat) (turns : List Turn) : Row :=
  let seen := examined turns q
  ("scheduler." ++ id, [("trace", String.join (seen.map label)),
                         ("healthy_visits", toString (seen.count 2))])

/-- Three persistent occurrences, re-entering in their original order. -/
def ring : List Turn :=
  [.serve [0], .serve [1], .serve [2], .serve [0], .serve [1], .serve [2]]

def ledger (cap : Nat) : Book := ⟨[], [], 0, .modern, true, 0, none, cap⟩

structure Cycle where
  roots : Nat → Book
  remaining : Nat
  charged : Nat := 0
  trace : String := ""

/-- A read-only reuse needs no reservation. Each fresh call in this suite is
    configured to succeed if allowed. Count its cost from the CAS result. -/
def visit (s : Cycle) (entry : Nat × Bool) : Cycle :=
  let (r, reuse) := entry
  let book := s.roots r
  let ticket := book.revision
  let held := cas book (ticket, .reserve .modern)
  if s.remaining = 0 ∨ reuse ∨ held.hold ≠ some ticket then s
  else
    let done := cas held (held.revision, .confirmed ticket)
    {roots := fun k => if k = r then done else s.roots k
     remaining := s.remaining - 1
     charged := s.charged + (done.spent - book.spent)
     trace := s.trace ++ label r}

def budgetVector (id : String) (cap create scans : Nat) (cycles : List (List (Nat × Bool))) : Row :=
  let initialState : Cycle := {roots := fun _ => ledger cap, remaining := create}
  let endState := cycles.foldl (fun s jobs =>
      (jobs.take scans).foldl visit {s with remaining := create}) initialState
  ("budget." ++ id, [("create_calls", endState.trace),
                     ("reported_created", toString endState.charged),
                     ("reported_spent", toString endState.charged)])

def holdCount (s : Book) := if s.hold.isSome then 1 else 0

/-- A missing authoritative response retains the original hold across a
    crash, a version change or a later unrelated observation. No timeout
    in this suite authorizes the intent to be sent again. -/
def unknownVector (id : String) (retry crash confirmed : Bool) : Row :=
  let s := cas (ledger 3) (0, .reserve .modern)
  let after := cas s (s.revision, if confirmed then .confirmed 0 else .timeout)
  let exit := if crash then cas after (after.revision, .crash) else after
  let again := if retry then cas exit (exit.revision, .reserve .modern) else exit
  let attempts := holdCount s + (if again.revision = exit.revision then 0 else 1)
  ("unknown." ++ id, [("create_calls", toString attempts),
    ("distinct_request_keys", toString attempts), ("first_pending", toString (holdCount exit)),
    ("final_pending", toString (holdCount again)), ("bound_pending", toString (holdCount again)),
    ("reported_spent", toString again.spent)])

/-- A row selected only by reference has no request-ownership bit.
    The same visible row can require two incompatible settlement decisions. -/
theorem readback_alone_cannot_settle :
    let held := cas (ledger 3) (0, .reserve .modern)
    let commit := cas held (1, .confirmed 0)
    let unknown := cas held (1, .timeout)
    ¬ ∃ f : (String × String × Nat) → Nat,
      f ("ref", "id", 1) = commit.spent ∧ f ("ref", "id", 1) = unknown.spent := by
  intro held commit unknown
  rintro ⟨_, a, b⟩
  have h : (1 : Nat) = 0 := a.symm.trans b
  contradiction

def vectors : List (String × List (String × String)) :=
  [queueVector "distinct" [0,1,2] ring,
   queueVector "collision" [0,1,2] ring,
   queueVector "appended" [0,2] [.serve [1], .serve []],
   queueVector "inserted" [0,2] [.serve [1], .serve []],
   queueVector "zero_scan" [0,1,2] [.pause, .pause],
   queueVector "single_timeout" [0,2] [.serve [], .serve []],
   queueVector "two_timeouts" [0,1,2] [.serve [], .serve [], .serve []],
   queueVector "two_timeouts_collision" [0,1,2] [.serve [], .serve [], .serve []],
   budgetVector "zero" 0 1 3 [[(0,false)]],
   budgetVector "one" 1 1 3 [[(0,false)]],
   budgetVector "same_cycle" 1 3 3 [[(0,false),(0,false),(0,false)]],
   budgetVector "across_cycles" 1 1 3 [[(0,false)],[(0,false)],[(0,false)]],
   budgetVector "separate_roots" 1 3 3 [[(0,false),(1,false),(2,false)]],
   budgetVector "reuse_before_create" 1 1 3 [[(0,true),(2,false)]],
   budgetVector "create_cap" 3 1 3 [[(0,false),(1,false),(2,false)]],
   budgetVector "scan_cap" 3 3 1 [[(0,false),(1,false),(2,false)]],
   unknownVector "readback" false false true,
   unknownVector "unrelated_readback" false false false,
   unknownVector "first_timeout" false false false,
   unknownVector "stable_retry" true false false,
   unknownVector "changed_version" true false false,
   unknownVector "crash_before_pending" true true false,
   unknownVector "unattributed_row" true false false]

end AgentWorkflow.M5SensorCases
