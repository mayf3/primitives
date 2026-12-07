#!/usr/bin/env python3
"""Reachable-prefix counterexample and conjecture search, standard library only."""
from collections import deque
from dataclasses import dataclass, replace
from itertools import combinations
import argparse
import json
from typing import Callable, Generic, Iterable, TypeVar

S = TypeVar("S")


@dataclass(frozen=True)
class Model(Generic[S]):
    initial: S
    # Enumerate permitted inputs. A deliberately rejected request may still be
    # a permitted input with an observable refusal.
    enabled: Callable[[S], Iterable[str]]
    step: Callable[[S, str], S]
    observe: Callable[[S], object]


class DisabledInput(ValueError):
    """An action is outside the adapter's current input domain."""


def replay(model, actions):
    state = model.initial
    for action in actions:
        if action not in model.enabled(state):
            raise DisabledInput(f"unreachable input in trace: {action!r}")
        state = model.step(state, action)
    return state


def prefixes(model, depth):
    if depth < 0:
        raise ValueError("depth must be nonnegative")
    queue = deque([((), model.initial)])
    while queue:
        trace, state = queue.popleft()
        yield trace, state
        if len(trace) < depth:
            for action in model.enabled(state):
                queue.append((trace + (action,), model.step(state, action)))


def shrink(model, actions, judge):
    """Delete steps as long as the *same* premise and violation remain reachable."""
    actions = tuple(actions)

    def violates(trace):
        try:
            state = replay(model, trace)
        except DisabledInput:
            return False
        return judge(trace, state) is False

    if not violates(actions):
        raise ValueError("input must contain a reachable counterexample")
    i = 0
    while i < len(actions):
        candidate = actions[:i] + actions[i + 1:]
        if violates(candidate):
            actions, i = candidate, 0
        else:
            i += 1
    return actions


def search(model, judge, depth, claim, expected):
    """The judge returns None for an unexercised premise, otherwise True/False."""
    cases = hits = violations = 0
    witness = None
    for trace, state in prefixes(model, depth):
        cases += 1
        observed = judge(trace, state)
        if observed is None:
            continue
        hits += 1
        if not observed:
            violations += 1
            if witness is None:
                witness = shrink(model, trace, judge)
    outcome = ("COUNTEREXAMPLE_FOUND" if violations else
               "NO_COUNTEREXAMPLE_WITHIN_BOUND" if hits else "NO_PREMISE_HIT_IN_SAMPLES")
    details = dict(depthBound=depth, cases=cases, premiseSatisfied=hits, violations=violations)
    if witness is not None:
        state = replay(model, witness)
        details.update(actions=list(witness), observation=model.observe(state),
                       replayConfirmed=judge(witness, state) is False)
    return dict(claimId=claim, evidenceClass=("BOUNDED_ENUMERATION" if expected ==
                "NO_COUNTEREXAMPLE_WITHIN_BOUND" else "NEGATIVE_CONTROL"), subjectOutcome=outcome,
                expectedOutcome=expected, gateVerdict="PASS" if outcome == expected else "FAIL",
                details=details)


def commutation_candidates(model, depth):
    """Generate a candidate for each action pair observed as jointly enabled.
    Check both execution orders only when *both* are legal from the same prefix.
    Absence of a counterexample is qualified by the count of paired executions.
    """
    candidates = {}
    for trace, state in prefixes(model, depth):
        for a, b in combinations(sorted(set(model.enabled(state))), 2):
            entry = candidates.setdefault((a, b), dict(actions=[a, b], testedPrefixes=0,
                                                       counterexamplePrefix=None))
            left, right = model.step(state, a), model.step(state, b)
            if b not in model.enabled(left) or a not in model.enabled(right):
                continue
            entry["testedPrefixes"] += 1
            if model.observe(model.step(left, b)) != model.observe(model.step(right, a)):
                if entry["counterexamplePrefix"] is None:
                    entry["counterexamplePrefix"] = list(trace)
                    entry["leftReplay"] = list(trace + (a, b))
                    entry["rightReplay"] = list(trace + (b, a))
                    entry["leftObservation"] = model.observe(model.step(left, b))
                    entry["rightObservation"] = model.observe(model.step(right, a))
    for entry in candidates.values():
        if entry["counterexamplePrefix"] is not None:
            entry["assessment"] = "REFUTED_ON_REACHABLE_PREFIX"
        elif entry["testedPrefixes"]:
            entry["assessment"] = "SURVIVED_TESTED_PREFIXES"
        else:
            entry["assessment"] = "NO_JOINT_APPLICABLE_PREFIX"
    return list(candidates.values())


@dataclass(frozen=True)
class Lease:
    active: bool = False
    epoch: int = 0
    last_ack_accepted: bool = False


def lease_model(guarded):
    def enabled(s):
        return ("acquire",) if not s.active else ("renew", "ack_previous", "ack_current")

    def step(s, action):
        if action == "acquire":
            return Lease(True, s.epoch + 1)
        if action == "renew":
            return replace(s, epoch=s.epoch + 1, last_ack_accepted=False)
        offered_epoch = s.epoch - 1 if action == "ack_previous" else s.epoch
        return replace(s, last_ack_accepted=not guarded or offered_epoch == s.epoch)

    return Model(Lease(), enabled, step, lambda s: vars(s))


def lease_property(trace, state):
    if not trace or trace[-1] != "ack_previous":
        return None
    return not state.last_ack_accepted


def demo():
    old, fixed = lease_model(False), lease_model(True)
    rows = [search(old, lease_property, 4, "example.lease.legacy.stale-ack", "COUNTEREXAMPLE_FOUND"),
            search(fixed, lease_property, 4, "example.lease.guarded.stale-ack",
                   "NO_COUNTEREXAMPLE_WITHIN_BOUND"),
            search(fixed, lambda t, s: s.last_ack_accepted if t and t[-1] == "ack_current" else None,
                   4, "example.lease.guarded.current-ack", "NO_COUNTEREXAMPLE_WITHIN_BOUND"),
            search(fixed, lambda t, s: None, 4, "example.lease.unexercised-premise",
                   "NO_PREMISE_HIT_IN_SAMPLES")]
    # Deleting the only acquisition would make the witness unreachable.
    small = shrink(old, ("acquire", "renew", "renew", "ack_previous"), lease_property)
    if small != ("acquire", "ack_previous"):
        raise ValueError(f"unexpected shrunk witness {small!r}")
    rows[0]["details"]["commutationCandidates"] = commutation_candidates(old, 2)
    rows[1]["details"]["commutationCandidates"] = commutation_candidates(fixed, 2)
    positive = ("acquire", "ack_current")
    accepted = replay(fixed, positive)
    if not accepted.last_ack_accepted:
        raise ValueError("current holder must be able to acknowledge its own lease")
    rows[2]["details"].update(actions=list(positive), observation=fixed.observe(accepted),
                              replayConfirmed=accepted.last_ack_accepted)
    print(json.dumps(dict(checks=rows)))
    return 0 if all(r["gateVerdict"] == "PASS" for r in rows) else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", choices=("legacy", "guarded"),
                        help="replay the following synthetic lease actions from the initial state")
    parser.add_argument("actions", nargs="*")
    args = parser.parse_args()
    if args.replay:
        model = lease_model(guarded=args.replay == "guarded")
        try:
            state = replay(model, args.actions)
        except DisabledInput as error:
            parser.error(str(error))
        print(json.dumps({"actions": args.actions, "observation": model.observe(state)}))
    elif args.actions:
        parser.error("supply --replay with positional actions")
    else:
        raise SystemExit(demo())
