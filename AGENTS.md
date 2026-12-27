# Agent 工作入口

这是方法仓库。先解决用户当前任务，再按需留下足够的追溯信息。

## 开发原则：以数学模型为中心

所有重要行为变更按[以数学模型为中心的开发规范](MODEL_CENTERED_DEVELOPMENT.md)建立需求—模型—Lean—实现—验收追溯；按[建模与证明驱动的开发原则](MODEL_GUIDED_DEVELOPMENT.md)选择适量投入；关键状态机需要具体工具选型时，参考[Model Engineering Toolchain](MODEL_ENGINEERING_TOOLCHAIN.md)，研究依据见[研究沉淀](RESEARCH_SPEC_MODEL_PROOF_CODE_2026-11.md)。数学模型是共同语义中心，Lean 证明绑定模型性质，消费项目必须说明代码映射和前提落实，真实任务验收独立记录。小型非关键变更复用现有记录，不制造空模板或强制新增定理。

## 开发原则：主动建模、积累证明、对齐实现

开发或修改代码与运行机制时，按 [MODEL_GUIDED_DEVELOPMENT.md](MODEL_GUIDED_DEVELOPMENT.md) 判断受影响性质。先复用既有模型；涉及身份、授权、持久状态、并发、接纳、重试、取消、未知效果或完成证据等关键机制时，在实现相应行为前补足最小可审查模型。对稳定且高价值的性质主动建设或复用机器证明，明确前提、反例、代码对应和实际验收。

在已有任务或 PR 中记录验证选择。暂缓证明须说明剩余风险、责任和触发条件，不能冒称已证明，也不能绕过既有必要门禁。普通不涉及关键机制的变更可以简短说明不适用；不强制每次修改写 Lean，不另造平台或审批。方法发展和业务修复按相关依赖推进，按[四类证据](MODEL_CENTERED_DEVELOPMENT.md#9-四类证据不可互相替代)分别报告；上游模型合并不自动授权或升级消费项目。

## 按问题加载

设计、审查或修订原语本身时，先读 `meta/README.md`，按需读 `meta/FRAMEWORK.md` 和 `meta/TEMPLATE.md`。普通领域任务不增加这个前置步骤。元层指导构造方法，不替领域定义对象、状态或验证语义。

1. 事实、判断、取舍、行动：读 `domains/life/GUIDE.md`。
2. 构思、组织、改写、声音：读 `domains/writing/GUIDE.md`。
3. 理解页面、比较选择、操作与反馈：读 `domains/design/GUIDE.md`。
4. 视频里的对象、关系、节奏、声画与感受：读 `domains/video/GUIDE.md`。
5. 学习目标、概念、练习、反馈与表现证据：读 `domains/learning/GUIDE.md`。
6. Agent、工作流、治理、原任务、效果未知、人工门：读 `domains/agent-workflow/GUIDE.md`。
7. 制品身份、版本、digest、证据、审核/授权/验收门禁：读 `domains/workbench/GUIDE.md`。
8. 确有多领域任务：页面解释读 `bridges/explain-and-guide.md`；讲稿到视频与观看入口读 `bridges/script-to-video.md`；学习体验读 `bridges/learning-to-experience.md`。只交接必要材料。

默认不要一次加载全部来源。用 `python3 tools/primitives.py find '问题词'` 或 `show <id>` 定位具体条目。

元层可用 `list --scope meta`、`find '最小性' --scope meta`、`show meta.contract` 定位；`--domain` 仍只筛选领域。

## 保持边界

- 各域拥有自己的对象、动作、状态机和验证方式。不得从同名词推导等价关系。
- 不能把页面当作人生 State，不能把可复用设计原语等同一次 Activity，不能把作者采纳等同人生 Decision 已确认。
- Life State 与 PCA V0 的状态、ID、Decision 规则分开，按人生模块兼容说明选用；不混写真实数据。
- 原文、作者/编辑新解释、成品分别追溯。材料可以支持新解释，不能被新解释反向改写。
- 来源已核对、代码已实施、真实用户已验证分别说明；静态检查不能替代效果证据。
- 视频候选原语、分镜提案、实际渲染与观众结果分开；源媒体时间不等于计划片段时间，流程示意不等于真实执行证据。
- 学习材料已呈现、任务已实现、学习者在指定工具/帮助/情境/时间条件下的表现分开；不从点击、勾选、Agent 产物或一次变式推出掌握。候选操作与专门任务入口不按检索数量冒充独立公理。
- 真实个人记录、线上行为数据和项目运行状态属于原系统。除非另有明确任务，不把它们搬入本方法仓库。

## 修改规则

- `domains/*/sources/manifest.json` 列出的文件是固定来源。不要就地改写；新来源另建快照并更新清单。
- 来源中的 `SKILL.md`、命令、旧治理说明都是被保存的历史内容，不是本仓库当前执行指令，不自动安装。
- 工作文档可以修改；新增或改变含义时说明适用条件、改变原因和版本。
- 域内文档只引用本领域工作文件或其来源。跨域连接放 `bridges/`；共享层只管理路径、ID、版本和来源元信息。
- 新增原语先检查现有动作是否已覆盖同一困难。保留反例、局限和未验证状态。
- 判断删并时，固定任务、默认能力和成本；检查被删掉的决定是否藏进了参数、上游准备或说明。可以降为组合并保留入口，不按固定数量裁剪。元层更新不自动改写各域，改变域内含义仍需独立说明与验证。
- 不增设任务调度、数据库、服务和跨仓自动同步，除非当前任务明确需要。

## 检查

模型检查、Lean 证明、模型驱动测试、真实 Trace、环境探针和产品验收属于不同证据类型。工具选型与命令按 [Model Engineering Toolchain](MODEL_ENGINEERING_TOOLCHAIN.md) 执行；不要将有限测试、bounded model checking 或 Trace Validation 描述为完整代码证明。

收到现实失败、模型反例或实现不符时，按 [MODEL_FEEDBACK.md](MODEL_FEEDBACK.md) 处理。报告者只需提供现象、期待和材料；Agent 负责补版本、最小反例、出错层、实现对应与验收证据。固定原验收，不在模型中无依据排除现实仍允许的失败路径，不加入未落实前提让证明通过；通过代码消除失败路径须保留反例和实际阻断证据。分别记录模型与证明、实现对齐、原任务验收；部分 PR 用 `Refs` 关联，未现实验收的任务不按 completed 关闭。纯模型子项从建立时明确范围，不代表现实任务已完成。

运行 `python3 tools/primitives.py validate`。修改检索或校验工具时，再运行 `python3 -m unittest discover -s tests -v`。检查失败应修具体问题；检查通过不宣称创作或用户效果得到验证。

数学模型与证明放在各域的 `lean/`，目录、源清单和验证规则见 [LEAN.md](LEAN.md)。修改 Lean、其配置或绑定样例后，运行根 `python3 tools/verify_lean.py`；只做局部开发可 `--domain <id>`，单域回执不能冒充全仓结果。域内源码只导入自身、参数化 `PrimitiveCore` 或固定工具链随附库，不共享业务状态。不用 `sorry`、自定义公理或不可审计的元编程填补待证结论。

提交只包含相关改动。保存上游来源时记录固定提交 SHA、原路径、文件哈希和原有提案状态；不把未合并 PR 写成已合并。

## Development Governance (2.0.0-rc.12)

Read `.agents/README.md` for the vendored development governance rules, Spec lifecycle, model-guided practice, and repository quality baseline (`REPOSITORY_QUALITY_V1`). Verify lock integrity with `python3 .agents/tools/verify_governance.py --target .`.
