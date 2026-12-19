# 实时通信与工具接口契约

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 AI Radio 的四类接口边界：Web REST API、WebSocket 房间状态事件、Live Agent Tool 契约，以及 NestJS 控制面 ↔ Python 媒体/ACE Worker 内部契约。

所有匿名 Web 请求均在请求头携带前端本地生成的 `X-Client-Session-Id`（UUID v4），用于限流、单并发点歌保护与连麦锁归属，不引入用户鉴权体系。错误响应统一采用 RFC 9457 `application/problem+json` 格式。

## 1. Web 控制面 REST API (`/api/v1`)

| 方法 | 路径 | 说明 |
| :--- | :--- | :--- |
| `GET` | `/api/v1/rooms/:roomSlug/state` | 获取房间完整快照：电台信息、当前在播曲目及进度、下一首、`PlayQueue`、`GenerationQueue`（含 ETA）、连麦锁状态、在线听众数 |
| `POST` | `/api/v1/rooms/:roomSlug/requests` | 提交文字点歌（支持 `Idempotency-Key`）；可选字段：`title`（听众指定歌名，≤160 字）、`lyrics`、`lyrics_mode` (`default\|generate\|none`)、`vocal_style`、`language`、`target_duration_sec`、`bpm` (40–220)、`musical_key`。若命中精确缓存直接返回复用曲目，否则返回 `request_id`、`queue_position`、`eta_seconds` 与 `similar_tracks` |
| `PATCH` | `/api/v1/rooms/:roomSlug/requests/:requestId/wait-policy` | 更新点歌等待策略：`{"wait_policy": "wait" \| "old_first", "fallback_track_id"?: "..."}` |
| `DELETE` | `/api/v1/rooms/:roomSlug/requests/:requestId` | 取消本人会话仍处于 `queued` 状态的点歌 |
| `GET` | `/api/v1/rooms/:roomSlug/tracks` | 分页查询本电台历史曲库（支持 `q` 关键词、`audio_status=available\|evicted`、`pinned` 筛选） |
| `POST` | `/api/v1/rooms/:roomSlug/play-cached` | 立即插队或排队播放历史可用曲目（`track_id` 或 `query`），不进入生成队列 |
| `POST` | `/api/v1/rooms/:roomSlug/tracks/:trackId/regenerate` | 对 `audio_status = 'evicted'` 的历史曲目按原元数据与 seed 重新生成 |
| `PATCH` | `/api/v1/rooms/:roomSlug/tracks/:trackId/pin` | 收藏或取消收藏曲目（进入/移出热池保护） |
| `POST` | `/api/v1/rooms/:roomSlug/playback/skip` | 跳过当前曲目 |
| `POST` | `/api/v1/rooms/:roomSlug/playback/pause` | 暂停房间播出 |
| `POST` | `/api/v1/rooms/:roomSlug/playback/resume` | 恢复房间播出 |
| `POST` | `/api/v1/rooms/:roomSlug/mic/acquire` | 举手申请连麦锁，成功返回 `mic_lease_token` 与 `expires_at`（被占用返回 `409 Conflict`） |
| `POST` | `/api/v1/rooms/:roomSlug/mic/release` | 主动下麦释放连麦锁 |

### 1.1 点歌提交响应示例 (`POST /api/v1/rooms/:roomSlug/requests`)

```json
{
  "outcome": "queued",
  "request": {
    "id": "8e31c2c4-...",
    "status": "queued",
    "wait_policy": "wait",
    "queue_position": 3,
    "eta_seconds": 130,
    "prompt": "雨夜城市民谣，女声，一分钟左右",
    "target_duration_sec": 60
  },
  "similar_tracks": [
    {
      "id": "3c1b9e10-...",
      "title": "梅雨季的末班电车",
      "duration_sec": 64,
      "audio_status": "available"
    }
  ]
}
```

## 2. WebSocket 房间状态协议 (`/ws/rooms/:roomSlug`)

控制面通过 WebSocket 向房间内全部听众广播结构化事件，信封格式统一为：

```json
{
  "event": "queue.updated",
  "room_id": "...",
  "version": 42,
  "timestamp": "2026-12-15T13:10:00.000Z",
  "payload": {}
}
```

| 事件名 | 触发时机 | 关键载荷 |
| :--- | :--- | :--- |
| `room.snapshot` | 客户端建连或重连恢复 | 完整房间状态（与 `GET /state` 同构） |
| `room.state` | 私人房声场/人设设置更新（REST 或语音工具） | 完整房间状态（与 `GET /state` 同构，含 `settings`） |
| `playback.changed` | 切歌、暂停、恢复、进入 `dj_holding` | `playback_state`, `current_track`, `started_at`, `next_track` |
| `queue.updated` | `PlayQueue` 或 `GenerationQueue` 变更 / ETA 重算 | `play_queue`, `generation_queue` |
| `request.status_changed` | 单条 `SongRequest` 状态迁移 | `request_id`, `status`, `eta_seconds`, `result_track` |
| `room.mic_changed` | 连麦锁被抢占、续约或释放 | `mic_holder_session_id`, `expires_at` |
| `dj.status_changed` | DJ 状态与字幕更新（由控制面转发自媒体面） | `dj_state` (`idle`/`listening`/`thinking`/`speaking`), `transcript` |

## 3. Live Agent Tool 契约

`Live Gateway` 向 MOSS-Live 1.1 注册以下 8 个精简工具（均采用 `execution_mode: "sync"`）；除 `set_voice` 由 `Live Gateway` 直接下发 `change_voice` 外，其余工具均透传当前连麦者的 `session_id` 至 NestJS 控制面校验频控与权限。

| 工具名 | 入参 | 返回值要点 | 服务端约束 |
| :--- | :--- | :--- | :--- |
| `request_song` | `description` (必填：风格、乐器、曲风、情绪、主题等完整描述), `title?`, `lyrics?`, `lyrics_mode?` (`default`/`generate`/`none`), `vocal?`, `duration?` (30–180), `language?`, `bpm?` (40–220), `musical_key?` | `outcome` (`cache_hit`/`queued`), `request_id`, `queue_position`, `eta_seconds`, `similar_tracks`, `radio_state_brief` | 所有字段与文字点歌同权透传；`title`（`title_source=user`）与 `lyrics_mode=generate` 跳过精确缓存命中以避免返回旧歌名/旧歌词；`lyrics` 优先于生成歌词；绝不阻塞等待生成 |
| `play_cached` | `track_id?`, `query?`（二选一） | `track`（曲名、时长）, `inserted_as` (`playing`/`next`) | 仅匹配 `audio_status = 'available'` 曲目；无匹配时明确返回 `not_found` |
| `set_wait_policy` | `request_id`, `policy` (`"wait"` \| `"old_first"`) | `request_id`, `policy`, `fallback_track?` | 若为 `old_first`，自动挑选并插入最匹配缓存旧歌 |
| `get_radio_state` | 无 | `playback_state`, `current_track`, `next_track`, `queue_length`, `next_eta_seconds` | 只读查询 |
| `skip_track` | `reason?` | `skipped_track_id`, `now_playing_track` | 单房间最小间隔 `5s` 防抖 |
| `pause` | 无 | `playback_state: "paused"` | 仅允许当前连麦者触发 |
| `resume` | 无 | `playback_state` | 仅允许当前连麦者触发 |
| `set_voice` | `voice`（预置音色名枚举，默认 `暖暖`） | `ok`, `voice` | `Live Gateway` 直接调用 MOSS `change_voice`，下一句生效 |

`request_song` 的 `lyrics_mode=generate` 表示听众明确要求曲目编辑写歌词（即使全局 `TEXT_MODEL_LYRICS_MODE=off` 也尝试生成）；`none` 明确不要歌词；省略时走全局策略。`description` 必须保留听众对乐器、曲风、情绪、主题等所有描述，不允许只传风格。

### 3.1 Live 上下文注入规则
每次连麦建立以及任意工具返回时，控制面一并返回 `radio_state_brief`（当前曲名、剩余秒数、下一首、生成队列长度与首条 ETA），使 AI DJ 的口播回答与电台真实状态始终保持同步。

## 4. 控制面 ↔ Python 媒体/ACE Worker 内部契约 (`/internal/v1`)

内部接口通过预共享密钥头 `X-Internal-Token` 鉴权，仅监听内网或本地回环地址。

### 4.1 媒体面 → 控制面（NestJS 提供）

| 方法 | 路径 | 调用方 | 说明 |
| :--- | :--- | :--- | :--- |
| `POST` | `/internal/v1/live/verify-mic-lease` | `Live Gateway` | 校验浏览器上行连接携带的 `mic_lease_token` 是否仍有效 |
| `POST` | `/internal/v1/live/tools/:toolName` | `Live Gateway` | 代表当前连麦会话执行 Live Agent 工具并返回结构化结果 |
| `POST` | `/internal/v1/mixer/events` | `Audio Mixer` | 上报 `track_nearly_ended`（距曲末 5s）、`track_ended`、`dj_speech_state` 等播放运行态事件 |
| `POST` | `/internal/v1/workers/heartbeat` | `ACE Worker` | 每 `10s` 上报在线状态、当前 `active_request_id` 与硬件负载 |
| `POST` | `/internal/v1/workers/lease-next` | `ACE Worker` | 原子拉取 1 条最高优先级 `queued` 任务并获取 `60s` 租约（可续约） |
| `POST` | `/internal/v1/workers/requests/:id/complete` | `ACE Worker` | 上报生成完成：`storage_key`, `audio_size_bytes`, `actual_duration_sec`, `generation_wall_sec`, `seed`, `metadata` |
| `POST` | `/internal/v1/workers/requests/:id/fail` | `ACE Worker` | 上报生成失败原因与是否可重试 |

### 4.2 控制面 → 媒体面（Python 提供）

| 方法 | 路径 | 说明 |
| :--- | :--- | :--- |
| `POST` | `/media/v1/rooms/:roomId/commands` | 下发 `Radio Director` 指令：`play_track`（含 `storage_key` 与 `crossfade_ms`）、`pause`、`resume`、`force_dj_announce`（触发 MOSS `response.create` 主动播报新歌就绪或 `dj_holding` 撑场） |
| `GET` | `/media/v1/health` | 媒体面健康检查（返回 Mixer 活跃房间数、MOSS Live 会话状态与剩余轮换时间、ACE Worker 就绪状态） |

### 4.3 浏览器 ↔ 媒体面音频通道（Python 提供）

- **下行节目混音流**：`GET /stream/rooms/:roomSlug/live.ogg`（或 WebSocket Opus 帧通道 `/ws/media/rooms/:roomSlug/listen`），所有听众共享单次混音后的同一音频流（含音乐轨与 MOSS `48 kHz` DJ 语音轨）。
- **上行连麦语音流**：`WS /ws/media/rooms/:roomSlug/mic?token=<mic_lease_token>`，接收浏览器 `AudioWorklet` 采集的 **16 kHz 单声道 PCM16**（每 `20 ms` 一帧、`640` 字节，启用浏览器 AEC 回声消除），由 `Live Gateway` 添加 `0x00` 前缀按 `tagged-v1` 协议送入 MOSS-Live 1.1。
