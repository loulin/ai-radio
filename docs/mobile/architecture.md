# Midnight FM Flutter App 架构设计

本文档定义 `products/ai-radio/app` 中 Flutter 移动客户端（下称 App）的职责边界、分层、状态所有权、实时链路与平台接入方式。服务端架构、领域模型与实时协议以[服务端架构文档](../architecture/system-architecture.md)与[实时契约](../architecture/realtime-and-tool-contracts.md)为准；App 不另行定义业务事实。

## 1. 范围与系统上下文

v1 App 连接唯一公开房间 `main`，面向 iOS 与 Android，不要求登录。App 是 **控制面状态与服务面音频的消费者**：

- 控制面（NestJS，默认 `:3300`）：REST 读取/修改房间状态；`/ws/rooms/main` 推送权威快照与事件。
- 媒体面（Python FastAPI，默认 `:3310`）：`/ws/media/rooms/main/listen` 下发 48 kHz 单声道 PCM16 混音流；`/ws/media/rooms/main/mic` 接收 16 kHz 单声道 PCM16 人声帧。
- App 不直接访问 PostgreSQL、MOSS 或 ACE Music；不保存生成任务、队列、音频文件或会话密钥。
- 无匿名会话用户系统：本地生成并持久化一个随机 `client_session_id`，通过 `X-Client-Session-Id` 参与限流与所属请求判断。换装或清数据视为新听众。

```mermaid
flowchart LR
  App[Flutter App] -->|REST + X-Client-Session-Id| Ctrl[Control Plane :3300]
  Ctrl -->|WS room.snapshot / playback.changed / queue.updated / dj.status_changed| App
  App -->|WSS listen: PCM16 48 kHz mono| Media[Media Worker :3310]
  App -->|WSS mic?token: PCM16 16 kHz mono| Media
  Ctrl -->|snapshot, commands| Media
```

## 2. 客户端分层

```text
lib/
  main.dart                        入口：bootstrap → ProviderScope → RadioApp
  src/
    app/                           应用壳、路由、主题、AppConfig、启动装配
    design_system/                 token、字体、背景、通用基础组件与自绘声波
    core/
      models/                      RoomSnapshot / Track / SongRequest 等显式模型与 JSON 解析
      api/                         RadioApi：REST 客户端、错误映射、匿名会话头
      realtime/                    RoomSocket：事件解码、重连、快照版本合并
      room/                        RoomController、RoomState 与事件 reducer
      audio/                       AudioPlaybackPort、PCM 播放缓冲、本地收听状态机
      mic/                         MicCapturePort、权限、PCM16 16 kHz 采集与增益
      session/                     ClientSessionStore（SharedPreferences）
      format/                      时长、曲目编号、ETA 文案格式化
    features/
      shell/                       四 Tab 外壳与全屏路由边界
      on_air/                      直播主页
      request/                     点歌与等待策略
      live/                        连麦全屏页
      queue/                       歌单、正在制作
      library/                     曲库搜索、筛选、分页
  assets/                          背景图与本地字体；线条图标由 design_system 自绘
```

依赖方向只能是 `app → features → core / design_system`，`core` 不依赖 `features` 与 UI。设计系统只提供表现，不读取网络或业务状态。

## 3. 状态所有权

| 事实 | 权威来源 | App 内位置 | 是否持久化 |
| :--- | :--- | :--- | :--- |
| 当前在播曲目、播放状态、队列、DJ 状态、字幕、麦位 | 控制面快照 / 事件 | `RoomState`（单一实时状态源） | 否 |
| 曲库条目与总数 | `GET /tracks` | `LibraryController` 的查询结果 | 否 |
| 匿名 `client_session_id` | 客户端 | `ClientSessionStore` | 是 |
| 本机是否正在收听、缓冲与重连状态 | 客户端 | `AudioController` | 否；重新进入可自动恢复收听 |
| 麦克风租约 token、到期时间 | `POST /mic/acquire` 返回，控制面校验 | `MicController` 短期持有 | 否 |
| 点歌输入草稿、搜索词、筛选条件 | 客户端 UI | 页面级状态 | 否 |
| 已点歌 ticket | 提交返回 + 快照中 `generation_queue` | `RequestController` 短期引用 | 否；以快照中的请求为准 |

`RoomState` 只接受来自 REST 初始快照、WS `room.snapshot` 与各领域事件的字段更新；不在客户端推算权威字段（如 ETA 的初始值、队列顺序）。客户端使用注入的 `DateTime.now` 时钟做秒级展示推进，并在下次快照或恢复前台时重新校准。

### 3.1 状态与依赖装配

- 采用 `flutter_riverpod` 做依赖注入和订阅边界：配置、API、socket、音频服务为 provider；页面通过 `ConsumerWidget` 读取选择器化的状态。
- `RoomController`（Notifier）持有单一 `RoomState`，订阅一次控制面 WS，并负责初始 `GET state`、重连后刷新和 1 秒展示时钟。
- 音频与麦克风是独立 controller，不写入 `RoomState`，但会读取当前 `playback_state`。
- 任何页面离开都不释放音频会话；切换底部 Tab 使用 `IndexedStack` 保持状态。全屏 `Live` 页只影响可见路由。
- 所有入口在 App 根部装配；测试可覆盖 provider 为 fake API / fake socket / fake audio sink。

## 4. 实时数据流

### 4.1 首次进入

1. 读取 `client_session_id`（不存在则生成 UUID v4 并持久化）。
2. `GET /api/v1/rooms/main/state` 获取首个 `RoomSnapshot`。
3. 连接 `/ws/rooms/main`；收到 `room.snapshot` 时以更高 `version` 覆盖；之后按事件更新。
4. 用户点按「开始收听」后打开 listen WS；不依赖控制面 WS 是否已连接。

### 4.2 控制面事件

| event | 作用字段 | 合并规则 |
| :--- | :--- | :--- |
| `room.snapshot` | 整个 `RoomSnapshot` | 如果事件 `version` 不低于本地版本则整体替换 |
| `playback.changed` | `playback_state`、`current_track`、`started_at`、`next_track` | 重置 elapsed 为 0，按事件 version 更新 |
| `queue.updated` | `play_queue`、`generation_queue` | 同版本整组替换，顺序以服务端为准 |
| `room.mic_changed` | `mic_holder_session_id`、`expires_at` | 用于判断麦位是否被占用 |
| `dj.status_changed` | `dj_state`、`transcript` | 空 transcript 不覆盖最近一次有效字幕 |

所有事件 envelope 都是 `{event, room_id, version, timestamp, payload}`。未知 event 忽略但记录诊断信息；JSON 字段缺失或类型不符时丢弃该事件并保留旧状态。连接断开后进入 `reconnecting` 并做截至 10 秒的指数退避；每次恢复连接先重新 GET state，再接受新事件，防止丢事件留下陈旧状态。

### 4.3 时间推进

- `elapsed_seconds` 与 `generation_queue[].eta_seconds` 每秒本地递减，并在当前曲目 duration 处封顶。
- 前台、后台恢复、WS 重连后都重新读取状态校准；不能只依赖本地计时。
- 当 `playback_state == 'paused'` 时 elapsed 不前进；`dj_holding` 时按快照原值显示。

## 5. 音频播放链路

### 5.1 传输与格式

listen WS 发送二进制帧：48 kHz、单声道、signed PCM16 little-endian，20 ms 一帧（960 样本 / 1920 字节）。App 不做转码，不做 HLS。

### 5.2 播放适配层

- `AudioPlaybackPort` 是平台无关接口：`start(url)`、`stop()`、`setMuted(bool)`、`bufferedMillis` 与状态流。
- Dart 侧 `PcmRingBuffer` 保存 PCM 数据，初始预缓冲 160 ms；缓冲超过约 650 ms 时丢弃最旧数据至约 180 ms，避免累积延迟。
- 播放端口由 `flutter_pcm_sound 3.3.3` 适配为 `PcmSoundSink`；Android 使用系统 `AudioTrack`、iOS 使用 `AVAudioEngine` 输出。平台通道自研仍是延迟或稳定性不达标的后续备选，不在 v1 交付范围。
- 首次开始收听必须由用户点按主播放按钮触发；本地收听状态与电台全局 `playback_state` 分离。
- 全局 `pause/resume` 不在 v1 的直播主页暴露，主按钮只控制本机是否收听；电台当前是否在播仍以快照展示为准。
- 音频焦点丢失（来电、其他 App 播放）时暂停本机播出；恢复后由用户手势或明确的音频焦点回调恢复。

### 5.3 后台播放

iOS 已配置 `UIBackgroundModes: audio` 与音频会话。Android 在 v1 中没有前台服务或媒体通知，后台播放不保证持续；锁屏元数据尚未实现。两端的后台行为均需在真实设备上验证，未通过验证前不作为发布保证。

## 6. 麦克风链路

```mermaid
sequenceDiagram
  participant UI as 连麦页
  participant Ctrl as 控制面
  participant Media as 媒体面
  UI->>UI: 用户点按「连麦」→ 麦克风权限检查
  UI->>Ctrl: POST /api/v1/rooms/main/mic/acquire
  Ctrl-->>UI: mic_lease_token, expires_at
  UI->>Media: WSS /ws/media/rooms/main/mic?token=…
  UI->>Media: PCM16 16 kHz mono，640 字节 / 20 ms，可乘输入增益
  UI->>Ctrl: POST /api/v1/rooms/main/mic/release
```

- 仅当用户进入连麦页并点按开始后才请求权限与租约；离开或到期必须 release。
- 设备采集若为 44.1/48 kHz，重采样到 16 kHz、单声道、PCM16 LE；使用 `echoCancellation`/`noiseSuppression`/`autoGainControl` 可配置项并实测。
- 输入增益范围 0–2.0；静音/关闭由上送缓冲区控制，不依赖修改系统音量。
- `MIC_OCCUPIED` 显示麦位被占用，不建立本机采集；租约时长 90 秒，以 `expires_at` 为准并在 00:00 自动释放。
- `DJ_STATE` 由 `dj.status_changed` 提供：`idle/listening/thinking/speaking` 映射 UI 状态文案，不从本机 VAD 猜测。

## 7. 失败处理与可观测性

- 网络层错误统一映射为 `RadioApiException(status, code, userMessage)`；已知业务码使用固定中文文案，未知错误用「电波暂时走远了，稍后再试」一类泛化提示，不把异常文本直接暴露给界面。
- `connectionStatus`：`connecting / connected / reconnecting`；断网、重连中不阻塞用户浏览曲库或编辑点歌。
- 所有写操作有 submitting 状态，按钮禁用防重；对点歌提交带 `Idempotency-Key`（UUID v4），用户双击只发送一次。
- 本版本不接第三方分析 SDK、不记录音频内容；调试日志不打印 `mic_lease_token`、完整 prompt/歌词或会话 ID。
- 无持久离线数据：断网可阅读已加载的曲库结果，但不能播放或提交新动作。

## 8. 安全与权限边界

- App 内不包含服务端密钥、`MOSS_API_KEY` 或内部 token。
- 麦克风只在连麦期间采集，语音仅通过媒体面 WSS 上行，不上传到其他地址；关闭页面即停止和释放。连麦开始前，界面说明语音用于本次对话且不要提供敏感信息。
- 点歌 prompt 会出现在公开歌单；提交前界面提示不要填写个人或敏感信息。
- release 构建由 `AppConfig` 强制要求 HTTPS/WSS；本地开发的明文 HTTP 只在 debug 构建允许，Android 的 cleartext 例外仅覆盖本机开发地址。
- `client_session_id` 是匿名关联 ID，非鉴权凭证；不放入日志或分享链接。

## 9. 非目标

- 不实现私享房、多房间、登录、付费、歌单编辑、下载离线音频、社交动态、推送营销。
- 不重写 Web 客户端；不改变控制面数据库模型；`track_no` 等现有 DTO 字段原样消费。
- 不实现歌曲流式生成边生成边播；仍消费 48 kHz 成品混音流。
