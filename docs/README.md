# AI Radio（24 小时对话式 AI 电台）文档中心

本文档中心定义 **AI Radio** 的产品需求、系统架构、数据模型、实时与工具契约及研发计划。

所有主文档采用终态视角客观陈述系统设计与工程基线。

## 1. 产品定位与 v1 范围

AI Radio 是一个 **24 小时在线的对话式 AI 电台**：点歌作为电台内的异步请求队列运行，Live 语音作为控制电台的实时交互入口。音频生成、节目播放与实时语音对话三者解耦，保证节目流持续有声并具备横向扩展能力。

| 维度 | v1 基线范围 | 后续演进方向（非 v1） |
| :--- | :--- | :--- |
| **产品形态** | 公共电台（单房间 1 名 AI DJ 面向多听众，共享同一条节目流） | 私享点歌房（1v1 独立会话与配额计费） |
| **用户与鉴权** | 无用户系统；以 Web / App 的匿名 `client_session_id` 标识听众并执行限流 | 接入 `platform/iam` 与 `platform/authz` |
| **交互入口** | Web 网页端与 Flutter App（iOS / Android）：文字点歌、队列与 ETA 查看、历史曲库重播、举手连麦（一次一人说话） | 多房间频道切换 |
| **后端架构** | NestJS 控制面（PostgreSQL + MikroORM）+ Python 媒体与 ACE Music Worker | 多 GPU Worker 池、对象存储、HLS/WebRTC SFU 扇出 |
| **生成加速** | 整曲生成完成后转码入库并调度播放 | ACE Music 流式 PCM 边生成边播快速通道 |

## 2. 统一领域术语表

| 中文术语 | 英文/代码标识 | 定义与约束 |
| :--- | :--- | :--- |
| **电台** | `Station` | 定义 AI DJ 人格、音色、音乐风格 DNA 以及默认 BPM、调式与曲长的配置实体 |
| **房间 / 频道** | `Room` | 绑定单个 `Station` 的正在直播实例；全系统对同一 `Room` 仅存在唯一状态写者（`Radio Director`） |
| **点歌单** | `SongRequest` | 用户的自然语言点歌需求、生成歌词、声学参数、等待策略、状态与实时 ETA 的权威记录 |
| **成曲** | `Track` | 已生成并持久化的音乐资产，包含元数据（caption、lyrics、参数、seed）与可独立回收的音频存储 key |
| **播放队列** | `PlayQueue` | 决定房间当前与后续播放序列的调度队列，与生成队列完全解耦 |
| **生成队列** | `GenerationQueue` | 决定待生成 `SongRequest` 的执行优先级、公平排队顺序与 Worker 租约分配的任务队列 |
| **等待策略** | `WaitPolicy` | 用户点歌后在成曲就绪前的播放偏好：`wait`（等待新歌，由 DJ 撑场）或 `old_first`（先播缓存旧歌） |
| **热池** | `HotPool` | 正在播放、下一首待播、生成中以及被固定（pinned）的音频资产集合，受保护永不淘汰 |
| **历史池** | `HistoryPool` | 可供重播、兜底和检索的同电台历史成曲集合，受首数与存储字节双上限约束并按规则淘汰音频文件 |
| **实时语音入口** | `Live Gateway` | 负责浏览器 / App 上行语音接入、连麦权限控制、VAD/打断检测与 Live API 双向音频桥接的媒体网关 |

## 3. 文档地图与阅读顺序

### 3.1 产品与交互 (`docs/product/`)
1. **[产品需求规格书 (PRD)](./product/prd.md)**：公共电台核心流程、点歌与等待策略、连麦规则、Web 端页面与交互规范、非功能需求。

### 3.2 系统架构与契约 (`docs/architecture/`)
2. **[系统架构设计](./architecture/system-architecture.md)**：NestJS 控制面与 Python 媒体/ACE Worker 职责边界、音频混音与回声隔离、存储 key 抽象、Live 供应商适配层与扩展拓扑。
3. **[MOSS-Live 1.1 接入与实时协议规范](./architecture/moss-live-integration.md)**：默认音色（暖暖）与预置音色表、WSS 握手时序、`tagged-v1` 音频帧格式、播报进度回传、应用侧主动播报、语音待机与 60 分钟无感轮换。
4. **[领域模型、状态机与数据设计](./architecture/domain-and-data-model.md)**：`SongRequest` 与 `Room` 状态机、公平排队与 ETA 校准模型、缓存检索与淘汰策略、PostgreSQL / MikroORM 数据表设计。
5. **[PostgreSQL Schema 蓝图](./architecture/database-schema.sql)**：对应数据模型的参考 SQL DDL（生产迁移由 MikroORM CLI 生成与校验）。
6. **[实时通信与工具接口契约](./architecture/realtime-and-tool-contracts.md)**：Web REST API、WebSocket 状态协议、Live Agent Tool 定义及控制面 ↔ Python Worker 内部契约。
7. **[曲目标题与可选歌词生成规范](./architecture/track-copy-generation.md)**：OpenAI 兼容文本模型接入、随机锚点与动态禁用词去重机制、自动电台不生成歌词的边界及按需歌词容错策略。
8. **[私人房间实验设计与演进规划](./architecture/private-room-design.md)**：1v1 独享电台实验期 MVP（匿名建房、曲库复用、全语音声场控制、按需 Live 建连与静默释放）及后续陪伴与商业化演进路线。
9. **[ADR-001：控制面与媒体面拆分选型](./architecture/adr-001-tech-stack.md)**：NestJS 控制面 + PostgreSQL/MikroORM + Python 媒体/ACE Worker 架构决策记录。

### 3.3 研发与测试 (`docs/development/`)
10. **[MVP 开发与验收计划](./development/mvp-plan.md)**：仓库目录规划、M1–M4 里程碑拆解及各阶段运行态验收标准。
11. **[端到端测试计划](./development/e2e-test-plan.md)**：health、房间状态、WS、点歌限流、生成→播放、PCM、暂停恢复、麦克风租约、并发与 soak 的验收口径。
12. **[容器化开发环境](./development/container-dev.md)**：PostgreSQL + 控制面 + Web 的 Compose 拓扑、端口、镜像、媒体面留在宿主机的约束与常见故障。

### 3.4 移动端 (`docs/mobile/`)
13. **[Midnight FM Flutter App 文档入口](./mobile/README.md)**：架构设计、技术方案、UI/UX 规范、Golden 基线与 QA 计划。

### 3.5 视觉与体验 (`docs/design/`)
14. **[Midnight FM — The Quiet Frequency 视觉与交互规范](./design/midnight-fm-visual-system.md)**：四态体验、1440×900 设计基线、色彩 / 字体 / 摄影 / 玻璃材质规范、声波与触控 / 键盘交互、素材来源。

### 3.6 调研 (`docs/research/`)
15. **[浏览器 WebGPU 生成 ACE-Step 1.5：与 AI Radio 的结合调研](./research/browser-webgpu-ace-step.md)**：Songpress Studio / Diffusers.js 的事实、与服务端 ACE Music 的差异，以及可选的浏览器本机生成通道、能力探测与回退方案。
