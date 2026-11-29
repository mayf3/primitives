# WorkbenchArtifact — 有限模型

`WorkbenchArtifact.lean` 在 namespace `WorkbenchArtifact` 中定义 `Digest`、`ArtifactId`、`Locator`、`ArtifactVersion`、`Evidence`、`Decision` 与 11 条定理，全部为有限模型性质，无 `sorry`/`axiom`。

## 定理与原语对照

| 定理 | 原语 | 含义 |
|---|---|---|
| `rename_preserves_artifact_id` | Artifact Contract | 改 locator 不改 ArtifactId |
| `rename_preserves_digest` | Artifact Contract | 改 locator 不改 digest |
| `same_digest_two_artifacts` | Artifact Contract | 不同逻辑制品可共享 digest |
| `version_ref_exact` | Artifact Contract | VersionRef 精确到 artifact+version |
| `stale_evidence_not_applicable` | Acceptance Gates | 旧版本证据不适用于新版本 |
| `digest_mismatch_blocks_acceptance` | Acceptance Gates | digest 不匹配阻断适用 |
| `nonhuman_decision_not_applicable` | Acceptance Gates | 非人类决策不满足人工门 |
| `decision_version_bound` | Acceptance Gates | 决策绑定确切版本 |
| `applied_evidence_matches_subject` | Acceptance Gates | 适用证据的 digest 与 subject 一致 |
| `applied_decision_matches_subject` | Acceptance Gates | 适用决策的 digest 与 subject 一致 |
| `action_digest_mismatch_not_applicable` | Action Digest | 动作摘要不匹配则不适用于该动作 |

## 边界

- 模型没有存储、时间、并发或文件系统；不证明 Python 实现。
- 六态门禁的运行时语义在 `reference/artifact_kernel.py` 与测试中定义，尚未进入 Lean；不得声称已机器证明。
- 代码符合性是外部 `contract-v0.2/tools/trace_check.py` 执行的 R1 轨迹检查；本域提供 `reference/trace_kernel.py` 作为轨迹记录器，不是 R3。
