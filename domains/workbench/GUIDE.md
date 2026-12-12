# 使用指南 — 把工作台资产映射进制品契约

## 1. 先判定逻辑制品，再取版本

- 一个 `ArtifactId` 对应一个**逻辑生产物**：一集节目的源音频、一个编辑方案、一个镜头图像、一个镜头视频。
- 不要用文件路径、`ShotId`、`TakeId`、job id 或内容摘要当 `ArtifactId`。
- 同一镜头的 image 与 video 必须是两个 `ArtifactId`；同一 Take 的 base image 与 video 输出可以分别属于它们。
- 改名/移动文件只改 `locator`/`contentRef`，不改 `ArtifactId` 与 `digest`。

## 2. 每个版本只写一次

- 版本创建时固定 `{artifactId, version, digest, contentRef, bytes, mediaType}`。
- `digest` 是内容身份；`contentRef` 是位置，可变但仅作定位。
- 若源内容以 canonical JSON 表示（例如叙事修订去掉自引用哈希后的正文），应把 canonical 字节落到独立内容文件，再登记该文件；不要对完整文件算 digest 却声称 canonical 校验通过。
- 注册时能全量重算摘要就设 `verify=True`；不能重算时 `digestVerified=False` 并在 `unknowns` 说明。

## 3. 证据只对它绑定的版本有效

- `EvidenceRef.subject` 必须是确切 `VersionRef`（含 digest）。
- 旧版本 PASS 不会传递给新版本；依赖版本变化会使证据不适用于新依赖状态。
- 证据级别 DOC/SRC/TEST/RUNTIME/ACCEPTANCE 不可静默升级；DOC 级不能支撑技术校验门禁。

模块 0.1.3（2026-12-12）修正了旧版证据误用和单次迭代器被提前耗尽的问题。`record_acceptance` 按输入顺序保存同一批 ID，恢复本地存档后继续分配新 ID。技术门有以下边界。

- 每个指定 ID 必须恰好匹配一条记录，逐条通过。不存在、解析歧义、错版、失败、未知和等级不足都会阻断。`None`、DOC、SRC 都不能把技术门降到 TEST 以下。
- `current_dependencies` 用 `artifactId@version` 索引，值也要包含匹配的 `artifactId`、`version` 和完整 `digest`。仅摘要值相同不够。
- 没有指定任何证据时仍复核当前制品字节。仅内容通过不能当作有测试记录。需要必交清单的消费方须另行约束。
- 存档中的旧判定不会自动复算。升级前请按相同输入重新核验需要沿用的结论。

## 4. 审核、验收、授权分开

- 审核记录回答「有人看过并批准了这一版」；它不回答「允许执行对外动作」。
- 业务验收必须有独立记录（`scope=business_acceptance`）。
- 授权必须有 `ACTIVE` 的 Grant 绑定到命令级 `ActionDigest`；review-only digest 只能是 `REVIEW_RECORD_ONLY`。
- 身份来源必须显式：`AUTHENTICATED_IDENTITY | SOURCE_LABEL | UNVERIFIED`。来源标签（例如数据库里的 `reviewer=owner`）不能通过内容审核门禁。

## 5. 读六态门禁

每条验收记录携带 `gates[6]`、`overallStatus`、`blockedBy`、`nextRequiredAction`。

- 只有六个门全部 PASS，`overallStatus` 才是 `PASS`。
- `blockedBy` 按 TECH → REVIEW → BUSINESS → AUTHZ → RELEASE → DELIVERY 排序。
- `nextRequiredAction` 给出第一个阻塞门的用户动作；UI 应展示它，而不是只显示 UNKNOWN。
- `accepted` 是 v0.1 遗留字段，只表示审核记录层面的谓词；不得作为交付依据。

## 6. 接入方式

1. 只读适配器读取领域源，输出契约状态。
2. 状态通过 `schemas/workbench-artifact-contract.schema.json` 校验。
3. 消费方固定包版本（见外部 `CONTRACT_LOCK.json` 的 `0.2.0` 版本与哈希；`sources/manifest.json` 仅记录 0.1.0 来源快照），不复制源码长期使用。
4. 原生工作台只读展示；任何真实审批/授权/发布/交付写入都需要单独授权。
