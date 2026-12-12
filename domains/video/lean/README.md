# 视频时间关系的 Lean 样板

本目录把[呈现时间关系](../PRIMITIVES.md#temporal-relations)中的一小部分约束写成数学模型，并检查[四窗回复合成例](../examples/concurrent-replies.json)与模型一致。它也对应[锁定参照](../PRIMITIVES.md#reference-lock)的共同尺度要求。证明使用 Lean 4.19.0 与标准库，不依赖 mathlib。

## 模型与已检查的命题

`Video/Temporal.lean` 使用整数 tick 与半开区间 `[start, finish)`。区间带 `source`、`presentation` 或 `schematic` 时钟标签；源媒体、成片与合成图内时间不能直接混作同一种区间。有效性要求 `start < finish`。两个区间的正长度重叠定义为：

```text
max(start₁, start₂) < min(finish₁, finish₂)
```

命题由 Lean 内核检查，而不是仅计算下列数值例子：

| 命题 | 证明的保证 | 关键条件 |
|---|---|---|
| `affine_lt_iff`、`affine_le_iff` | 共同映射 `f(t)=a*t+b` 保留严格／非严格先后 | 整数 `a>0`；所有所比较事件使用同一映射 |
| `affine_valid_iff`、`affine_contains_iff` | 区间有效性及对应时刻的归属保真 | 同一个源／目标时钟转换 |
| `overlap_iff_endpoints`、`affine_overlap_iff` | 正长度重叠等价于四个端点不等式，并在共同正仿射变换后保真 | 不把空区间、反向区间或仅端点接触当成正长度重叠 |
| `affine_duration`、`affine_duration_ratio`、`affine_duration_order_iff` | 时长按同一系数变化、时长比的交叉乘积相等、长短排序不变 | 比值解释还需要分母时长非零；有效区间足够 |
| `affine_completed_count` | 在共同转换后的观察窗 `(lo,hi]` 内，完成事件计数不变 | 相同事件列表；每条记录代表一个独立事件，重复时间端点不去重 |
| `queue_balance` | 期末剩余与实际完成之和等于期初加实际到达 | `completed ≤ initial + arrived`；否则自然数相减会截断，不能据此声称守恒 |

`Affine` 要求正整数斜率。把两种时钟同时换成更细的共同 tick 单位，无法使分数斜率变成整数。下文单独处理有理斜率和向下取整。

## 两个已检查的反例

- `independent_alignment_forges_overlap`：源区间 `[0,2)` 与 `[3,5)` 不重叠。第一段不移动，第二段单独减去 3，成片都变为 `[0,2)`。每段各自都是合法正仿射变换，但它们没有共同映射，成片重叠不能证明源过程重叠。
- `square_time_increases_on_nonnegative` 与 `nonlinear_map_reverses_duration_order`：平方映射在非负整数上严格递增，却能把 `[3,4)` 与 `[0,2)` 的时长顺序从 `1<2` 变为 `7>4`。保留先后不足以保留时长或速率比较。

## 每一刻都能对上账吗？

2026-12-12 增补，前缀模型第 1 版。[Video/Prefix.lean](Video/Prefix.lean) 细化 `video.temporal-relations` 的完成计数，不改变原语或分镜格式。只看期末可能漏掉中途透支。例如期初为 0，第 1 刻先读完一段，第 2 刻才写完一段。末账看似平衡，但第 1 刻没有可供移出的段落。调换两次完成的顺序，期末仍为 0，过程却可行。两种结果见 `final_budget_misses_early_read`。

沿用 `completedCount`，以同一时钟上的整数刻度逐刻回放。每条写完的记录计入一段，每条读完的记录移出一段。同刻先合计写完数，再扣除读完数。列表排列不决定完成先后，同刻多条记录都计入。期初已是 `lo` 时刻结账后的余额，观察窗为 `(lo, hi]`。`NoOverdraft` 要求对每个 `lo ≤ t ≤ hi` 都有

```text
读完数(lo, t] ≤ 期初 + 写完数(lo, t]
```

| 定理 | 结论 |
|---|---|
| `count_split`、`prefix_step` | 相邻窗口相加不会重复计算切点。前缀约束可以拆成首刻有足够余额，以及带着该余额继续核对后段。 |
| `replay_success_iff`、`replay_window_iff` | `replayWindow` 成功当且仅当窗口未反向、所有前缀都不透支。成功返回的余额加上读完数恰等于期初加写完数。空窗返回原余额。 |
| `count_at_cut`、`affine_prefix_iff`、`affine_replay` | 共同正整数仿射变换保留前缀条件和完整回放结果。目标刻度落在两个映射点之间时，回到最近已到达的源刻度计数。 |
| `same_tick_batch`、`four_window_replay` | 检查左端排除、右端纳入、同刻两写一读，并核对四窗回放返回 4。 |

该模型只检查完成量。若阅读开始就要独占某段，或规定同刻先扣除再新增，需另行记录领取、段落身份和顺序。即使余额始终足够，也不能推出读者开始时拿到了指定段落。逐刻回放适合较短的示意窗口，工作量随窗口刻度数与事件数的乘积增长。

## 变速后取整还能看出什么？

2026-12-12 新增 [Video/Quantized.lean](Video/Quantized.lean) v1，对应 `video.temporal-relations` 与 `video.reference-lock`。例如两端时钟单位相同，按两倍速播放时，源时间每走两刻，成片时间走一刻。对同一段内所有事件的**绝对端点**使用同一个映射

```text
Q(t) = floor((n*t + p) / d)          n,d 为正整数，p 为整数
L(u) = floor((d*u + d - 1 - p) / n)
```

这里的 `p` 是以分子为单位的平移，负时间也向下取整。`n/d` 表示每一源刻对应多少目标刻。若两端单位不同，接入方须先核对时基和播放倍率。`exact_grid_agrees` 把分母为 1 的特例接回旧模型。

| 问题 | 保证与反例 |
|---|---|
| 时长误差多大 | `tick_bounds` 和 `duration_error` 证明每个端点向下偏移不足一目标刻，两端误差相减后，时长的绝对误差仍严格小于一目标刻。 |
| 哪些重叠可信 | `overlap_reflects` 证明取整后正长度重叠蕴含原区间重叠。设 `w = min(结束点) − max(起点)`，`overlap_every_phase_iff` 证明对任意整数平移 p 都保留重叠的充要条件为 `n*w ≥ d`。`thin_overlap_lost` 中 `[0,3)` 与 `[2,4)` 各自取半取整后仍非空，交集却消失了。 |
| 窗口怎么选 | `cut_iff` 给出 `Q(t) ≤ u ↔ t ≤ L(u)`。`completed_count_pullback` 把目标窗 `(lo,hi]` 精确换回源窗 `(L(lo),L(hi)]` 来数完成端点。`mapped_cuts_swap_events` 中，直接映射源窗 `(0,2]` 得到 `(0,1]`，会漏掉源刻 1 的完成事件，又纳入源刻 3 的完成事件。只比总数发现不了这次调换。 |
| 回放能否倒推 | `replay_survives` 证明对有序目标窗，反算源窗回放成功，目标窗从相同期初量出发也成功且余额相同。逆推会出错。`merged_ticks_hide_overdraft` 中源刻 2 先读完、3 才写完，取半取整后两者都在第 1 刻完成，按同刻先入账的规则掩盖了透支。 |

使用时应核对逐段时间戳、共同映射、实际舍入策略和事件完整性。逐段独立对齐、按片段时长分别舍入再相加、四舍五入、浮点误差、丢帧和跳剪均不在此保证内。完成端点可计数也不保证画面持续了足够长的时间。

## 与现有 JSON 例子的绑定

`four_writers_common_interval` 对任意整数时刻证明，四个生成区间 `[2,5)`、`[3,6)`、`[4,7)`、`[4,7)` 的共同活动范围恰好为 `[4,5)`。两个同起同止的事件仍是两条记录。`completedCount` 在观察窗 `(2,8]` 内得到生成 4 段、阅读 1 段；期初 1 段，期末为 4 段。

`check_example.py` 读取当前 JSON 的五个具名事件、起止、观察窗与账面数值，检查对象绑定、完成时出入队的关系和合成材料身份，然后将整数数据写入 `.lake/verification` 下的临时 Lean 模块。该模块检查与基准区间一致、共同交集、完成计数、可消费上界、队列余额，以及事件是否落在计划片长内。`parsed_replay` 直接回放解析出的事件，`parsed_prefixes` 用回放定理导出每个前缀都不透支。第 3 至第 8 秒各刻结账后分别有 1、1、2、3、5、4 段。临时文件不加入本域证明源码。

适配器固定了五条事件的具名区间、观察窗与账面数值，也逐字核对 `semantic.relations` 和 `semantic.assumptions`，防止把每次写完一段改成两段却沿用旧账。改写这两处文字即使含义不变也会触发复核。其余叙述与这些假设是否一致仍需人工核对。适配器没有把“JSON 解析正确”“所选字段就是现实事件”“列表没有漏记录”升级为 Lean 定理。它也不把合成例改成源媒体测量。

从仓库根目录运行统一验收：

```bash
python3 tools/verify_lean.py --domain video
```

单独构建与核对数据：

```bash
lake build Video
python3 domains/video/lean/check_example.py --lake /absolute/path/to/lean-4.19.0/bin/lake
```

## 证明之外的条件

实际使用仍须核对：事件身份与时间采集、每条记录的计量单位、源媒体到成片的真实映射、取消或丢弃工作的计数规则、渲染画面是否准确体现模型。区间重叠也不等于共享硬件上真正并行执行。

本目录未验证渲染效果、设备可读性、观众理解、观看感受或实际阅读速度；没有证明所有视频原语最简、完备或普遍有效。原有卡片、来源快照和这些验证状态保持各自含义。
