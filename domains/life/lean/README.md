# 人生原语的形式化切片

**Lean 4.19.0 · life 0.1.1 · 2026-12-12**

对应[决策](../CONCEPTS.md#decision)和[证据关系](../CONCEPTS.md#evidence)。本目录的合成模型验证历史承诺、当前登记、版本绑定和来源集合，不导入真实个人数据，也不重新定义 Life State 或 PCA V0。

## 历史承诺与来源集合

源码：[Life/Commitments.lean](Life/Commitments.lean)。

| 模型 | 已形式化的性质 | 前提与限制 |
|---|---|---|
| `Key` 与 `State` | `step_preserves_support`、`run_preserves_support`：从合格初态执行任意有限事件序列，所有已登记 Decision 都能在承诺记录中找到相同 subject/version | `recordCommitment` 是可信输入边界；外部调用者必须提供真实本人承诺，模型不鉴别语音、身份或来源真实性 |
| 受控 `adopt` | 无承诺的采用保持原状态；已有同版本承诺可以复用，无需再次确认 | 只证明历史决定的依据。当前登记另见下节，执行授权不在两个模型内 |
| 正反例 | 单独建议不能产生 Decision；版本 1 不能支持版本 2；去掉采用守卫会破坏不变量 | 反例属于明确的小模型，不是现实行为统计 |
| `Reference` / `HasRoot` | 同一根来源的新摘要或摘录不会扩大根来源集合 | 不同 root ID 不自动意味着统计独立或内容可信 |

这些定义是面向原语约束的一份可执行数学样板，不要求人生记录系统改用本目录的数据结构。当前没有证明任何生产录入系统符合 `step`。

## 哪个登记的决定仍然适用

[Life/Current.lean](Life/Current.lean) 对应 `life.decision`。2026-12-12 新增模型 v1，适用于**同一人、同一事项只有一条替代链**的场景。旧模型可回答“过去有无承诺依据”，但两份历史清单完全相同时，后续撤回仍会改变当前答案。这里保留原有定义，增加一项查询，没有更改 Life State 的字段或版本规则。

固定 `Scope = (person, subject)`。`View q` 在类型中绑定此范围，`advance q` 只接收同范围的视图。`replay` 从空历史和下界 0 开始，按记录顺序逐条执行 `advance`。任意有限前缀的末端就是查询时点。版本为自然数，同一范围内版本固定绑定内容，较高版本的正式承诺取代所有较低版本。`floor` 记录仍可能适用的最低版本，单靠下界无法推出任何承诺。

| 同范围事件 | 历史投影 `project` | 下界更新 |
|---|---|---|
| `suggest v` | 记录建议 | 不变 |
| `confirm v` | 登记本人明确承诺 | `max(floor, v)` |
| `adopt v` | 只在已有同版承诺时登记历史 Decision | 不变 |
| `withdraw v` | 保留既有清单，撤回事件留在原日志 | `max(floor, v + 1)` |

`current q v es` 查询版本 v 已登记且没有失效。`current_iff` 证明该布尔结果为真**当且仅当**日志中同一范围内先有该版承诺、后有该版登记，并且整段日志中没有更高版本的承诺，也没有同版或更高版本的撤回。`fold_decision` 和 `fold_floor` 分别按任意有限轨迹归纳，关联执行结果与独立的顺序及版本条件。

- **谁的决定**。`other_scope_ignored` 保证在任意位置插入他人或其他事项的事件都不影响该视图。`current_requires_confirmation` 排除用别人的承诺或旧版的本人承诺支撑新版。`current_unique` 保证同一范围至多一个版本当前适用。
- **历史与替代**。`fold_projects`、`replay_supported` 和 `recorded_stays_recorded` 保证投影能直接复用原 `Commitments.run`，历史登记始终有承诺依据，后续事件保留旧记录。`superseded_forever`、`withdrawn_forever` 覆盖任意后缀，包括先收到撤回后补录承诺、重新播放旧登记、撤回新版后试图回退。要重新承诺已退出的内容，需使用新版本。
- **正常路径和反例**。`confirm_then_adopt_iff`、`reuse_commitment_iff` 给出新登记和复用旧承诺的精确条件。`suggestions_cannot_supersede` 保证新增建议不会改变当前答案。`early_adoption_does_not_count` 表明先登记后承诺不能补正顺序。`gap_before_registration` 展示新版已承诺但尚未登记时可暂时没有适用版本。`history_cannot_decide_current` 用“承诺、登记”与“承诺、登记、撤回”两条日志证明，单凭旧模型全部历史清单也无法精确恢复当前答案。

**使用前提与验收边界**。本人身份、内容版本绑定、承诺与撤回原始记录的真实性由输入方负责。这里采用明确的“撤回覆盖该版及更早版本”策略，适用时间按日志位置判断。并行有效的多项选择、自然到期、缺失或乱序的原始记录、重复请求去重和执行授权另需处理。若实际项目采用本查询，接入方须验证日志顺序、完整性、原话出处、取代关系和快照恢复时范围与下界的留存，并用原系统记录核对结果。类型约束不能鉴定手工组装的历史或外部快照的归属。目前仅有 Lean 内的执行与证明，没有消费程序精化或真人验收证据。

## 哪些动作仍有依据

[Life/ActionBasis.lean](Life/ActionBasis.lean) 是 `life.decision`、`life.evidence` 与 `life.activity` 的组合例 v1（2026-12-12）。仅对明确要求本人当前决定、可用依据和独立动作许可三者同时成立的任务使用。它保留原有历史，不为日常活动增加统一审批步骤。

| 问题 | 判据和反例 |
| --- | --- |
| 当前可以按该授权行动吗 | `eligible_iff` 要求先确认后登记、决定未被替代或撤回、至少一条正向依据路径仍完整。独立授权绑定人、事项、决定版本和具体动作，起点包含、到期点排除 |
| 之前合格，追加记录后还合格吗 | `eligible_after_iff` 允许任意后缀和替换后的证据。时间单调向前时，仍须确认决定未退休、依据足够、授权未到期，且没有撤销或同号冲突 |
| 仅撤回一批依据呢 | `removal_blocks_iff` 固定时间和其他记录。丧失资格恰好发生在每一条原可用路径都被击中时 |
| 换一份证据或重放旧授权呢 | `withdrawn_decision_blocks`、`revoked_grant_blocks`、`other_serial_required` 分别覆盖决定撤回、授权撤销及独立许可。更改同号许可的到期时间不能解除撤销 |

调用方负责将 ID 与人、动作参数和证据问题绑定，查清反证、记录的真实性与完整性。该判断针对一个快照。许可是否一次性、检查后到执行前的并发变更、在途效果和实际生活收益仍需另验。

## 验证

在仓库根目录执行：

```bash
python3 tools/verify_lean.py --domain life
```

统一工具负责固定工具链、干净构建、所有显式定理的传递公理审计及输入 SHA-256。单域回执位于 `.lake/verification/life.json`；根 `lean-verification.json` 只由全仓验证产生。`lake build Life` 可用于开发时的增量编译，但不能替代完整审计。

完成活动、登记承诺或增加引用，都不会由本模型推导出某个人生判断真实、生活更好或干预有效。
