# Midnight FM Flutter App 技术方案与交付计划

本文档把移动端架构落到可执行的依赖、接口、工程目录、里程碑与验收命令。实现位于 `products/ai-radio/app/`，不修改现有 Web/Service 的功能边界。

## 1. 技术选型

| 领域 | 选型 | 说明 |
| :--- | :--- | :--- |
| SDK | Flutter stable（当前 3.44.8）/ Dart 3.12 | 目标 iOS 与 Android，竖屏 |
| 工程名 | `ai_radio`，展示名 `Midnight FM` | 单应用、单房间 `main` |
| 状态管理 | `flutter_riverpod` | 依赖注入 + 订阅；单一 `RoomState` 事实源 |
| HTTP | `dio` | 带统一错误映射、超时、拦截器最小封装 |
| WebSocket | `web_socket_channel` | 控制面与媒体面均为 WSS/WS |
| 本地存储 | `shared_preferences` | 仅存匿名会话 ID 与轻量偏好 |
| 音频播放 | `AudioPlaybackPort` + `flutter_pcm_sound 3.3.3`（`PcmSoundSink`） | 48 kHz 单声道 PCM16，环形缓冲 |
| 麦克风 | `record 7.2.0` 封装为 `MicCapturePort` | 16 kHz 单声道 PCM16，输入增益 |
| 字体 | Noto Serif SC / Noto Sans SC / Inter（本地资源） | 避免运行时下载字体 |
| 测试 | `flutter_test` + `flutter_lints` | 单测、Widget 测、Golden 测 |

不引入代码生成器作为 v1 的阻塞依赖：模型使用不可变 Dart 类和手写 `fromJson` 校验函数，保持编译和测试反馈快。Riverpod `Notifier` 与普通异步服务可直接在测试中覆盖。

## 2. 工程与配置

```text
products/ai-radio/app/
  lib/main.dart
  lib/src/app/              应用装配、路由、配置
  lib/src/design_system/    设计 token、主题、背景、通用组件
  lib/src/core/             models、api、realtime、room、audio、mic、session、format
  lib/src/features/         shell / on_air / request / live / queue / library
  assets/                   背景图与字体；线条图标由 design_system 自绘
  test/                     unit / widget / golden
```

### 2.1 编译期配置

通过 `--dart-define` 注入，禁止把环境地址写死在业务代码中：

| 变量 | 默认（debug） | 说明 |
| :--- | :--- | :--- |
| `AI_RADIO_CONTROL_URL` | iOS `http://127.0.0.1:3300`；Android 模拟器 `http://10.0.2.2:3300` | 控制面 REST / WS 根地址 |
| `AI_RADIO_MEDIA_URL` | iOS `http://127.0.0.1:3310`；Android 模拟器 `http://10.0.2.2:3310` | 媒体面 listen/mic WS 根地址 |
| `AI_RADIO_ROOM_SLUG` | `main` | 房间 slug |

App 的 `AppConfig.fromEnvironment()` 解析并校验三个值，构成 `controlBaseUri`、`mediaBaseUri`、`roomSlug`。`requireHttps` 在 release 构建中默认开启，HTTP 地址会直接抛 `FormatException`；开发期的明文 HTTP 仅限 Android debug network security config 与 iOS ATS 例外。

### 2.2 匿名会话

`ClientSessionStore` 在 SharedPreferences 的 `ai_radio_client_session_id` 键下保存 UUID v4；缺失时生成并写入。所有控制面请求（包括状态读取）都带 `X-Client-Session-Id`；WebSocket 升级不需要该请求头。ID 不用于授权，只用于现有匿名限流与“自己的请求”判断。

### 2.3 平台构建基线

- iOS 最低系统版本为 15.0；`Runner.xcodeproj`、`Podfile` 的 `platform :ios` 与 `post_install` 均固定为 15.0，以符合当前 Xcode 工具链的最低部署目标。
- Android 使用 Flutter 默认的 SDK 版本（compileSdk 36）。`flutter_pcm_sound 3.3.3` 自带的 Android build 仍声明 compileSdk 33，与其 AndroidX 依赖（要求 ≥34）冲突；根 `android/build.gradle.kts` 在插件项目评估时把该库的 `compileSdk` 覆盖为 36，不修改 pub cache 或依赖源码。
- 构建验证命令：`flutter build apk --debug`、`flutter build ios --simulator --no-codesign`。真机签名、商店打包与真实音频设备测试不在自动化验证范围。

## 3. 接口契约快照

### 3.1 控制面 REST（前缀 `/api/v1/rooms/{roomSlug}`）

| 方法 | 路径 | 请求 | 响应 / 用途 |
| :--- | :--- | :--- | :--- |
| GET | `/state` | — | `RoomSnapshot`：station、playback_state、current_track、playback_started_at、elapsed_seconds、next_track、play_queue、generation_queue、mic、listener_count |
| POST | `/requests` | `{prompt, lyrics?, vocal_style?, language?, target_duration_sec?, wait_policy?}` + `Idempotency-Key` | `{outcome: cache_hit\|queued, request?, reused_track?, similar_tracks, radio_state_brief}` |
| PATCH | `/requests/{id}/wait-policy` | `{wait_policy: 'wait'\|'old_first', fallback_track_id?}` | `{request?, fallback_track}` |
| DELETE | `/requests/{id}` | — | `{ok: true}`；仅本人 queued 请求可取消 |
| GET | `/tracks?q=&audio_status=available\|evicted&limit=&offset=` | — | `{items: Track[], total}`；`limit` 服务端上限 100，App 用 30 一页 |
| POST | `/play-cached` | `{track_id}` | `{track, inserted_as}` |
| POST | `/tracks/{id}/regenerate` | — | 与 `/requests` 相同的结果结构 |
| PATCH | `/tracks/{id}/pin` | `{is_pinned}` | `Track` |
| POST | `/playback/skip` | — | `RoomSnapshot` |
| POST | `/playback/pause` / `/playback/resume` | — | `RoomSnapshot`（v1 App 不把主按钮绑定到全局 pause） |
| POST | `/mic/acquire` | — | `{mic_lease_token, expires_at, room_id}`；冲突码 `MIC_OCCUPIED` |
| POST | `/mic/release` | — | `{ok: true}` |

核心 DTO 字段以实际响应为准；`Track` 必须解析 `id, track_no, station_id, title, caption, lyrics, vocal_style, language, tags, duration_sec, bpm, musical_key, audio_status, storage_key, is_pinned, play_count, last_played_at, created_at`。`track_no` 用于界面细字曲目号 `#104`，不得丢失。`SongRequest` 与 `RoomSnapshot` 按 `web/src/types/radio.ts` 同步，凡是字段缺失都不填假值。

错误示例：`{code, detail, title, status}`。已知业务码映射：`SESSION_ACTIVE_REQUEST_LIMIT`、`MIC_OCCUPIED`、`SKIP_COOLDOWN`、`STORAGE_HARD_CAP_REACHED`、`CACHED_TRACK_NOT_FOUND`、`REQUEST_NOT_CANCELLABLE`。

### 3.2 控制面 WebSocket：`{controlBase}/ws/rooms/main`

envelope：`{event, room_id, version, timestamp, payload}`。事件：`room.snapshot`、`playback.changed`、`queue.updated`、`room.mic_changed`、`dj.status_changed`。请求状态变化通过 `queue.updated` 反映；字段合并见架构文档第 4 节。

### 3.3 媒体面 WebSocket

- listen：`{mediaBase}/ws/media/rooms/main/listen`，二进制帧 PCM16 LE、48 kHz、单声道、1920 字节（20 ms）。不需要鉴权。
- mic：`{mediaBase}/ws/media/rooms/main/mic?token={mic_lease_token}`，上行二进制帧 PCM16 LE、16 kHz、单声道、640 字节（20 ms）。token 必须与刚获取的租约一致。

## 4. 核心模块实现约定

### 4.1 模型与 API

- `TrackDto`、`SongRequestDto`、`PlayQueueItemDto`、`StationDto`、`RoomSnapshotDto`、`CreateSongRequestResponse`、`MicLeaseDto` 使用不可变类；`fromJson` 用显式类型检查，枚举解析失败抛 `FormatException` 并带字段路径。
- `RadioApi` 只有一个 HTTP 客户端实例，接受 `controlBaseUri`、`sessionId` 和 `Dio`；每次请求加 `X-Client-Session-Id`。点歌用 `Idempotency-Key`，一个提交意图只生成一次。
- `RoomSocket` 以 `Stream<RoomEvent>` 暴露事件，不在 socket 内写 UI 状态；断线重连在 controller 层触发 `refresh()`。
- 时间靠注入的 `DateTime.now` 时钟；模型解析不直接依赖系统时间。

### 4.2 RoomController 状态模型

```dart
enum ConnectionPhase { connecting, connected, reconnecting }

class RoomState {
  final RoomSnapshotDto? snapshot;
  final ConnectionPhase connection;
  final DjState djState;
  final String djTranscript;
  final int selectedTab;
}
```

- start：先 `GET state`，再订阅 WS；若初始 REST 失败，保留 loading + 可重试。
- 收到 `room.snapshot` / 事件后，用 version 屏蔽旧消息；对局部事件合并。
- 每秒 timer 推进 `elapsed_seconds` 与 `eta_seconds`；启动、恢复前台、重连和写操作后重新拉取 state，不做每分钟轮询。
- 所有写方法（skip、pin、waitPolicy、cancel、request 等）返回 `Future`，UI 只根据结果给提示。
- Web 重连：只重开自己的 socket；失败退避 1s→1.5x→上限 10s。

### 4.3 音频模块

```dart
abstract class AudioPlaybackPort {
  Future<void> start(Uri listenUri);
  Future<void> stop();
  Future<void> setMuted(bool muted);
  Stream<AudioPlaybackStatus> get status;
}
```

- `PcmPlaybackEngine` 负责二进制帧读取、ring buffer、160 ms 预缓冲、650 ms 上限、淡入淡出和状态回调。
- `AudioController` 持久于根 provider；到达 `RoomSnapshot.playing` 不会自动开启本机播放，用户点按后才启动。`stop` 不关闭控制面 WS。
- 开始收听按钮和 `playback_state` 是两条独立事实：电台在播但本机未开时显示开始收听；本机在听但电台暂停时显示让用户等待的文案，而不是假装有歌。
- 平台音频适配必须把 focus/interruption（来电、其他音频抢占）转成暂停状态；恢复不自动爆发播放。

### 4.4 麦克风模块

```dart
abstract class MicCapturePort {
  Future<bool> requestPermission();
  Stream<List<int>> startPcm16kMono();
  Future<void> stop();
}
```

- `MicController.acquire()`：检查权限 → `POST /mic/acquire` → 建 `ws/media/.../mic?token=` → 开始采集；任一步失败清理全部资源。
- 采集回调按 20 ms / 320 样本切片；超出 640 字节的尾包留到下一帧。输入增益在发送前按 int16 缩放裁切。
- 计时以 `lease.expiresAt` 为准；到期、页面退出、App 生命周期 paused→detached 均执行 `release()`。
- `MIC_OCCUPIED` → `micOccupied` 状态；权限拒绝 → 说明文案；不要反复弹系统权限。

### 4.5 曲库

- `LibraryController` 用 `q` + `audio_status` + `offset` + `limit=30` 查询；输入去抖 250 ms；新筛选立即取消/忽略旧响应（请求序号防止乱序覆盖）。
- 接近底部 300 px 时取下一页；到底后停止。`total` 显示在标题，`track_no` 显示在每行元数据前。
- `available` 行有播放、收藏；`evicted` 行只允许「重新制作」。Pin 操作以服务端返回为准并回写列表。

## 5. 页面与模块分工

1. **Design system + shell**：tokens、字体、背景图层、`SignalWave`、`RadioScaffold`、`BottomTextNav`、`PrimaryPillButton`、`SectionLabel`、`TrackRow`、`StatusDot`；四 Tab 外壳和全屏路由。
2. **On Air**：标题 → 元数据 → 声波/进度 → 播放控制 → 暖暖区块 → 下一首 → 主按钮状态。
3. **Request**：输入、示例、展开高级参数、提交/缓存命中/排队结果、等待策略。
4. **Live**：全屏连麦；权限、获取租约、状态机、计时、结束与释放。
5. **Queue**：将响起、正在成形、ETA、仅本人等待策略与取消、空态。
6. **Library**：搜索、筛选、分页、track_no、曲目动作、归档重制。

每个模块先有可替换的 fake 状态/网络层，再做真接口；任何页面都不直接发 HTTP 或持有 socket。

## 6. 里程碑与可验收交付

| 阶段 | 工作 | 可验收结果 |
| :--- | :--- | :--- |
| M0 设计契约 | 文档、token、固定文案、状态矩阵 | `docs/mobile/` 与实现一致，五屏验收口径明确 |
| M1 壳与设计系统 | Flutter 工程、主题、背景、组件、四 Tab 路由 | `flutter analyze` 与静态 golden 五屏通过 |
| M2 数据与播放 | 模型、REST、room WS、状态 reducer、listen PCM、重连 | 真后端上状态同步；开始/停止/暂停/切歌、重连恢复 |
| M3 核心交互 | 点歌、连麦、歌单、曲库 | 所有 P0 状态矩阵流程通过，错误/空态可见 |
| M4 质量与平台 | 权限、iOS 音频会话、无障碍、Golden、E2E、双端构建 | QA 计划中的 P0 用例通过，构建产物可运行；Android 后台播放不在 v1 范围 |

### 6.1 命令

```bash
cd products/ai-radio/app
flutter pub get
flutter analyze
flutter test
# 真机 / 模拟器，按需覆盖地址
flutter run --dart-define=AI_RADIO_CONTROL_URL=http://127.0.0.1:3300 \
  --dart-define=AI_RADIO_MEDIA_URL=http://127.0.0.1:3310
```

### 6.2 风险与应对

- **移动端 PCM 播放稳定性**：Web AudioWorklet 不可复用。M0 先用 3 分钟真流验证；若插件达不到无爆音与 1.5 秒内首声，则切原生平台通道。
- **后台播放**：iOS 已配置音频会话；Android 的 v1 版本没有前台服务与媒体通知，后台持续播放不在发布保证内。两端均需真机与系统版本验证。
- **照片背景的对比度**：每张背景需要 dimming/scrim 层；用 golden 检查标题与次级文字可读性。
- **扩展字段**：控制面快照包含 `track_no` 等字段；解析器容忍扩展字段、校验必需字段，并与现有 Web 类型保持同步。

## 7. 完成定义（Definition of Done）

- 五屏可交互，默认主流程（听 → 点歌 → 选等待策略 → 连麦 → 看歌单 → 曲库）无需 Web 端完成；
- `flutter analyze`、`flutter test` 零失败；golden 与 QA 用例有基线；
- 发布前在真实设备验证音频输出、麦克风权限、音频焦点与双端构建，结果记录在 PR 描述；
- docs 中最终状态与实现一致，不提交临时日志、验收截图或构建产物。
