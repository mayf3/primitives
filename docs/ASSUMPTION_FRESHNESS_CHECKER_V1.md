# Assumption Freshness Checker · Batch 3

An execution receipt records a past observation. Evidence Graph recomputes whether the observation supports a current environment assumption, then applies the result to explicitly dependent runtime coverage. Proof validity and original business acceptance retain their own evidence.

## Model and probe scope

The [ExecutionRecovery model](../domains/agent-workflow/lean/AgentWorkflow/ExecutionRecovery.lean) relies on its durable delivery-start fence, execution scheduling and Router observation. These checks support a bounded isolated Core profile. Core owns the probe code, proposition, execution owner, TTL and failure semantics in `packages/workflow-execution/test-support/recovery-assumption-probes.json` at the probe commit pinned by the pilot runner.

| Assumption | Observation | Outside the observation |
| --- | --- | --- |
| `CORE.ASM.RESTART-WAL` | After a real SIGKILL, a fresh process reloads the same attempt and the same bytes containing `delivery_started`. | Power-loss durability, production storage and other crash windows. |
| `CORE.ASM.RECOVERY-RUNTIME` | A fresh child runs the expected Node version. A loader observation checks the exact loaded bytes and exports of three pinned modules. | Production install, all transitive imports, liveness and scheduler fairness. |
| `CORE.ASM.ROUTER-READBACK` | The loopback route returns the original persisted correlation receipt. The test makes the same listener return HTTP 503, restores it, and observes the original receipt digest again. | The production in-process channel, external effects and original business acceptance. |

The pilot freezes Batch 2's Core implementation and adds only the consumer probe entry and profile from the reviewed Core probe commit. Its five-minute lease is a policy for reusing a past observation against an unchanged declared context. The observation describes the probe's execution at its recorded time; TTL and a scope hash do not establish that the physical environment stays unchanged. Future samples are needed to observe changes within the lease.

## Receipt and current context

The `assumption-probe-context/v1` document supplies the current assumption ID, proposition, owner, probe ID, six revision bindings, environment-scope hash, TTL, failure semantics, blind spots and evidence coordinates. The receipt adds the actual invocation, exit code, result, executed and expiry times, input digests and sanitized environment snapshot. Probe stdout is parsed as a small structured observation. Free-form stdout and stderr are discarded. Use reviewed, isolated, no-secret commands and scope data. The runner records the argv verbatim, so paths and parameters must also be suitable for the evidence audience. The pilot uses no randomized test cases.

`PASS`, `FAIL` and `UNKNOWN` describe the observation. `STALE` is a later assessment of its applicability. A timeout follows the profile’s `failure_behavior`; the Core profile treats it as `UNKNOWN`. The receipt is kept byte-for-byte as recorded. An environment, policy or source change, a changed checker, or reaching expiry retracts current coverage. A missing observation contributes no coverage.

The graph requires an explicit `ASSUMPTION.current_probe_id` and a directed `PROBE → ASSUMPTION` `probes` link. Only the authorized current receipt can contribute coverage. A consumer publishes the current pointer from its authentic execution result, including failures, while retaining the earlier receipts for audit. An authorized writer with control of the graph context and pointer remains in the trust boundary. Evidence Graph cannot discover a receipt that the publishing authority omits.

A runtime `TEST`, `TRACE` or `REFINEMENT` can declare `required_assumption_ids` with matching `requires` links. The current coverage is withdrawn when any required assumption is unavailable or stale. The graph still exposes the historical execution evidence and existing Lean audit. The pilot verifies a narrowly scoped dependent claim, `CORE.TEST.RECOVERY.WITH-PROBES`. The existing Batch 2 observations and their five conformant/one unknown classification are preserved.

## Optional source-to-input binding

The 2026-12-01 v1 extension adds optional `input_bindings`. Existing `evidence_bindings` records source coordinates; by itself it does not show that a named command input had those bytes. A context can explicitly connect a source to the file that the runner checks:

```json
{
  "evidence_bindings": {
    "CODE.ARTIFACT": {
      "revision": "artifact-r1",
      "sha256": "498376ccc4e5317c781b034fcc6fa0a7db443a22f4c7fa4ec94dd8570fd4d80b"
    }
  },
  "input_bindings": {
    "CODE.ARTIFACT": "artifact"
  }
}
```

This fragment pins a file whose bytes are `intended-artifact-A` without a trailing newline. Other required context fields still apply. Every mapped source must exist in `evidence_bindings`, and every mapped name must identify a supplied input. The mapping must be nonempty if present. Unmapped model, specification and other provenance sources need not be files passed to the probe.

With `--input artifact=/absolute/artifact.txt`, the runner resolves the input pathname, hashes its actual bytes and compares that digest with the mapped source. The resolved absolute pathname must occur as one complete argv item, such as `/absolute/probe.py --artifact /absolute/artifact.txt`. Substrings, relative paths and `--artifact=/absolute/artifact.txt` do not satisfy this rule. Thus checking A in the input list while invoking a command with only B is rejected before execution. This is a command/input correspondence check; argument position, parser interpretation and whether the probe actually reads the file remain responsibilities of the trusted probe.

The receipt preserves `input_bindings` and adds `input_paths`, mapping exactly those input names to their resolved absolute pathnames. Its existing `input_hashes` records the before-run digests of all named inputs. The runner checks the inputs again after invocation; a persistent modification or deletion yields `UNKNOWN`, even when the child reported `PASS`.

Assessment rechecks the recorded map, digest, absolute pathname and complete argv item against the current context. It evaluates the recorded execution; it does not open historical input paths in the present filesystem. A caller needing the present state must execute a new probe with an independently obtained current context.

| Condition | Result |
| --- | --- |
| A declared input is absent, its actual bytes differ from the pinned source, or its resolved path is absent as a complete argv item before execution | Invocation is rejected; the CLI exits 2 and produces no usable execution receipt. |
| The receipt lacks a mapped input digest or path, or its path is absent as a complete argv item | `UNKNOWN`; no current coverage. |
| A recorded mapped digest differs from its source, or the map was added, removed or changed between receipt and current context | `STALE`; no current coverage. |
| A mapped input persistently changes during invocation | `UNKNOWN`; no current coverage. |
| The map is well formed and matches, with all existing context, scope, time and result checks satisfied | The existing observation status applies. |

Evidence Graph passes the complete current context and receipt to this assessment. A rejected current probe withdraws coverage from its assumption and every runtime claim that requires it. The historical raw result, original test execution and Lean audit remain separately available.

A v1 context without `input_bindings` retains its earlier bounded semantics and receives no new source-to-command-input guarantee. A changed checker digest still invalidates older receipts under the existing verifier-version rule; new contexts must pin the checker actually used.

The Core isolated pilot explicitly adopts this mapping in the 2026-12-01 closure update. Every current context binds `CORE.CODE.ASSUMPTION-PROBE` to the actual `probe` argument and `CORE.CODE.NODE-RUNTIME` to the actual `runtime` executable at argv[0]. The pilot records one byte snapshot of the executable in its disposable source projection and continues to invoke the resolved real executable. No runtime binary is committed to this repository. This binding covers that executable file, not its dynamic libraries or all runtime dependencies.

The consumer probe CLI is unchanged: no unused paths are appended to satisfy the check. Its profile/model/spec and loaded module sources retain their existing provenance and observation semantics. In particular, the existing loader observation supports the three named module observations; the new direct-argument binding does not make those modules command-line inputs. Changes to the current input map withdraw assumption-dependent coverage without rewriting raw historical observations. See the [closure delivery record](EVIDENCE_BINDING_CLOSURE_DELIVERY.md) for executed controls and their scope.

The before/after hashes cannot exclude transient replacement followed by restoration (ABA), changes between a hash and a read (TOCTOU), or mutation of an unlisted dependency. A pathname in argv does not prove that the probe consumed the checked bytes, loaded the declared module, observed the intended process or reported truthfully. Recorded receipt fields are not an independent attestation of authenticity. Trusted runner/probe execution, scope discovery, source authority and the consumer's actual loader/process observations remain explicit boundaries. See [implementation conformance](../MODEL_IMPLEMENTATION_CONFORMANCE.md) for the shared assumption-handling method and [the bounded delivery record](ASSUMPTION_INPUT_BINDING_DELIVERY.md) for the reproduced counterexample and checks.

## Reproduce

Use Python 3.12 or newer and Node.js 26.7.0. `$repos` contains the sources in the Core Evidence Graph fixture. `$core` contains the exact Core implementation and probe Git objects. The pilot creates and removes an isolated scratch workspace, launches a local Router fixture, and writes raw probe receipts plus each graph and coverage snapshot to the output directory.

```sh
out=$(mktemp -d)
python3 tools/check_core_assumption_freshness.py \
  --repositories "$repos" --core-repo "$core" --output "$out/pilot"
```

To check a specific receipt, use `tools/assumption_freshness.py check --context current.json --receipt observed.json`. Omit `--receipt` for an unexecuted probe. `--at` sets a timezone-aware observation time for replay. Extract a probe's individual context from the pilot’s `contexts.json`. `PASS` exits 0, inapplicable or insufficient evidence exits 1, and unusable input exits 2.

To run a trusted probe directly, use `tools/assumption_freshness.py run --context current.json --scope environment.json --input probe=/absolute/probe.mjs --output new-receipt.json -- /absolute/node /absolute/probe.mjs runtime`. Extra `--input name=/path` entries are hashed before and after execution. Declare `input_bindings` when those bytes must also match a particular evidence source, and pass each mapped resolved absolute pathname as a complete command argument. The checker adds its own hash. The output path is exclusive and each invocation gets a new receipt. Out-of-band scope discovery and source authorization are caller responsibilities.

The pilot includes a still-unexpired historical PASS at the moment a newer Router check fails. When the route is restored, coverage remains withdrawn until a fresh execution replaces the current failed receipt. Expiry uses a controlled evaluation clock. The scope and model-version drift checks change the independent current context and leave the recorded observation untouched.
