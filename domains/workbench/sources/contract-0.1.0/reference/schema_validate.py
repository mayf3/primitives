"""Minimal JSON Schema validator (draft-07 subset) for the pilot artifacts."""
from __future__ import annotations
import json, re
from typing import Any, Dict, List


def load(path: str) -> Dict[str, Any]:
    return json.load(open(path, encoding="utf-8"))


def _resolve(ref: str, root: Dict[str, Any]) -> Dict[str, Any]:
    if not ref.startswith("#/"):
        raise ValueError(f"unsupported $ref {ref}")
    cur: Any = root
    for part in ref[2:].split("/"):
        part = part.replace("~1", "/").replace("~0", "~")
        cur = cur[part]
    return cur


def validate(instance: Any, schema: Dict[str, Any], root: Dict[str, Any], path: str = "$") -> List[str]:
    errors: List[str] = []
    if "$ref" in schema:
        return validate(instance, _resolve(schema["$ref"], root), root, path)
    if "const" in schema and instance != schema["const"]:
        errors.append(f"{path}: const mismatch")
    if "enum" in schema and instance not in schema["enum"]:
        errors.append(f"{path}: enum mismatch {instance!r}")
    t = schema.get("type")
    if t:
        ts = t if isinstance(t, list) else [t]
        ok = False
        for x in ts:
            if x == "object" and isinstance(instance, dict): ok = True
            elif x == "array" and isinstance(instance, list): ok = True
            elif x == "string" and isinstance(instance, str): ok = True
            elif x == "integer" and isinstance(instance, int) and not isinstance(instance, bool): ok = True
            elif x == "number" and isinstance(instance, (int, float)) and not isinstance(instance, bool): ok = True
            elif x == "boolean" and isinstance(instance, bool): ok = True
            elif x == "null" and instance is None: ok = True
        if not ok:
            errors.append(f"{path}: type mismatch expected {t}")
    if isinstance(instance, str) and "pattern" in schema and not re.search(schema["pattern"], instance):
        errors.append(f"{path}: pattern mismatch")
    if isinstance(instance, (int, float)) and not isinstance(instance, bool) and "minimum" in schema:
        if instance < schema["minimum"]: errors.append(f"{path}: minimum")
    if isinstance(instance, list):
        if "minItems" in schema and len(instance) < schema["minItems"]: errors.append(f"{path}: minItems")
        if "maxItems" in schema and len(instance) > schema["maxItems"]: errors.append(f"{path}: maxItems")
        if "items" in schema:
            for i, v in enumerate(instance):
                errors += validate(v, schema["items"], root, f"{path}[{i}]")
    if isinstance(instance, dict):
        for r in schema.get("required", []):
            if r not in instance: errors.append(f"{path}: missing {r}")
        for k, s in schema.get("properties", {}).items():
            if k in instance:
                errors += validate(instance[k], s, root, f"{path}.{k}")
    return errors
