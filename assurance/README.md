# Verification evidence

Generate evidence for the current committed revision with the pinned Lean 4.19 toolchain.

```sh
python3 -B assurance/verify.py --receipt /tmp/primitives-assurance.json
```

The runner exports HEAD into a temporary directory and builds the named model modules there. An optional `--plausible-cache /path/to/plausible-git-checkout` supplies Git objects for the pinned test dependency. Plausible is restricted to the sampling process. The default Lean project retains its existing dependency boundary.

The `claims.json` manifest pairs reviewed propositions with candidate declarations. For each entry the runner elaborates the full type, audits the transitive axioms of the resulting binding and compiles two substitutions that must fail with a type mismatch. The public fixtures use actual outbox and writing model declarations. A separate sampling probe exercises the due-feed identity projection. The lease example explores reachable prefixes, shrinks a stale acknowledgement and checks that a current acknowledgement is still actionable. Its candidate commutation laws record the explored inputs and observations.

The machine format is defined in [verification-evidence-v1.schema.json](verification-evidence-v1.schema.json). Each check records its observed outcome, fixture expectation, gate result and evidence class. A negative control can pass by finding a counterexample in a known bad fixture. A formal model claim needs a `KERNEL_PROOF` row from the trusted verification run for the independently selected claim. The separate policy in `mayf3/agent-development-governance` checks the expected producer, exact commit and SHA-256 of the received artifact. In CI a second job downloads the published artifact and runs the pinned governance validator against the originating commit and the digest recorded before upload. Establish these coordinates through the CI run or an independent replay. A digest supplied by the party making the claim is insufficient on its own.

To add a claim, specify its Lean module, the proposition approved by its owner and the proposed theorem. To search a new transition model, supply its initial state, enabled inputs, transition and observation functions to `trace_search.Model`. Represent unavailable observations, nondeterministic choices and external effects explicitly when the property depends on them. A bounded or sampled result describes only the configured inputs. Product acceptance and real implementation conformance are recorded separately.
