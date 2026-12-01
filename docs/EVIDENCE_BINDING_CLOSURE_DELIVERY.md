# Test execution evidence and Core probe binding closure

## Goal and authorization

On 2026-12-01 the owner authorized continuing the repository fixes, commits and improvements through Remote Desktop.

- Repository: `mayf3/primitives`.
- Base: `3148ca7f2c20b322518f2c4c73e256b4a8ae902a`.
- Isolated branch: `codex/evidence-closure-20261201`.
- Phase: IMPLEMENTATION.
- Goal: bind current TEST evidence to its historically executed test source and adopt explicit input binding in the existing isolated Core assumption pilot.
- Authority: reuse the existing model-centered development and implementation-conformance method.
- Authorized effects: isolated source changes, disposable checks, commits, PR and reviewed source integration.
- Production operation, real consumer adoption, deployment, accepted-governance changes and rewriting historical execution facts are outside this change.

## Verified gaps

At the base, test_source is compared with the current file, while the execution receipt is compared only with declared model/code targets. A normal test update can update the current source coordinates, retain an old successful receipt and still receive VERIFIED. A nonempty test_source without a path also incorrectly passes.

The audit used real temporary child processes: A exited 0, B exited 1, and A's receipt remained byte-identical while the graph accepted B's updated declaration. This is an execution-evidence correspondence defect, not a counterexample to a Lean theorem. The existing Core fixture already binds CORE.CODE.TEST-* sources in its historical receipt; this evidence must be reused honestly. At this base, the Core assumption pilot had not yet adopted PR #34's optional input binding.

## Minimal model and implementation obligations

A current verified TEST requires: (1) a valid test-source path and digest resolved under existing coordinate rules; (2) a unique relevant CODE source with matching path, revision and digest and a declared binding; (3) the same source ID and revision/digest observed in the historical execution receipt, alongside existing execution checks. Missing or malformed evidence remains UNKNOWN; established source or receipt-binding drift withdraws applicability. Raw historical success remains history.

Identity/version reasoning reuses the existing evidence-applicability model and conformance method. A new generic theorem would not establish that Python executed a particular historical test. Use bounded executable controls, authentic recorded evidence and independent review. No production refinement proof is claimed.

For the Core pilot, bind only files that are complete actual command arguments: its pinned probe entry and actual runtime executable. The pinned consumer CLI remains unchanged. Model/spec/profile and loaded-module observations retain their separate scope; no unused path is appended merely to satisfy the checker.

## Compatibility and boundaries

Existing v1 descriptions remain readable. Without recorded execution-time test-source binding, an old TEST can no longer claim current VERIFIED: it remains UNKNOWN until a new execution or an already-recorded native binding supports it. This is intentional evaluation tightening. Never backfill a historical receipt from the current tree.

The Core change is a fixed-source isolated experiment. Direct-argument binding does not prove all dynamic dependencies, probe honesty, physical stability during TTL or production acceptance. Historical Batch 2 observations remain separate from current assumption-dependent coverage.

## Required evidence and stop boundary

Controls cover: correct source and receipt; source update with unchanged old receipt; missing/invalid source fields; missing execution binding; identical bytes at a different source path; actual fixed Core receipt compatibility; real Core probes with mapped inputs; wrong input/argv and changed current map withdrawing dependent coverage.

Run affected tests, the required unittest suite, structural validation, fixed-source fixture checks and existing CI. Obtain independent review of the frozen candidate, then integrate the exact Head and verify the merged tree.

Done When: both reproduced TEST defects are rejected, truthful positive cases remain supported, the Core pilot exercises explicit input binding, checks and independent review pass, and the reviewed source is integrated. Stop without expanding into a universal verifier or production work.

## Execution evidence

Executed locally on 2026-12-01 against the final implementation, using disposable materializations of the pinned sources:

| Check | Observed result |
| --- | --- |
| Required unittest discovery, with the real Core integration environment enabled | 502 tests passed in 172.206 seconds, exit 0; this includes four actual Core integration tests and existing inherited repetitions, not 502 independent properties |
| `tools/primitives.py validate` and `git diff --check` | Both exit 0 |
| Fixed-source fixture runner | `FIXTURE_CHECKS_PASS` for wake, outbox and core; six existing negative controls detected |
| Lean layout and existing receipt checks | 171 declarations inventoried, 33 verification inputs current, no missing bindings or digest mismatch; this is not a new local kernel proof run |
| Real Core pilot | Actual probe/runtime argument binding, rejected wrong input/argv before launch, changed or removed mapping withdraws dependent coverage; HTTP 200 → 503 → 200 |
| Fresh Core capture and trace validation | Five `TRACE_CONFORMANT`, world-drift-refusal remains `UNKNOWN`; nine negative controls rejected and six historical unsealed cases remain `TRACE_INCOMPLETE` |
| Historical evidence preservation | Raw fixture bytes unchanged; original Core TEST and Lean remain `VERIFIED`, original trace and Acceptance remain `UNKNOWN` |

The local evidence directory is `/tmp/primitives-evidence-closure-validation-20261201/`: full-suite logs are under `full-suite-6yxdo8i0/`, fixed-source checks under `fixture-check-y2yh19xn/`, and the dedicated pilot/capture outputs under `pilot/`, `capture/` and `trace-validation.json`. Runtime byte snapshots exist only in automatically cleaned disposable projects, not in committed files or report snapshots.

The fixture CI job now explicitly enables the four real Core input-binding tests and retains their report directory. Independent review, remote CI and source integration are recorded in the PR only after execution. Final candidate and integration coordinates belong there so this file need not contain its own final SHA. No real consumer acceptance or complete production refinement is claimed.
