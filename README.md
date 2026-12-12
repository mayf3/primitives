# 原语系统

**在同一个仓库里维护人生、写作、设计、视频、学习、Agent Workflow、工作台制品契约七套可复用方法，并用“原语的原语”指导方法本身的设计与修订。按当前问题进入，需要协作时再连接。**

这里的“整合”意味着：一起查找、保留来源、明确版本、能组合使用；每个领域继续拥有自己的对象、动作、状态和判断标准。仓库承载方法与合成案例，个人记录和各项目的运行数据留在原系统。

## 从你现在要做的事开始

| 当前问题 | 直接进入 | 能得到什么 |
|---|---|---|
| 怎样设计一套领域原语，判断是否基础、可组合、足够简洁？ | [原语的原语](meta/README.md) | 从任务和必要区别出发构造方法，用反例检查删并；[完整稿](meta/FRAMEWORK.md) |
| 开发新机制时，怎样让需求、数学模型、Lean 和代码保持一致？ | [以数学模型为中心的开发规范](MODEL_CENTERED_DEVELOPMENT.md) | 以模型为共同语义中心，建立需求追溯、形式化证明、实现映射和真实验收 |
| 怎样机械检查模型与代码是否一致、环境是否满足证明前提？ | [模型—实现精化与环境前提验证](MODEL_IMPLEMENTATION_CONFORMANCE.md) | 从精化关系、结构化轨迹、模型驱动测试和公理探针建立可执行证据 |
| 怎样把 Spec、模型、Lean、代码、Trace 和 CI 真正接成工具链？ | [Model Engineering Toolchain](MODEL_ENGINEERING_TOOLCHAIN.md) | 选择 Quint/TLA+/Alloy/Lean/PBT/Trace/Evidence Graph 工具并按阶段落地 |
| 怎样把一个真实状态机接成可执行的 Spec → Model → Proof → Code 闭环？ | [P0 实施手册](MODEL_ENGINEERING_P0_IMPLEMENTATION.md) | 冻结需求与故障、模型 sanity、Lean、语言 adapter、Trace completeness、Assumption Probe、负控和原始验收 |
| 这套体系有哪些国际研究与工业实践依据？ | [研究沉淀](RESEARCH_SPEC_MODEL_PROOF_CODE_2026-11.md) | 区分成熟案例、证据强度、未解决问题和本仓库的架构判断 |
| 怎样按风险和复杂度选择建模与证明投入？ | [建模与证明驱动的开发原则](MODEL_GUIDED_DEVELOPMENT.md) | 主动识别关键性质，复用或补足模型、积累证明，并绑定实现与真实验收 |
| 现实任务出问题，怎样反过来挑战模型并修正代码？ | [模型反馈闭环](MODEL_FEEDBACK.md) | 保留原验收，用 Issue 连接反例、模型、证明、实现和任务结果 |
| 我面对的是事实、判断、取舍，还是该执行的行动？ | [人生使用指南](domains/life/GUIDE.md) | 分清概念、找证据、形成待确认的取舍和下一步 |
| 材料很多写不出来，中段散，或一句话改得失去原味？ | [写作使用指南](domains/writing/GUIDE.md) | 选择具体创作动作，先产出可用的文字 |
| 读者不知道在哪里、点击后得到什么，或看完怎么继续？ | [设计使用指南](domains/design/GUIDE.md) | 找到可执行改变，并说明怎样观察其效果 |
| 视频里不知道看哪里、关系难懂，或想让节奏与画面更有表现力？ | [视频使用指南](domains/video/GUIDE.md) | 选择呈现动作、组织分镜，分别检验理解与感受 |
| 学习者不知道工具是什么，只能照做，或换个条件就不会？ | [学习使用指南](domains/learning/GUIDE.md) | 从目标与起点选择概念、示范、练习及反馈，记录指定条件下的表现 |
| 要把课程目标变成清楚可用的学习网站？ | [学习体验交接](bridges/learning-to-experience.md) | 区分学习与界面责任；[Remotion 首条样板](bridges/remotion-learning-pilot.md)给出有限实施方案 |
| Agent 工作流卡在人工门、重复退回或执行失败以后没人继续？ | [Agent Workflow 原语](domains/agent-workflow/README.md) | 任务/效果/尝试分离、责任连续、真实验收、治理恢复的数学模型与有限反例 |
| 产品检查通过了，受托工作也完成了吗？ | [从本人决定到委托验收](bridges/commission-evidence.md) | 按任务需要区分依据、授权、接手、生产来源和原业务验收，附合成对照 |
| 一件事同时涉及判断、表达与页面交互？ | [跨领域组合示例](bridges/explain-and-guide.md) | 看三个领域怎样交接材料，而不互相替代判断 |
| 要把讲稿做成视频，并提供清楚的观看入口？ | [讲稿到视频的交接](bridges/script-to-video.md) | 区分讲稿事实、视频呈现、发布入口及各自验证 |

只改一句话时，直接进入写作。只改入口文案时，直接进入设计。只处理片段的对象、关系、节奏和声画时，直接进入视频。判断学什么、怎样练和怎样知道表现如何时，进入学习。无需先阅读全部系统，也无需为一次小任务填写完整记录。

## 七个独立领域

| 领域 | 本次默认内容 | 保持独立的部分 |
|---|---|---|
| [人生](domains/life/README.md) | Life State 的五类认知对象、Activity 行动侧对象及 Evidence 关系；早期 PCA V0 作为独立参考 | 事实与判断、本人确认的决策、人生记录格式与状态 |
| [写作](domains/writing/README.md) | 八个中文创作动作；后台按需保留“材料—新解释—成稿”的对应关系 | 作者声音、创作自由、事实边界、修改采用状态 |
| [设计与交互](domains/design/README.md) | 十个候选动作、四个组合模式、版本评审、使用例子和验证办法 | 页面语义、交互、无障碍，以及来源/实施/用户验证三条状态轴 |
| [视频呈现](domains/video/README.md) | 十个候选动作、对齐比较组合、知识播客分镜与两条评价线 | 时间、对象身份与参照、声画表达；来源、实施及观众理解与感受分别记录 |
| [学习](domains/learning/README.md) | 八个候选操作、一个说明依据的专门任务，以及过程组合与研究审阅 | 目标表现、允许工具与帮助、情境和时间；资料、实现与真实学习者观察分别记录 |
| [Agent Workflow](domains/agent-workflow/README.md) | 八个候选操作、抽象状态机、有限检查与 Lean 条件证明 | 责任、attempt、业务效果和合法权限分开；不对其他领域宣称验收或替代其状态语义 |
| [工作台制品契约](domains/workbench/README.md) | 制品身份/不可变版本/内容摘要/证据/版本绑定决策；六态验收门禁与真实轨迹性质检查 | 不定义通用 Task/队列/调度器；六态独立；R1 轨迹符合不等于 R3 精化 |

这不是把所有东西都改造成同一种对象。人生的 Activity 可以使用一个设计动作；设计原语本身仍是一种可复用方法。作者采用一句改写，也不会自动使某个人生判断得到证实。

## 仓库怎样组织

- `meta/`：原语的构造方法、完整框架、编写时的四域推导、轻量模板与来源说明。它是方法维护层，不注册为领域。
- `domains/life/`、`domains/writing/`、`domains/design/`、`domains/video/`、`domains/learning/`、`domains/agent-workflow/`、`domains/workbench/`：各自的入口、方法、索引、合成案例和来源说明；只有实际导入的来源才保留固定快照。
- [shared/CONTRACT.md](shared/CONTRACT.md)：只约定 ID、路径、版本、来源与显式引用。
- `bridges/`：需要多领域配合时的交接说明与可检查例子。
- [registry.json](registry.json)：元层、领域和组合的机器入口。
- [tools/primitives.py](tools/primitives.py)：离线检索和结构检查，使用 Python 标准库。
- 各域 `lean/`：与原语描述相邻的数学模型、证明与边界说明；`meta/lean/` 提供参数化数学核心。工具链和构建在根统一管理，详见 [Lean 目录与验证规范](LEAN.md)。
- [MIGRATION.md](MIGRATION.md)：从哪里来、整合了什么、什么仍有差异。

七个领域的 `depends_on` 都为空。一个领域的使用指南不会要求读完另一个领域。跨域依赖集中写在 `bridges/`，检验时显式检查。

## 人和 Agent 都能使用

人从上面的任务表进入。Agent 先读 [AGENTS.md](AGENTS.md)，再只加载相关领域的指南。设计或修订原语本身时，按需加载元层；日常使用不增加这一前置步骤。

```bash
python3 tools/primitives.py list
python3 tools/primitives.py list --scope meta
python3 tools/primitives.py show meta.minimality
python3 tools/primitives.py list --domain design
python3 tools/primitives.py list --domain video
python3 tools/primitives.py list --domain learning
python3 tools/primitives.py list --domain agent-workflow
python3 tools/primitives.py show agent-workflow.reconcile-unknown
python3 tools/primitives.py find '下一步'
python3 tools/primitives.py find '保持身份' --domain video
python3 tools/primitives.py show design.entry-outcome
python3 tools/primitives.py show video.identity-preserve
python3 tools/primitives.py show learning.relation-model
python3 tools/primitives.py validate
python3 -m unittest discover -s tests -v
python3 tools/verify_lean.py
```

`show` 打印被选条目的正文；`find` 默认搜索元层与领域工作索引，不把历史快照当成默认答案。`--scope meta` 只查构造方法，`--domain design` 等参数保持只查指定领域。检索不到时，可以回到相关指南，不需要新造一个原语来填满分类。

## 本次来源与状态

2026-12-12 更新至 `0.6.5`。[写作](domains/writing/lean/README.md)检查补写的事实能否从所引材料推出，[视频](domains/video/lean/README.md)检查积压是否逐刻成立、变速取整会丢失哪些信息，[人生](domains/life/lean/README.md)区分有历史依据和当前仍适用的决定。原语 ID、领域模块版本和现实验证状态保持不变。

`0.6.4` 更新了工作台模块 `0.1.3`。工作台技术门逐条核验指定证据，并用相同的合成案例对照 Lean 与 Python。元层、设计、学习新增任务相对的删除与成本下界，工作流保留身份投影和历史重试反例。[当前数学切片与复现](LEAN.md) · [历史独立复核](LEAN_REVIEW.md)

- 元层：以四域工作定义的固定提交为基线，新编构造方法和推导案例，并查阅 SICP 与 Parnas 原始文献。区分相对最小性、职责分工与数学独立性；没有证明当前集合最少或完成真实使用验证。详见[来源与边界](meta/SOURCES.md)。
- 人生：Life State 自带定义来自 `personal-cognition-data` 的固定提交；PCA V0 文档来自 `personal-cognition-audit` 的固定提交。两者差异在[人生兼容说明](domains/life/COMPATIBILITY.md)中保留。没有迁移真实人生记录。
- 写作：源于 `writing-primitives` 的 main 与仍未合并的 PR #1 候选。本次将中文创作动作建立为默认入口；这项整理是本次新增，效果仍待使用检验。
- 设计：原研究与后续结构评审分别逐字保留，0.2.0 收紧动作边界并增加任务终点接续模式。原有 ID 仍可调用；十项尚未证明最简。原研究的网页观察和会话引用保持原有边界，方法更新不代表重新核验网站或完成真人测试。
- 视频：上传研究及评审附件原文逐字保留，0.4.2 的观看摩擦反馈另存为消息摘录。分镜为合成设计，未取得原视频、未渲染或进行观众测试；旧会话引用未还原，少量官方来源复核单独记录。源素材时间与新片段计划时间分开。0.2.0 根据长对谈审片意见与一手资料细化五张原语卡，新增[知识播客制作配方](domains/video/PODCAST-PATTERNS.md)。0.3.0 收录呈现时间关系，重分对齐比较的职责并保持旧 ID 可用。0.3.1 修订静态泳道、比较读数、字幕与缺失证据的验收。0.3.2 用展馆时刻表检查动作的跨题材适用条件。0.4.0 新增声画分镜检查、逐事件读数约束与连续阈值例子。0.4.1 细化图内时间、回顾引语和共同读时的验收。0.4.2 补清观众文案、结构示意、容器入场、人物避让及跨景别识别。0.4.3 增补声画预备、可追认变化、音频读时交接与重点段落检查。0.5.0 新增封装收拢组合，并补入共变、预期基线及连续观看／暂停核验条件。0.6.0 修正静音适用范围、补齐双向拆合与检索编号，并新增感知及作品级复述检查。0.6.1 补齐通道条件、旧主张更正和连续观看四类复核。0.6.2 补清首呈角色、观察次序、样本分母、循环走势与带波动的联合比较。0.6.3 收拢三处跨卡条件，新增四遍审片入口并暂缓扩写。[最新修订](domains/video/REVISIONS.md#review-workflow)
- 学习：上传研究逐字保留，八个候选操作加一个专门任务保留九个地址；不接受已证最简、已通过未见案例测试的过强声称。另核对八项核心来源和一项补充研究，论文核验范围以摘要与书目为主。Remotion 方案基于固定源码，只是待实施样板，真实学习者仍未测试。
- Agent Workflow：0.1.0 从较早 v1.1 抽出公共定义与八个候选原语；0.2.0 补入后续评审语义及 37 个定理声明；0.3.0 统一关系观测，并从初始真值包含、实际转移／报告覆盖及完整更新归纳得到逐边界真值包含，增加 5 个辅助定理与正反控。有限示例、Lean 条件证明、未完成的完整较新模型迁移与生产精化分别记录，见[后续评审](domains/agent-workflow/FORMALIZATION.md)。没有公开私有运行记录，证明通过不表示生产无人值守已成立。

每个领域的 `sources/manifest.json` 记录导入文件的 SHA-256。来源快照保持不变，后续改进写在工作文档中。历史 `SKILL.md` 只作为来源保存，不会自动安装、触发或覆盖当前指南。

- 工作台制品契约：工作文件为 `workbench-artifact-contract@0.2.0` 语义；`sources/manifest.json` 固定的是 `@0.1.0` 来源快照（provenance），两者版本不同。包含 11 条有限模型定理、六态门禁参考实现与 72 项外部回归回执。来源为 user-upload 固定快照，逐文件 SHA-256 记录；未包含生产迁移、R3 精化或真实工作台验收。

## 后续维护

软件与运行机制开发遵循[以数学模型为中心的开发规范](MODEL_CENTERED_DEVELOPMENT.md)、[建模与证明驱动的开发原则](MODEL_GUIDED_DEVELOPMENT.md)、[模型—实现精化与环境前提验证](MODEL_IMPLEMENTATION_CONFORMANCE.md)及[Model Engineering Toolchain](MODEL_ENGINEERING_TOOLCHAIN.md)：数学模型是需求与实现之间的共同语义中心；Lean 检查模型性质，项目通过实现映射说明代码如何落实模型，并以原任务验收确认现实结果。这些方法共同规定需求忠实性、模型可行性、证明范围、实现精化、环境前提和原始验收；研究依据见[研究沉淀](RESEARCH_SPEC_MODEL_PROOF_CODE_2026-11.md)；各域语义、原语 ID、证明状态及注册表版本保持各自记录，外部项目通过自己的治理流程采用。

本仓库是这七个领域**整合版方法**的后续维护入口。原仓库保留原历史和原运行职责；本次没有归档、重命名或改写它们，也没有建立双向自动同步。

修改一个领域时，只需更新该领域及受影响的跨域组合。设计新方法或改变原语边界时，可用[轻量构造卡](meta/TEMPLATE.md)说明必要区别、组合和删并理由。增加新领域时，按[共享约定](shared/CONTRACT.md)注册自己的模块；不预设它必须采用现有领域的对象或原语数量。

结构检查通过，只说明文件、来源和引用一致。写作是否更好、设计是否帮助真实读者、视频是否帮助理解并产生目标感受、人生判断是否受到证据支持、学习者能否在约定条件下完成任务，仍分别由各自的方法检验。

## 待审候选：尚未注册为正式领域

[无人值守执行原语候选 v0.1](proposals/unattended-execution-v0.1.md)记录任务义务、有类型的证据、受控动作、执行尝试、持久后继，以及治理工作流的组合、程序/模型分工和第一轮验证办法。

这份材料是会话方法的整理与待验提案，不是最小性或生产可靠性的证明，不授予权限、不触发执行。该候选不改变已注册领域、元层、注册表与 CLI 索引；原语审查和真实应用完成后，再决定是否按共享约定注册新领域。工程实现与运行状态继续留在原项目。
