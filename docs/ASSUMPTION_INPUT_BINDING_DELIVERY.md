# Assumption probe input binding — bounded delivery

## Goal and frozen baseline

- Date: 2026-12-01.
- Owner direction: directly update `primitives` and `agent-development-governance` through Remote Desktop to connect environmental assumptions and real evidence to the existing development method.
- Primitives base: `d1bbe15b9474a3bff232afcc556719ef8adeb51f`.
- Isolated branch: `codex/assumption-assurance-20261201`.
- Current phase: VERIFY; implementation checks passed, independent review pending. Keep the existing probe runner, receipt, graph and conditional mathematical model.
- Scope: optional source-to-input binding in `assumption-probe-context/v1` and `assumption-probe-receipt/v1`, executable controls, checker documentation and the related Conformance/P0 method sections.
- Production operation, consumer adoption, an independent attestation service and changes to Lean or domain primitives are outside this change.

## Reproduced counterexample

The baseline `run_probe` hashes the supplied inputs but only compares `probe` and `runner` with pinned versions. `assess_receipt` likewise checks those two inputs. It never connects an `evidence_bindings` source ID to the corresponding named input.

A temporary, synthetic probe actually read artifact B and returned B's SHA-256. The context claimed artifact A. The runner's recorded input hash and the probe's observed digest both matched B, but assessment returned `PASS` for the unchanged A context:

- A: `498376ccc4e5317c781b034fcc6fa0a7db443a22f4c7fa4ec94dd8570fd4d80b`.
- B: `987afa15752824b7e7cf035959e2f0807339325ec002a6e6cf5d423d437792cb`.

This is a source-to-input correspondence gap, not a counterexample to `PrimitiveCore.Refinement.ProbeSound`: that conditional theorem requires a sound probe and does not prove this Python runner or the physical environment.

## Smallest implementation and compatibility

Add optional `input_bindings`, mapping an existing `evidence_bindings` source ID to a named input. When declared, the runner must compare actual input bytes with that source before invocation, require the resolved absolute path as a complete command argument, and preserve its existing before/after hash check. The receipt records `input_paths` for these mapped inputs so assessment can check the command/input correspondence again. Missing inputs, mismatched digests and changes to the map cannot pass.

A declaration-free v1 context retains its previous bounded semantics; it gains no claim that the declared subject was checked. Only explicitly mapped inputs are required to be direct command arguments. Model, Spec and other provenance sources need not all be runtime-loaded files.

## Verification choice

The existing conditional probe model is reused. New general-purpose Lean theorems would not establish input-to-process correspondence, so this implementation uses executable positive and negative controls against actual temporary files and child processes. The unchanged Lean proof corpus is not rerun solely for this Python change.

Required controls: correctly bound input; artifact A/B mismatch; inputs A with argv B; missing input; map drift; missing or mismatched receipt digest/path; input change during the run; legacy context; graph propagation of a rejected probe into dependent coverage. Run the affected tests, the repository-required unittest suite and `tools/primitives.py validate`.

## Remaining boundary

Hashing bytes before and after invocation and listing the path in argv do not prove that the command consumed those bytes or reported them honestly, discover undeclared imports, detect every transient replacement, authenticate a self-written receipt, or establish that the environment remains unchanged throughout the TTL. The consumer still owns authentic scope discovery, actual loader/process observations, original acceptance and the trusted runner boundary. Raw stderr remains excluded by the existing no-secret protocol; consumer diagnostics require their own reviewed collection policy.

## Done When

The counterexample is rejected when the explicit binding is declared; the positive path and prior v1 callers continue to work; missing or stale observations withdraw dependent coverage; relevant checks and one independent review have evidence. Then stop without broadening the public primitive registry or changing consumer runtime.

## Execution evidence

Checks executed on 2026-12-01 in the isolated Mac worktree with Python 3.15.2:

| Check | Observed result |
| --- | --- |
| `python3 -m unittest discover -s tests -p test_assumption_freshness.py -v` | 13 tests, exit 0. Positive and legacy cases execute real temporary child probes. Wrong input/argv cases are rejected before the child runs; persistent replacement/deletion during the child run yields UNKNOWN. |
| `python3 -m unittest discover -s tests -p test_evidence_graph.py -v` | 33 tests, exit 0. The new integration case includes valid, missing-digest, wrong-digest and wrong-command receipts; required assumption and dependent claim coverage follows the assessment. Historical execution and Lean evidence retain VERIFIED. |
| `python3 -m unittest discover -s tests -v` | 449 tests, exit 0; 82.869 seconds. This is the unittest discovery count, including existing inherited suite cases. |
| `python3 tools/primitives.py validate` | PASS, exit 0: 7 modules, 70 entries, 64 source files, 3 bridges and 3 domain checks. This is structure/source consistency, not production acceptance. |
| `git diff --check` | Exit 0. |

The Python implementation and its caller wiring have executable evidence for the bounded input-binding claim. No Lean source or domain primitive changed. The existing conditional proof is reused without expanding what it asserts about the environment. Independent review of the candidate commit remains the integration owner's next step. No production or consumer acceptance is claimed.
