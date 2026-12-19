# 领域模型、状态机与数据设计

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 AI Radio 的领域状态机、公平队列与 ETA 校准模型、缓存与存储淘汰策略以及 PostgreSQL 持久化模型。控制面采用 NestJS + PostgreSQL + MikroORM。

## 1. 状态机设计

### 1.1 点歌单状态机 (`SongRequest.status`)

```mermaid
stateDiagram-v2
    [*] --> queued : 提交点歌（未命中精确缓存）
    queued --> generating : ACE Worker 抢占租约
    queued --> cancelled : 用户取消 / 房间清理
    generating --> ready : 生成、转码并写入 Track 成功
    generating --> queued : Worker 租约超时且重试次数未耗尽
    generating --> failed : 推理失败且超过最大重试次数
    ready --> playing : Radio Director 切入播出
    ready --> cancelled : 播放前取消
    playing --> played : 播放结束或被跳过
```

合法状态与转移约束：
- `queued`：已通过频控校验并入生成队列；可被用户取消（`cancelled`）或被调度器分配给 Worker（`generating`）。
- `generating`：已绑定 `worker_id` 与 `lease_expires_at`；仅当租约过期且 `attempt_count < max_attempts`（默认 `2`）时回退 `queued`，否则转入 `failed`。
- `ready`：关联的 `Track` 已持久化且音频可用，已自动或按规则排入 `PlayQueue` 等待播出。
- `playing`：当前正在房间内播出；仅允许由 `Radio Director` 单写者推进。
- `played` / `cancelled` / `failed`：终态，不再发生状态迁移。
- **精确缓存命中路径**：若点歌请求与现有可用 `Track` 的规范化参数哈希完全一致，不创建新的生成任务，直接将其排入 `PlayQueue` 或返回缓存复用结果。

### 1.2 房间播放状态机 (`Room.playback_state`)

| 状态 | 含义 | 允许触发转移的事件 |
| :--- | :--- | :--- |
| `idle` | 房间已初始化但尚未开始播出 | 首曲入队或启动电台 → `playing` |
| `playing` | 正在正常播出 `current_track_id` | 曲末且有下一首 → `playing`（切换曲目）；曲末且策略为 `wait` 无下一首 → `dj_holding`；收到 `pause` → `paused` |
| `dj_holding` | 当前曲目已播完，新歌尚未就绪，由 AI DJ 撑场 | 目标新歌变为 `ready` 或听众改为 `old_first` → `playing`；收到 `pause` → `paused` |
| `paused` | 房间播放暂停 | 收到 `resume` → `playing`（若有曲目）或 `dj_holding` |

### 1.3 连麦锁状态 (`Room.mic_holder_session_id`)

- 房间级互斥字段：`mic_holder_session_id` + `mic_lease_expires_at`。
- 申请连麦在 PostgreSQL 短事务内以 `LockMode.PESSIMISTIC_WRITE` 锁定目标 `Room` 行：仅当 `mic_holder_session_id IS NULL` 或 `mic_lease_expires_at <= now()` 时授予新会话，并签发短期 `mic_lease_token`（默认 `90s`）。
- 连麦者主动释放、静音超时（`20s`）或租约到期时清空 `mic_holder_session_id` 并广播 `room.mic_changed` 事件。

## 2. 生成队列、优先级与 ETA 校准

### 2.1 优先级与公平排队

生成队列按 `(priority DESC, created_at ASC)` 排序：

| 请求来源 (`source_type`) | 优先级 (`priority`) | 规则说明 |
| :--- | :--- | :--- |
| 缓存旧歌兜底 / 历史重播 | 不入生成队列 | 直接进入 `PlayQueue`，立即可用 |
| 听众互动点歌（语音 / 文字） | `100` | 同优先级按到达时间 FIFO；每个 `client_session_id` 同时最多持有 **1 条** `queued` 或 `generating` 请求 |
| 过期曲目原配方再生 | `80` | 音频已淘汰的旧歌按原元数据重生成，同样受单会话并发上限约束 |
| 电台自动补歌 / 预生成 | `10` | 仅当房间活跃生成队列长度 `< 1` 且历史池近期未播曲目不足时生成至多 **1 条**，不抢占互动点歌算力 |

### 2.2 基于实测吞吐率的动态 ETA 校准

不依赖静态粗估，系统维护每个活跃 Worker（或模型规格）的实时吞吐率指标 `throughput_ratio`（单位：`audio_seconds / wall_seconds`，即每 1 秒挂钟时间可产出的成曲音频秒数）：

- **冷启动基准**：默认按当前目标硬件（Apple M5 Max，单路实测约 `3.0x` 实时，保守安全余量 `2.0x`）初始化 `throughput_ratio = 2.0`。
- **滑动校准**：每次生成完成时计算当次实测速率 $r_{\text{actual}} = \frac{\text{actual\_duration\_sec}}{\text{generation\_wall\_sec}}$，以指数加权移动平均更新：
  $$r_{\text{new}} = 0.7 \cdot r_{\text{old}} + 0.3 \cdot r_{\text{actual}}$$
- **单请求 ETA 计算**：对于排在队列第 $k$ 位、目标时长为 $D_k$ 秒的请求，加上固定转码/落盘开销 $T_{\text{overhead}}$（默认 `5s`）：
  $$\text{ETA}_k = T_{\text{running\_remaining}} + \sum_{i=1}^{k} \left( \frac{D_i}{r} + T_{\text{overhead}} \right)$$
  其中 $T_{\text{running\_remaining}}$ 为当前正在 `generating` 任务的预计剩余时间（不小于 `3s`）。
- 每次任务入队、状态变更、心跳更新或完成后重算队列 ETA，并通过 WebSocket 推送增量更新。

## 3. 缓存检索、热池保护与历史池淘汰

### 3.1 缓存检索与复用

- **精确命中**：对 `(station_id, normalized_prompt, normalized_lyrics, vocal_style, language, duration_bucket, optional_bpm, optional_musical_key)` 计算 SHA-256 `spec_hash`。若存在 `audio_status = 'available'` 的同哈希 `Track`，直接命中复用；带显式 `requested_title` 或 `lyrics_mode=generate` 的提交跳过命中（避免错误复用旧歌名/旧歌词）。
- **相似旧歌推荐（用于 `old_first`）**：在同 `station_id` 且 `audio_status = 'available'` 的曲库中，综合风格标签交集、语言一致、人声类型匹配与全文检索（PostgreSQL `pg_trgm` / `tsvector`）按相关性排序，并排除最近 5 首刚播过的曲目，返回 Top 3 候选，由首条作为默认兜底曲。

### 3.2 双池存储与额度上限

所有成曲音频以逻辑 `storage_key` 存储（Opus 128kbps，3 分钟约 `2–3 MB`），受两级额度控制（v1 无用户系统，保留 `session` 维度软限额字段以便后续平滑升级用户配额）：

| 额度维度 | 默认首数上限 | 默认容量上限 | 预警水位（触发淘汰） | 硬上限（暂停新生成） |
| :--- | :--- | :--- | :--- | :--- |
| **电台级 (`station`)** | `1000` 首可用音频 | `8 GiB` | `85%` | `95%` |
| **全局级 (`global`)** | `1000` 首可用音频 | `8 GiB` | `85%` | `95%` |

曲目数达到上限时立即触发回收（默认预留 1 个槽位）；容量水位按上表的 85% / 95% 控制。自动淘汰只作用于有生成谱系（`song_requests.result_track_id`）的曲目；策展导入的曲目保持受保护。

### 3.3 永不淘汰集合（热池 `HotPool`）与淘汰顺序

满足以下任一条件的 `Track` 属于热池，**严禁淘汰其音频文件**：
1. 正在任意房间播放（`Room.current_track_id`）；
2. 位于任意房间的 `PlayQueue`（状态为 `queued` 或 `playing`）；
3. 关联的 `SongRequest` 处于 `queued`、`generating` 或 `ready`；
4. 已被标记固定收藏（`Track.is_pinned = true`）。

超出预警水位时，后台淘汰任务从非热池的历史池回收，按生成顺序优先淘汰最旧的音频（`track_no ASC` / 最早 `created_at` 优先），让可用缓存始终跟随最近生成的曲目。若媒体服务删除音频失败，则保留该曲目的 `available` 状态并跳过，等待下次淘汰重试，避免出现“已标记归档但文件仍占用空间”的情况。

**删音频留元数据原则**：
- 淘汰动作仅删除 `AudioStore` 中对应的二进制文件，随后在 PostgreSQL 中将 `Track.audio_status` 更新为 `evicted`、`audio_size_bytes = 0`、`evicted_at = now()`，保留 `title`、`caption`、`lyrics`、`vocal_style`、`language`、`duration_sec`、`bpm`、`musical_key`、`generation_params`、`seed` 等全部配方元数据。
- 听众点播 `evicted` 曲目时，系统按原配方和 `seed` 创建一条 `source_type = 'regenerate'` 的 `SongRequest`，完成后回填新 `storage_key` 并将 `audio_status` 恢复为 `available`。

## 4. PostgreSQL 数据模型（MikroORM 持久化基线）

控制面使用独立 PostgreSQL 数据库（默认 `ai_radio`），所有实体位于 `service/src/modules/*/infrastructure/entities/`，通过唯一 `MikroOrmModule.forRootAsync` 配置注册，并由 MikroORM CLI 统一管理迁移。

核心表清单（完整 DDL 见 [database-schema.sql](./database-schema.sql)）：

| 表名 | 职责 | 关键字段与约束 |
| :--- | :--- | :--- |
| `stations` | 电台配置 | `id`, `slug` (UNIQUE), `name`, `dj_persona`, `dj_voice`, `music_dna_json`, `default_bpm`, `default_key`, `default_duration_sec`, `max_tracks`, `max_storage_bytes` |
| `rooms` | 直播房间权威状态 | `id`, `station_id` (FK), `slug` (UNIQUE), `mode` (`public`/`private`), `playback_state`, `current_track_id` (FK), `current_play_queue_item_id`, `playback_started_at`, `mic_holder_session_id`, `mic_lease_expires_at`, `version` |
| `tracks` | 成曲元数据与音频资产 | `id`, `track_no`（按创建顺序递增的曲目编号）, `station_id` (FK), `spec_hash`, `title`, `caption`, `lyrics`, `vocal_style`, `language`, `duration_sec`, `bpm`, `musical_key`, `seed`, `generation_params_json`, `storage_driver`, `storage_key`, `audio_codec`, `audio_size_bytes`, `audio_status` (`pending`/`available`/`evicted`), `is_pinned`, `play_count`, `last_played_at`, `evicted_at` |
| `song_requests` | 点歌单与生成队列 | `id`, `room_id` (FK), `station_id` (FK), `requester_session_id`, `source_type` (`voice`/`text`/`regenerate`/`autofill`), `prompt`, `lyrics`, `requested_title`, `lyrics_mode` (`default`/`generate`/`none`), `target_bpm`, `target_musical_key`, `vocal_style`, `language`, `target_duration_sec`, `wait_policy` (`wait`/`old_first`), `status`, `priority`, `eta_seconds`, `matched_track_id` (FK), `result_track_id` (FK), `worker_id`, `lease_expires_at`, `attempt_count`, `error_code`, `idempotency_key` (UNIQUE) |
| `play_queue_items` | 房间播放队列 | `id`, `room_id` (FK), `track_id` (FK), `song_request_id` (FK, nullable), `item_type` (`requested`/`cached_fallback`/`replay`/`autofill`), `status` (`queued`/`playing`/`played`/`skipped`), `position`, `enqueued_by_session_id`, `started_at`, `ended_at` |
| `worker_metrics` | ACE Worker 吞吐与心跳 | `worker_id` (PK), `model_name`, `status` (`online`/`busy`/`offline`), `throughput_ratio`, `last_heartbeat_at`, `active_request_id` |

### 并发与事务规范
- `Room` 状态与 `PlayQueue` 顺序变更必须在同一 `em.transactional` 短事务内对 `rooms` 行加 `LockMode.PESSIMISTIC_WRITE` 锁。
- `ACE Music Worker` 拉取任务使用 `SELECT ... FOR UPDATE SKIP LOCKED`（封装于 `SongRequestRepository` 内），保证多 Worker 扩展时不出现重复领单。
- 持数据库事务锁期间严禁调用 Live Gateway、Audio Mixer HTTP 接口或执行本地/对象存储文件读写。
