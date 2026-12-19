# Midnight FM 文档索引

**状态：2026-12-19，对应 lean-launch 实现。** Midnight FM 是海外精简上线的 AI 生成深夜直播电台：没有账号，一座共享且严格直播的电台，客户端以 `On Air` / `Request` / `Library` 为中心。lean-launch 产品事实以已挂载的源码为准：`service/src/modules/launch/`、`web/src/launch/`、`app/lib/src/core/launch/` 与 `app/lib/src/features/launch/`。

## 1. lean-launch 产品与交互

| 文档 | 内容 |
| :--- | :--- |
| [产品需求规格书（PRD）](./product/prd.md) | lean-launch 产品的定位、范围、核心流程、状态与验收口径。 |
| [交互规范](./product/interaction-spec.md) | 当前 Web / Flutter 的界面结构、控件、状态、文案与交互不变量。 |
| [内容与政策](./product/content-and-policy.md) | AI 生成标识、点歌内容边界、举报与下架、隐私 / 条款 / 支持渠道及数据边界。 |

## 2. 移动端（当前）

移动端入口：[Midnight FM Flutter App 文档](./mobile/README.md)。

| 文档 | 内容 |
| :--- | :--- |
| [架构](./mobile/architecture.md) | 分层、状态所有权、时间轴播放链路与平台接入。 |
| [UI 设计规范](./mobile/ui-spec.md) | 当前 Flutter 界面的视觉、token、三 Tab 壳层、三屏与文案系统。 |
| [UX 规范](./mobile/ux-spec.md) | 信息架构、入口与门流程、严格直播状态模型与交互流程。 |
| [技术方案](./mobile/technical-plan.md) | 依赖、接口、工程目录与验收命令。 |
| [QA 计划](./mobile/qa-plan.md) | 测试分层、状态矩阵与发布质量门槛。 |
| [App Store 提交核对](./mobile/app-store-submission.md) | iPhone 构建身份、App Privacy 答案、审核备注、出口合规与提审前人工门禁。 |

## 3. 视觉与体验（当前）

| 文档 | 内容 |
| :--- | :--- |
| [Midnight FM 视觉系统](./design/midnight-fm-visual-system.md) | lean-launch 的表面、色彩、字体、氛围资产、屏幕构成与动效原则。 |

## 4. 历史设计附录（pre-lean-launch，不属于 lean-launch 产品）

以下文档描述的是**已退役的对话式 AI 主播 / PCM / 房间设计**，每个文件顶部都带有历史设计横幅。它们仅用于理解旧方案的背景，**不得作为 lean-launch 产品的描述、实现依据或验收标准**。当前替代文档见上方第 1–3 节。

| 历史文档 | 旧主题（不要当作当前行为） |
| :--- | :--- |
| [系统架构设计](./architecture/system-architecture.md) | NestJS 控制面 + Python 媒体面、实时 PCM 混音、WebSocket 广播与房间拓扑。 |
| [领域模型、状态机与数据设计](./architecture/domain-and-data-model.md) | 旧 `Room` / `SongRequest` 状态机、生成队列、ETA 与缓存淘汰。 |
| [实时通信与工具接口契约](./architecture/realtime-and-tool-contracts.md) | 旧 `/api/v1/rooms/:slug/*` REST、WebSocket 房间事件、Live Agent Tool 与内部控制面契约。 |
| [MOSS-Live 1.1 接入与实时协议规范](./architecture/moss-live-integration.md) | MOSS-Live 1.1 语音握手、音频帧与工具调用；当前未启用。 |
| [私人房间实验设计与演进规划](./architecture/private-room-design.md) | 1v1 私享电台；当前未启用。 |
| [曲目标题与可选歌词生成规范](./architecture/track-copy-generation.md) | 旧文本模型标题 / 歌词生成链路。 |
| [ADR-001：控制面与媒体面拆分选型](./architecture/adr-001-tech-stack.md) | 双服务拆分的历史决策记录。 |
| [PostgreSQL Schema 蓝图](./architecture/database-schema.sql) | 旧数据模型参考 DDL，未加横幅；当前 schema 事实源是 `service/src/migrations/`。 |
| [MVP 开发与验收计划](./development/mvp-plan.md) | 旧 M1–M4 里程碑与验收计划。 |
| [端到端验收测试方案](./development/e2e-test-plan.md) | 旧房间 / PCM / 连麦验收脚本与用例。 |
| [容器化开发环境](./development/container-dev.md) | 旧容器拓扑与端口说明。 |
| [浏览器 WebGPU 生成 ACE-Step 1.5 调研](./research/browser-webgpu-ace-step.md) | 未实现的浏览器 WebGPU 生成调研。 |

## 5. 相关入口

- [产品顶层 README（English）](../README.md) · [产品顶层 README（简体中文）](../README.zh-CN.md)
- [Flutter App README](../app/README.md)
- [ASSETS.md](../app/ASSETS.md) — 字体、背景与媒体封面来源说明。

## 6. 维护约定

- “当前”文档描述已挂载的 lean-launch 客户端与控制面 `/v1` 接口；旧房间接口、旧屏幕和默认关闭的 flags 不得写入当前行为。
- 若文档与源码不一致，以 `service/src/modules/launch/`、`web/src/launch/`、`app/lib/src/core/launch/`、`app/lib/src/features/launch/` 以及 `service/src/migrations/` 为准，并更新文档。
- 产品界面文案必须与代码一致并保持英文；说明文字使用简体中文。
- 历史设计文档只在顶部保留历史横幅，仅作背景参考，不随 lean-launch 产品维护。

## 7. 跨机器阅读约定

- **「本设备」**指听众正在使用的手机或浏览器（Liked、Recent、播放状态、缓存的归属），不是开发者的电脑或签出的工作区。
- **「lean-launch 实现」**指 2026-12-19 的仓库快照。只有「当前曲目」「当前直播点」「当前 offset」等是在描述运行时状态；其余状态/数量/验证结论请按文首日期和源码核对。
- 测试数量、截图、设备记录是当天快照的观测值，不代表其他开发机一定通过；请按各自文档中的命令重新运行。2026-12-19 的设备验证属于内部记录，**未随仓库分发**，任何 clone 都拿不到；需按 `docs/mobile/qa-plan.md` 的矩阵重新执行后填写结果。
- 文档引用路径一律相对仓库或源码文件；不要依赖作者的临时目录、会话记录或机器路径。
