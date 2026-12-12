# 写作原语

**写作方法 0.1.2 · 独立入口 v1 · 2026-12-12 · 整合候选，待效果验证。**

[直接读指南](GUIDE.md) · [试装两个独立 Skill](#install) · [旧入口和迁移状态](MIGRATION.md)

从当前要写或要改的文字出发，用少量创作动作解决具体困难。后台按需保留“材料—新解释—成稿”的来源与版本联系，让创作能够继续，也让修改可以复查。

适用于中文非虚构、技术长文、经验分享、演讲、口播和对谈稿；文学、审美或陪伴类作品按作者自己的目标判断。固定材料改写与获准的自由虚构分别处理。

## 从你的问题开始

| 当前需要 | 入口 | 会得到什么 |
|---|---|---|
| 想写，但还不知道从哪里讲 | [选切口](ACTIONS.md#choose-angle)、[找材料与标缺口](ACTIONS.md#find-material) | 一个材料能支撑的切口，以及能比较的局部试写 |
| 内容都有了，但读起来散 | [搭中段](ACTIONS.md#shape-middle)、[接关系](ACTIONS.md#connect-relations) | 各部分的作用、需要补上的联系 |
| 想试一个不同的讲法 | [调选材与揭示顺序](ACTIONS.md#sequence-reveal) | 信息覆盖和讲述次序不同的候选，及其取舍 |
| 口播生硬、角色像在念同一份提纲 | [调声音](ACTIONS.md#tune-voice) | 保留事实与角色差异的局部表达 |
| 已知道具体哪里要改 | [定向修补](ACTIONS.md#targeted-revision) | 有准确原句锚点的修改 |
| 多轮越改越失真，或不知道何时停 | [回查与停笔](ACTIONS.md#review-and-stop) | 前轮修复的核对、保留项和停止理由 |

日常先读 [使用指南](GUIDE.md)。八个动作是本次整理的可调用动作集，既不是必须走完的八步，也不是写作能力的穷尽分类。只改一句时，直接改那一句；需要时再回来补材料、调整结构或比较切口。

<a id="install"></a>
## 试装与验证

只阅读指南无需安装。使用支持本地 `SKILL.md` 的工具时，可单独选择下列任一目录。每个目录可以独立复制，旧调用名保持不变。安装内容只含本域新编的 Markdown，无需安装 Lean、访问网络或提供账号。

| 入口 | 典型请求 |
|---|---|
| [writing-primitives](skills/writing-primitives/SKILL.md) | 审阅这段说明，找出把个别反馈说成普遍结论的地方，保留原文 |
| [natural-chinese-voice](skills/natural-chinese-voice/SKILL.md) | 只将馆员这一句改成容易说出口的中文，保持说话人、时间、数量和未知项 |

从仓库根目录用 Python 3.11 及以上版本和标准库运行[安装工具](install_skill.py)。下面在有 `mktemp` 的 shell 中用两个空目录试装。实际选用时，把 `--into` 指向已选好的 Skill 父目录。工具不寻找全局配置，也不修改已存在的同名目录。

```sh
main_dir=$(mktemp -d)
voice_dir=$(mktemp -d)
python3 -B domains/writing/install_skill.py writing-primitives --into "$main_dir"
python3 -B domains/writing/install_skill.py natural-chinese-voice --into "$voice_dir"
python3 -B domains/writing/install_skill.py writing-primitives --into "$main_dir" --check
python3 -B domains/writing/install_skill.py natural-chinese-voice --into "$voice_dir" --check
```

两次校验分别显示 `PASS` 和 1、4 个匹配文件。从各自的安装目录打开 `SKILL.md`。伴侣的三处链接均指向目录内的 `references`。工具支持按名称显式安装，实际发现和加载由宿主决定。请勿同时启用两个同名版本，也不要把历史快照当作安装源。

**试用合成稿**。向写作入口提交“截至周四，仅收到三份寄送申请，送达情况还不清楚”，只审阅“书都送到了”这一说法。应指出缺乏送达依据并保留正文。请伴侣将原句改成口播时，检查“周四”“仅三份申请”和“送达未知”是否仍在。撤回时只恢复这句，其他位置的后续修改应当保留。

**失败与回退**。目标已存在时先用 `--check` 核对。缺件、内容不同、符号链接或复制中断时保留原目录，改用新的空父目录重试。将工具的加载位置指回原先保留的目录即可切回旧版。稿件按[修订记录](TRACE_AND_REVISION.md)单独恢复。

**维护**。提交修改时同步核对当前动作、两个入口与引用，在仓库根运行 `python3 tools/primitives.py validate` 及 `python3 -m unittest discover -s tests -p test_writing_skills.py -v`。可向[本仓问题入口](https://github.com/mayf3/primitives/issues)提交脱敏的合成反例，或通过 PR 提议修订。上游和本仓尚未声明许可证，本次未搬运上游实现、选择许可或发布独立发行包。

## 本模块里的文件

- [ACTIONS.md](ACTIONS.md)：八个动作的适用情境、具体改变、边界与检查。
- [TRACE_AND_REVISION.md](TRACE_AND_REVISION.md)：材料、新解释、成稿的联系，以及建议、采用、应用、检查的区别。
- [VOICE.md](VOICE.md)：意义忠实、作者声音和实际可说性。
- [完整合成例](examples/action-and-trace.md)：从固定材料到试写、解释和回查。
- [MIGRATION.md](MIGRATION.md)：原版本、本次整理和后续维护之间的关系。
- [sources/README.md](sources/README.md)：固定提交的只读来源快照与哈希清单。
- [module.json](module.json)、[catalog.json](catalog.json)：供检索使用的模块元数据与动作索引。

## 共同保护的内容

材料中的事实、范围、确定性、说话人归属和现实因果不能因润色而悄悄改变。作者可以提出新的解释，也可以改变写作方向；新增解释保留自身身份，改变方向按实际授权记录，不能回头改写原材料来让它们看似一致。

表达不必逐字照搬材料。允许同义改写、自然衔接、拆合句、选材与重排；先辨认重要原句承担的事实、限定、语气或铺垫，修改后让这些作用有合适的承接。具体取舍可以不同，不追求唯一的标准写法。

## 来源和当前状态

本模块以 `mayf3/writing-primitives` 的 main 与未合并 PR #1 候选为来源，并按已经提出的“前台创作动作、后台按需追溯”方向重新整理。**原仓库的候选尚未完成这一步重构；八动作入口与追溯说明属于本次整合内容。** 准确提交、保留规则和差异见 [迁移记录](MIGRATION.md)。

本仓库是此整合版后续方法维护的入口。原仓库运行和历史保持各自身份，没有自动双向同步。本域可以独立阅读，不依赖其他领域的对象、状态或执行器。

当前没有本整合版的模型比较实验或真人读者验证。源快照完整性、链接和索引检查只能证明相应结构可读、可追溯；不能证明文字更自然、更吸引人或写作效率更高。日常仍可依据材料、作者判断和有限反馈选稿，记录实际依据即可。

## 数学模型与 Lean

[本域 Lean 说明](lean/README.md)记录与现有原语对应的条件模型、证明、正反例和复现命令。此版新增形式化样板，原语 ID 与工作含义保持不变；模型证明不升级真实使用或效果状态。
