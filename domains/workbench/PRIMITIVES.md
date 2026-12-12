# workbench 原语

## Artifact Contract

**问题**：生产资产的身份如何不依赖文件位置，版本如何不可变？

**定义**：

- `ArtifactId`：逻辑生产物的稳定标识，域内唯一。
- `ArtifactVersion`：`{artifactId, version, digest, contentRef, bytes, mediaType, parentVersionIds, sourceRefs}`；创建后内容与摘要不可被 API 覆盖。
- `ContentDigest`：SHA-256；内容身份，不是逻辑身份。
- 同一 digest 可以出现在不同 `ArtifactId` 下（同字节、不同逻辑制品）。

**前提**：路径可变；内容可按字节重算摘要；版本号在制品内单调递增。

**反例**：把 `ShotId` 当 `ArtifactId` 会把同一镜头的 image/video 混成一个制品；把文件路径当身份会在 rename 后制造假新版本；对完整文件算哈希却按 canonical 正文声明 digest 会让校验与声明不一致。

## Action Digest

**问题**：审核通过是否等于允许执行动作？

**定义**：`ActionDigest = SHA256(canonical JSON{schema_version, commandId, capability, subject, commandKind, target, normalizedParameters, payloadDigest, scope})`。`CommandId`、`IdempotencyKey`、`AttemptId`、`GrantId` 语义分离。

**前提**：授权来自可信身份边界；retry 复用同一 `CommandId`；未知结果先对账再重试。

**反例**：把 review 记录摘要当命令摘要；同一幂等键配不同 digest 仍执行；用 `AttemptId` 当动作身份；把 `GrantId` 当动作摘要。以上都会让「审核」与「授权」混淆。

## Acceptance Gates

**问题**：一个「通过」到底通过了什么？

**定义**：验收拆为六个独立门禁：

1. `TECHNICAL_VERIFICATION` 要求当下复核内容和摘要。每个指定 ID 唯一解析为本制品同版本、同摘要的 PASS，记录摘要和依赖快照通过，级别至少 TEST，调用者可提高门槛。空列表只核验内容，不能把缺失 ID 当成空列表。
2. `CONTENT_REVIEW`：已认证人工对确切版本记录 APPROVE。
3. `BUSINESS_ACCEPTANCE`：独立业务验收记录（`scope=business_acceptance`）。
4. `AUTHORIZATION`：ACTIVE Grant 绑定到命令级 ActionDigest。
5. `RELEASE`：独立 Release 记录存在且内容复验通过。
6. `DELIVERY`：DeliveryReceipt 绑定到该 Release。

**规则**：六门独立计算；任一 PASS 不提升其他门；`overallStatus=PASS` 仅当六门全 PASS；`nextRequiredAction` 指向第一个阻塞门。

**前提**：审核者身份可认证；Grant 由可信边界签发；Release 与 Delivery 是独立记录。

**反例**：review 通过但无 Grant；技术校验通过但无人工审核；旧版本审核用于新版本；Release 未批准；证据只有 DOC 级；资产内容被篡改；审核者身份无法确认。六门由 `reference/artifact_kernel.py::compute_gates` 分别计算。模块 0.1.3 在 2026-12-12 修正了技术门的错版、缺失和混合证据误判，保留[技术门反例与验证边界](lean/README.md)。

## Trace Properties

**问题**：单元测试之外，真实执行是否仍满足模型性质？

**定义**：在真实适配器执行轨迹（JSONL）上核查五项性质：

1. 版本不可变：每个版本摘要只写一次，最终状态与轨迹写入一致。
2. 摘要完整：`verify=True` 的注册全部成功；不匹配的注册被拒绝并记录。
3. 精确绑定：每个证据/决策 subject 解析到唯一版本且 digest 相等。
4. 证据适用：证据 subject 与依赖引用存在且未被静默重绑。
5. 门禁可复算：从最终状态重算六门，结果与记录一致。

**边界**：这是 R1 风格轨迹符合性，不是 R3 机器证明的精化；不覆盖并发、存储崩溃或真实用户效果。

<a id="provisioning-contract"></a>

## Provisioning Contract

**问题**：从通用工作台底座按业务域派生工作台时，哪些性质必须在模型层面成立，才能不把控制面污染、重复扣预算、内核不变量破坏、跨区制品误读与孤儿部署引入生产？

**定义**（Lean 模型在 `lean/WorkbenchArtifact/Provisioning.lean`，namespace `WorkbenchArtifact.Provisioning`）：

1. 控制面薄（thin control plane）：Workflow 迁移载荷只含引用、内容摘要与受限元数据，编码尺寸受上界 Lmax 约束；载荷类型无正文字段，大正文/Base64 在构造上无法进入控制面。
2. 按域派生幂等且唯一：固定底座代与良类型规格的派生是纯函数；供给幂等、域内收敛到唯一规范实例、重复触发预算变化为 0。
3. 内核不变量保持：底座满足 K（访问边全部域内 = 跨区隔离、默认拒绝 = Fail-Closed、授权能力限于底座清单）且规格良类型时，派生策略仍满足 K。
4. 按引用交换可靠：跨区按引用读取返回 Ok 蕴含非空、同源根实例、版本未过期、复算摘要与声明一致；空正文/根不符/已过期/摘要不符四类负例逐类必拒，且四前提齐备必过闸（闸门精确）。
5. git 底座部署：任何进入运行位的单元（工作台、Workflow 定义、治理规则）被放行蕴含其 digest 解析到已合入 main 且构建验证通过的提交；孤儿、未合入、未过构建的 digest 必拒。

**前提**：SHA-256 与 canonical 序列化以 Nat/List 抽象占位；规格以结构相等为规范化形式；引用传递由载荷类型无正文字段承载；授权来自可信身份边界（与 Action Digest 共享）。

**反例**：正文内联突破上界；每次触发重建工作台并持续扣预算；越权能力请求破坏内核不变量；四类交换负例被逐类拒绝；孤儿/未合入/未过构建的部署被拒。反例保留在模型中作为边界证据。

**边界**：这是纯模型切片，不证明任何真实实现的精化（R3）；运行语义、并发与存储故障不在模型内。

<a id="hosting-and-it-operations"></a>

## Hosting and IT Operations

**问题**：业务工作台以何种托管形态上线，才能既不产生绕过治理的流氓进程/端口，又能在升级托管形态时不丢失身份与安全内核，并让 IT 控制面始终掌握全部运行态资产？

**定义**（Lean 模型在 `lean/WorkbenchArtifact/HostingAndOps.lean`，namespace `WorkbenchArtifact.HostingAndOps`）：

1. 托管形态二分：`embeddedRoute`（挂在基座仓 `projects/{businessKey}` 子目录 + `/w/{businessKey}` 路由，零新进程零新端口）与 `standaloneService`（独立服务，仅当 IT 账本存在审批记录且端口与受保护 `CorePorts` 及既有服务端口互斥时才可准入）。
2. 路由与目录单射：businessKey 全域唯一时，`projects/{businessKey}` 目录与 `/w/{businessKey}` 路由在登记表上严格单射；单域主绑定（一个 domain 只有一个 owner agent）在登记新域时保持不变。
3. IT 账本完备：登记纪律 = 条目指向真实运行态工作台（specDigest/gitCommit 匹配且 commit 已合入 main）+ 每个运行态工作台恰有一条账本记录 + 运行态身份唯一；由此任一运行态工作台必有唯一匹配记录且绑定真值。
4. 托管升级守恒：`embeddedRoute + baseSubdir` 升级为 `standaloneService + externalRepo` 时，`workbenchId`、`domainId`、`domainOwnerAgentId` 与安全内核（引用模式交换、控制面字节上界 ≤4096、Fail-Closed）逐字段守恒；升级在受保护端口、被占用端口或无账本审批时被拒。

**前提**：端口/摘要/提交均为 Nat 抽象占位；账本纪律以有限列表谓词建模；运行态身份唯一由上游幂等派生器（`Provisioning Contract`）保证；授权来自可信身份边界。

**反例**：core 端口上的 standalone 被拒；无账本审批被拒；未分配端口的 standalone 被拒；两域共享 businessKey 碰撞；同域第二 owner 破坏绑定；账本重复条目破坏唯一性；未合入 main 的提交破坏真值绑定；三类端口/审批不合规的升级被拒。反例保留在模型中作为边界证据。

**边界**：纯模型切片，不证明任何具体部署、调度器或反向代理实现（R3 未主张）；运行语义、并发与存储故障不在模型内。
