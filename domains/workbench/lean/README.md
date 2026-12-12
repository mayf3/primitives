# WorkbenchArtifact — 有限模型

`WorkbenchArtifact.lean` 在 namespace `WorkbenchArtifact` 中定义 `Digest`、`ArtifactId`、`Locator`、`ArtifactVersion`、`Evidence`、`Decision` 与技术门判定，共 20 条定理，全部为有限模型性质，无 `sorry`/`axiom`。

`WorkbenchArtifact/Provisioning.lean` 在 namespace `WorkbenchArtifact.Provisioning` 中定义 Workflow 迁移载荷、按域派生工作台、内核不变量、按引用制品交换与 git 底座部署的有限模型，含 24 条定理（含辅助引理、正控与反例），同样无 `sorry`/`axiom`。这些模块由库根 `WorkbenchArtifact.lean` 汇总。

`WorkbenchArtifact/HostingAndOps.lean` 在 namespace `WorkbenchArtifact.HostingAndOps` 中定义托管形态（`embeddedRoute`/`standaloneService`）、仓储落位（`baseSubdir`/`externalRepo`）、IT 运维账本（`ItOpsLedger`）与受保护 `CorePorts` 的有限模型，含 19 条定理（4 条核心 + 正控 + 反例），同样无 `sorry`/`axiom`。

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

### 技术门与参考实现（模块 0.1.3，2026-12-12）

在 `5a389dc` 的 `compute_gates` 中，只提供旧版的一条 TEST PASS 就能让新版技术门通过。提供一个不存在的 ID 会被当成未提供证据。单遍输入还可能在旧检查后丢失。`record_acceptance` 现冻结输入，技术门使用每条证据的确切版本和检查结果。其余五门继续单独计算。

| 定理 | 性质 |
|---|---|
| `tech_check_one_exact` | 单项布尔判定等价于证据适用于本制品版本，且记录、等级与依赖检查均通过。丢失或歧义 ID 映射为 `none` |
| `tech_check_exact` | 任意有限列表通过当且仅当内容核验成功、满足显式非空策略且每一项合格 |
| `stale_blocks_even_with_other_passes` | 只要包含旧版本，就算其他项全通过也无法通过技术门 |
| `current_evidence_positive` | 当前版本有一条合格记录且内容通过，要求非空时也能通过 |

[适配器](check_technical.py)通过根验证入口运行 14 个合成案例。它用独立预期检查 [Python 参考内核](../reference/artifact_kernel.py) 的技术门、六门聚合、首个阻塞门和 ID 留存，并把版本、摘要等价类和每个输入槽映射到 Lean 实例。`requireEvidence=false` 保留内容通过时空列表可过的原有口径。明确请求一个缺失 ID 必须失败。

模型把内容、记录摘要、等级与依赖核验结果作为输入。样例假设字节及记录摘要正确、无依赖，版本仅比较身份与摘要。Python 的摘要计算、快照真实性、持久化、时效与真实上游授权未获精化证明。其他来源或不同最低门槛需单独检查。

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
| `exchange_version_unobserved` | Provisioning Contract | 仅改变请求版本不改变判定。若需核验确切版本，须另证上游把版本绑定到权威摘要和有效期 |
| `artifact_exchange_completeness` | Provisioning Contract | 四前提齐备必过闸（闸门精确） |
| `ce_empty_body_rejected` 等 4 条 `ce_*_rejected` | Provisioning Contract | 四类负例（空正文/根不符/已过期/摘要不符）逐类必拒 |
| `git_backed_deployment` | Provisioning Contract | 准入蕴含 digest 解析到已合入 main 且构建验证通过的提交 |
| `deploy_main_verified_witness` | Provisioning Contract | 正控：存在合格提交即放行（不要求全部匹配提交合格） |
| `ce_orphan_unit_refused` 等 3 条 `ce_*_refused` | Provisioning Contract | 反例：孤儿/未合入/未过构建的 digest 必被拒 |

模型假设与前提：SHA-256、canonical 序列化、真实 git 历史与预算均以 Nat/List 抽象占位；`DomainSpec` 视结构相等为规范化形式；「引用传递」由载荷类型无正文字段这一构造性事实承载。

### `WorkbenchArtifact.HostingAndOps`（托管与运维层）

模型对象：`HostingMode`（`embeddedRoute`/`standaloneService`）、`RepoPlacement`（`baseSubdir`/`externalRepo`）、`SafetyKernel`（引用模式 + 控制面上界 ≤4096 + Fail-Closed）、`HostedWorkbench`（运行态工作台）、`ItOpsLedger`/`ItOpsEntry`（IT 运维账本）、`CorePorts`（四核心服务受保护端口）、`DomainBusinessKey` 登记（路由/目录单射）与 `OwnerBinding`（单域主绑定）。

| 定理 | 原语 | 含义 |
|---|---|---|
| `zero_rogue_process` | Hosting Contract | embeddedRoute 零新进程零新端口且空账本即可准入 |
| `standalone_requires_ledger_and_disjoint_port` | Hosting Contract | standalone 准入蕴含账本审批条目 + 端口与 CorePorts/占用集互斥 |
| `ce_core_port_standalone_rejected` | Hosting Contract | 反例：core 端口上的 standalone 必拒 |
| `ce_unapproved_standalone_rejected` | Hosting Contract | 反例：无审批条目必拒 |
| `ce_standalone_without_port_rejected` | Hosting Contract | 反例：未分配端口的 standalone 必拒 |
| `route_and_subdir_injective` | Hosting Contract | businessKey 全域唯一 ⟹ 目录/路由在登记表上单射 |
| `ce_shared_business_key_collision` | Hosting Contract | 反例：两域共享 businessKey 即碰撞 |
| `registration_preserves_single_owner` | Hosting Contract | 未绑定域登记新 owner 保持单域主绑定 |
| `ce_second_owner_breaks_binding` | Hosting Contract | 反例：同域第二 owner 破坏绑定 |
| `it_registry_complete` | Hosting Contract | 登记纪律 ⟹ 运行态工作台账本唯一且绑定 main 真值 |
| `ce_duplicate_ledger_entries_violate_uniqueness` | Hosting Contract | 反例：账本重复条目破坏唯一性 |
| `ce_unmerged_commit_breaks_registry` | Hosting Contract | 反例：未合入 main 的提交破坏真值绑定 |
| `hosting_promotion_preserves_kernel` | Hosting Contract | embedded→standalone / baseSubdir→externalRepo 升级守恒身份与内核 |
| `ce_promotion_on_core_port_refused` 等 3 条 `ce_promotion_*` | Hosting Contract | 反例：受保护端口/被占用端口/无审批的升级必拒 |
| `default_kernel_is_sound` | Hosting Contract | 正控：默认内核（引用模式/4096/Fail-Closed）良置 |

模型假设与前提：端口、摘要与提交为 Nat 抽象占位；账本纪律为有限列表谓词；运行态身份唯一由上游幂等派生器保证。

## 同一输出和同一委托

[Production.lean](WorkbenchArtifact/Production.lean) 是 `workbench.artifact-contract` 与 `workbench.acceptance-gates` 的补充模型 v1（2026-12-12）。当验收标准要求区分重新制作和授权复用时才采用。制品版本键 `pin` 由逻辑 ID、版次和摘要组成，位置变化不影响该键。`pin_join_exact` 证明对技术证据的适用性，按这个键关联与按原对象核对等价。`digest_join_not_exact` 展示两份制品字节相同、ID 不同，单靠摘要会误收证据。

1. `check_iff` 与 `commission_exact` 分别核对生产依据，以及它与原技术检查的合取。同一个成功执行须匹配实际输入、方案和输出，正面审核绑定该执行、原委托、标准和审核人。
2. `fresh_acceptance_has_bound_producer` 对必须新制的委托推出本次执行。`approval_without_production_iff` 在本次未生产时要求允许复用、同输入同方案、明确批准复用那次执行、并按本次约定验收。
3. `technical_pass_without_producer`、`output_and_review_insufficient`、`reviewed_wrong_run` 和 `explicit_reuse_example` 覆盖技术通过但无生产回执、相同输出、方案偷换和不同执行间挪用凭证。

成功执行、复用许可和验收记录都来自外部可信快照。模型内审核记录直接携带原执行。实际系统用引用时，还需证明按引用能唯一解析同一执行、输入清单完整、方案为实际执行版本。该附加检查没有接入 Python 技术门，不推导发布许可。

## 边界

- 模型没有真实存储、时钟、并发或文件系统，不证明 Python 实现。
- 技术门已有条件模型证明。完整六门的运行时语义仍由 `reference/artifact_kernel.py` 定义，未证明整体正确。
- 代码符合性是外部 `contract-v0.2/tools/trace_check.py` 执行的 R1 轨迹检查；本域提供 `reference/trace_kernel.py` 作为轨迹记录器，不是 R3。
- Provisioning 层是纯模型切片：`thin_control_plane`/`provision_idempotent_unique`/`kernel_invariant_preservation`/`artifact_exchange_soundness`/`git_backed_deployment` 五条核心定理均未映射到任何真实实现的精化证明；反例（正文内联、重复扣费、越权派生、四类交换拒绝、孤儿部署）保留在模型中作为边界证据。
- HostingAndOps 层同为纯模型切片：`zero_rogue_process`/`route_and_subdir_injective`/`it_registry_complete`/`hosting_promotion_preserves_kernel` 四条核心定理不映射到任何具体部署/调度器/反向代理实现；端口、摘要与提交为抽象占位；反例（core 端口、无审批、未分配端口、businessKey 碰撞、第二 owner、账本重复、未合入提交、三类升级拒绝）保留为边界证据。

## 复现

```bash
lake build WorkbenchArtifact
lake env lean <外部审计文件>   # 对五条核心定理逐一 #print axioms
python3 tools/verify_lean.py   # 全仓验证（含公理白名单 propext/Classical.choice/Quot.sound）
```
