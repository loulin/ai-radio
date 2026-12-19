# AI Radio 系统架构设计

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

## 1. 总体拓扑

系统采用 **控制面与媒体/推理面分离** 的双服务模块化架构，配合独立的 PostgreSQL 持久化存储与可替换的音频资产存储层：

- **控制面 (`service` — NestJS + TypeScript + PostgreSQL/MikroORM)**：承担全系统唯一业务事实源（Single Source of Truth），负责房间状态机（`Radio Director`）、生成调度器（`Generation Scheduler`）、点歌与历史曲库管理、缓存匹配、配额淘汰、匿名会话限流、REST API 与 WebSocket 状态广播。
- **媒体与推理面 (`media-worker` — Python + FastAPI/asyncio)**：承担高实时性音频与模型计算任务，负责 `Live Gateway`（浏览器语音接入、VAD/打断检测、Live API 供应商适配）、`Audio Mixer`（DJ 语音与音乐流实时混音、ducking、交叉淡化与单次混音广播）、以及 `ACE Music Worker`（调用本地 ACE Music 模型生成音乐并转码为 Opus/AAC）。
- **Web 客户端 (`web` — TypeScript + Vite/React)**：通过 HTTP/WebSocket 与 NestJS 控制面通信获取状态和发起点歌，通过 WebRTC/WebSocket 音频流与 Python 媒体网关交互收听节目流及举手连麦。

```mermaid
flowchart TB
    subgraph Client["Web 前端 (web)"]
        UI["点歌 / 队列 / 历史 UI"]
        Player["节目流播放器 (下行音频)"]
        Mic["举手连麦采集 (上行语音)"]
    end

    subgraph ControlPlane["控制面: NestJS Service (service)"]
        API["REST API & WS State Gateway"]
        Director["Radio Director\n(房间单写者状态机)"]
        Scheduler["Generation Scheduler\n(公平队列 / ETA / 租约)"]
        CacheMgr["Track Cache & Quota Manager\n(检索 / 热池 / 淘汰)"]
        PG[("PostgreSQL\n(MikroORM 权威存储)")]
    end

    subgraph MediaPlane["媒体与推理面: Python Worker (media-worker)"]
        LiveGW["Live Gateway\n(连麦锁校验 / VAD / 打断 / 供应商适配)"]
        LiveAPI(("External Live API\nAI DJ 听说 + Tool Calling"))
        Mixer["Audio Mixer\n(单次混音 / Ducking / Crossfade / 扇出)"]
        ACEWorker["ACE Music Worker\n(生成 + FFmpeg Opus/AAC 转码)"]
    end

    Storage[("Audio Object Store\n(本地目录 / 后续 S3-OSS)")]

    UI <-->|"REST + WS 状态"| API
    API <--> Director
    API <--> Scheduler
    API <--> CacheMgr
    Director <--> PG
    Scheduler <--> PG
    CacheMgr <--> PG

    Mic -->|"仅人声上行 (无音乐回送)"| LiveGW
    LiveGW <-->|"双向语音 + Tool Call"| LiveAPI
    LiveGW -->|"Tool 转发 (HTTP/WS)"| API
    LiveGW -->|"DJ 语音 PCM"| Mixer
    Director -->|"播放指令 / 切歌 / Ducking 指令"| Mixer
    Mixer -->|"单一混音节目流扇出"| Player

    Scheduler -->|"任务派发 / 租约 / 心跳"| ACEWorker
    ACEWorker -->|"写入成曲 (storage_key)"| Storage
    ACEWorker -->|"完成回调 + 实测耗时"| Scheduler
    Mixer -->|"读取音频 (storage_key)"| Storage
```

## 2. 核心模块职责边界

### 2.1 控制面模块（NestJS）

1. **Radio Director（房间单写者状态机）**
   - 每个 `Room` 的播放状态（当前曲、下一首、播放状态、连麦锁持有者）由 `Radio Director` 串行裁决。
   - 所有状态写入在 PostgreSQL 短事务内配合 `LockMode.PESSIMISTIC_WRITE` 完成；持锁期间不发起任何外部 HTTP、媒体网关或存储 I/O。
   - 当生成完成、曲目即将结束或用户执行 `skip`/`pause`/`resume` 时，由 `Radio Director` 计算下一次播放指令并下发给 `Audio Mixer`，同时通过 WebSocket 广播最新房间快照。

2. **Generation Scheduler（生成调度器）**
   - 维护公平排队顺序：互动点歌优先于电台自动补歌；同类请求按 FIFO 排序。
   - 管理 Worker 租约（lease）、心跳续约与超时回收，防止 Worker 崩溃导致任务永久卡死在 `generating`。
   - 基于 Worker 上报的 `audio_seconds / wall_seconds` 实测吞吐率滑动校准队列中所有待生成请求的实时 ETA。

3. **Track Cache & Quota Manager（缓存与淘汰管理器）**
   - 维护热池（`HotPool`）保护规则与历史池（`HistoryPool`）淘汰策略。
   - 为点歌提供精确哈希命中与风格标签/文本相似度检索，驱动缓存直出与 `old_first` 旧歌兜底。
   - 按全局上限与电台上限周期性巡检，仅回收音频二进制文件而永久保留曲目元数据。

4. **REST API & WS State Gateway**
   - 面向 Web 端提供 REST 接口和房间状态 WebSocket 推送。
   - 面向 Python `Live Gateway` 提供内部工具执行入口，集中执行参数校验、匿名会话频控、并发限制与幂等去重，不信任 Live 模型直接发起无限制生成。

### 2.2 媒体与推理面模块（Python）

1. **Live Gateway（实时语音网关）**
   - 维护浏览器连麦上行音频通道与 Live API 实时会话；v1 默认通过 `MOSSLiveProviderAdapter` 接入 **MOSS-Live 1.1**（`wss://api.mosi.cn/v1/realtime?model=moss-live-1.1`），默认 DJ 音色为「暖暖」，详见[MOSS-Live 1.1 接入与实时协议规范](./moss-live-integration.md)。
   - 接入前必须向 NestJS 控制面校验 `mic_lease_token`，确保同一房间同时仅 1 名听众向 Live API 发送语音。
   - 执行回声隔离策略：**仅将用户麦克风 `16 kHz` 单声道 PCM16 纯人声上行送入 Live API（无人连麦时发静音帧维持时钟），严禁将节目音乐混音流回送给 Live API**，避免 AI DJ 将歌声误判为听众说话。
   - 处理语义判停与打断（barge-in）：收到 `response.audio.stop` 时立即通知 `Audio Mixer` 清空 DJ 播放缓冲并回传 `playback.stopped`（含已播毫秒数），支持自然打断与续说。
   - 负责 24 小时会话保活：利用 MOSS-Live 1.1 语音待机（`idle_timeout_s`）降低空闲成本，并在单次连接达到 60 分钟上限前（`52–58` 分钟空闲窗口）执行无感重连轮换。
   - 通过 `LiveProviderAdapter` 抽象层隔离具体 Live API 供应商，统一音频帧格式、工具声明、主动播报与工具回调协议。

2. **Audio Mixer（节目流混音器与扇出）**
   - 作为公共电台的单一混音总线，将 `Track` 音乐流与 `Live Gateway` 下发的 DJ 语音流（MOSS-Live 1.1 输出 `48 kHz` 单声道 PCM16）混合为唯一一条实时节目音频流，再向房间内所有 Web 听众扇出（单房间只混音一次）。
   - 向 `Live Gateway` 回传 DJ 音频块播放完成事件（`playback.chunk.completed` / `playback.completed` / `playback.stopped`），驱动 MOSS-Live 1.1 的精确播报进度感知。
   - **自动 Ducking**：当 DJ 说话或连麦听众发言时，音乐轨道在 `200ms` 内平滑衰减至 `-14 dB`；发言结束并静默 `500ms` 后在 `600ms` 内平滑恢复至 `0 dB`。
   - **自然曲尾与曲间停顿**：曲目完整播放到自然结尾，不提前截断、不与下一首重叠；随后静音 `TRACK_GAP_MS`（默认 `2000ms`）作为换歌呼吸感，再开始已预解码的下一首。`track_ended` 在停顿结束、下一首真正开始时才上报控制面，保证界面进度与音频同步；若下一首未就绪且策略为 `wait`，则等待控制面指令并触发 DJ 主动播报撑场。手动切歌（`skip`）不等待曲间停顿，仍以约 `0.5s` 的快速淡入淡出即时响应。

3. **ACE Music Worker（音乐生成与转码器）**
   - 独立常驻进程，通过控制面租约接口拉取待生成任务，单 GPU 默认并发度为 `1`（避免显存争抢和吞吐抖动）。
   - 调用本地 ACE Music 推理引擎生成原始 float32 WAV/PCM 音频，随后使用 FFmpeg 转码压缩为 `Opus 128kbps`（`.ogg` / `.webm`）或 `AAC 128kbps`（`.m4a`），3 分钟成曲体积约 `2–3 MB`。
   - 写入音频存储层获取 `storage_key` 后立即清理临时 float32 文件，向控制面汇报成曲元数据、实际曲长与生成耗时。

## 3. 关键架构不变量（第一天即保留的边界）

1. **权威状态全部落 PostgreSQL**：房间在播状态、播放队列、生成队列、成曲元数据与淘汰状态均以 PostgreSQL 为唯一事实源；Python 媒体面进程重启后可从控制面拉取房间快照恢复播出。
2. **音频资产按 `storage_key` 引用**：数据库与所有接口仅存储逻辑 `storage_key`（例如 `tracks/<station_id>/<track_id>.opus`）及 `storage_driver`（`local` / `s3`），不暴露宿主机绝对路径；v1 实现 `LocalDiskAudioStore`，后续切换对象存储无需修改业务层。
3. **跨服务通信显式版本化契约**：Python 媒体面不直接连接 PostgreSQL 写表，所有状态变更与任务租约更新均通过 `/internal/v1/*` 内部接口经由 NestJS 控制面完成，确保单写者与 MikroORM 事务边界不被破坏。
4. **Live 模型能力受控**：Live Agent 仅持有精简工具集，所有工具调用均附带房间实时上下文并经过控制面频控与状态校验。
5. **外部依赖 Fail-Fast 与降级**：
   - Live API 断开时，电台音乐播放与文字点歌不受影响，继续按队列和历史池 24 小时播出；
   - ACE Music Worker 离线或超时时，任务按重试策略重新入队或标记 `failed`，同时允许听众继续收听历史池缓存曲目。

## 4. 演进路线（边界保持不变）

| 阶段 | 部署形态 | 基础设施升级点 |
| :--- | :--- | :--- |
| **v1（单机模块化双服务）** | 单节点本地运行（开发机或服务器）：1 个 NestJS 进程 + 1 个 Python Media/ACE Worker + PostgreSQL + 本地目录存储 | 复用 `playground` 现有 `infra-platform` PostgreSQL 网络 |
| **v2（小规模多房间）** | 多 Room 实例 + 多 ACE Worker + 独立 Media Gateway；引入 Redis Pub/Sub 做跨实例 WS 广播 | 接入 `platform/iam` 实现用户级配额与收藏 |
| **v3（大规模分发）** | GPU Worker 弹性池 + S3/OSS 对象存储 + HLS/LL-HLS 或 WebRTC SFU 边缘扇出 + ACE 流式 PCM 快速通道 | 按房间类型支持私享房限额与计费 |
