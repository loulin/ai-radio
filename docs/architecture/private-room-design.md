# 私人房间（Private Room）实验设计与演进规划

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 **AI Radio** 私人房间（1v1 独享电台）的产品定位、实验验证期最小可行方案（MVP）、最小化架构与协议扩展，以及后续商业化与体验演进方向。

当前处于**体验与架构实验阶段**：优先验证“持续流动的轻音乐电台 + 随时开口的 1v1 语音陪伴 + 语音控声场”的交互粘性与技术可行性，**不包含**账号登录、支付计费、复杂长期记忆与多节点调度。

## 1. 产品定位与设计原则

公共电台解决“广场感”与零门槛收听，但受限于共享同一条节目流，听众无法自主调整音量比例、切歌节奏或自由连麦。私人房间面向 1v1 深度陪伴场景，核心定位是**“带背景音乐的私人 AI 主播空间”**：

- **无压力陪伴**：不想说话时有合拍的轻音乐持续托底，不会冷场；想聊天、倾诉或换歌时随时开口，无需排队举手。
- **全权控场**：房主对当前频道拥有完整控制权，可通过语音或界面独立调节音乐音量、主播人声音量、播放进度与氛围底噪。
- **按需连麦（成本与并发边界）**：实时语音（MOSS-Live）是主要变动成本且受并发槽位约束。私人房间在纯听歌阶段**不建立** Live 语音连接，仅在用户主动连麦时按需建连，静默超时后自动断连释放槽位。
- **曲库复用优先**：私人房间默认复用公共电台已有曲库作为冷启动与自动兜底，不强制为每个私人房单独预生成整套曲库，保持极低边际成本。

## 2. 公共房间 vs. 私人房间对比

| 维度 | 公共房间（`mode = 'public'`） | 私人房间（`mode = 'private'`，实验期） |
| :--- | :--- | :--- |
| **听众关系** | 多人共享同一条直播流 | 单人独享独立房间与独立播放队列 |
| **连麦机制** | 举手抢麦，一次仅一人发言，公共连接常驻 | 免排队随时开口；**按需建连，静默自动断连** |
| **声场与音量** | 服务端统一混音，听众仅能调总音量 | 独立控制音乐音量、DJ 音量、压低深度与本地环境底噪 |
| **播控权限** | 受公共限流与防恶意切歌保护 | 房主全权控制（切歌、单曲循环、暂停、睡眠定时） |
| **主播人设/音色** | 绑定电台全局配置 | 房间级独立切换音色与轻量人设模板，不影响公共房 |
| **曲库供给** | 自动电台持续生成 + 公共历史池 | 复用公共曲库兜底 + 私人点歌定向生成 |

## 3. 实验验证期（Phase 1）范围

为快速验证核心体验，实验期严格收敛范围：

### 3.1 包含能力
1. **匿名创建与进入私人房**：复用现有 `client_session_id`（无需注册登录），一键创建绑定到当前会话的私人房间，生成独立 `room_slug`；支持在公共电台与个人房间之间切换。
2. **独享播放流与曲库复用**：私人房间拥有独立的 `PlayQueue` 与 `AudioMixer` 实例；队列为空时直接从默认公共电台历史池抽歌兜底，用户随时可文字或语音点歌插入队列。
3. **语音与界面双重声场控制**：
   - 独立调节 **BGM 音乐音量**（`0%`–`100%`）与 **DJ 人声音量**（`0%`–`100%`）；
   - 调节主播说话时的音乐压低深度（Ducking，例如“说话时音乐小一点”）；
   - 客户端本地叠加可选环境音底噪（如雨声、深夜咖啡馆、白噪音），零服务端算力消耗；
   - 支持房主专属播控：切歌、暂停/恢复、单曲循环、睡眠定时（到点线性淡出停止播放并关闭 Live 连接）。
4. **按需 Live 语音连接与静默释放**：
   - 进入私人房默认处于 `music_only` 状态（不占 MOSS-Live 并发，零语音成本）；
   - 点击连麦开启语音陪伴时，按 `room_id` 动态创建 Live 会话；
   - 连续静默超过配置阈值（默认 `120`–`180` 秒）或用户手动挂断时，主动发送 `session.close` 释放槽位，音乐流继续无缝播放。
5. **房间级 DJ 音色与轻量人设切换**：支持在私人房内随时切换预置音色（暖暖、御姐、温柔男声等）与内置轻量人设模板（如深夜树洞、轻松闲聊、专注搭子），仅作用于当前私人房。

### 3.2 明确不做（留待后续阶段）
- 用户账号体系、IAM 鉴权、会员订阅、支付订单与时长/曲数计费；
- 跨天/跨会话长期记忆数据库；
- 自动“对话成曲”（将聊天内容自动提炼为歌词并生成单曲）；
- 多人/双人邀请共听密室；
- 多 MOSS API Key 并发池与跨主机分布式媒体调度。

## 4. 最小化系统架构与协议扩展

在现有 NestJS 控制面 + Python `media-worker` 架构上增量演进，不破坏公共电台既有链路。

```text
Web / Flutter Client
  ├─ 音乐流 + DJ 语音流（或独立增益参数控制）
  ├─ 本地环境底噪混音（雨声 / 咖啡馆，纯客户端）
  └─ 控制信令（REST / WS：创建私人房、调节声场、开关连麦）
        │
        ▼
Control Plane (NestJS)
  ├─ 复用 rooms 表（mode = 'private'）与独立 play_queue_items
  ├─ 房主校验：基于 owner_session_id 匹配（实验期）
  ├─ 私人房生命周期管理：空闲超过 TTL 自动归档/回收
  └─ 曲库兜底：复用公共 Station 的可用 Tracks
        │
        ▼
Media Worker (Python)
  ├─ RoomSessionManager（按 room_id 索引，受 MAX_PRIVATE_ROOMS 上限保护）
  │   ├─ 公共房：常驻 Mixer + 常驻 MOSSLiveProviderAdapter
  │   └─ 私人房：常驻轻量化 Mixer + 按需 MOSSLiveProviderAdapter（受 MAX_CONCURRENT_LIVE_SESSIONS 保护）
  └─ 静默巡检：私人房 Live 空闲超阈值自动 session.close，不影响音乐播放
```

### 4.1 数据模型增量（PostgreSQL）
现有 `rooms` 表已定义 `mode IN ('public', 'private')`，实验期仅需最小增量：
- `rooms.owner_session_id VARCHAR(64) NULL`：标识私人房所属会话（公共房为 `NULL`）。
- `rooms.settings_json JSONB NOT NULL DEFAULT '{}'::jsonb`：保存私人房的声场与人设偏好，示例结构：
  ```json
  {
    "music_volume": 0.75,
    "dj_volume": 1.0,
    "ducking_db": -14,
    "ambient_sound": "none",
    "ambient_volume": 0.3,
    "dj_voice": "6c3152b1-1d4f-4e49-ade3-09f447712fec",
    "persona_preset": "late_night_companion",
    "sleep_timer_ends_at": null
  }
  ```
- `rooms.last_active_at TIMESTAMPTZ`：用于后台定时回收长时间无人在线的临时私人房，防止资源泄漏。

### 4.2 控制面 API 增量
- `POST /api/v1/private-rooms`：按当前 `client_session_id` 创建或复用已有的活跃私人房，返回 `room_slug` 与初始状态。
- `PATCH /api/v1/rooms/:slug/settings`：更新私人房声场参数（音量、压低深度、环境音、人设/音色、睡眠定时），并通过 WebSocket 广播给客户端及 `media-worker`。
- `DELETE /api/v1/rooms/:slug`（可选）：房主手动关闭并释放私人房。
- 媒体面达到 `MAX_PRIVATE_ROOMS` 时，控制面将 429 映射为 `409 PRIVATE_ROOM_LIMIT_REACHED` 并回滚新建记录；`GET /media/v1/health` 暴露 `active_private_rooms` 与 `active_private_live_sessions`。

### 4.3 私人房专属 Live Tools
仅在 `mode = 'private'` 的 Live 会话中向模型注册以下工具（公共房不暴露，避免听众互相干扰）：

| Tool 名称 | 参数示例 | 效果 |
| :--- | :--- | :--- |
| `set_music_volume` | `{"level": 0.25}` 或 `{"delta": -0.2}` | 语音直接调大/调小背景音乐音量 |
| `set_dj_volume` | `{"level": 0.8}` | 调整主播自身说话音量 |
| `set_ambient_sound` | `{"preset": "rain", "volume": 0.3}` | 语音开关或切换客户端环境底噪 |
| `set_sleep_timer` | `{"minutes": 30}` 或 `{"minutes": 0}` | 设置或取消睡前淡出关播倒计时 |
| `set_persona_preset` | `{"preset": "focus_buddy"}` | 切换私人房主播互动风格 |

既有工具（`request_song`、`play_cached`、`skip_track`、`pause`、`resume`、`set_voice`、`get_radio_state`）在私人房中直接复用且仅作用于该房主自己的频道。

### 4.4 媒体面并发与资源保护
在 `media-worker/.env` 中新增实验期保护开关：

| 环境变量 | 建议默认值 | 说明 |
| :--- | :--- | :--- |
| `PRIVATE_ROOM_ENABLED` | `false` | 私人房间功能总开关 |
| `MAX_PRIVATE_ROOMS` | `5` | 单 Worker 允许同时活跃的私人房间数上限 |
| `MAX_CONCURRENT_LIVE_SESSIONS` | `2` | 私人房可同时占用的 MOSS-Live 连接上限（为公共房预留 1 个槽位，适配单账号 3 并发限制） |
| `PRIVATE_LIVE_IDLE_TIMEOUT_S` | `150` | 私人房无语音交互后自动断开 MOSS 连接的秒数 |

## 5. 实验验证指标

实验期通过真实使用重点验证以下 4 项假设，再决定是否投入后续商业化开发：

1. **交互粘性**：相比公共房纯听歌，用户在私人房中主动触发连麦闲聊、语音调音量与切歌的频率及单次停留时长是否显著提升。
2. **按需建连体感**：用户从点击连麦到听到 DJ 首句回应的建连延迟是否可接受；静默自动断连后再次开口，上下文衔接是否自然。
3. **声场控制体验**：边聊边语音调低音乐、聊完再调大音乐的混音过渡是否顺滑，无爆音、无回声啸叫。
4. **单机资源开销**：开启多个私人房音频混音与按需 Live 会话时，`media-worker` 的 CPU、内存与延迟表现。

## 6. 后续演进路线（非实验期）

待实验期验证体验成立后，按以下阶段平滑演进至会员商业化版本：

- **Phase 2 · 情感粘性与差异化体验**
  - **情绪联动自动切风**：DJ 感知对话情绪，静默调整下一首曲风与 BPM，无需显式点歌。
  - **对话成曲（Chat-to-Soundtrack）**：将一段聊天摘要交给本地文本模型（`TrackCopyGenerator`）生成贴合心境的标题与歌词，再由 ACE 生成专属纪念曲。
  - **跨会话轻量记忆**：每次连麦结束提炼用户偏好、近况与常听风格，下次唤醒时注入 `session.update`，建立持续陪伴感。
  - **场景化节目模式**：番茄钟专注电台（25 分钟纯音乐 + 3 分钟报时陪聊）、深夜助眠渐变淡出、早间通勤轻播报。
- **Phase 3 · 商业化与裂变**
  - **用户与会员体系**：接入统一账号与订阅状态；按“月度实时连麦分钟数 + 专属生成曲数”作为清晰成本封顶与计费锚点，纯听歌复用曲库不限量。
  - **多 Key 并发池与降级**：支持多 MOSS API Key 池化调度；额度用尽或槽位满载时，平滑降级为纯音乐 + 文字交互。
  - **双人共听密室**：会员生成限时邀请码，拉 1 位好友/伴侣共享同一私人房音乐流与语音陪伴。
