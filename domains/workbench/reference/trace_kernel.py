"""Trace-recording wrapper around ArtifactKernel (v0.2).

Records every mutating kernel operation as a JSONL trace entry so that
model properties (immutability, digest integrity, exact binding, gate
recomputation) can be checked over real executions, not only unit tests.
"""
from __future__ import annotations

import inspect
import json
from datetime import datetime, timezone
from typing import Any, Dict, Optional

from .artifact_kernel import ArtifactKernel, canonical_bytes, sha256_hex, version_ref  # noqa: F401


class TraceKernel(ArtifactKernel):
    """ArtifactKernel that appends a trace entry for every mutating call."""

    def __init__(self, content_root: Optional[str] = None, trace_label: str = "trace") -> None:
        super().__init__(content_root=content_root)
        self.trace_label = trace_label
        self.trace: list = []

    # -- tracing ------------------------------------------------------------
    def _trace(self, op: str, args: Dict[str, Any], result: Any, error: Optional[str] = None) -> None:
        result_repr = None
        if error is None and isinstance(result, dict):
            result_repr = {k: result[k] for k in ("id", "artifactId", "version", "digestVerified", "digest") if k in result}
        self.trace.append({
            "seq": len(self.trace) + 1,
            "ts": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
            "label": self.trace_label,
            "op": op,
            "args": args,
            "result": result_repr,
            "error": error,
        })

    def _wrap(self, op_name: str, call, *args, **kwargs):
        clean = {k: v for k, v in kwargs.items() if v is not None}
        try:
            if op_name == "record_acceptance":
                # Snapshot even positional generators before the call. Do not keep
                # an unserializable iterator in the trace if iteration fails.
                clean.pop("evidence_ids", None)
                bound = inspect.signature(call).bind(*args, **kwargs)
                clean = {k: v for k, v in bound.arguments.items()
                         if k != "evidence_ids" and v is not None}
                ids = list(bound.arguments["evidence_ids"])
                clean["evidence_ids"] = ids
                bound.arguments["evidence_ids"] = ids
                args, kwargs = bound.args, bound.kwargs
            result = call(*args, **kwargs)
            self._trace(op_name, clean, result)
            return result
        except Exception as exc:  # record failure then re-raise
            self._trace(op_name, clean, None, error=f"{type(exc).__name__}: {exc}")
            raise

    # -- wrapped mutations --------------------------------------------------
    def create_artifact(self, *a, **kw):
        return self._wrap("create_artifact", super().create_artifact, *a, **kw)

    def insert_artifact(self, *a, **kw):
        return self._wrap("insert_artifact", super().insert_artifact, *a, **kw)

    def add_version(self, *a, **kw):
        return self._wrap("add_version", super().add_version, *a, **kw)

    def register_existing_version(self, *a, **kw):
        entry = self._wrap("register_existing_version", super().register_existing_version, *a, **kw)
        return entry

    def rename_artifact(self, *a, **kw):
        return self._wrap("rename_artifact", super().rename_artifact, *a, **kw)

    def record_evidence(self, *a, **kw):
        return self._wrap("record_evidence", super().record_evidence, *a, **kw)

    def record_decision(self, *a, **kw):
        return self._wrap("record_decision", super().record_decision, *a, **kw)

    def record_grant(self, *a, **kw):
        return self._wrap("record_grant", super().record_grant, *a, **kw)

    def record_delivery(self, *a, **kw):
        return self._wrap("record_delivery", super().record_delivery, *a, **kw)

    def record_acceptance(self, *a, **kw):
        return self._wrap("record_acceptance", super().record_acceptance, *a, **kw)

    def release(self, *a, **kw):
        return self._wrap("release", super().release, *a, **kw)

    # -- persistence ---------------------------------------------------------
    def dump_trace(self, path: str) -> None:
        with open(path, "w", encoding="utf-8") as f:
            for entry in self.trace:
                f.write(json.dumps(entry, ensure_ascii=False, sort_keys=True) + "\n")
