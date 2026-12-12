"""Minimal Workbench Artifact Contract reference implementation.

No central service, no database, no network. A library + local content store.
"""
from __future__ import annotations

import copy
import hashlib
import json
import os
import re
from datetime import datetime, timezone
from typing import Any, Dict, Iterable, List, Optional


def utcnow() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def canonical_bytes(obj: Any) -> bytes:
    return json.dumps(obj, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def slug(text: str) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")
    return s or "item"


def version_ref(version: Dict[str, Any]) -> Dict[str, Any]:
    return {
        "artifactId": version["artifactId"],
        "version": version["version"],
        "digest": dict(version["digest"]),
    }


class KernelError(Exception):
    pass


class CommandLedger:
    """CommandId / IdempotencyKey boundary.

    A command digest includes commandId, so it is a command-level digest, not a
    pure action-content digest. The ledger rejects idempotency-key reuse with a
    different digest.
    """

    def __init__(self) -> None:
        self._by_idem: Dict[str, Dict[str, Any]] = {}

    def begin(self, command_id: str, idempotency_key: str, action_digest: str) -> str:
        key = f"{idempotency_key}"
        prior = self._by_idem.get(key)
        if prior is None:
            self._by_idem[key] = {"commandId": command_id, "actionDigest": action_digest, "state": "STARTED"}
            return "STARTED"
        if prior["actionDigest"] != action_digest:
            return "CONFLICT"
        return "REPLAY"

    def complete(self, idempotency_key: str, result: str) -> None:
        if idempotency_key in self._by_idem:
            self._by_idem[idempotency_key]["state"] = result


class ArtifactKernel:
    def __init__(self, content_root: Optional[str] = None) -> None:
        self.content_root = content_root or os.path.join(os.getcwd(), "_pilot_content")
        os.makedirs(self.content_root, exist_ok=True)
        self.state: Dict[str, Any] = {
            "schema_version": "0.2.0",
            "artifacts": [],
            "versions": [],
            "evidence": [],
            "decisions": [],
            "releases": [],
            "acceptances": [],
            "grants": [],
            "deliveryReceipts": [],
        }
        self.ledger = CommandLedger()
        self._seq = {"artifact": 0, "version": 0, "evidence": 0, "decision": 0, "release": 0, "acceptance": 0, "grant": 0, "delivery": 0}

    def _next(self, kind: str) -> int:
        self._seq[kind] += 1
        return self._seq[kind]

    def _artifact(self, artifact_id: str) -> Dict[str, Any]:
        for a in self.state["artifacts"]:
            if a["id"] == artifact_id:
                return a
        raise KernelError(f"unknown artifact {artifact_id}")

    def _version_by_ref(self, ref: Dict[str, Any]) -> Dict[str, Any]:
        for v in self.state["versions"]:
            if v["artifactId"] == ref["artifactId"] and v["version"] == ref["version"]:
                rd = ref.get("digest")
                if rd is not None:
                    for k in ("algorithm", "value", "bytes"):
                        if v["digest"].get(k) != rd.get(k):
                            raise KernelError("digest mismatch for version ref")
                return v
        raise KernelError(f"unknown version {ref}")

    def create_artifact(self, kind: str, logical_name: str, locator: str, created_by: str) -> Dict[str, Any]:
        if kind not in ("audio", "video", "image", "document", "dataset", "other"):
            raise KernelError("invalid artifact kind")
        aid = f"art_{slug(logical_name)}_{self._next('artifact')}"
        artifact = {
            "id": aid,
            "kind": kind,
            "logicalName": logical_name,
            "locator": locator,
            "createdBy": created_by,
            "createdAt": utcnow(),
        }
        self.state["artifacts"].append(artifact)
        return artifact

    def insert_artifact(self, artifact: Dict[str, Any]) -> Dict[str, Any]:
        if any(a["id"] == artifact["id"] for a in self.state["artifacts"]):
            raise KernelError("duplicate artifact id")
        self.state["artifacts"].append(copy.deepcopy(artifact))
        return artifact

    def add_version(
        self,
        artifact_id: str,
        data: bytes,
        media_type: str,
        parent_version_ids: Optional[Iterable[str]] = None,
        source_refs: Optional[Iterable[Dict[str, Any]]] = None,
        producer_execution_ref: Optional[str] = None,
        producer_attempt_ref: Optional[str] = None,
    ) -> Dict[str, Any]:
        self._artifact(artifact_id)
        digest = sha256_hex(data)
        content_ref = os.path.join(self.content_root, digest)
        if not os.path.exists(content_ref):
            with open(content_ref, "wb") as f:
                f.write(data)
        existing = [v for v in self.state["versions"] if v["artifactId"] == artifact_id]
        number = max([v["version"] for v in existing], default=0) + 1
        v = {
            "id": f"ver_{slug(artifact_id)}_{number}",
            "artifactId": artifact_id,
            "version": number,
            "digest": {"algorithm": "sha256", "value": digest, "bytes": len(data)},
            "contentRef": content_ref,
            "bytes": len(data),
            "mediaType": media_type,
            "parentVersionIds": list(parent_version_ids or []),
            "sourceRefs": list(source_refs or []),
            "producerExecutionRef": producer_execution_ref,
            "producerAttemptRef": producer_attempt_ref,
            "createdAt": utcnow(),
        }
        for pid in v["parentVersionIds"]:
            if not any(x["id"] == pid for x in self.state["versions"]):
                raise KernelError(f"unknown parent version {pid}")
        for ref in v["sourceRefs"]:
            self._version_by_ref(ref)
        self.state["versions"].append(v)
        return v

    def register_existing_version(
        self,
        artifact_id: str,
        content_ref: str,
        digest_hex: str,
        bytes_: int,
        media_type: str,
        parent_version_ids: Optional[Iterable[str]] = None,
        source_refs: Optional[Iterable[Dict[str, Any]]] = None,
        producer_execution_ref: Optional[str] = None,
        producer_attempt_ref: Optional[str] = None,
        verify: bool = False,
        digest_verified: Optional[bool] = None,
    ) -> Dict[str, Any]:
        """Register a version whose content already exists outside the content store.

        The digest is trusted only if verify=True; otherwise the state carries
        digest_verified=False and the Inspector shows the limitation.
        """
        self._artifact(artifact_id)
        if verify:
            h = hashlib.sha256()
            with open(content_ref, "rb") as f:
                for chunk in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(chunk)
            if h.hexdigest() != digest_hex:
                raise KernelError("digest mismatch for existing content")
        existing = [v for v in self.state["versions"] if v["artifactId"] == artifact_id]
        number = max([v["version"] for v in existing], default=0) + 1
        v = {
            "id": f"ver_{slug(artifact_id)}_{number}",
            "artifactId": artifact_id,
            "version": number,
            "digest": {"algorithm": "sha256", "value": digest_hex, "bytes": bytes_},
            "contentRef": content_ref,
            "bytes": bytes_,
            "mediaType": media_type,
            "parentVersionIds": list(parent_version_ids or []),
            "sourceRefs": list(source_refs or []),
            "producerExecutionRef": producer_execution_ref,
            "producerAttemptRef": producer_attempt_ref,
            "createdAt": utcnow(),
            "digestVerified": bool(verify) if digest_verified is None else bool(digest_verified),
        }
        for pid in v["parentVersionIds"]:
            if not any(x["id"] == pid for x in self.state["versions"]):
                raise KernelError(f"unknown parent version {pid}")
        for ref in v["sourceRefs"]:
            self._version_by_ref(ref)
        self.state["versions"].append(v)
        return v

    def rename_artifact(self, artifact_id: str, new_locator: str) -> Dict[str, Any]:
        a = self._artifact(artifact_id)
        a["locator"] = new_locator
        return a

    def verify_version_content(self, version: Dict[str, Any]) -> bool:
        path = version["contentRef"]
        if not os.path.exists(path):
            return False
        with open(path, "rb") as f:
            data = f.read()
        return (version["digest"] == {"algorithm": "sha256", "value": sha256_hex(data), "bytes": len(data)}
                and version["bytes"] == len(data))

    LEVEL_ORDER = {"DOC": 0, "SRC": 1, "TEST": 2, "RUNTIME": 3, "ACCEPTANCE": 4}

    def verify_evidence_record(self, ev: Dict[str, Any]) -> bool:
        body = {
            "subject": ev["subject"],
            "method": ev["method"],
            "result": ev["result"],
            "verifier": ev["verifier"],
            "dependencies": ev["dependencies"],
            "level": ev["level"],
            "payload": ev.get("payload", {}),
        }
        data = canonical_bytes(body)
        return ev["evidenceDigest"] == {"algorithm": "sha256", "value": sha256_hex(data), "bytes": len(data)}

    def record_evidence(
        self,
        subject_ref: Dict[str, Any],
        method: str,
        result: str,
        verifier: str,
        dependencies: Optional[Iterable[Dict[str, Any]]] = None,
        level: str = "DOC",
        payload: Optional[Dict[str, Any]] = None,
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if result not in ("PASS", "FAIL", "UNKNOWN"):
            raise KernelError("invalid evidence result")
        if level not in ("DOC", "SRC", "TEST", "RUNTIME", "ACCEPTANCE"):
            raise KernelError("invalid evidence level")
        deps = list(dependencies or [])
        for d in deps:
            if d.get("digest") is None:
                raise KernelError("evidence dependency requires an exact version digest")
            self._version_by_ref(d)
        body = {
            "subject": version_ref(subject),
            "method": method,
            "result": result,
            "verifier": verifier,
            "dependencies": deps,
            "level": level,
            "payload": payload or {},
        }
        ev = {
            "id": f"ev_{self._next('evidence')}",
            **body,
            "evidenceDigest": {"algorithm": "sha256", "value": sha256_hex(canonical_bytes(body)), "bytes": len(canonical_bytes(body))},
            "validFrom": utcnow(),
            "validUntil": None,
        }
        self.state["evidence"].append(ev)
        return ev

    @staticmethod
    def make_action_digest(
        command_id: str,
        capability: str,
        subject_ref: Dict[str, Any],
        command_kind: str,
        target: Dict[str, Any],
        normalized_parameters: Dict[str, Any],
        payload_digest: str,
        scope: str,
    ) -> Dict[str, Any]:
        body = {
            "schema_version": "0.2.0",
            "commandId": command_id,
            "capability": capability,
            "subject": subject_ref,
            "commandKind": command_kind,
            "target": target,
            "normalizedParameters": normalized_parameters,
            "payloadDigest": payload_digest,
            "scope": scope,
        }
        body["digest"] = sha256_hex(canonical_bytes(body))
        return body

    def record_decision(
        self,
        subject_ref: Dict[str, Any],
        actor: str,
        actor_kind: str,
        authority: str,
        kind: str,
        action_digest: str,
        scope: str,
        rationale: str,
        evidence_refs: Optional[Iterable[str]] = None,
        actor_source: str = "SOURCE_LABEL",
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if actor_kind not in ("HUMAN", "AGENT", "SERVICE"):
            raise KernelError("invalid actorKind")
        if kind not in ("APPROVE", "REJECT", "DEFER", "REQUEST_CHANGES"):
            raise KernelError("invalid decision kind")
        if actor_source not in ("AUTHENTICATED_IDENTITY", "SOURCE_LABEL", "UNVERIFIED"):
            raise KernelError("invalid actorSource")
        if not re.fullmatch(r"[0-9a-f]{64}", action_digest):
            raise KernelError("actionDigest must be sha256 hex")
        dec = {
            "id": f"dec_{self._next('decision')}",
            "actor": actor,
            "actorKind": actor_kind,
            "authority": authority,
            "subject": version_ref(subject),
            "kind": kind,
            "actionDigest": action_digest,
            "scope": scope,
            "rationale": rationale,
            "evidenceRefs": list(evidence_refs or []),
            "decidedAt": utcnow(),
            "actorSource": actor_source,
        }
        self.state["decisions"].append(dec)
        return dec

    def record_grant(
        self,
        subject_ref: Dict[str, Any],
        action_digest: str,
        capability: str,
        issued_by: str,
        status: str = "ACTIVE",
        actor_source: str = "AUTHENTICATED_IDENTITY",
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if status not in ("ACTIVE", "CONSUMED", "REVOKED", "EXPIRED"):
            raise KernelError("invalid grant status")
        if actor_source not in ("AUTHENTICATED_IDENTITY", "SOURCE_LABEL", "UNVERIFIED"):
            raise KernelError("invalid actorSource")
        if not re.fullmatch(r"[0-9a-f]{64}", action_digest):
            raise KernelError("grant actionDigest must be sha256 hex")
        grant = {
            "grantId": f"grant_{self._next('grant')}",
            "subject": version_ref(subject),
            "actionDigest": action_digest,
            "capability": capability,
            "status": status,
            "issuedBy": issued_by,
            "issuedAt": utcnow(),
            "actorSource": actor_source,
        }
        self.state["grants"].append(grant)
        return grant

    def record_delivery(
        self,
        release_ref: str,
        subject_ref: Dict[str, Any],
        channel: str,
        status: str = "DELIVERED",
        recipient: str = "",
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if status not in ("DELIVERED", "FAILED", "UNKNOWN"):
            raise KernelError("invalid delivery status")
        dlv = {
            "deliveryId": f"dlv_{self._next('delivery')}",
            "releaseRef": release_ref,
            "subject": version_ref(subject),
            "channel": channel,
            "status": status,
            "deliveredAt": utcnow(),
            "recipient": recipient,
        }
        self.state["deliveryReceipts"].append(dlv)
        return dlv

    def _evidence_index(self) -> Dict[str, Optional[Dict[str, Any]]]:
        # Ambiguous persisted IDs must not silently select the last record.
        index = {}
        for record in self.state["evidence"]:
            eid = record["id"]
            index[eid] = None if eid in index else record
        return index

    def _dependency_current(self, dep: Dict[str, Any], current: Dict[str, Any]) -> bool:
        key = f"{dep['artifactId']}@{dep['version']}"
        snapshot = current.get(key)
        digest = dep.get("digest")
        return (isinstance(snapshot, dict) and isinstance(digest, dict)
                and all(field in digest for field in ("algorithm", "value", "bytes"))
                and snapshot.get("artifactId") == dep["artifactId"]
                and snapshot.get("version") == dep["version"]
                and snapshot.get("digest") == digest)

    def compute_gates(
        self,
        subject_ref: Dict[str, Any],
        evidence_ids: Iterable[str],
        decision_id: str,
        current_dependencies: Optional[Dict[str, Any]] = None,
        expected_action_digest: Optional[str] = None,
        min_evidence_level: Optional[str] = "TEST",
    ) -> Dict[str, Any]:
        """Compute the six independent acceptance gates for one subject version.

        Gate semantics (v0.2): each gate is computed independently; a PASS in
        one gate never implies or upgrades another gate. Authorization is a
        grant-based gate, never derived from a review record.
        """
        subject = self._version_by_ref(subject_ref)
        vref = version_ref(subject)
        evidence = self._evidence_index()
        decisions = {d["id"]: d for d in self.state["decisions"]}
        ids = list(evidence_ids)

        # Gate 1 checks current bytes even when no evidence is requested.
        # Every supplied ID must resolve uniquely. Callers may raise the TEST floor.
        if min_evidence_level is not None and min_evidence_level not in self.LEVEL_ORDER:
            raise KernelError("invalid minimum evidence level")
        minimum = min_evidence_level or "TEST"
        if self.LEVEL_ORDER[minimum] < self.LEVEL_ORDER["TEST"]:
            minimum = "TEST"
        tech_reasons: List[str] = []
        if not self.verify_version_content(subject):
            tech_reasons.append("subject content digest mismatch")
        for eid in ids:
            e = evidence.get(eid)
            if e is None:
                tech_reasons.append(f"missing or ambiguous evidence {eid}")
                continue
            if e["subject"] != vref:
                tech_reasons.append(f"evidence {eid} subject mismatch")
            if e["result"] != "PASS":
                tech_reasons.append(f"evidence {eid} not PASS")
            if self.LEVEL_ORDER.get(e["level"], -1) < self.LEVEL_ORDER[minimum]:
                tech_reasons.append(f"evidence {eid} level below {minimum}")
            if not self.verify_evidence_record(e):
                tech_reasons.append(f"evidence {eid} digest mismatch")
            if e.get("dependencies"):
                if current_dependencies is None:
                    tech_reasons.append(f"evidence {eid} dependency state not supplied")
                else:
                    for dep in e["dependencies"]:
                        if not self._dependency_current(dep, current_dependencies):
                            tech_reasons.append(f"evidence {eid} dependency not current")
        technical = "FAIL" if tech_reasons else "PASS"

        # Gate 2 — Content Review: a human review decision approving this
        # exact version. Identity must be authenticated for PASS; a
        # source-label reviewer yields UNKNOWN (identity unconfirmed).
        dec = decisions.get(decision_id)
        review_reasons: List[str] = []
        review = "UNKNOWN"
        if dec is None:
            review_reasons.append("no binding review decision for this version")
        elif dec["subject"] != vref:
            review = "UNKNOWN"
            review_reasons.append("decision is bound to a different version")
        elif dec["kind"] == "REJECT":
            review = "FAIL"
            review_reasons.append("review decision is REJECT")
        elif dec["kind"] != "APPROVE":
            review = "UNKNOWN"
            review_reasons.append(f"review decision is {dec['kind']}, not APPROVE")
        elif dec["actorKind"] != "HUMAN":
            review = "FAIL"
            review_reasons.append(f"review actorKind is {dec['actorKind']}; non-human review cannot satisfy content review")
        elif dec.get("actorSource", "SOURCE_LABEL") != "AUTHENTICATED_IDENTITY":
            review = "UNKNOWN"
            review_reasons.append(f"reviewer identity unconfirmed (actorSource={dec.get('actorSource', 'SOURCE_LABEL')})")
        else:
            review = "PASS"

        # Gate 3 — Business Acceptance: explicit business-acceptance decision
        # (scope=business_acceptance), authenticated human, exact version.
        biz = "UNKNOWN"
        biz_reasons = ["no business acceptance record for this version"]
        for d in self.state["decisions"]:
            if d.get("scope") != "business_acceptance" or d["subject"] != vref:
                continue
            if d["kind"] == "REJECT":
                biz = "FAIL"; biz_reasons = ["business acceptance is REJECT"]; break
            if d["kind"] != "APPROVE":
                continue
            if d["actorKind"] != "HUMAN":
                biz = "FAIL"; biz_reasons = ["business acceptance actor is not HUMAN"]; break
            if d.get("actorSource", "SOURCE_LABEL") != "AUTHENTICATED_IDENTITY":
                biz = "UNKNOWN"; biz_reasons = ["business acceptance identity unconfirmed"]; break
            biz = "PASS"; biz_reasons = []; break

        # Gate 4 — Authorization: requires a command-level action digest AND
        # an ACTIVE grant bound to this version with that digest. A review
        # record alone never authorizes.
        auth_reasons: List[str] = []
        auth = "UNKNOWN"
        if expected_action_digest is None:
            auth_reasons.append("no command action digest supplied")
        else:
            bound = [g for g in self.state["grants"] if g["subject"] == vref and g["actionDigest"] == expected_action_digest]
            if not bound:
                auth_reasons.append("no grant bound to this action digest")
            else:
                active = [g for g in bound if g["status"] == "ACTIVE"]
                if not active:
                    auth = "FAIL"
                    auth_reasons.append(f"grant status {[g['status'] for g in bound]} is not ACTIVE")
                elif any(g.get("actorSource", "SOURCE_LABEL") != "AUTHENTICATED_IDENTITY" for g in active):
                    auth = "UNKNOWN"
                    auth_reasons.append("grant issuer identity unconfirmed")
                else:
                    auth = "PASS"

        # Gate 5 — Release: an independent RELEASED record pinning this exact
        # version, with content re-verified.
        rel = "UNKNOWN"
        rel_reasons = ["no release record for this version"]
        for r in self.state["releases"]:
            if r["versionRef"] != vref:
                continue
            if r["status"] != "RELEASED":
                rel = "FAIL"; rel_reasons = [f"release status is {r['status']}"]; break
            if not self.verify_version_content(subject):
                rel = "FAIL"; rel_reasons = ["released content digest mismatch"]; break
            rel = "PASS"; rel_reasons = []; break

        # Gate 6 — Delivery: a delivery receipt bound to a RELEASED record of
        # this version.
        dlv = "UNKNOWN"
        dlv_reasons = ["no delivery receipt for this version"]
        release_ids = {r["id"] for r in self.state["releases"] if r["versionRef"] == vref and r["status"] == "RELEASED"}
        for d in self.state["deliveryReceipts"]:
            if d.get("releaseRef") not in release_ids:
                continue
            if d["status"] == "FAILED":
                dlv = "FAIL"; dlv_reasons = ["delivery failed"]; break
            if d["status"] == "DELIVERED":
                dlv = "PASS"; dlv_reasons = []; break

        gates = [
            {"gate": "TECHNICAL_VERIFICATION", "status": technical, "reasons": sorted(set(tech_reasons))},
            {"gate": "CONTENT_REVIEW", "status": review, "reasons": sorted(set(review_reasons))},
            {"gate": "BUSINESS_ACCEPTANCE", "status": biz, "reasons": list(biz_reasons)},
            {"gate": "AUTHORIZATION", "status": auth, "reasons": sorted(set(auth_reasons))},
            {"gate": "RELEASE", "status": rel, "reasons": list(rel_reasons)},
            {"gate": "DELIVERY", "status": dlv, "reasons": list(dlv_reasons)},
        ]
        order = ["TECHNICAL_VERIFICATION", "CONTENT_REVIEW", "BUSINESS_ACCEPTANCE", "AUTHORIZATION", "RELEASE", "DELIVERY"]
        gmap = {g["gate"]: g for g in gates}
        blocked = [g["gate"] for g in gates if g["status"] != "PASS"]
        overall = "PASS" if not blocked else "BLOCKED"
        next_action = None
        codes = {
            "TECHNICAL_VERIFICATION": "VERIFY_CONTENT_INTEGRITY",
            "CONTENT_REVIEW": "COMPLETE_HUMAN_CONTENT_REVIEW",
            "BUSINESS_ACCEPTANCE": "RECORD_BUSINESS_ACCEPTANCE",
            "AUTHORIZATION": "ISSUE_COMMAND_AUTHORIZATION",
            "RELEASE": "CREATE_RELEASE_RECORD",
            "DELIVERY": "EXECUTE_DELIVERY",
        }
        messages = {
            "TECHNICAL_VERIFICATION": "重新校验内容完整性/技术证据（digest、证据级别）后重试",
            "CONTENT_REVIEW": "由已认证的人工审核者对本版本记录 APPROVE 决策（确认审核者身份）",
            "BUSINESS_ACCEPTANCE": "记录业务验收决策（scope=business_acceptance，已认证人工）",
            "AUTHORIZATION": "为该版本签发命令级 ActionDigest 对应的授权 Grant",
            "RELEASE": "创建 Release 记录（独立于审核，创建时复验 digest）",
            "DELIVERY": "执行交付并记录 DeliveryReceipt",
        }
        for g in order:
            if gmap[g]["status"] != "PASS":
                next_action = {"gate": g, "code": codes[g], "message": messages[g]}
                break
        return {"gates": gates, "overallStatus": overall, "blockedBy": blocked, "nextRequiredAction": next_action}

    def acceptance_check(
        self,
        subject_ref: Dict[str, Any],
        evidence_ids: Iterable[str],
        decision_id: str,
        current_dependencies: Optional[Dict[str, Any]] = None,
        expected_action_digest: Optional[str] = None,
        min_evidence_level: Optional[str] = "TEST",
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if min_evidence_level is not None and min_evidence_level not in self.LEVEL_ORDER:
            raise KernelError("invalid minimum evidence level")
        reasons: List[str] = []
        evidence = self._evidence_index()
        decisions = {d["id"]: d for d in self.state["decisions"]}
        ids = list(evidence_ids)
        if not ids:
            reasons.append("no evidence supplied")
        for eid in ids:
            e = evidence.get(eid)
            if not e:
                reasons.append(f"missing or ambiguous evidence {eid}")
                continue
            if e["subject"] != version_ref(subject):
                reasons.append(f"evidence {eid} subject mismatch")
            if e["result"] != "PASS":
                reasons.append(f"evidence {eid} not PASS")
            if min_evidence_level is not None and self.LEVEL_ORDER.get(e["level"], -1) < self.LEVEL_ORDER[min_evidence_level]:
                reasons.append(f"evidence {eid} level below {min_evidence_level}")
            if not self.verify_evidence_record(e):
                reasons.append(f"evidence {eid} digest mismatch")
            if not self.verify_version_content(subject):
                reasons.append("subject content digest mismatch")
            if e.get("dependencies"):
                if current_dependencies is None:
                    reasons.append(f"evidence {eid} dependency state not supplied")
                else:
                    for dep in e.get("dependencies", []):
                        if not self._dependency_current(dep, current_dependencies):
                            reasons.append(f"evidence {eid} dependency not current")
        d = decisions.get(decision_id)
        if not d:
            reasons.append("missing decision")
        else:
            if d["subject"] != version_ref(subject):
                reasons.append("decision subject mismatch")
            if d["kind"] != "APPROVE":
                reasons.append("decision is not APPROVE")
            if d["actorKind"] != "HUMAN":
                reasons.append("decision actor is not HUMAN")
            if expected_action_digest is None:
                reasons.append("action digest not supplied")
            elif d["actionDigest"] != expected_action_digest:
                reasons.append("decision actionDigest mismatch")
        return {"accepted": len(reasons) == 0, "reasons": sorted(set(reasons))}

    def record_acceptance(
        self,
        subject_ref: Dict[str, Any],
        criteria: str,
        evidence_ids: Iterable[str],
        decision_id: str,
        current_dependencies: Optional[Dict[str, Any]] = None,
        expected_action_digest: Optional[str] = None,
        min_evidence_level: Optional[str] = "TEST",
    ) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        # The legacy check, six gates and stored references share one snapshot.
        evidence_ids = list(evidence_ids)
        check = self.acceptance_check(version_ref(subject), evidence_ids, decision_id, current_dependencies, expected_action_digest, min_evidence_level)
        gates = self.compute_gates(version_ref(subject), evidence_ids, decision_id, current_dependencies, expected_action_digest, min_evidence_level)
        acc = {
            "id": f"acc_{self._next('acceptance')}",
            "subject": version_ref(subject),
            "criteria": criteria,
            "evidenceRefs": list(evidence_ids),
            "decisionRef": decision_id,
            "dependencySnapshot": list((current_dependencies or {}).values()),
            "accepted": check["accepted"],
            "acceptedBasis": "REVIEW_RECORD_ONLY",
            "reason": "; ".join(check["reasons"]) if check["reasons"] else "all checks passed",
            "gates": gates["gates"],
            "overallStatus": gates["overallStatus"],
            "blockedBy": gates["blockedBy"],
            "nextRequiredAction": gates["nextRequiredAction"],
        }
        self.state["acceptances"].append(acc)
        return acc

    def release(self, subject_ref: Dict[str, Any], decision_id: str, channel: str) -> Dict[str, Any]:
        subject = self._version_by_ref(subject_ref)
        if not self.verify_version_content(subject):
            raise KernelError("release blocked by content digest mismatch")
        decisions = {d["id"]: d for d in self.state["decisions"]}
        d = decisions.get(decision_id)
        if not d or d["subject"] != version_ref(subject) or d["kind"] != "APPROVE" or d["actorKind"] != "HUMAN":
            raise KernelError("release requires a HUMAN APPROVE decision for the exact version")
        rel = {
            "id": f"rel_{self._next('release')}",
            "versionRef": version_ref(subject),
            "decisionRef": decision_id,
            "channel": channel,
            "status": "RELEASED",
            "releasedAt": utcnow(),
        }
        self.state["releases"].append(rel)
        return rel

    def export_state(self) -> Dict[str, Any]:
        return copy.deepcopy(self.state)

    def save(self, path: str) -> None:
        with open(path, "w", encoding="utf-8") as f:
            json.dump(self.state, f, ensure_ascii=False, indent=2, sort_keys=True)

    @classmethod
    def load(cls, path: str, content_root: Optional[str] = None) -> "ArtifactKernel":
        k = cls(content_root=content_root)
        with open(path, encoding="utf-8") as f:
            k.state = json.load(f)
        # A newly appended record must never take over an old persisted ID.
        for kind, collection, field in (
            ("artifact", "artifacts", "id"), ("evidence", "evidence", "id"),
            ("decision", "decisions", "id"), ("acceptance", "acceptances", "id"),
            ("release", "releases", "id"), ("grant", "grants", "grantId"),
            ("delivery", "deliveryReceipts", "deliveryId"),
        ):
            for row in k.state.get(collection, []):
                suffix = row[field].rsplit("_", 1)[-1]
                if suffix.isdecimal():
                    k._seq[kind] = max(k._seq[kind], int(suffix))
        return k
