# 写作原语的形式化切片

**Lean 4.19.0 · writing 0.1.2 · 模型增补 2026-12-12**

对应[定向修补](../ACTIONS.md#targeted-revision)、[揭示顺序](../ACTIONS.md#sequence-reveal)与[事实修订约束](../TRACE_AND_REVISION.md)。

## 保守修订（2026-11-20）

[Writing/Revision.lean](Writing/Revision.lean) 给出基础语义和保守改写契约。

`Meaning World := World → Prop` 把已明确解释的事实表达成可能世界上的谓词。`Faithful evidence required draft` 同时要求：证据蕴含草稿、草稿蕴含任务要求保留的内容。第二项只保护 `required` 实际表达出的必要信息；调用者必须准确写出这些要求。若 `required` 是恒真命题（`fun _ => True`），即使证据可满足，删空成恒真草稿也会通过。本模型不会自动判断任务必须保留什么。

`Revision required before after` 限于**保守弱化或等义改写**。旧稿蕴含新稿，新稿保留任务必要信息。仅凭旧稿无法补回原材料中遗漏的独立事实。

`Revision` 的两项条件是调用者需针对具体修改提交的契约证明。下面的保持定理说明合格修改可以组合；它不自动判定一段自然语言编辑是否合格，也不替调用者证明新稿保留了哪些必要信息。

| 定理 | 保证 |
|---|---|
| `revision_preserves_faithfulness` | 满足上述契约的一次保守改写，保留两侧约束 |
| `repeated_revisions_preserve_faithfulness` | 任意有限合格修订轨迹仍保留这两侧约束 |
| `supported_draft_has_a_world` | 若证据至少有一个相容世界，合格草稿也有相容世界 |
| `one_person_cannot_be_upgraded_to_everyone` | 一位参与者感兴趣，不能普遍推出所有人感兴趣 |
| `deleting_required_information_is_not_faithful` | 把指定事实删成无信息的真命题，会丢失任务要求 |
| `reordered_facts_preserve_meaning` | 已明确建模的两个合取事实可以交换呈现顺序，保留该命题意义 |

若证据矛盾，蕴含可能真空成立；`Faithful` 单独不保证证据可满足，更不证明来源真实。非空世界定理将这项前提单列。重排定理也不允许改写真实事件时间或因果关系。

自然语言到谓词的解释、事实来源可靠性、作者声音、可读性与听众体验没有被形式化验证。这里不把条件逻辑正确写成现实无幻觉。

## 从材料补回遗漏和重新核对（2026-12-12）

[Writing/SourcedRevision.lean](Writing/SourcedRevision.lean) 将[找材料与标缺口](../ACTIONS.md#find-material)和[接关系](../ACTIONS.md#connect-relations)接入定向修补。适用于固定材料包、固定保留要求的事实性编辑。本次只扩展证明范围，原有动作、ID 和授权条件保持不变。

[原合成案例](../examples/action-and-trace.md)的候选稿已写出活动调整和参与者的反馈。为了单独检验补回遗漏的条件，这里从材料包 `material-demo-v1` 选取第 2、3 条，另构造一份只记录第 3 条反馈的短稿 `reportOnly`。这个小模型只要求保留该反馈，原案例的写作要求保持不变。

要补写第 2 条活动调整，单凭第 3 条推不出来。`sourced_addition_strictly_extends_revision` 证明，重用反馈并另引第 2 条即可合写两项事实。`wrong_location_fails` 则把反馈的唯一出处错标为第 2 条。即使全包确有该反馈，这条引用也无法单独支持它。另设“能否普遍成立”的编辑猜想，`compatible_trial` 给出有调整、有反馈但不能推广的相容世界，`reported_adjustment_does_not_generalize` 排除把猜想当成必然结论。示例只编码这几个命题，未检查原话逐字保留或全篇语义。

### 怎样核对一条修订链

- `SourceRef` 以来源、版本和位置定位。`Packet` 将其映射为已解释命题或缺失。`Evidence` 表示整个材料包的合取，`Cited` 只取当前列出的出处。`Resolved` 另要求每个引用确实能找到。
- `Draft` 分列事实声明与带提出者、版本和依据的解释。`Facts` 只合取事实。`ReadingsLinked` 检查每条解释有非空且可定位的依据，不判断解释合理性。`Certified` 要求全包存在相容世界、每项事实由各自可定位的出处推出、解释有来路，且事实合取蕴含 `required`。
- `Edit` 中，每个新声明都要能从选中的旧事实与新引材料推出，继承所选旧事实的全部出处并附上新引用。不能把解释放进事实前提。修订人还要证明新稿保留要求并核对解释的依据。错稿可丢弃旧前提，从空列表独立重新核对。沿用同一来源包及要求才能继续组合。

`Edit` 只要求存在一条合理的推导。修订人可以完全不用旧稿，改为逐项重新查证。`edit_by_rechecking` 和 `edit_iff_certified` 证明从认证初稿出发，存在这样的修改与新稿通过认证等价。这个结论也说明，仅凭认证结果无法还原实际沿用了哪些旧句、旧引文或编辑步骤。

| 定理 | 得到的结论 |
|---|---|
| `lift_conservative_revision` | 对已有解释均有来路的稿件，可把原保守改写表示成汇总全部旧出处的一项事实声明 |
| `derived_claim_is_grounded`、`trace_preserves_certification` | 从各自有据的旧事实推出新声明的引文支持。从认证初稿出发，任意有限次合格修改保持认证 |
| `trace_preserves_nonvacuous_faithfulness` | 从认证初稿出发，经过任意有限次合格修订，终稿事实符合原 `Faithful` 契约，且至少有一个相容世界 |
| `recheck_iff_certified`、`self_copy_is_not_certification` | 在材料相容时，空白起步重新核对与认证等价。原样抄回错引可以满足局部 `Edit`，因此仅检查每步操作会漏错 |
| `certified_draft_exists_iff` | 存在认证稿件，当且仅当全包相容，且某组有限、可定位的出处共同蕴含保留要求。正向合并各项出处，反向构造仅陈述保留要求的一项声明 |
| `inconsistency_rejected`、`cannot_promote_conjecture` | 矛盾材料可让 `Faithful` 接受恒假稿件，却无法认证任何稿件。只要一个相容世界推翻猜想，从认证初稿出发的任意有限合格修订链都无法在终稿事实中推出它 |

### 整包有据能否保证找得到有限出处？

若一份可逐项定位的有限清单覆盖材料包中所有有内容的位置，`finite_packet_iff` 证明只需核对整包相容且蕴含保留要求，就能断定存在认证稿件。此结论没有保证引用最少或读者能看懂。

`whole_packet_need_not_have_finite_support` 表明不能对任意材料包略去有限支撑条件。在该数学反例中，位置 k 只给出第 k 个事实。整包相容并蕴含“每一项都成立”，对任意有限引文表，都可以取一个比所有引用位置更大的数 m。令编号小于 m 的事实全真，其余全假，所引各项就仍然成立，而普遍结论为假。这个反例使用允许任意谓词和无限材料的模型，与上述有限试读案例分开。

### 消费端还要做什么

逻辑蕴含允许冗余或重复引用，不保证每一条都相关或必要。空引用的合取恒真，因此只能支持永真式。`required` 仍由调用者给定。相互冲突的材料需要先保留各自归属和不确定性，不能直接把冲突双方的说法都当成已成立事实。改换材料包或保留要求要重新核对。

消费端需要把快照、准确位置、版本和成稿落点对应到实际记录，说明命题如何表达归属、范围和因果，核对解释的提出者与修订历史。固定 `Packet` 只在模型内保证同一键始终查到同一值。模型没有检查外部文件未变、解释的作者或版本真实、同一解释标识的内容不可变，也没有检查成稿是否清楚标出猜想。未接入自然语言编辑器，尚无具体实现精化、真实稿件前提核验、作者采用或读者效果证据。

## 验证

在仓库根目录执行：

```bash
python3 tools/verify_lean.py --domain writing
```

根入口统一固定 Lean 4.19.0、干净构建和传递公理审计。单域回执是 `.lake/verification/writing.json`；全仓结果另写根 `lean-verification.json`。开发时可 `lake build Writing`，完整验收使用上面的命令。
