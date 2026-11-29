#!/usr/bin/env python3
"""Gate non-bypass validator: missing or placeholder evidence can never pass.

Each consuming project owns a gate profile (schemas/gate-profile-v1.schema.json)
describing, in its own business vocabulary, which evidence its gates require.
This tool interprets that profile against the project tree and emits a typed
receipt. It reuses the Evidence Graph receipt discipline (schema versioning,
sha256 bindings, exact revisions) but is deliberately not a second Evidence
Graph: it checks content-level gate semantics - placeholder evidence,
unresolvable references, duplicate identity bindings, declared-vs-actual
counts - that an ID/link graph cannot express.

Non-bypass rules enforced here:
- A profile declaring no gates, or a missing profile, is a failure, not a pass.
- Every check must be explicitly assigned to a gate; unassigned checks are a
  profile error, never silently skipped.
- Absent, unreadable or ambiguous evidence is FAIL or UNKNOWN, never PASS.
- Control receipts must show the recorded outcome the profile demands.
"""
from __future__ import annotations

import argparse
from datetime import datetime
import hashlib
import json
import re
import subprocess
import sys
import unicodedata
from pathlib import Path

PROFILE_SCHEMA = "gate-profile/v1"
RECEIPT_SCHEMA = "gate-validation/v1"
CHECK_TYPES = ("file_present", "not_placeholder", "ref_resolves", "sha256_matches",
               "count_equals", "unique_key_hash", "doc_count_matches", "control_receipt")
DEFAULT_PLACEHOLDER_TOKENS = ("todo", "tbd", "待定", "尚未", "未实测")
REQUIRED_FIELDS = {
    "file_present": ("path",),
    "not_placeholder": ("path",),
    "ref_resolves": ("path", "pointer"),
    "sha256_matches": ("path", "expected_sha256"),
    "count_equals": ("declared_path", "declared_pointer", "actual_path", "actual_pointer"),
    "unique_key_hash": ("ledger_path", "key_pointer", "hash_pointer"),
    "doc_count_matches": ("doc_path", "pattern", "tests_glob", "count_pattern"),
    "control_receipt": ("path", "expect", "role"),
}
OPTIONAL_FIELDS = {
    "not_placeholder": {"placeholder_tokens", "min_substantive_chars"},
    "ref_resolves": {"scope"},
    "control_receipt": set(),
}


class ProfileError(Exception):
    """The profile cannot be interpreted; this is an input error, not a gate failure."""


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def resolve_pointer(document, pointer: str):
    if pointer in ("", "/"):
        return document
    if not pointer.startswith("/"):
        raise KeyError(f"Unsupported JSON pointer: {pointer!r}")
    current = document
    for token in pointer[1:].split("/"):
        token = token.replace("~1", "/").replace("~0", "~")
        if isinstance(current, dict):
            if token not in current:
                raise KeyError(f"Pointer member missing: {token!r}")
            current = current[token]
        elif isinstance(current, list):
            if not token.isdigit() or int(token) >= len(current):
                raise KeyError(f"Pointer index missing: {token!r}")
            current = current[int(token)]
        else:
            raise KeyError(f"Pointer descends into a scalar at {token!r}")
    return current


def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def fail_document(relative: str):
    return {"code": "DOCUMENT_MISSING", "detail": f"{relative} is absent"}


def load_document(root: Path, relative: str):
    """Load a profile-named document; absence is gate evidence, not harness misuse."""
    path = project_file(root, relative, must_exist=False)
    if not path.is_file():
        return None
    return load_json(path)


def project_file(root: Path, relative: str, *, must_exist: bool = True) -> Path:
    if not isinstance(relative, str) or not relative or Path(relative).is_absolute() \
            or ".." in Path(relative).parts:
        raise ProfileError(f"Expected a repository-relative path: {relative!r}")
    path = root / relative
    if path.is_symlink() or (path.exists() and not path.resolve().is_relative_to(root.resolve())):
        raise ProfileError(f"Path must stay inside the project without symlinks: {relative}")
    if must_exist and not path.is_file():
        raise ProfileError(f"Profile path does not exist: {relative}")
    return path


def validate_profile(profile) -> None:
    if not isinstance(profile, dict) or profile.get("schema") != PROFILE_SCHEMA:
        raise ProfileError(f"Profile schema must be {PROFILE_SCHEMA!r}")
    if not isinstance(profile.get("project"), str) or not profile["project"]:
        raise ProfileError("Profile must name its project")
    checks = profile.get("checks")
    gates = profile.get("gates")
    if not isinstance(checks, list) or not checks:
        raise ProfileError("Profile must declare at least one check")
    if not isinstance(gates, list) or not gates:
        raise ProfileError("Profile must declare at least one gate; an empty profile is never a pass")
    seen: set[str] = set()
    for check in checks:
        if not isinstance(check, dict) or check.get("id") in (None, ""):
            raise ProfileError(f"Malformed check: {check!r}")
        if check["id"] in seen:
            raise ProfileError(f"Duplicate check id: {check['id']}")
        seen.add(check["id"])
        kind = check.get("type")
        if kind not in CHECK_TYPES:
            raise ProfileError(f"Unknown check type: {kind!r}")
        missing = [field for field in REQUIRED_FIELDS[kind] if field not in check]
        if missing:
            raise ProfileError(f"Check {check['id']} ({kind}) misses fields: {missing}")
        glob_value = check.get("tests_glob")
        if glob_value is not None and (Path(glob_value).is_absolute() or ".." in Path(glob_value).parts):
            raise ProfileError(f"Check {check['id']} glob must stay inside the project: {glob_value!r}")
        path_value = check.get("path") or check.get("ledger_path") or check.get("declared_path") \
            or check.get("doc_path")
        if path_value is not None and (Path(path_value).is_absolute() or ".." in Path(path_value).parts):
            raise ProfileError(f"Check {check['id']} path must stay inside the project: {path_value!r}")
        digest = check.get("expected_sha256")
        if digest is not None and not re.fullmatch(r"[0-9a-f]{64}", digest):
            raise ProfileError(f"Check {check['id']} expected_sha256 must be 64 lowercase hex")
        minimum = check.get("min_substantive_chars")
        if minimum is not None and (not isinstance(minimum, int) or isinstance(minimum, bool)
                                    or minimum < 1):
            raise ProfileError(f"Check {check['id']} min_substantive_chars must be a positive integer")
        if kind == "control_receipt":
            # JSON null, empty strings and non-strings must all be rejected
            # here: a None expectation would otherwise equal a missing receipt
            # outcome inside verify_control_receipt and fail open.
            expectation = check.get("expect")
            if not isinstance(expectation, str) or expectation not in ("detected", "passed"):
                raise ProfileError(f"Check {check['id']} expect must be the string "
                                   "'detected' or 'passed'")
            role = check.get("role")
            if role not in ("negative", "positive"):
                raise ProfileError(f"Check {check['id']} role must be 'negative' or 'positive'; "
                                   "an unbound control_type cannot be verified")
            required_outcome = "detected" if role == "negative" else "passed"
            if expectation != required_outcome:
                raise ProfileError(f"Check {check['id']} role {role!r} requires expect "
                                   f"{required_outcome!r}; a negative control must detect")
        unexpected = set(check) - {"id", "type", "description", *REQUIRED_FIELDS[kind],
                                   *OPTIONAL_FIELDS.get(kind, set())}
        if unexpected:
            raise ProfileError(f"Check {check['id']} has unsupported fields: {sorted(unexpected)}")
    referenced: set[str] = set()
    for gate in gates:
        if not isinstance(gate, dict) or not isinstance(gate.get("id"), str) or not gate["id"] \
                or not isinstance(gate.get("checks"), list) or not gate["checks"]:
            raise ProfileError(f"Malformed gate: {gate!r}")
        for check_id in gate["checks"]:
            if check_id not in seen:
                raise ProfileError(f"Gate {gate['id']} references unknown check: {check_id}")
            if check_id in referenced:
                raise ProfileError(f"Check assigned to multiple gates: {check_id}")
            referenced.add(check_id)
    if referenced != seen:
        raise ProfileError(f"Checks assigned to no gate: {sorted(seen - referenced)}")
    for kind, field in (("negative_controls", "receipt"), ("positive_controls", "receipt")):
        for control in profile.get(kind, []) or []:
            if not isinstance(control, dict) or not control.get("id") or field not in control:
                raise ProfileError(f"Malformed {kind} entry: {control!r}")


def is_placeholder(text: str, tokens: list[str], min_substantive: int) -> bool:
    body = []
    for line in text.splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue  # headings carry structure, not evidence prose
        # Strip Markdown structure but keep the words it wraps: list-formatted
        # or quoted evidence is still evidence.
        content = re.sub(r"^(?:>\s*)+", "", stripped)          # blockquotes
        content = re.sub(r"^[-*+]\s+", "", content)            # unordered bullets
        content = re.sub(r"^\d{1,3}[.)]\s+", "", content)      # ordered lists
        content = content.replace("**", "").replace("__", "")  # bold markers
        if content:
            body.append(content)
    combined = unicodedata.normalize("NFKC", "\n".join(body))
    combined = re.sub(r"[\u200b-\u200d\u2060\ufeff]", "", combined)
    normalized = re.sub(r"\s+", "", combined.casefold())
    # Profile tokens extend the defaults rather than replacing them; otherwise
    # a profile could whitelist its own placeholders away.
    for token in (*DEFAULT_PLACEHOLDER_TOKENS, *tokens):
        normalized = normalized.replace(re.sub(r"\s+", "", token.casefold()), "")
    # [^\W_] counts letters and digits across every script, excluding the
    # underscore (so emphasis markers and ____ padding cannot fake substance).
    substantive = len(re.findall(r"[^\W_]", normalized, re.UNICODE))
    return substantive < min_substantive


def run_check(check: dict, root: Path) -> dict:
    kind = check["type"]
    result = {"id": check["id"], "type": kind, "status": "FAIL", "code": "", "detail": ""}

    def fail(code: str, detail: str) -> dict:
        result.update(code=code, detail=detail)
        return result

    def unknown(code: str, detail: str) -> dict:
        result.update(status="UNKNOWN", code=code, detail=detail)
        return result

    def passed(detail: str = "") -> dict:
        result.update(status="PASS", detail=detail)
        return result

    try:
        if kind == "file_present":
            path = project_file(root, check["path"], must_exist=False)
            if not path.is_file():
                return fail("REQUIRED_FILE_MISSING", f"{check['path']} is absent")
            return passed(f"{check['path']} present ({path.stat().st_size} bytes)")

        if kind == "not_placeholder":
            path = project_file(root, check["path"], must_exist=False)
            if not path.is_file():
                return fail("EVIDENCE_FILE_MISSING", f"{check['path']} is absent")
            tokens = check.get("placeholder_tokens") or ["todo", "tbd", "待定", "尚未", "未实测"]
            minimum = int(check.get("min_substantive_chars", 20))
            if is_placeholder(path.read_text(encoding="utf-8", errors="replace"),
                              tokens, minimum):
                return fail("PLACEHOLDER_ONLY",
                            f"{check['path']} carries no substantive evidence beyond placeholders")
            return passed(f"{check['path']} carries substantive content")

        if kind == "ref_resolves":
            document = load_document(root, check["path"])
            if document is None:
                return fail(**fail_document(check["path"]))
            try:
                value = resolve_pointer(document, check["pointer"])
            except KeyError as error:
                return unknown("REF_TARGET_MISSING", str(error))
            if not isinstance(value, str) or not value.strip():
                return fail("REF_EMPTY", f"{check['pointer']} is empty or not a string")
            if value.startswith("http://"):
                return fail("INSECURE_URL", f"{check['pointer']} uses http://")
            if value.startswith("https://"):
                if check.get("scope"):
                    return fail("REF_OUT_OF_SCOPE",
                                "an external URL cannot be inside the declared repository scope")
                if not re.fullmatch(r"https://[^\s/]+(?:/\S*)?", value):
                    return fail("REF_UNRESOLVED", f"{value!r} is not a well-formed https reference")
                return unknown("EXTERNAL_REF_UNVERIFIED",
                               "https reference recorded but not dereferenced; it cannot "
                               "constitute resolved evidence offline")
            if ".." in Path(value).parts or Path(value).is_absolute():
                return fail("REF_ESCAPES_ROOT", f"{value!r} is not repository-relative")
            target = root / value
            if target.is_symlink() or (target.exists()
                                       and not target.resolve().is_relative_to(root.resolve())):
                return fail("REF_ESCAPES_ROOT", f"{value!r} leaves the project via a symlink")
            if not target.is_file():
                return fail("REF_UNRESOLVED", f"{check['pointer']} -> {value!r} does not exist")
            scope = check.get("scope")
            if scope and not Path(value).as_posix().startswith(scope):
                return fail("REF_OUT_OF_SCOPE",
                            f"{value!r} is outside the declared scope {scope!r}")
            return passed(f"{check['pointer']} resolves to {value}")

        if kind == "sha256_matches":
            path = project_file(root, check["path"], must_exist=False)
            if not path.is_file():
                return fail("EVIDENCE_FILE_MISSING", f"{check['path']} is absent")
            actual = sha256_file(path)
            expected = check["expected_sha256"]
            if actual != expected:
                return fail("HASH_MISMATCH",
                            f"{check['path']} is {actual[:16]}…, profile pins {expected[:16]}…")
            return passed(f"{check['path']} matches the pinned digest")

        if kind == "count_equals":
            declared_doc = load_document(root, check["declared_path"])
            if declared_doc is None:
                return fail(**fail_document(check["declared_path"]))
            declared = resolve_pointer(declared_doc, check["declared_pointer"])
            actual_doc = load_document(root, check["actual_path"])
            if actual_doc is None:
                return fail(**fail_document(check["actual_path"]))
            actual = resolve_pointer(actual_doc, check["actual_pointer"])
            if not isinstance(declared, int) or isinstance(declared, bool):
                return unknown("DECLARED_COUNT_NOT_NUMERIC", f"{check['declared_pointer']} is not an integer")
            actual_count = len(actual) if isinstance(actual, list) else actual
            if isinstance(actual_count, bool) or not isinstance(actual_count, int):
                return unknown("ACTUAL_COUNT_NOT_COUNTABLE", f"{check['actual_pointer']} is not countable")
            if declared != actual_count:
                return fail("COUNT_MISMATCH",
                            f"{check['declared_path']}:{check['declared_pointer']} declares {declared}, "
                            f"{check['actual_path']}:{check['actual_pointer']} has {actual_count}")
            return passed(f"declared {declared} == actual {actual_count}")

        if kind == "unique_key_hash":
            ledger_path = project_file(root, check["ledger_path"], must_exist=False)
            if not ledger_path.is_file():
                return fail(**fail_document(check["ledger_path"]))
            text = ledger_path.read_text(encoding="utf-8")
            records = [json.loads(line) for line in text.splitlines() if line.strip()] \
                if ledger_path.suffix in (".jsonl", ".ndjson") else load_json(ledger_path)
            if not isinstance(records, list):
                return unknown("LEDGER_NOT_A_LIST", f"{check['ledger_path']} is not a record list")
            if not records:
                # Zero records is zero-coverage evidence, not an empty pass: the
                # binding-integrity claim is unverified for every identity.
                return unknown("LEDGER_EMPTY",
                               f"{check['ledger_path']} has no records; nothing is bound or checked")
            bindings: dict[str, str] = {}
            for index, record in enumerate(records):
                try:
                    key = resolve_pointer(record, check["key_pointer"])
                    digest = resolve_pointer(record, check["hash_pointer"])
                except KeyError as error:
                    return unknown("LEDGER_RECORD_INCOMPLETE",
                                   f"record {index}: {error}; it contributes no coverage")
                if not isinstance(key, str) or not isinstance(digest, str):
                    return unknown("LEDGER_RECORD_INCOMPLETE", f"record {index} fields are not strings")
                previous = bindings.get(key)
                if previous is not None and previous != digest:
                    return fail("DUPLICATE_KEY_WITH_DIFFERENT_CONTENT",
                                f"{key!r} is bound to two different content digests")
                bindings[key] = digest
            return passed(f"{len(bindings)} identity bindings, each bound to exactly one digest")

        if kind == "doc_count_matches":
            doc_path = project_file(root, check["doc_path"], must_exist=False)
            if not doc_path.is_file():
                return fail(**fail_document(check["doc_path"]))
            declared_match = re.search(check["pattern"], doc_path.read_text(encoding="utf-8"))
            if not declared_match:
                return unknown("DECLARED_COUNT_NOT_FOUND",
                               f"{check['doc_path']} never states the claimed count")
            declared = int(declared_match.group(1))
            actual = 0
            files = sorted(root.glob(check["tests_glob"]))
            if not files:
                return unknown("TEST_FILES_MISSING", f"no files match {check['tests_glob']!r}")
            for path in files:
                actual += len(re.findall(check["count_pattern"],
                                         path.read_text(encoding="utf-8", errors="replace"), re.M))
            if declared != actual:
                return fail("RECEIPT_COUNT_MISMATCH",
                            f"{check['doc_path']} claims {declared} but {check['tests_glob']} "
                            f"contains {actual}")
            return passed(f"declared {declared} == counted {actual}")

        if kind == "control_receipt":
            return verify_control_receipt(check, root)

        return unknown("CHECK_TYPE_UNHANDLED", kind)  # pragma: no cover
    except ProfileError:
        raise
    except (OSError, ValueError, KeyError, TypeError, AttributeError, IndexError) as error:
        # Malformed profile fields (bad regexes, wrong pointer types, non-object
        # control receipts) are input errors in spirit, but a check-level crash
        # must stay typed and must never pass.
        return unknown("CHECK_INPUT_UNREADABLE", f"{type(error).__name__}: {error}")


CONTROL_SCHEMA = "control-receipt/v1"
CONTROL_REQUIRED_FIELDS = ("schema", "control_id", "control_type", "expected_outcome",
                           "actual_outcome", "command", "exit_code", "input_sha256",
                           "code_revision", "verifier_revision", "execution_identity",
                           "executed_at")


def self_revision() -> str:
    """The digest of this validator: control receipts must pin the exact code
    that produced them, so verifier changes invalidate old controls."""
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


def verify_control_receipt(check: dict, root: Path) -> dict:
    """Judge a control receipt against its bindings. Every binding is checked
    against the live tree and the running validator; the one thing offline
    checking cannot establish - that the recorded command truly ran - stays
    NOT_PROVEN and fail-closed (see docs/GATE_CONTRACT_V1.md)."""
    result = {"id": check["id"], "type": "control_receipt", "status": "FAIL",
              "code": "", "detail": ""}

    def fail(code: str, detail: str) -> dict:
        result.update(code=code, detail=detail)
        return result

    def passed(detail: str) -> dict:
        result.update(status="PASS", detail=detail)
        return result

    path = project_file(root, check["path"], must_exist=False)
    if not path.is_file():
        return fail("CONTROL_NOT_EXECUTED", f"{check['path']} is absent; "
                    "an unexecuted control can never support a pass")
    try:
        receipt = load_json(path)
    except ValueError as error:
        return fail("CONTROL_MALFORMED", f"{check['path']} is not readable JSON: {error}")
    if not isinstance(receipt, dict) or receipt.get("schema") != CONTROL_SCHEMA:
        return fail("CONTROL_MALFORMED",
                    f"{check['path']} must be a {CONTROL_SCHEMA} document with execution bindings; "
                    "a bare outcome field proves nothing")
    missing = [field for field in CONTROL_REQUIRED_FIELDS if field not in receipt]
    if missing:
        return fail("CONTROL_BINDING_INCOMPLETE", f"{check['path']} misses bindings: {missing}")

    role = check.get("role")
    if role not in ("negative", "positive"):
        return fail("CONTROL_BINDING_INCOMPLETE",
                    "control check declares no role; control_type cannot be verified")
    expected = check["expect"]
    required_outcome = "detected" if role == "negative" else "passed"
    if expected != required_outcome:
        return fail("CONTROL_BINDING_INCOMPLETE",
                    f"check role {role!r} contradicts expect {expected!r}; "
                    "a negative control must detect")
    if receipt["control_id"] != check["id"]:
        return fail("CONTROL_ID_MISMATCH",
                    f"receipt control_id {receipt['control_id']!r} != profile id {check['id']!r}")
    if receipt["control_type"] != role:
        return fail("CONTROL_TYPE_MISMATCH",
                    f"receipt control_type {receipt['control_type']!r} != profile role {role!r}")
    if receipt["expected_outcome"] != expected or receipt["actual_outcome"] != expected:
        return fail("CONTROL_OUTCOME_WRONG",
                    f"expected_outcome={receipt['expected_outcome']!r}, "
                    f"actual_outcome={receipt['actual_outcome']!r}, profile demands {expected!r}")

    command, exit_code = receipt["command"], receipt["exit_code"]
    if not isinstance(command, list) or not command or any(not isinstance(part, str) for part in command):
        return fail("CONTROL_BINDING_INCOMPLETE", "command must be a non-empty array of strings")
    if isinstance(exit_code, bool) or not isinstance(exit_code, int):
        return fail("CONTROL_BINDING_INCOMPLETE", "exit_code must be an integer")

    inputs = receipt["input_sha256"]
    if not isinstance(inputs, dict) or not inputs:
        return fail("CONTROL_BINDING_INCOMPLETE",
                    "input_sha256 must bind at least one exercised input file to its digest")
    for relative, digest in sorted(inputs.items()):
        try:
            input_path = project_file(root, relative, must_exist=False)
        except ProfileError as error:
            return fail("CONTROL_INPUT_MISSING", str(error))
        if not input_path.is_file():
            return fail("CONTROL_INPUT_MISSING", f"bound input {relative!r} does not exist")
        actual = sha256_file(input_path)
        if actual != digest:
            return fail("CONTROL_INPUT_DRIFT",
                        f"bound input {relative!r} is now {actual[:16]}…, receipt pins {digest[:16]}…")

    if not isinstance(receipt["verifier_revision"], str) or \
            receipt["verifier_revision"] != self_revision():
        return fail("CONTROL_STALE",
                    "verifier_revision does not match the running validator; "
                    "re-execute the control against current code")
    if root_is_repo_root(root):
        head = git_head(root)
        if not head:
            return fail("CONTROL_BINDING_INCOMPLETE",
                        "project root is a repository but HEAD is unreadable; "
                        "code_revision cannot be verified")
        if receipt["code_revision"] != head:
            return fail("CONTROL_STALE",
                        f"code_revision {receipt['code_revision'][:12]}… != current HEAD "
                        f"{head[:12]}…; controls do not survive code changes")
    elif (root / ".git").exists():
        return fail("CONTROL_BINDING_INCOMPLETE",
                    ".git is present but git is unusable; code_revision cannot be verified")
    for field in ("code_revision", "execution_identity"):
        if not isinstance(receipt[field], str) or not receipt[field]:
            return fail("CONTROL_BINDING_INCOMPLETE", f"{field} must be a non-empty string")
    try:
        datetime.fromisoformat(str(receipt["executed_at"]).replace("Z", "+00:00"))
    except ValueError:
        return fail("CONTROL_MALFORMED", f"executed_at {receipt['executed_at']!r} is not ISO-8601")

    return passed(f"control {check['id']} recorded {expected!r} with all bindings "
                  f"current; command {command[0]}… exit_code={exit_code}. Execution identity is "
                  "recorded, not cryptographically attested (NOT_PROVEN)")


def git_head(root: Path) -> str | None:
    try:
        result = subprocess.run(["git", "rev-parse", "HEAD"], cwd=root, capture_output=True,
                                text=True, timeout=10)
        return result.stdout.strip() or None if result.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def root_is_repo_root(root: Path) -> bool:
    """True when the project root is itself a repository root. A project that
    is merely a subdirectory of someone else's repository has its bytes pinned
    by input digests instead; binding it to the outer HEAD would only churn."""
    try:
        result = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=root,
                                capture_output=True, text=True, timeout=10)
        return result.returncode == 0 and Path(result.stdout.strip()).resolve() == root.resolve()
    except (OSError, subprocess.TimeoutExpired):
        return False


def evaluate(profile_path: Path, root: Path) -> dict:
    profile = load_json(profile_path)
    validate_profile(profile)
    results = {check["id"]: run_check(check, root) for check in profile["checks"]}
    gates = []
    for gate in profile["gates"]:
        statuses = [results[check_id] for check_id in gate["checks"]]
        gate_status = "PASS" if all(item["status"] == "PASS" for item in statuses) else \
            "UNKNOWN" if any(item["status"] == "UNKNOWN" for item in statuses) else "FAIL"
        gates.append({"id": gate["id"], "status": gate_status,
                      "checks": [results[check_id] for check_id in gate["checks"]]})
    controls = []
    for kind, role, expect in (("negative_controls", "negative", "detected"),
                               ("positive_controls", "positive", "passed")):
        for control in profile.get(kind) or []:
            outcome = run_check({"id": control["id"], "type": "control_receipt",
                                 "path": control["receipt"], "expect": expect,
                                 "role": role}, root)
            controls.append({"role": kind, **outcome})
    overall = "PASS" if all(gate["status"] == "PASS" for gate in gates) \
        and all(control["status"] == "PASS" for control in controls) else "FAIL"
    return {
        "schema": RECEIPT_SCHEMA,
        "project": profile["project"],
        "profile": str(profile_path),
        "profile_sha256": sha256_file(profile_path),
        "project_root": str(root),
        "git_head": git_head(root),
        "overall": overall,
        "gates": gates,
        "controls": controls,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    check = sub.add_parser("check", help="Evaluate a project's gate profile against its tree")
    check.add_argument("--profile", type=Path, required=True, help="Project-owned gate profile JSON")
    check.add_argument("--root", type=Path, required=True, help="Project tree the profile describes")
    check.add_argument("--output", type=Path, help="Write the gate-validation receipt here")
    args = parser.parse_args()
    if args.command != "check":  # pragma: no cover
        parser.error("unsupported command")
    root = args.root.resolve()
    if not root.is_dir():
        print(f"FAIL: project root is not a directory: {root}", file=sys.stderr)
        return 2
    try:
        receipt = evaluate(args.profile.resolve(), root)
    except (ProfileError, OSError, ValueError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 2
    rendered = json.dumps(receipt, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        temporary = args.output.with_name(args.output.name + ".tmp")
        temporary.write_text(rendered, encoding="utf-8")
        temporary.replace(args.output)
    print(rendered, end="")
    return 0 if receipt["overall"] == "PASS" else 1


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:  # pragma: no cover
        sys.exit(130)
