# WorkbenchArtifact — 有限模型

`WorkbenchArtifact.lean` 在 namespace `WorkbenchArtifact` 中定义 `Digest`、`ArtifactId`、`Locator`、`ArtifactVersion`、`Evidence`、`Decision` 与 11 条定理，全部为有限模型性质，无 `sorry`/`axiom`。

`WorkbenchArtifact/Provisioning.lean` 在 namespace `WorkbenchArtifact.Provisioning` 中定义 Workflow 迁移载荷、按域派生工作台、内核不变量、按引用制品交换与 git 底座部署的有限模型，含 23 条定理（含辅助引理、正控与反例），同样无 `sorry`/`axiom`。两模块由库根 `WorkbenchArtifact.lean` 汇总。

## 定理与原语对照

### `WorkbenchArtifact`（制品契约层）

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

### `WorkbenchArtifact.Provisioning`（派生供给层）

模型对象：`MigrationPayload`（迁移载荷 = 引用 + 摘要 + 受限元数据，类型上无正文字段）、`DomainSpec`/`Workbench`/`ProvisionState`（按域派生）、`BaseImage`/`WorkbenchPolicy`（底座与策略）、`ExchangeRequest`/`ExchangeBody`/`ExchangeVerdict`（按引用交换）、`Commit`/`DeployedUnit`（git 底座部署）。

| 定理 | 原语 | 含义 |
|---|---|---|
| `thin_control_plane` | Provisioning Contract | 载荷编码尺寸受 Lmax 上界约束（控制面薄） |
| `ce_body_inline_breaks_thinness` | Provisioning Contract | 反例：正文内联进元数据即突破上界 |
| `derive_binds_domain` | Provisioning Contract | 派生工作台绑定规格的域 |
| `provision_current` | Provisioning Contract | 任一次触发后 current 收敛到规范派生实例 |
| `provision_idempotent` | Provisioning Contract | 供给幂等 |
| `provision_repeat_budget_neutral` | Provisioning Contract | 重复触发预算变化为 0 |
| `provision_idempotent_unique` | Provisioning Contract | 幂等 + 域内唯一 + 重复预算中性（合并契约） |
| `ce_recurring_provision_not_idempotent` | Provisioning Contract | 反例：每次触发重建并持续扣预算则不幂等 |
| `derive_binds_owner` | Provisioning Contract | 派生策略唯一属主为规格域 |
| `kernel_invariant_preservation` | Provisioning Contract | 内核不变量（跨区隔离 + Fail-Closed + 能力受限）在良类型派生下保持 |
| `ce_illtyped_derive_violates_kernel` | Provisioning Contract | 反例：越权能力请求破坏内核不变量，良类型前提不可省 |
| `artifact_exchange_soundness` | Provisioning Contract | Ok 蕴含非空 + 同源根 + 未过期 + 摘要一致 |
| `artifact_exchange_completeness` | Provisioning Contract | 四前提齐备必过闸（闸门精确） |
| `ce_empty_body_rejected` 等 4 条 `ce_*_rejected` | Provisioning Contract | 四类负例（空正文/根不符/已过期/摘要不符）逐类必拒 |
| `git_backed_deployment` | Provisioning Contract | 准入蕴含 digest 解析到已合入 main 且构建验证通过的提交 |
| `deploy_main_verified_witness` | Provisioning Contract | 正控：存在合格提交即放行（不要求全部匹配提交合格） |
| `ce_orphan_unit_refused` 等 3 条 `ce_*_refused` | Provisioning Contract | 反例：孤儿/未合入/未过构建的 digest 必被拒 |

模型假设与前提：SHA-256、canonical 序列化、真实 git 历史与预算均以 Nat/List 抽象占位；`DomainSpec` 视结构相等为规范化形式；「引用传递」由载荷类型无正文字段这一构造性事实承载。

## 边界

- 模型没有存储、时间、并发或文件系统；不证明 Python 实现。
- 六态门禁的运行时语义在 `reference/artifact_kernel.py` 与测试中定义，尚未进入 Lean；不得声称已机器证明。
- 代码符合性是外部 `contract-v0.2/tools/trace_check.py` 执行的 R1 轨迹检查；本域提供 `reference/trace_kernel.py` 作为轨迹记录器，不是 R3。
- Provisioning 层是纯模型切片：`thin_control_plane`/`provision_idempotent_unique`/`kernel_invariant_preservation`/`artifact_exchange_soundness`/`git_backed_deployment` 五条核心定理均未映射到任何真实实现的精化证明；反例（正文内联、重复扣费、越权派生、四类交换拒绝、孤儿部署）保留在模型中作为边界证据。

## 复现

```bash
lake build WorkbenchArtifact
lake env lean <外部审计文件>   # 对五条核心定理逐一 #print axioms
python3 tools/verify_lean.py   # 全仓验证（含公理白名单 propext/Classical.choice/Quot.sound）
```

