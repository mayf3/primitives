# workbench — 工作台制品契约原语

本域记录 Podcast Workbench 与 Comfy Studio 共用的**制品契约**：如何给一个生产资产稳定命名、如何区分逻辑身份与内容、如何把证据和人工决策绑定到确切的版本、以及验收为什么必须拆成六个互不提升的状态。

## 这个域解决什么

两个工作台都生产音视频资产，但原生存储各自为政：Boke 以叙事修订与 job 产物为中心，Comfy 以 Shot/Take 与 `assets.path` 为中心。它们需要的共同能力不是统一数据库，而是同一套**只读语义映射**：

1. 一个逻辑制品（Artifact）有稳定 `ArtifactId`，改名/移动不改变身份。
2. 一个制品有多个不可变版本；版本由内容摘要（SHA-256）标识。
3. 证据（Evidence）绑定到确切版本；旧版本的证据不能自动用于新版本。
4. 决策（Decision）绑定到确切版本与命令级动作摘要；审核通过不等于动作获授权。
5. 验收拆为技术校验、内容审核、业务验收、授权、发布、交付六态；任一 PASS 不提升其他状态。

## 这个域不做什么

- 不定义通用 Task、WorkItem、队列、调度器或统一数据库。
- 不提供 Kernel Runtime；包是库、schema、模型与测试，不是服务。
- 不声称 Lean 模型精化了 Python 实现（R3 未证明）；模型只覆盖有限状态性质。
- 不把审核记录当成 CapabilityGrant；生产写授权始终需要 Owner 单独批准。
- 不替代两个工作台各自的领域语义（时间轴、Shot/Take、Bible 等保持原样）。

## 内容

- `module.json` / `catalog.json`：本域索引。
- `PRIMITIVES.md`：四项原语的定义、前提与反例。
- `GUIDE.md`：如何把领域对象映射进契约、如何读六态门禁。
- `schemas/`：制品契约（v0.2）与动作摘要 schema。
- `reference/`：最小参考实现（内存内核、轨迹记录、schema 校验器）。
- `vectors/`：共享不变量向量（v0.1 冻结版）。
- `lean/`：53 条有限模型定理（namespace `WorkbenchArtifact` 11 条 + `WorkbenchArtifact.Provisioning` 23 条 + `WorkbenchArtifact.HostingAndOps` 19 条）与定理—原语对照。
- `sources/manifest.json`：冻结包 `workbench-artifact-contract@0.1.0` 的来源与逐文件 SHA-256；它是 provenance，不是工作文件版本。工作文件采用 `0.2.0` 语义（见 `reference/`、`schemas/` 与 `lean/`）。

## 证据边界

来源哈希只证明快照未被本仓库静默改写；不证明原研究正确，也不构成生产验收。模型证明、实现符合性、真实运行轨迹、产品验收是四类不可互换的证据，本域分别标注。
