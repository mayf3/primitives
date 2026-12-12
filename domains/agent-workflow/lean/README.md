# Lean 形式化切片

**Lean 4.19.0 · Agent Workflow 0.3.2-pilot · 2026-11-27**

本工程将 [后续评审说明](../FORMALIZATION.md) 中的三组命题交给 Lean 内核检查：固定策略的条件进展、历史压缩与不确定性、任意不可信报告与验收门。它不导入私有运行数据，也没有对接生产系统。

## 从接手到原任务验收

**补充模型 v1 · 2026-12-12**　适用于有指定受益人和验收方的交付、以及允许在确认无迟到效果后重试的操作。两项可以分别使用。原有流程和定义继续适用。

- [DirectedAcceptance](AgentWorkflow/DirectedAcceptance.lean) 细化 `agent-workflow.freeze-goal`、`agent-workflow.bind-identity` 与 `agent-workflow.verify-handoff`。固定原义务、承担者、受益人、操作和指定验收人。验收人可以不同于执行者。`check_iff` 要求原终点、受益人、实际结果和同一交付的验收记录全部匹配。相同回读允许重复，同一凭证下有冲突则停止。只存审核编号会遗漏结果错配。
- `refines_runs` 证明加入检查后仍是原流程允许的路径。`accepted_run` 从任意有限工作路径的验收终点反推出原验收条件、持久终点和匹配交付。`final_path` 在最后两步都可用时构造实际路径。账本须真实完整，原终点、操作与结果引用须能唯一解析。固定快照不处理未来撤销，不保证流程最终会走到终点。
- [AbsenceFence](AgentWorkflow/AbsenceFence.lean) 细化 `agent-workflow.observe-effect` 与 `agent-workflow.reconcile-unknown`。同一操作下，接收方按尝试去重，在同一持久状态上将检查未生效、关闭旧尝试与应用效果串行化。`verified_absence_iff` 给出空且全部旧尝试永远不能再生效的充要条件。`gate_excludes_late_writes` 在没有独立重放保证时衔接既有 `writeGate`。`at_most_once` 涵盖重启、任意迟到和重复到达的有限序列。
- `late_write_example` 固定两次尝试和同一个到达顺序。若接收方只记下当时查无结果，却不拒绝已关闭的尝试，新旧两次分别生效。租约变更、单次查询和本地标记均无法单独提供模型所需的接收方保证。能否重发还要另验当前权限、操作范围与业务政策。

## 复现

使用 [Lean 官方安装方法](https://lean-lang.org/install/) 准备 `leanprover/lean4:v4.19.0`。从**仓库根目录**运行统一验证入口：

```bash
python3 tools/verify_lean.py --domain agent-workflow
```

需要 Python 3.11 或更新版本。若使用独立下载的 Lean 发行包：

```bash
PATH=/absolute/path/to/lean-4.19.0/bin:$PATH \
  python3 tools/verify_lean.py --domain agent-workflow
```

工具链、Lake 配置和审计由仓库根目录统一维护，本域不保留重复脚本或工具链文件。本域的 Lake 库名为 `AgentWorkflow`；开发时可以单独编译：

```bash
lake build AgentWorkflow
```

统一验证会核对编译器版本、编译证明并审计所有本地 `theorem` 的传递公理。只使用此工具链随附的 `Init` / `Std`，没有 Mathlib 或其他外部包。缺工具、编译错误、警告、未审计声明或不允许的公理都不能登记为通过。为防止静默漏审，声明使用单一显式命名空间与受限格式；新增模块或改变声明形式时，必须同步检查统一审计的覆盖。

当前本域原有 43 个定理声明保留用途。本轮试点新增两个独立 Lean 模块，覆盖同一 attempt 的恢复/写前 fence，以及三通道 outbox 的逐行状态转换。UNKNOWN 允许只读复查但不能自动重新投递；terminal 责任元数据不能重开业务投递。本轮 Agent Workflow 定理声明总数为 **56**（原有 43 个 + 本轮新增 13 个），均由 2026-11-27 workflow run `45917271049` 的 Lean 4.19.0 验证入口审计通过。数量包含辅助引理与负向性质，不等于生产保障。以统一脚本产生的当前回执为实际核验依据；回执需绑定工具链、命令、退出码、输入文件 SHA-256 及各定理依赖。审计脚本不会把跳过检查登记为 PASS。

本次增加 `DueFeedHandoff` 的 8 条定理及 `OriginalObligation` 的 11 条定理，本域共 **75** 条。前者检查已提交的日志、已死信通知与原责任的发现。后者检查同实例持久后继与原 AC 结账的因果关系，并给出运行中消费者仍可能无限停顿的反例。物理提交、接纳、核验权威与实际公平性由消费实现提供。[需求、模型与真实代码对账](../ORIGINAL_OBLIGATION_ALIGNMENT_20261127.md)

新增 `GovernanceRecovery` 的 10 条定理，本域共 **85** 条。用固定治理身份连接 Agent 发起、合法接纳、独立核验、采用、解案与原义务恢复。模型对原键恢复和权威回执路径分别给出正控，验证技术治理的权限与证据边界。[需求、证明与代码落点](../AGENT_INITIATED_GOVERNANCE.md)

新增 `GovernanceTakeover`，检查故障后的可认领租约、精确绑定、UNKNOWN 与旧 epoch 写门。[隔离可行性回执及代码对账](../GOVERNANCE_RECOVERY_FEASIBILITY.md)

Batch 4 的 `ExecutionRecoveryDecision` 新增一条内核检查定理
`step_result_exact`。可执行 `stepResult` 接受当且仅当既有 `ExecutionRecovery.Step` 成立。
原模型文件保持原字节。编译后导出的有限表覆盖 7 个阶段、2 个围栏值和 9 个事件：

```bash
lake build AgentWorkflow.ExecutionRecovery
lake env lean --run domains/agent-workflow/lean/AgentWorkflow/ExecutionRecoveryDecision.lean
```

新增 `ReflexiveAutonomy`（18 条定理，本域共 **116** 条），补充通用二阶反射自治抽象切片：先调查后分流守卫 `SafeTriage`、跨工作区保哈希可见性 `TransportMorphism`、允许修误拒 Bug 且底层不变量守恒的 `CoreSafetyValid`，以及良基 Lyapunov 势能下的全轨迹有界完成（`reflexive_unattended_bounded_completion` / `reflexive_wall_clock_bound`），并附跨领域可满足正例与 4 类负对照。该模块与既有 `GovernanceRecovery`（单起技术恢复内部授权与独立复审）、`GovernanceTakeover`（恢复租约与 epoch 隔离）及 `domains/workbench` 的 `WorkbenchArtifact`（单件摘要/版本不变身份）互补而不重复；仅对抽象二阶状态机建模，未对 Python 运行时做形式化代码提取。

进程退出、重启、并发及新 generation 的操作由独立试点编排取证。
它们只在观测到具体对应关系时用于检查，保持原模型没有定义的调度与外部效果未知。

单域命令把回执写入根目录下的 `.lake/verification/agent-workflow.json`；全仓命令产生根目录的 `lean-verification.json`。单域结果不会覆盖全仓回执，也不能代表其他领域已核验。

每次使用都以本次进程退出码与当前输入哈希为准；失败运行不覆盖以前的成功回执，旧文件不能充当本次通过的证据。

## 定理对应关系

| 核验内容 | 主要声明 | 条件与范围 |
|---|---|---|
| 任意允许后继的有限秩进展 | `reaches_within`、`belief_prefix_reaches_original_acceptance` | 固定策略、认证区域、全后继严格降秩；界是已完成宏步数 |
| 非目标不能死锁、目标保持 | `certified_successor`、`maximal_endpoint_is_target`、`target_persists` | 可执行性、普遍有限返回和目标闭包是证书条件 |
| 证据更新与进展观察一致 | `observed_post_iff_evidence_update` | 两片段采用同一个关系 `emits`；允许错误、相关或诱导性报告 |
| 从初态推出所有边界的真实世界包含 | `MacroRealization.possibleAtBoundary` | 只假设初态包含；逐步实际转移、报告覆盖及完整更新由实现提供 |
| 真实轨迹的条件提升 | `MacroRealization.follows_policy`、`realized_policy_reaches_original_acceptance`、`realized_internal_prefix_safe` | 需给出实际策略执行、返回、信息更新与中间状态覆盖的精化见证 |
| 进展正控 | `replayCertificate`、`replay_all_one_step_runs_finish` | 完整双世界原键恢复证书；理想化服务，不是生产幂等实现 |
| 返回合同反例 | `late_valid_return_cannot_hide_early_invalid` | 先返回非法结果、后返回合法结果的执行满足旧存在性条件，但不满足所有返回均合法的新合同 |
| 持续假报告的桥接实例与进展反例 | `deceptiveRealization`、`deceptive_reports_keep_absent_possible`、`deceptive_only_no_progress_certificate` | 真实效果始终缺失但报告全称成功；真实世界不被滤掉，且不能为不变假信念构造降秩证书 |
| 不确定性与真值保留 | `update_contains_actual`、`trace_contains_actual` | 初态包含真实世界，实际转移/报告全部被关系模型涵盖 |
| 状态摘要的精确关系表达 | `sufficient_iff_exact_relational_quotient` | enabled / 后继支持集 / 原验收兼容的充要条件；不涉及概率核 |
| 历史遗漏反例 | `no_exact_node_only_enabled_relation`、`node_only_loses_future_behavior` | 当前节点相同但在途请求不同，合法动作或未来效果不同 |
| 不可信报告不能绕过可靠门 | `reports_cannot_bypass_sound_gate` | 可信绑定、sound verifier、定义中的所有关闭路径；局部世界固定 |
| 多人共同错误的反模型 | `consensus_does_not_imply_truth`、`unsound_gate_can_close_false_goal` | 一致 PASS 不推出事实；丢失 soundness 后可假关闭 |
| 验收门正控 | `equality_evidence_is_sound`、`sound_gate_can_close_true_goal` | 合成的真值绑定门可以接受真成功，不是永远拒绝 |
| 先调查后分流与反逃生 | `strictTriage_is_safe`、`ce_disjunctive_escape_violates_safeTriage`、`ce_blind_cto_delegation_violates_safeTriage` | 上游未交退上游、能力缺口按预算交元层；拒绝直接抛 Owner 或盲派 HR/CTO |
| 跨区保哈希传输与规则守恒 | `sharedTransport_restores_soundness`、`ce_isolated_workspaces_unsound`、`false_positive_rule_fix_allowed`、`ce_unsafe_empty_rule_rejected`、`ce_transition_to_unsafe_rule_forbidden` | 允许修复误拒合法输入的旧门禁，禁止空产物/错根/过期版本或自动放权 |
| 二阶反射有界完成与调度正反例 | `reflexive_unattended_bounded_completion`、`reflexive_wall_clock_bound`、`witness_satisfiable_for_any_domain`、`ce_stalled_trajectory_never_terminates` | 满足 `AdequateTrajectory` 时在 `Potential(τ 0)` 步内达成合法终态；缺调度即永不终结 |

源文件：[Progress.lean](AgentWorkflow/Progress.lean)、[Evidence.lean](AgentWorkflow/Evidence.lean)、[ExecutionRecovery.lean](AgentWorkflow/ExecutionRecovery.lean)、[Outbox.lean](AgentWorkflow/Outbox.lean)、[ReflexiveAutonomy.lean](AgentWorkflow/ReflexiveAutonomy.lean)。本轮抽象模型是有意缩小的状态转换切片；它们尚未证明真实 Node.js / PostgreSQL / Python 运行时满足模型，也不覆盖生产环境。

## 0.3.0 消除的前提

过去 `MacroRealization` 直接要求每个边界都满足 `possibleAtBoundary`，而进展模型使用确定的 `observe` 函数。现在协议用 `emits : World → Observation → Prop` 描述所有允许报告，宏执行必须有限返回实际 `(World, Observation)` 对，且返回满足 `finish` 与 `emits`。这没有增加报告诚实或统计独立的假设。

这里的 `World` 是证明对执行结果的隐藏状态标注，不表示 Agent 或 API 响应能直接读到真实世界。策略仍只接收信息集，更新只使用实际收到的报告。

实现只需提供初态包含 `initiallyPossible`、每一步实际转移与实际报告的覆盖、以及按完整集合计算的更新。`MacroRealization.possibleAtBoundary` 调用证据模块的 `update_contains_actual` 归纳推出每个边界的包含关系。它从结构字段变成了定理，没有把旧前提换名藏回合同。

`deceptiveRealization` 是这个新接口的具体实例：真实效果一直缺失，收到的报告却一直是“已生效”，完整更新仍保留真实世界。对应反例同时证明，这个不变且未达目标的信息集不能属于任何全后继严格降秩的证书区域。因此桥接既允许假报告，也不会把重复假报告误证成进展。

## 0.3.1 加强返回合同

独立复核发现，旧 `TerminatingObservation` 对每条执行仅要求存在一个满足 `finish` 与 `emits` 的返回时刻。它允许第 0 tick 返回非法 `absent`，第 1 tick 返回合法 `applied`，然后只选择后者满足合同。这样不能保证普通接口实际消费的首次终结响应合法。

新合同同时要求：**每条允许执行在有限 tick 内有返回，而且每个 `some (World, Observation)` 返回都满足 `finish` 与 `emits`。** 它不再容许后来的合法返回掩盖先前非法返回。`late_valid_return_cannot_hide_early_invalid` 对同一反模型证明旧存在性条件成立、新合同不成立；完整原键恢复证书仍有具体实例。

这里的合法表示符合所声明的转移与报告关系，**不等于报告内容真实**：`emits` 仍可以允许错误或诱导性报告。该修订没有新增首个返回时刻、输出稳定性或墙钟时间上界的保证，也没有改变宏边界计数约定。

这修复的是返回合同过弱的问题，不是 Lean 推导错误。具体轨迹提升原本还独立要求 `realizesFinish` 与 `realizesObservation`，因此旧模型也不能把该非法首次返回当作有效边界来证明实际成功。真实程序与协议之间的精化义务仍然保留。

## M5 规格切片（2026-12-11，GOAL-M5-01；独立审计修补后）

本切片在 c3311d5 基线上按复用优先增量补建（Reuse-vs-New 映射见 PR #40 描述）。首轮独立审计后按五项红线修补：

- `M5Evidence`（5 定理）：Binding、五值 Observation（`confirmedAbsent ≠ unavailable`）、未授权报告不可晋级；新增 `Binding.ofOriginal` 与保持定理，root/instance/visit 显式映射 `OriginalObligation.Original/Visit` 身份。
- `M5Delegation`（15）：`Allowed` 能力包含（非参与者全局审计员可读、外部者拒绝）；受限只读投影；`Verdict` 显式区分 `positivePass`/`negativePass`；`GateState` 同时携带协助单列表与计数（负向通过保持列表与计数双零增量，fail 追加一条）；未授权读经 `ReflexiveAutonomy.InvestigationVerdict.authOrObsBoundary` 归类。
- `DecisionEligibility`（17）：结构化 `EscalationWitness`（question/options/consequences/evidence/resumeCondition 摘要 + expiresAt + HumanReason），`WellFormed` 由全部要素判定；`NeedsHuman` 为 reason×自动恢复×既有授权的结构化判定（技术故障与既有授权必为 false，`technical_fault_does_not_imply_human_decision`、`prior_authorization_reused`）；依赖类型 `HumanTransition`；`StallKind` 映射 ReflexiveAutonomy verdict/route。
- `M5AnchoredDelivery`（14）：祖先来自独立权威图 `DeliveryAuthority.ancestor`（证据自报链不可信，`ce_forged_chain_rejected`），允许合法分叉（`fork_heads_both_advance`）、拦截未推送本地头（`unpushed_local_commit_cannot_advance`）；`gateAdmits` 仍为集合包含而非版本号；merged ≠ deployed。
- `WpbB3FairReconcile`（37）：`scanBudget`/`createBudget`/`rootRepairBudget` 三预算显式分离及各自不变量（`scan_respects_scan_cap`、`repair_budget_preserved`、`scan_does_not_consume_repair_budget`）；`scan` 接收 cursor 并调用 `rotateFrom` 后继环扫（`cursor_persists`）；`nextCycle` 由真实 `scan` 构成，`finite_backlog_bounded_admission`（U_⌈U0/B⌉=0）与 `fair_rotation_reaches_zero_backlog` 建立在 `nextCycle` 迭代上；固定队首饿死、无服务机会两类反例。
- `M5Dedup`（27）：键/代际/版本分离；major 相等而非数字大小；supersede 保留 rootBudget；`Registry` 改为可表达违规的列表并在 `UniqueActive` 下由 admit/replace/supersede 保持（`ce_dup_active_not_safe` 反例）；丢 ACK 只建一次；分域权威事实不被不可信记忆覆盖。
- `M5SystemSafe`（18）：6 项合取（第 5 项为可违反的 `UniqueActive`），`Init` 与全部受控单步保持；4 条正例可达；9 类系统级反例与正例；预算违规与重复 active 两类非空洞反例。
- `M5Oracle`（4）：固定 13 条回归向量（`AgentWorkflow/m5-oracle-vectors.json`）+ `vectorsFor` 批量入口 + 行协议 `oracleLine`/`oracleStdin`（`|` 分隔，每行一个场景）；M5-B 向量直接消费 `humanWaitCardFor`（`humanCardAdmissible_iff`）。

全仓注册定理 368（AgentWorkflow 253）；官方验证入口 `python3 tools/verify_lean.py`（全选择）审计通过并重建 `lean-verification.json`（`--check-receipt` 为 RECEIPT_CURRENT），`sorryAx`/`admit`/`unsafe` 零使用。`lake build` 全绿（warningAsError）。

## M5-01B 分布式边界与差分向量（2026-12-12）

保留 8e608dc6 的原始谓词、反例和 M5Oracle，补充更强的候选条件。每组都能从旧模型或具体轨迹观察到失败。新性质只有在消费方实现下述前提时才能用于业务判断。

| 模块与定理 | 排除的错误及可验证边界 |
|---|---|
| M5Classification、M5Boundary 的 `safe_does_not_imply_fresh_or_verified`、`disclosure_bound`、`managed_commit` | 原 SystemSafe 可达过期见证、内外 epoch 不一致、空观察。披露要绑定独立的现行授权与接收者、用途、内容，采用半开有效期。新升级按出生 cohort 在提交点复核，旧案的合法查看和取消单独判断。T7 输入使用模型内分类，未证明真实证据来源或锁序。 |
| M5Fairness 的 `duplicate_cursor_starves`、`unique_cursor_position`、`rank_bound` | 完整身份唯一时游标能定位目标。持续重排仍可能饿死任务。持久 FIFO 每次已提交服务检查一个队首，新到和可重试项排尾，原位置 p 在第 p+1 次机会被检查。暂停不计机会，未证明墙钟时限或业务成功。 |
| M5Ledger 的 `historical_shadow`、`one_winner`、`rotate_exact`、`no_legacy_after_seal` | 历史首行会把代次 7 降到 2、额度 1 恢复到 9。按活跃行接替，要求匹配当前代次、无预留、已封口，代次加一并继承额度。根级 CAS 使旧 revision 失效。cut 要求 paused 且无 hold，封口后不能恢复旧模式。仍需真实写端隔离与排空证明。 |
| M5Remote 的 `receipt_implies_one_effect`、`timeout_cannot_decide` | 独立可信快照绑定仓库、PR、基线、head、策略、检查与摘要。宿主执行点原子比较与唯一操作身份是前提。效果和回执分开保存。远端需支持按原意图复查，超时本身不能授权重试。 |
| M5Protocol 的 `reserved_trace_bound`、`wrong_intent_cannot_settle` | 同一根、单个已预留意图、任意有限交错下，起始已结算量 b 加该意图远端效果 E ≤ 当前已结算量 S 加未决预留 H ≤ 根上限 B。丢 ACK、暂停与崩溃不能释放预留。多根并发、真实 PG 隔离和跨服务切版需要另外验证。 |

`AgentWorkflow.M5DistributedOracle.emit` 输出以制表符分隔的场景名、字段名和值。构建后可用以下命令导出。

```sh
lake build AgentWorkflow
lake env lean --stdin <<'LEAN'
import AgentWorkflow.M5DistributedOracle
#eval AgentWorkflow.M5DistributedOracle.emit
LEAN
```

五组 Cases 共 92 例，包含 288 个预期输出和 154 个升级夹具输入。比较时先核对双侧场景集合与字段集合，拒绝重复键、缺项和输入漂移，再逐字段比对。GateCases 的问题数、关联期限、事件、版本及重放是给定隔离夹具的可观察约定。DeliveryCases 的双仓故障由独立效果轨迹给出。向量一致只验证预言机移植。研究版本的真实实现仍有 47 例与预期不同。

来源为 mayf3/svc-workflow 本地研究提交 `6bcea61a897ab285cc191bea66b9ed061a8819e1` 的五模块与其 T7 依赖，以及后继 `8fd05924f335bf86985581ad42462cc2c7b72c6c` 的 differential 目录。原始输入摘要如下。移植调整本域命名空间和导入，统一使用仓库公理审计，新增游标、预算、封口、两仓交付与出生分群的检查。研究分支未取得产品实施或生产操作授权。

| 原始路径 | SHA-256 |
|---|---|
| `formal/handoff/T7ClassificationComposition.lean` | `cee5fd12feb3664591009fb4f120a6287b54c2ac0823e0252958670f9ff20438` |
| `formal/m5distributed/M5Boundary.lean` | `878c3c570fa4468b38c5661a71785265742a3cfc992fabb96ade968e2f9c0703` |
| `formal/m5distributed/M5Fairness.lean` | `ffc37774f9f34c526e592db0bf7e4f97ee5ec2baf3e0c29ba7fbb845f9ff659f` |
| `formal/m5distributed/M5Ledger.lean` | `7c8ff0345ee3db5dfbcd7c6112106863f8ddc59cf093032f7b42ad7d2f42cb61` |
| `formal/m5distributed/M5Protocol.lean` | `584fa8b030f1eca560b1f87a28127e0868aa440ea21c5a19c07eec681f6354e5` |
| `formal/m5distributed/M5Remote.lean` | `b1fc6d62bbde3fe307690f2d048411cb54ce2c5c5c76eedb177833f9f388fa15` |
| `formal/m5distributed/differential/CoreCases.lean` | `65fab76a36b4a9ef1d9fbf80dbb38cead306a01eaf5dc9557eae7b91a0c50acb` |
| `formal/m5distributed/differential/DeliveryCases.lean` | `440d4504f0d4171fbf7b79a18fddb5ef4b4aa89f0735038905047404f0aa893b` |
| `formal/m5distributed/differential/GateCases.lean` | `345a9d09eadd3810d624b086ea6bbfabd1038dfa3a5144e1fbe424f40091d019` |
| `formal/m5distributed/differential/LedgerCases.lean` | `8310af64b19f7d811de33ea587d649452ef7fcc53dababbf111cc440827eae74` |
| `formal/m5distributed/differential/SensorCases.lean` | `92acefb3dc7bbc700122d165c86adfa841fe59d917d2a71b63627440310bfb39` |

## 实例绑定与重试边界（2026-12-12，模型审查 v1）

[WorkflowBoundary.lean](AgentWorkflow/WorkflowBoundary.lean) 复核两项适用范围。本次只增加反例、候选检查和对照，不改变原有转移或消费项目。

- **绑定身份**（`agent-workflow.bind-identity`）。[Binding.ofOriginal](AgentWorkflow/M5Evidence.lean) 从原义务取实例号。把访问记录的实例号从 17 改为 99，投影仍相同。`no_instance_decision` 证明只看投影无法判断两者是否同实例，范围限于未约束的输入对。[lawfulSuccessor](AgentWorkflow/OriginalObligation.lean) 已有实例约束，不能由反例推断合法后继或真实调用会传入错配。候选 `checkedBinding` 在投影前比较实例号，`checked_binding_iff` 和 `binding_controls` 给出充要条件及正反例。尚未替换原构造器，定义版本与权威代次仍由上游提供。
- **重试上限**（`agent-workflow.reconcile-unknown`）。[原要求](../KICK_DUE_FEED_VALIDATION_20261127.md) 把 Kick 的上限设为 12 次持久化失败结算。固定事件键 7、工作者 5 和开启的通道，`LegacyKickStep` 仅保留基线中普通认领和重试两种边。`legacy_all_pending` 与 `legacy_claim_after_cap` 证明从零开始可到任意失败计数，12 次后仍能再认领。`twelfth_outcome_controls` 对照历史普通重试与当前 `unknown` 在第 12 次进入死信的分支。反例限于固定模型。消费方仍需核对实际结算分类、持久化与回滚，不能据此认定服务发生第 13 次推送。

### 单独复核历史转移

在包含基线 Git 对象的仓库根运行下列命令。它将本次检查文件与固定版本的 [Outbox.lean](AgentWorkflow/Outbox.lean) 及依赖在临时目录中编译，逐边核对命令与前后状态。基线文件 SHA-256 为 `39e58ab895c95b4e6d3299a38ccc09b21787b1b4b9d528a3c6340f41a83e0698`。这一步只核对历史反例，后续修正无需继续允许旧重试边。

```sh
python3 - <<'PY'
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory

rev = "5a389dc9aa233e8014522565d68321c200d87240"
src = Path("domains/agent-workflow/lean/AgentWorkflow/WorkflowBoundary.lean")
proof = src.read_text() + """
open AgentWorkflow AgentWorkflow.AuditBoundary
theorem baseline_step {s t : Outbox.Row} {cmd : Outbox.Command}
    (h : LegacyKickStep s cmd t) : Outbox.Step (fun _ => true) s cmd t := by
  cases h with
  | claim _ => exact .claim rfl rfl rfl
  | retry _ => exact .retry rfl rfl rfl
#print axioms baseline_step
"""
with TemporaryDirectory() as tmp:
    run(["git", "archive", "-o", str(Path(tmp) / "base.tar"), rev], check=True)
    run(["tar", "-xf", "base.tar"], cwd=tmp, check=True)
    run(["lake", "build", "AgentWorkflow.M5Evidence", "AgentWorkflow.Outbox",
         "PrimitiveCore.Refinement", "PrimitiveCore.Abstraction"], cwd=tmp, check=True)
    run(["lake", "env", "lean", "-DwarningAsError=true", "--stdin"],
        cwd=tmp, check=True, input=proof, text=True)
PY
```

## 公理与可信边界

本地证明没有 `sorry`、`admit`、自定义 `axiom` 或 `native_decide`。允许的传递公理仅为 Lean 标准的 `propext`、`Classical.choice`、`Quot.sound`；无依赖的定理在回执中记为 `[]`。审计覆盖所有本地 `theorem` 声明，其引用的定义和证书会被传递检查。

`#print axioms` 的作用和限制可参考 [Lean 官方公理说明](https://lean-lang.org/doc/reference/latest/Axioms/)。此次使用的是 Lean 构建和内核类型检查，**没有另运行一套独立实现的内核校验器**。其他 Agent 对规格及证明进行了独立审阅并复编译，这与独立内核实现也分别记录。

一个定理可以没有自定义公理，却仍带有强的函数参数与合同前提。审计公理不能替代审阅这些前提是否切题、可实现或已部署。本工程明确保留：

- 初始信息集确实包含真实世界，实际转移和报告通道的覆盖完整性。
- 实际选择的动作与被证明策略一致，且角色只用合法观察。
- 所允许环境中的宏执行有限返回世界与实际收到的报告，且所有返回均符合转移与报告关系；真实调度公平性另证。
- 中间状态被 `visits` 覆盖，旧消息和迟到效果没有遗漏。
- 证据语义绑定、核验器可靠性与关闭入口完整性。
- 真实状态压缩满足关系兼容性；概率、观察分布与公平性商另证。

进展核心采用有限前缀，不要求任务完成后继续运行。具体轨迹提升的便利推论采用全 `Nat` 的 `MacroRealization`，其存在是实现必须提供的见证，并非本工程证明真实程序必有无限索引执行。双世界正控的 `safe := True` 和立即返回只是该小模型的定义。

## 独立审阅后的改动

0.2.0 审阅指出并修复了三处会使初稿解释过强的问题：有限进展定理不再要求目标产生后继；具体轨迹提升明确绑定策略执行和完整观察更新；内部安全通过实际中间状态覆盖关系接入证明。另补完整恢复证书与可接受真成功的验收门正控。0.3.0 在此基础上统一关系观察接口，并消除逐边界真值包含的直接假设。

集成审计还修正了源哈希在构建后才计算的时间差，以及声明发现可能遗漏修饰声明或带点限定名的问题。保留的边界见 [FORMALIZATION.md](../FORMALIZATION.md)：这是可复查的条件定理、正控和反模型，生产采用、概率重试界及完整较新模型同步仍分别待验。
