# MOSS-Live 1.1 接入与实时协议规范

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 `media-worker` 中 `MOSSLiveProviderAdapter` 对接 **MOSS-Live 1.1** 实时音视频对话接口的协议细节、音色配置、音频帧格式、工具调用与 24 小时会话保活策略。

## 1. 连接与配额约束

| 项目 | 规范值 |
| :--- | :--- |
| **WebSocket Endpoint** | `wss://api.mosi.cn/v1/realtime?model=moss-live-1.1`（固定复现可使用快照 `moss-live-1.1-2026-12-03`） |
| **鉴权方式** | WebSocket 握手请求头 `Authorization: Bearer <MOSS_API_KEY>`（密钥仅保存在 `media-worker` 环境变量，不向浏览器暴露） |
| **账号并发上限** | 单账号最多 `3` 条并发连接（公共电台单房间仅维护 `1` 条共享 DJ 会话连接） |
| **单次连接时长上限** | `60` 分钟（从服务端返回 `session_attached` 起计时，重连后独立重新计时） |
| **音频模态** | 上行 `16 kHz / 单声道 / PCM16`；下行 `48 kHz / 单声道 / PCM16`；本电台 v1 仅启用纯语音模态，不开启视频通道 |

## 2. 音色配置

v1 默认 DJ 音色采用 **暖暖**（`6c3152b1-1d4f-4e49-ade3-09f447712fec`），并支持运行中通过 `change_voice` 实时热切换（下一句生效），预置音色映射如下：

| 音色名称 | `voice_name` (MOSS 预置音色 UUID) | 适用电台人设 |
| :--- | :--- | :--- |
| **暖暖**（默认） | `6c3152b1-1d4f-4e49-ade3-09f447712fec` | 温暖日常女声 |
| **奈芙尔** | `84f41cc8-f60e-4f3b-9d83-e7c0a7823f27` | 轻松自然、偏陪伴感 |
| **沐夏** | `026875b7-a94a-4e63-b127-dad7c59ccc30` | 清新活泼 |
| **曼妮** | `f6eca449-6624-4a90-bf62-108a7009980b` | 都市感女声 |
| **女播音腔** | `e51acd68-5fa1-47ad-838a-a2a781f4bf88` | 经典电台主播风格 |
| **御姐** | `93a6375f-e9ae-466b-8fc9-5c860259bae3` | 深夜成熟电台 |
| **青年男声** | `92976e8a-860d-4dc6-86f9-856b5cb14f3f` | 活力男 DJ |
| **温柔男声** | `6cc93520-3207-4f7a-bca9-2d560b9c306b` | 治愈/民谣深夜档 |
| **大叔** | `b29f313f-c303-4dcf-bf98-aa9e5921b796` | 爵士/摇滚电台 |

### 2.1 人设与音色的来源（控制面优先，内置默认兜底）

`stations.dj_voice` 字段直接存储上述 UUID，`stations.dj_persona` 存储人设提示词。`Live Gateway` 在**每次** `session_attached`（含 60 分钟轮换后的重连）时读取控制面 `GET /api/v1/rooms/{roomSlug}/state`，用真实电台数据重建会话，不再永久依赖内置的暖暖默认值：

| 控制面字段 | 用途 |
| :--- | :--- |
| `station.dj_persona` | 作为 `session.update.persona.prompt`；文中 `你是XXX` 解析为 `persona.name`，并补充电台名与“只在该人设内说话”的约束 |
| `station.dj_voice` | 作为 `change_voice` 的 `voice_name`；接受上表音色名或音色 UUID，无法识别时保留当前音色并记录告警 |
| `station.name` / `room.name` | 写入 `scenario.description` 与系统提示，避免多个电台共用同一套口吻 |

回退规则：

- 控制面超时、非 `2xx`、非 JSON 或解析失败时，**静默沿用**上一次成功读取的人设/音色；进程启动后首次就失败则回退到内置暖暖人设与 `MOSS_DEFAULT_VOICE`，会话照常建立（不阻塞 Live 开播）；
- 听众通过 `set_voice` 工具手动切换的音色在同一进程内优先，后续刷新与轮换重连都不会把手动选择改回电台默认值；
- 电台侧修改 `dj_voice` 后，下一次上下文刷新（会话建立、轮换重连或主动播报前）会立即补发 `change_voice`，下一句生效；`dj_persona` 的变更在会话建立或轮换重连时通过 `session.update` 生效。

## 3. 会话建立与握手时序

```mermaid
sequenceDiagram
    participant GW as Live Gateway (Python)
    participant MOSS as MOSS-Live 1.1 WSS
    participant CTRL as 控制面 (NestJS)

    GW->>MOSS: WS Connect (Authorization: Bearer MOSS_API_KEY)
    GW->>MOSS: {"action":"attach_session","session_id":null}
    MOSS-->>GW: {"action":"session_attached","data":{"session_id":"..."}}
    Note over GW: session_gen += 1，记录 connected_at
    GW->>CTRL: GET /api/v1/rooms/{roomSlug}/state
    CTRL-->>GW: station.dj_persona / station.dj_voice / 在播 / 下一首 / 生成队列
    Note over GW: 刷新 persona、instructions（含 radio_state_brief）与音色；失败则沿用上次/内置默认
    GW->>MOSS: {"action":"change_voice","voice_name":"<station.dj_voice>"}
    MOSS-->>GW: {"action":"voice_changed"}
    GW->>MOSS: {"action":"session.update","session":{persona, instructions, tools, reply_language:"zh", scenario, idle_timeout_s, wake_policy}}
    MOSS-->>GW: {"action":"session.updated","data":{"tools":[...]}}
    GW->>MOSS: {"action":"media.mode","binary_protocol":"tagged-v1"}
    GW->>MOSS: {"action":"client_context.update","context":{"time_zone":"Asia/Shanghai","radio_state_brief":{...}}}
    GW->>MOSS: {"action":"mic_state","enabled":true}
    Note over GW: 启动 20ms 上行音频泵（有连麦人声发人声，否则发静音帧）
```

优雅关闭时先发送 `{"action":"session.close"}`，等待服务端关闭连接后再退出，确保账单计时立即停止。

### 3.1 电台状态注入（`radio_state_brief`）

`Live Gateway` 把控制面快照整理成两部分同时下发，两者都来自同一次 `GET /api/v1/rooms/{roomSlug}/state`：

1. **结构化上下文**：`client_context.update` 的 `context.radio_state_brief`，字段为 `playback_state`、`current_track_title`、`current_track_remaining_sec`、`next_track_title`、`generation_queue_length`、`next_eta_seconds`、`play_queue_length`；
2. **自然语言摘要**：以 `【电台状态】` 开头的短句（在播/剩余、下一首、播放入队、生成队列与 ETA），追加在 `session.update.instructions` 与每次主动播报的 `response.create.instructions` 前面，即使结构化字段不可用也不会丢信息。

刷新时机：`session_attached`（含轮换重连）与**每次** `response.create` 主动播报之前；同类事件的 15 秒冷却判断在刷新之前完成，不会为空播报发起请求。

兼容性回退：`client_context.update` 是协议中字段较宽松的通道，但嵌套字段仍可能被服务端拒绝。收到 `client_context.updated` 的 `error`，或 `error` 事件指明 `context`/`unknown`/`invalid` 时，`Live Gateway` 记录告警并立即改用仅含 `time_zone` 的 `client_context.update`，此后不再发送结构化字段；`【电台状态】` 文本仍保留在 instructions 中，行为不降级。

## 4. 音频帧协议与播报进度闭环 (`tagged-v1`)

### 4.1 上行音频泵（Browser Mic → Live Gateway → MOSS）
- 浏览器端启用 `echoCancellation: true`、`noiseSuppression: true`、`autoGainControl: true`、`channelCount: 1`，通过 `AudioWorklet` 将麦克风降采样为 **16 kHz 单声道 PCM16**，每 **20 ms** 输出 1 帧（`320` 采样 = `640` 字节）。
- `Live Gateway` 以固定 **20 ms** 节拍向 MOSS 发送二进制帧：`[0x00]`（1 字节音频类型前缀）+ `640 字节 PCM16`：
  - 房间当前有人持有有效 `mic_lease_token` 且上行队列有数据时，发送该听众的人声帧；
  - 无人连麦或缓冲为空时，发送全零 `640` 字节静音帧维持连接时钟；
  - 若上行积压超过 `10` 帧（`200 ms`），丢弃旧帧仅保留最近 `3` 帧，避免语音延迟累积。
- **严禁回送节目音乐**：`Audio Mixer` 的音乐混音轨绝不回流到上行音频泵。

### 4.2 下行音频与播报进度回传（MOSS → Live Gateway → Audio Mixer）
- MOSS 下发每段 DJ 语音前先发送 JSON 控制帧 `response.audio.context`（含 `run_id`、`turn_id`、`chunk_id`），紧随其后发送 1 条二进制帧，内容为 **48 kHz 单声道 PCM16**。
- `Live Gateway` 将音频帧与 `(run_id, turn_id, chunk_id)` 交由 `Audio Mixer` 混入公共节目流，并在触发混音时自动对音乐轨执行 ducking（`-14 dB`）。
- 为使 MOSS 精确感知 DJ 实际播报进度并支持自然打断与断点续说，`Audio Mixer` 按实际播放进度通过 `Live Gateway` 回传以下事件：
  - 单个音频块播完：`{"action":"playback.chunk.completed","run_id":...,"turn_id":...,"chunk_id":...}`
  - 整段回复播完（收到 `response.audio.done` 且所有块播完）：`{"action":"playback.completed","run_id":...,"turn_id":...}`
  - 收到 `response.audio.stop`（用户打断）时立即清空 DJ 播放缓冲并回传：`{"action":"playback.stopped","run_id":...,"turn_id":...,"played_audio_ms":<已播毫秒>,"reason":"response.audio.stop"}`

## 5. 工具调用与应用侧主动播报

### 5.1 工具调用协议
- 电台工具（`request_song`、`play_cached`、`set_wait_policy`、`get_radio_state`、`skip_track`、`pause`、`resume`、`set_voice`）在 `session.update` 中均声明为 `execution_mode: "sync"`（因为 `request_song` 仅入队并返回 ticket/ETA，毫秒级完成，不阻塞在生成耗时上）。
- 收到 `response.function_call_arguments.done`（含 `call_id`、`name`、`arguments`）后：
  1. 若为 `set_voice`，直接发送 `change_voice` 并回传成功结果；其余工具转发至 NestJS 控制面 `POST /internal/v1/live/tools/:toolName`；
  2. 发送 `{"action":"conversation.item.create","item":{"type":"function_call_output","call_id":...,"output":"<json>"}}`；
  3. 收到匹配该 `call_id` 的 `conversation.item.created` 确认后，发送 `{"action":"response.create","response":{"call_ids":[call_id]}}` 触发 DJ 语音播报结果。

### 5.2 应用侧主动播报（新歌就绪 / 撑场 / 报幕）
当后台事件需要 DJ 主动开口（而非响应连麦提问）时，控制面下发 `force_dj_announce` 指令给 `Live Gateway`，由其发送应用侧触发指令：

```json
{
  "action": "response.create",
  "response": {
    "instructions": "【电台事件】点歌《雨夜末班车》已制作完成，将在 3 秒后切入播放。用一句自然简短的电台报幕介绍这首歌。"
  }
}
```

规则约束：
- 系统提示词中明确约定：**以 `【电台事件】` 开头的内容来自电台编排系统，不是听众说话**；
- 同类事件主动播报做冷却防抖（默认 `15s`），且若当前连麦听众正在说话则延后至话轮结束，避免抢话。
- 每次主动播报前先重新读取 `GET /api/v1/rooms/{roomSlug}/state`，并把最新的 `【电台状态】` 摘要放在 `instructions` 最前面（例如“正在播放《雨夜末班车》，剩余约 1 分 35 秒；下一首《旧城灯火》；生成队列 2 首，最近一首预计 45 秒后完成”），避免 DJ 用过期上下文报幕；
- 若控制面此时不可用，沿用上一次成功读取的状态继续播报，不阻塞 `response.create`；
- 冷却窗口内的重复事件直接丢弃，不会为此额外请求控制面。

## 6. 24 小时运行：待机省费与 60 分钟无感轮换

1. **语音待机（Standby）**：
   - 在 `session.update` 中配置 `idle_timeout_s`（默认 `60` 秒无人连麦且无播报时进入待机）与 `wake_policy`，监听 `session.paused` / `session.resumed` 事件。待机期间费用降至活跃语音的 20%，收到新连麦语音或应用侧 `response.create` 播报时自动唤醒。
2. **60 分钟上限无感轮换**：
   - `Live Gateway` 记录每次 `session_attached` 的建立时间；当会话运行时长达到 **52 分钟** 且检测到安全窗口（无人连麦、DJ 未在说话、无待处理 `call_id`）时，主动发送 `session.close` 并立即重连新会话，递增 `session_gen`，重新下发当前音色、电台人设、工具清单与最新 `radio_state_brief`。
   - 重连后会重新读取控制面 `room state`：`station.dj_persona` / `station.dj_voice` 有变更即生效（手动 `set_voice` 覆盖除外），`radio_state_brief` 按重连时刻的在播/下一首/生成队列刷新。
   - 若到达 **58 分钟** 仍处于活跃状态，则在当前 DJ 话轮 `response.ended` 后立即执行强制重连。
   - 若服务端返回 HTTP `429` 或异常断连，执行指数退避重连（`3s` / `8s` / `15s`），断连期间 `Audio Mixer` 照常播放音乐队列，保证电台不断流。
