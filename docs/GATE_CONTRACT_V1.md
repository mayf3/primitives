# Gate Contract V1：缺失证据不得视为通过

**版本：v1.0 · 2026-11-29 · 状态：Wave 0 工程实现，方法效力以 [Model Implementation Conformance](../MODEL_IMPLEMENTATION_CONFORMANCE.md) 为准**

本文定义 `tools/gate_validator.py` 与 `schemas/gate-profile-v1.schema.json` 的公共契约。它解决的是 Phase A 审计确认的一类系统性缺陷：**不变量在代码里存在且实现正确，但被可选参数、存在性判断或缺失登记表绕开**——「门禁可空过」。证据缺失、占位、漂移或未绑定，都必须失败或显式 UNKNOWN，不得默认 PASS。

## 1. 职责边界

| 归属 | 内容 |
| --- | --- |
| 消费项目 | 业务状态、业务 Spec、原始验收、**gate profile 本身**（`gate-profile/v1`，用项目自己的业务词汇声明每个门要什么证据） |
| primitives 公共工具 | 通用检查解释器、typed receipt、失效与 UNKNOWN 语义、非空过规则 |
| Evidence Graph | REQ→MODEL→…→ACC 的声明追溯与失效计算（`tools/evidence_graph.py`），不受本工具替代 |

这不是第二套 Evidence Graph。Evidence Graph 检查的是 **ID/链接层面的声明追溯**（坐标存在、哈希绑定、required 链接、probe TTL）；本工具检查的是**内容层面的门禁语义**——证据文件是否存在、是否只有占位话、引用能否解析、同一身份是否被绑到两个内容、声明计数与实际计数是否一致。两类检查互补，receipt 都带 schema 版本与 sha256 绑定，后续可被 Evidence Graph 作为 `evidence-receipt/v1` 输入消费（本波次不接线）。

## 2. 非空过规则（工具强制）

1. **没有 profile 不是 PASS。** 调用时不给 profile 是输入错误（exit 2）；profile 声明零个 gate 是输入错误（exit 2）。工具永远不会在缺少声明的情况下给出通过。
2. **每条 check 必须恰好归属一个 gate。** 未归属或悬空引用是 profile 错误（exit 2），不会被静默跳过。
3. **证据缺失/不可读/歧义 → FAIL 或 UNKNOWN，永远不是 PASS。** 例如 `file_present` 对不存在的文件报 `REQUIRED_FILE_MISSING`，不是跳过。
4. **占位证据不是证据。** `not_placeholder` 剔除标题、列表符号与占位词后，实质字符数低于阈值即 `PLACEHOLDER_ONLY`。
5. **引用必须可解析且在声明范围内。** `ref_resolves` 对空值、http://、逃逸根目录、不存在的路径、越出 `scope` 前缀分别给出不同失败码。**外部 https 引用在声明了 `scope` 时直接拒绝**（外部 URL 不可能位于仓库路径范围内）；未声明 scope 时外部 https 只能得到 `EXTERNAL_REF_UNVERIFIED`（UNKNOWN）——离线无法解引用，因此它不能构成「已解析的证据」，gate 整体不通过。
6. **同一身份不得绑定两个内容。** `unique_key_hash` 对 ledger 中同 key 不同 digest 报 `DUPLICATE_KEY_WITH_DIFFERENT_CONTENT`；同 key 同 digest 视为幂等，不报。
7. **声明计数必须等于可重放的实际计数。** `count_equals`、`doc_count_matches` 都从原始字节重新计数，不信任声明。
8. **负控没有执行就没有通过。** `control_receipt` 要求 receipt 存在且 `outcome` 与角色匹配（负控必须 `detected`，正控必须 `passed`）；receipt 缺失是 `CONTROL_NOT_EXECUTED`→FAIL，不是跳过。
9. **完整通过要求：** ≥1 个 gate 全部 PASS，且所有登记 control 全部 PASS。

## 3. 状态词汇

Check/Gate 级：`PASS` / `FAIL`（有证据证明不满足）/ `UNKNOWN`（输入缺失或不可判，例如指针目标缺失、文件不可读）。Receipt 级：`overall = PASS | FAIL`。与 agent-development-governance 的 MODEL_CODE_CONFORMANCE_V1 状态词汇一致：UNKNOWN 不得升级为 PASS，本工具在求值时把任何 UNKNOWN gate 视为未通过。

## 4. 检查类型

| type | 必填字段 | 语义 |
| --- | --- | --- |
| `file_present` | `path` | 必需文件存在 |
| `not_placeholder` | `path`（可选 `placeholder_tokens`、`min_substantive_chars`，默认 20） | 剔除占位词后实质内容不足阈值 → `PLACEHOLDER_ONLY` |
| `ref_resolves` | `path`、`pointer`（可选 `scope`） | JSON 指针值可解析为仓库内文件；`scope` 限定前缀 |
| `sha256_matches` | `path`、`expected_sha256` | 文件字节与 profile 固定摘要一致 |
| `count_equals` | `declared_path`/`declared_pointer`、`actual_path`/`actual_pointer` | 声明计数 == 实际可数条目 |
| `unique_key_hash` | `ledger_path`、`key_pointer`、`hash_pointer` | 同一身份只允许绑定一个内容摘要（JSONL 或 JSON 数组）；**空账本（0 条记录）是零覆盖证据 → `LEDGER_EMPTY`（UNKNOWN），不得通过** |
| `doc_count_matches` | `doc_path`、`pattern`、`tests_glob`、`count_pattern` | 文档声明计数（正则第一捕获组）== 按模式重放的计数 |
| `control_receipt` | `path`、`expect`（`detected`/`passed`）、`role`（`negative`/`positive`，且与 expect 绑定：negative→detected、positive→passed） | `control-receipt/v1` 回执存在且**全部执行绑定**与当前状态一致（见下节） |

### 控制回执绑定（control-receipt/v1）

静态 JSON 里的一行 `{"outcome": "detected"}` 证明不了任何控制被执行过。控制回执必须携带绑定，且每一条都由验证器**对照当前实况重算**：

| 绑定字段 | 验证方式 |
| --- | --- |
| `control_id` / `control_type` / `expected_outcome` / `actual_outcome` | `control_receipt` 检查**必须声明 `role`**（`negative`/`positive`），并据此逐一比对 id、角色与要求结局；`actual ≠ expected` 即 `CONTROL_OUTCOME_WRONG` |
| `command` / `exit_code` | 非空字符串数组 / 整数 |
| `input_sha256` | 验证器对被控输入文件**重新计算 sha256**；漂移即 `CONTROL_INPUT_DRIFT`（证据字节变了，控制作废） |
| `verifier_revision` | 必须等于**运行中的验证器自身源码哈希**（`self_revision()`）；验证器任何改动都会使旧控制失效 |
| `code_revision` | 项目根是仓库根时必须等于当前 HEAD（`CONTROL_STALE`）；**是仓库根但 HEAD 读不到（无提交 / git 不可用）→ `CONTROL_BINDING_INCOMPLETE`，不得静默跳过**；`.git` 存在但 git 不可用同样 fail-closed；非仓库根的子目录项目以 `input_sha256` 钉字节，不绑外层 HEAD |
| `executed_at` / `execution_identity` | 必须存在且格式合法 / 非空 |

**本工具不生成控制回执。** 回执由项目自己的执行脚本产出，`gate_validator` 只校验绑定；`--output` 写出的是 `gate-validation/v1` **求值报告**，不是 `control-receipt/v1`。仓库内的 fixture 回执是**静态形态示例**（其 `execution_identity` 自述 `NOT a live attested run`），用于演示校验路径，**不作为执行证据**。

**NOT_PROVEN（诚实边界）**：离线检查无法证明「记录的命令真的以记录的身份运行过」。`execution_identity` 是**记录**而非**证明**——能同时改写树、回执与 profile 的写入者仍可伪造控制。本工具保留的 fail-closed 边界是：任何绑定缺失、类型不符、输入漂移、验证器漂移、HEAD 漂移都使控制失效（FAIL），且 gate 汇总时任何非 PASS 控制使整体 FAIL。真实执行身份的密码学证明超出本批次范围，明确**不宣称已解决**。同样属于已知限制：`input_sha256` 只能证明「这些文件当前是这些字节」，不能证明控制当时确实以它们为输入；回执没有 TTL/时效断言；占位词匹配在 NFKC 归一化与零宽字符剥离之后进行，但**不同文字系统的同形字（如西里尔字母冒充拉丁字母）仍可能逃避匹配**——这些都以「人审 + 独立 CI」为最终防线，而不是靠工具单独保证。

其他失败码：`DOCUMENT_MISSING`（profile 引用的文档不存在 → check FAIL，不是整体输入错误）、`REF_ESCAPES_ROOT`（含符号链接逃逸）、`LEDGER_NOT_A_LIST`、`LEDGER_EMPTY`、`RECEIPT_COUNT_MISMATCH`、`CONTROL_NOT_EXECUTED`、`CONTROL_MALFORMED`、`CONTROL_BINDING_INCOMPLETE`、`CONTROL_ID_MISMATCH`、`CONTROL_TYPE_MISMATCH`、`CONTROL_INPUT_MISSING`、`CHECK_INPUT_UNREADABLE`（畸形 profile 字段导致的 check 级异常，保持类型化且绝不 PASS）。

信任边界：工具读取的是调用方提供的 profile 与项目树；它不验证 profile 是否忠实于项目真实意图，也不阻止能同时改写 profile、树与回执的写入者。**Lean 回执与真实 lake 运行之间没有密码学绑定**：`lean-verification.json` 的 `commands` 是记录而非签名，能够同时改写源码并重算哈希的提交者可以让 `--check-receipt` 通过——真正的锚点是 CI 的 `lean` job（钉扎工具链下完整重编译 + 内核公理审计）与人工审阅，两层缺一不可。与 Evidence Graph 相同，语义审查仍归 Owner/Reviewer；独立 CI 与审阅是真正的门禁（Wave 0 在 primitives 上以 required 步骤 + 单元测试落位；消费仓库的 CI 接线由各项目自行完成）。

## 5. CLI

```sh
# 求值并打印 receipt（exit 0 = overall PASS，1 = FAIL，2 = 输入错误）
python3 tools/gate_validator.py check \
  --profile /path/to/project/gate-profile.json \
  --root    /path/to/project \
  --output  /path/to/receipts/gate-validation.json
```

Receipt 形如：

```json
{
  "schema": "gate-validation/v1",
  "project": "...",
  "profile": ".../gate-profile.json",
  "profile_sha256": "…64 hex…",
  "project_root": "/abs/path",
  "git_head": "…",
  "overall": "PASS | FAIL",
  "gates": [{"id": "…", "status": "PASS", "checks": [{"id": "…", "type": "…",
      "status": "PASS | FAIL | UNKNOWN", "code": "typed reason", "detail": "…"}]}],
  "controls": [{"role": "negative_controls", "id": "…", "status": "PASS", "code": "…"}]
}
```

项目接入步骤：① 用项目自己的业务词汇写 `gate-profile/v1`；② 先对已知坏案例跑一遍，确认每条都能被具体失败码拒绝（负控）；③ 再对当前树求值并保存 receipt；④ 把 receipt 与 profile 哈希一起纳入项目自己的变更检查。Fixture（`tests/fixtures/gate_validator/`）演示了三种已发生的真实失败形态与一个合规正例，仅作测试输入，不代表任何消费仓库已经修复。
