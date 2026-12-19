# Midnight FM Flutter App 技术方案

> 状态：lean-launch 实现 · 截至 2026-12-19
> 范围：`products/ai-radio/app` 及移动端实际依赖的 `/v1/*` 契约。本文按 `lib/main.dart` → `LaunchRadioApp` → `LaunchShell` 的当前入口重写；旧的房间 / WebSocket / PCM / 麦克风 / 五屏方案不再是现行技术方案。

## 1. 工具链与依赖

| 项目 | 当前值 / 约束 | 来源 |
| :--- | :--- | :--- |
| Flutter / Dart | Flutter 3.44.8 stable，Dart 3.12.2；`environment.sdk: ^3.12.2` | `flutter --version`、`pubspec.yaml` |
| 应用身份 | `name: ai_radio`，显示名 `Midnight FM`；`version: 1.0.0+1`；Android applicationId `com.midnightfm.ai_radio` | `pubspec.yaml`、`android/app/build.gradle.kts` |
| 平台基线 | iOS 15.0；Android compile / min / target 使用 Flutter 默认值 | `ios/Podfile`、`ios/Runner.xcodeproj`、`android/app/build.gradle.kts` |
| 状态与依赖注入 | `flutter_riverpod ^3.5.0` | `pubspec.yaml` |
| HTTP | `dio ^5.11.1` | `pubspec.yaml`；`DioLaunchTransport` |
| 本地存储 | `shared_preferences ^2.5.6`；`flutter_secure_storage ^10.3.4` | `pubspec.yaml` |
| 音频 | `just_audio ^0.10.6`、`audio_session ^0.2.4`、`audio_service ^0.18.19`、`path_provider ^2.1.6` | `pubspec.yaml` |
| 分享 / 外链 | `share_plus ^13.3.1`、`url_launcher ^6.3.3` | `pubspec.yaml` |
| 测试 | `flutter_test`、`integration_test`、`fake_async ^1.3.3`、`flutter_lints ^6.0.0` | `pubspec.yaml` |
| 模型 | 手写不可变 Dart 类与显式 JSON 校验；无 `build_runner` / 代码生成步骤 | `launch_api.dart`、`launch_json.dart` |

`web_socket_channel`、`record`、`flutter_pcm_sound` 仍留在依赖与旧源码中，但不在当前入口的 import / 调用链里；不要据此把它写成现行架构。当前没有 Node / Python / PostgreSQL 客户端依赖。

### 1.1 模块地图

| 目录 / 文件 | 当前职责 |
| :--- | :--- |
| `lib/main.dart` | 竖屏、`ProviderContainer`、`AudioService.init`、挂载 `LaunchRadioApp` |
| `lib/src/app/launch_radio_app.dart` | `MaterialApp` 与 `LaunchShell`；不使用旧 `RadioApp` |
| `lib/src/core/launch/launch_api.dart` | `LaunchTransport` / `DioLaunchTransport`、`LaunchApi`、所有 launch DTO 与 `LaunchApiException` / `ProblemDetails` |
| `launch_bootstrap.dart` | `LaunchEnvironment`、bootstrap 文档解析、network → cache → builtin repository |
| `launch_flags.dart` | config 文档与 DTO、缓存、ETag 刷新、TTL / backoff、`LaunchFlagsController` |
| `launch_json.dart` | 显式类型 / 时间戳 / 枚举式读取与校验辅助函数 |
| `timeline_port.dart`、`just_audio_timeline_port.dart` | `TimelineAudioPort` 窄接口；`just_audio` + `audio_session` 生产适配器 |
| `timeline_math.dart` | `ServerClock`、位置 / 进度数学、`decideTimelineUpdate`、边界选择、`FallbackManifest` / `FallbackCursor` |
| `timeline_controller.dart` | `TimelineState`、`TimelineController`、状态机 / 轮询 / 边界 / fallback / sleep / 恢复 |
| `guest_session.dart` | guest token 模型、安全存储 + 内存兜底、`GuestSession` |
| `local_library.dart` | `SavedTrack`、`LocalLibraryController`、Liked / Recent SharedPreferences |
| `launch_links.dart` | 分享 URL / `SharePlusTrackShareService`、`mailto:` / 外链 `url_launcher` |
| `lib/src/core/audio/radio_audio_handler.dart` | `RadioAudioHandler`、`selectMediaArtName`、`attachRadioAudioHandler` |
| `lib/src/features/launch/*.dart` | 门禁、三 Tab 外壳、On Air / Request / Library、报告 / 设置 / sleep timer 面板 |
| `lib/src/design_system/*` | 主题 token 与纯表现组件 |
| `test/core/launch/`、`test/core/audio/`、`test/features/launch/` | 当前路径的单测、Widget 与 fake 基座 |
| `test/features/{on_air,request,live,queue,library}`、`test/core/{room,mic,audio}` 的旧文件、`test/visual/goldens/` | legacy 未挂载套件 / 旧五屏 golden；仍会被 `flutter test` 收集，但不是 lean-launch 验收面 |

## 2. 编译配置、启动与发布门禁

### 2.1 环境地址

| 变量 | debug 默认 | release 默认 | 覆盖方式 |
| :--- | :--- | :--- | :--- |
| `AI_RADIO_BOOTSTRAP_URL` | `http://127.0.0.1:3320/bootstrap.json` | `https://radio.lodejs.org/bootstrap.json` | `--dart-define` |
| `AI_RADIO_API_ORIGIN` | `http://127.0.0.1:3300` | `https://radio-api.lodejs.org` | 同上 |
| `AI_RADIO_CDN_ORIGIN` | `http://127.0.0.1:3300` | `https://radio-cdn.lodejs.org` | 同上 |
| `AI_RADIO_WEB_ORIGIN` | `http://127.0.0.1:3320` | `https://radio.lodejs.org` | 同上 |

`LaunchEnvironment.fromEnvironment` 在 release 下拒绝非 HTTPS 的 bootstrap / api / cdn / web；origin 类地址必须 host 有效、无 userInfo、无 path（除 `/`）、无 query / fragment；bootstrap URL 可带路径。`AppConfig` 的 `AI_RADIO_CONTROL_URL` / `AI_RADIO_MEDIA_URL` / `AI_RADIO_ROOM_SLUG` 是 legacy，不属于当前启动。

### 2.2 bootstrap.json

`LaunchBootstrap`（`schema_version=1`）需要：`api_origin`、`cdn_origin`、`web_origin`、`legal.{privacy_url,terms_url,support_email}`、`min_supported_version`、`latest_version`、`maintenance.{enabled,message}`、`fallback_playlist_url`、`updated_at`。`privacy_url` / `terms_url` / `fallback_playlist_url` 必须是 http(s) URL，release 要求 https；版本必须是 semver；邮箱要匹配。`LaunchBootstrapRepository` 先网络（`launchBootstrapTimeout = 2800ms`），失败读 `ai_radio_launch_bootstrap_v1` 缓存，仍无则用 `builtinFallbackBootstrap(environment)`。缓存写失败不影响启动。

### 2.3 flags 同步与门禁

`LaunchFlags` 从 `GET /v1/config` 解析 `schema_version=1`、`flags_version`、`ttl_sec`、`model_provider`、`flags.{radio_playback,text_song_request,live_song_generation,voice_call_in,ai_dj_live_voice,private_room,browser_webgpu_generation,official_ace_api,cloud_live_relay,paid_subscription,report_button,library_browse}`、`kill_switch`、`server_time_ms`，以及可选的 `maintenance` 与 `release`。`LaunchFlagsController` / repository 行为：缓存优先、ETag 条件 GET、304 只更新时间、刷新周期 `max(ttl, 60s)`、失败保留 last good 并以 5/15/30/60s + 20% jitter 重试、并发 single-flight、后台停 timer / 回前台立即刷新。无缓存且网络失败时 `LaunchFlags.safeDefault()`：播放 / 文本点歌 / 举报 / 曲库开启，直播生成、语音连麦、AI 主播、私房等默认关闭。

门禁取值：`maintenanceEnabled = flags.maintenance?.enabled ?? bootstrap.maintenanceEnabled`，`minSupportedVersion = flags.release?.minSupportedVersion ?? bootstrap.minSupportedVersion`，`latestVersion` 同理；store URL 只来自 `flags.release`，必须是空或绝对 https，缺省不显示更新按钮。`launchAppVersion = '1.0.0'`，比较只取 semver 的 major.minor.patch；小于最低支持版本显示更新门禁。维护门禁优先于更新门禁；门禁解除后 shell 自动调用 `TimelineController.onGateCleared()`，不要求用户再次点击（sleep hold 除外）。`serverRefreshSignal` 或回到 live 会触发 flags 重新校验。

第一次欢迎页：持久化 key `ai_radio_launch_welcome_confirmed_v1`。未确认显示 `Start listening`、`18+ only`、`AI-generated music`、`Privacy Policy` / `Terms of Use`；按钮一次点击直接 `start()`（同手势），不设 18+ checkbox。确认后进入三 Tab，之后的冷启动在首帧后自动 `start()`。

### 2.4 界面开关

| flags | 当前效果 |
| :--- | :--- |
| `library_browse.enabled` | `Library` Tab 是否出现 / 可操作；false 时选中 Library 回退到 On Air |
| `text_song_request.enabled` | Request 表单与 Library 行内 Request 是否可用；Request Tab 始终显示，禁用时给说明 |
| `report_button.enabled` | On Air / Library 的 Report 入口是否显示 |
| `radio_playback.enabled` | 由服务端 `GET /v1/station/now` 的 503 `PLAYBACK_DISABLED` 门禁体现；客户端不单独读它 |
| `live_song_generation.*`、`voice_call_in.*`、`ai_dj_live_voice.*`、`private_room.*` | 兼容解析字段；lean-launch 默认关闭，不驱动当前页面 / 音频路径 |
| `kill_switch.*`、`model_provider`、`browser_webgpu_generation`、`official_ace_api`、`cloud_live_relay`、`paid_subscription` | 当前客户端仅解析 / 存储；不作为用户可见能力或页面开关 |

## 3. REST 与 CDN 契约（当前 App 实际使用）

REST 根为 bootstrap 的 `apiOrigin`；所有 `/v1` 响应为 `Cache-Control: no-store`，错误使用 ProblemDetails 风格 JSON（`type,title,status,detail,instance`，可带 `code`）。`DioLaunchTransport` 默认 connect / send 4 s、receive 5 s；`LaunchApi` 常规超时 5 s，`/v1/station/now` 2.6 s；bootstrap 2.8 s，fallback manifest 2.8 s。

| 方法 | 路径 | 认证 | 请求 / 响应要点 |
| :--- | :--- | :--- | :--- |
| GET | `/v1/config` | 无 | 返回 flags 文档；支持 `If-None-Match` / `ETag`，304 表示缓存仍有效。`ttl_sec > 0`，`flags_version` 用于版本追踪 |
| POST | `/v1/session` | 无 | 服务器接受可选 `{client_session_id, device_id}`（各 ≤128 字符）；App 当前发空 JSON body，且不发 `X-Radio-Client`，所以从响应 JSON 取 `guest_token`、`token_id`、`expires_at`。返回 200，也设置 cookie，但 App 不使用 cookie。受 session 限流；错误如 `SESSION_RATE_LIMITED` |
| GET | `/v1/station/now` | 无 | 共享时间线快照，见下。维护 / 禁播 / 无曲库分别 503 `MAINTENANCE_MODE` / `PLAYBACK_DISABLED` / `NO_LIBRARY_TRACKS` |
| GET | `/v1/library?q=&limit=&offset=` | 无 | `q` 走服务端词表 / 同义词语义排序；无 q 保持常规顺序。服务器 `limit` 1–100（默认 50）、`offset` ≥0；App 固定每页 30。响应 `{items: LaunchLibraryItem[], total}`；track 书目含 `id,track_no,title,caption,duration_sec,tags,language,vocal_style,play_count,is_pinned,audio_path,is_ai_generated`（`lyrics` 可选）。`library_browse` 关闭时 403 `FEATURE_DISABLED` |
| GET | `/v1/tracks/:id` | 无 | `{schema_version:1, track: LaunchLibraryItem}`；用于分享落地页取单曲信息；不可用 / 已下架返回 404 `TRACK_NOT_FOUND` |
| POST | `/v1/requests` | `Authorization: Bearer <guest_token>` | 客户端总是带 `Idempotency-Key`（UUID v4，≤128 可打印字符）。Body 二选一：`{prompt}`（trim 后 1–300 字符）或 `{track_id: uuid}`（直接选库，prompt 可省略）。服务器还有可选 `title` / `lyrics` / `vocal_style` / `language` / `target_duration_sec` / `wait_policy` 字段和内容过滤；**当前 UI 不发送这些可选字段**。返回 200，`outcome` 为 `library_match`、`queued` 或 `no_match`；有 `request_id, degraded, disabled_reason, message, track, queue_position, eta_seconds, scheduled_start_at_ms, request, similar_tracks`。`no_match` 最多给 3 个可直接用 `track_id` 再点的相似曲目 |
| GET | `/v1/requests/:id` | `Authorization: Bearer <guest_token>` | 仅 token 自己的请求；返回同一 `LaunchRequestResponse` 及当前 `request.status` / 队列 / ETA。App 只对 `outcome=queued` 的结果每 9 s 轮询，最多 120 次（约 18 分钟），遇 `scheduled` / `completed` / `failed` 或其他 outcome 停止 |
| POST | `/v1/report` | 可选 guest；App 会带 Bearer | Body：`reason` ∈ `copyright, sexual_content, hate_harassment, violence, misinformation, other`；可选 `track_id`、`request_id`（UUID）、`details`（≤1000 字符）。返回 201 `{id,status:'received',created_at}`；受 IP 限流（`REPORT_RATE_LIMITED`） |

`GET /v1/station/now` 的 `200` body（`schema_version=1`）：`server_time_ms`、`schedule_version`、`track{id, track_no, title, caption, duration_sec, is_ai_generated, audio_path, audio_path_opus}`、`started_at_ms`、`offset_sec`、`ends_at_ms`、`next_track{id,title}|null`、`next_track_id|null`。`offset_sec = clamp((server_time_ms - started_at_ms) / 1000, 0, duration)`；`audio_path` 形如 `/tracks/<uuid>.m4a`。服务端保证动态重排保留当前段并只替换尚未开始的 segment，所以客户端同 track 的轮询不能重启音频，只把更高 `schedule_version` 存为 pending，到边界才应用。

### 3.1 CDN / fallback 契约

| 方法 | 路径 | 说明 |
| :--- | :--- | :--- |
| GET | `<fallback_playlist_url>`（默认 `<apiOrigin>/manifests/fallback.json`） | `LaunchFallbackManifest`：`schema_version=1`、`schedule_version`、`generated_at`、`epoch_ms`、`gap_ms`、`tracks[{id,title,caption,duration_sec,is_ai_generated,audio_path}]`；`tracks` 非空且每首 duration 正数。App 用 `epoch_ms` + 各段 duration / gap 循环定位当前 track。`generated_at` 可缺省（默认为 0），`gap_ms` 可缺省（默认 0） |
| GET / HEAD | `<cdnOrigin>/tracks/<uuid>.m4a` 或 `.opus` | 非公开列出的媒体文件；支持 `Range` / `HEAD`；源站失败返回 `TRACK_AUDIO_NOT_FOUND` / `AUDIO_UPSTREAM...`。App 当前只取 `audio_path`（`.m4a`）；`.opus` 契约存在但当前客户端不消费。服务端校验 `audio_status=available` 且未被下架 |

### 3.2 错误与重试边界

`LaunchApiException` 包装 `ProblemDetails`、HTTP status 与 `isNetwork`，并提供 `isUnauthorized`、`isFeatureDisabled`、`isRateLimited`、`isMaintenance`、`isPlaybackDisabled`。UI 按 code / status 映射英文文案，不显示 raw exception 或 detail。网络超时统一成 `NETWORK_ERROR`。401 处理在两条路径不同：点歌 POST 与轮询 GET request 会调用 `refreshAfterUnauthorized()`（清 token 后强制重取），用同一个幂等键重放一次；举报用 `peekToken()`，只在已有 token 时带 Bearer，带 token 收到 401 就改发无 Bearer 请求一次，绝不为了举报签发 session。网络 / 5xx / 401 失败时请求页保留幂等键（内容改变才换新 UUID），非重试类 4xx 会清键。

当前 App **不调用**旧 `api/v1/rooms/:roomSlug/*`、`/ws/rooms/*`、`/ws/media/...` 等路径；也不请求 `/api/v1/private-rooms`。

## 4. 核心实现约定

### 4.1 `TimelineController`

- 常量：tick 250 ms、poll 15 s、stall 7 s、fallback 拉取 2.8 s、live 连接最多 2 次、连续 poll 失败阈值 2、sleep fade 30 s。实现细节与不变式见 `architecture.md` 第 4 节。
- 公开控制只有 `start`、`retry`、`togglePlayPause`、`pause`、`resume`、`toggleMute`、`setVolume`、`setSleepTimer`、`onAppBackgrounded`、`onAppResumed`、`onGateCleared`；不存在 seek / skip。音量 = `(_muted ? 0 : _volume) * _sleepFadeFactor`。
- 关键不变量：`_pauseLatched = _pausedByUser || _sleepHoldPaused || phase==paused`；所有跨 `await` 的启动 / 轮询 / 边界 / 恢复续体在改写状态或调用 port 前检查它以及 disposed / 当前 track / source。sleep 到期同时置 `_sleepHoldPaused` 和 `_pausedByUser`；`onAppResumed` 不清锁存。
- 测试（`timeline_controller_test.dart`、`timeline_sleep_timer_test.dart`、`timeline_background_stall_test.dart`、`test/core/audio/handler_invariants_test.dart`）用 `FakeTimelinePort` 与 `fakeAsync` 验证；controller 不直接依赖插件类型。

### 4.2 音频适配器与 handler

- `JustAudioTimelinePort` 的依赖是 `JustAudioPlayerDriver` 与 `JustAudioSessionDriver`。生产 driver 构造 `AudioPlayer(handleInterruptions: false, handleAudioSessionActivation: false)`；`audio_session` 是唯一 session 所有者。`load` 先 `stop()` 再 `setUrl`，play 前 `setActive(true)`，false 或缺失则抛 `StateError` 并不得调用 player.play。自有 pause / system pause / becoming noisy / dispose 都 `setActive(false)`；duck 降到 30%，恢复；interruption 结束不自动恢复。
- `JustAudioTimelineEventMapper` 处理 `PlayerState` 与错误来源：每次 load 重新布防，completed 每源至多一次，自己发起的 pause 不广播为外部 paused，外部 paused 仍广播，error 每源锁存一次。
- `RadioAudioHandler` 的 metadata、control、artwork 与 `playingIntent` 映射见 architecture §5.2。`attachRadioAudioHandler` 在 `main.dart` 中仅执行一次，使用 `container.listen(..., fireImmediately: true)`。handler 和 controller 共用同一 `ProviderContainer`。
- 在 Widget 测试中 `main.dart` 不执行，所以 handler 测试直接构造 container / handler 并调用 `play()` / `pause()` / `updateFromTimeline()`；系统 FGS / 媒体键只能由真机 QA 覆盖。

### 4.3 本地数据

- `GuestSession`：`ensureToken({forceRefresh})` single-flight；内存 → `GuestTokenStorage.read()`；剩余寿命 ≤60 s 视为即将过期；成功签发后才写入（`token` 非空、未过期）。`SecureGuestTokenStorage` 用 `flutter_secure_storage`；`ResilientGuestTokenStorage` 在插件 read/write 抛错时切换到本进程内存，并在之后继续用内存值。`invalidate()` 清缓存和 storage，`refreshAfterUnauthorized()` = invalidate + `ensureToken(forceRefresh: true)`。
- `LocalLibraryController`：`localLibraryRecentLimit=20`，`localLibraryRecentThreshold=5s`；`_load` 解码 JSON 并逐条 `SavedTrack.tryParse`（id、title 非空；duration>0；audioPath 非空；非法字段丢弃），重复 id 跳过；`build()` 每秒 ticker 读 `TimelineState`，仅 `isPlaying && hasTrack` 时累计，同一 id 连续到 5 s 才 `addRecent`（新到前、去重、截断 20）。`toggleFavourite` 无数量上限，新收藏插到最前；`clearRecent` 仅清 Recent。写盘都 best-effort，失败不回滚内存态。
- 分享链接：`launchTrackShareUri(webOrigin, trackId)` 生成 `/?track=<uuid>`；`shareTrack` 的文本是 `'$title — Midnight FM\n$caption\n$url'`（caption 为空则去掉一行）。设置页版本显示 `Version $launchAppVersion (1)`（常量，不读平台 package metadata）；支持邮箱来自 bootstrap。

## 5. 平台工程、构建与测试命令

### 5.1 平台配置要点

- Android：`AndroidManifest.xml` 声明 `INTERNET`、`MODIFY_AUDIO_SETTINGS`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`；`RECORD_AUDIO` 用 `tools:node="remove"` 明确移除，且没有 `uses-feature android.hardware.microphone`。`com.ryanheise.audioservice.AudioService` 注册 `foregroundServiceType=mediaPlayback`，`MediaButtonReceiver` 注册 `MEDIA_BUTTON`。`res/xml/network_security_config.xml` 的 base 禁止明文，仅 localhost / 127.0.0.1 / 10.0.2.2 例外。通知渠道 id 为 `com.midnightfm.ai_radio.playback`，小图标 `drawable/ic_stat_midnight_fm`，通知色 `0xFFC46A3C`。
- iOS：`Info.plist` 含 `UIBackgroundModes: audio`，`NSAllowsLocalNetworking=true`，没有 `NSMicrophoneUsageDescription`；`Podfile` 的 `platform :ios, '15.0'` 与工程 deployment target 均为 15.0。
- 资源：`assets/images/` 包含背景与 `media_art_{lamp,city,forest}.jpg`；字体是仓库内静态文件（Noto Serif SC / Noto Sans SC / Inter）。无运行时字体 / 封面下载。

### 5.2 命令

```bash
cd products/ai-radio/app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter test --no-pub test/core/audio/handler_invariants_test.dart
flutter build apk --debug
flutter build ios --simulator --no-codesign
```

本地集成 E2E 需要 api / bootstrap / CDN 运行在 `127.0.0.1:3300` 与 `127.0.0.1:3320`：

```bash
# Android 真机或模拟器（把宿主端口反向映射到设备）
adb reverse tcp:3300 tcp:3300 && adb reverse tcp:3320 tcp:3320
flutter test integration_test/launch_e2e_test.dart -d <device-id>
```

iOS 模拟器可直接用 `127.0.0.1` 访问宿主。E2E 从 `LaunchRadioApp` 直接挂载同一 `ProviderContainer`，不经过 `main.dart` 的 `AudioService.init`；它验证启动 / 一键进入 / 实时进度推进 / 本地暂停与重新加入 / 文本点歌 / Library / 举报 / 设置 / legal，不代替 handler / 系统媒体面 / 真机 `AudioTrack` 验证。

### 5.3 已执行的静态与测试证据（2026-12-19 文档复核）

- `flutter analyze --no-pub`：`No issues found!`。
- `flutter test --no-pub --reporter=compact`：`+482: All tests passed!`。这是**完整**套件数，包含仍在仓库中的 legacy 单测 / 旧五屏 golden；它们不是 lean-launch 页面的验收证据。
- 真机 / 模拟器2026-12-19 内部设备验证记录（未随仓库分发）；未完成的手工项见 `qa-plan.md`。

## 6. 交付状态与已知边界

lean-launch 实现以 lean launch 为单一现状：/v1 请求、三 Tab、严格直播、匿名 guest、本地 Liked / Recent、sleep timer、分享、举报、可选的曲库 / 请求 / 举报 flags 与更新门禁均已接通；旧架构能力见 `architecture.md` 第 9 节，不得写成已交付。发布前仍需在物理设备上完成音频可听性、实体耳机 / 蓝牙媒体键、来电与路由切换、实体 iPhone 锁屏控制、真实 15 / 30 / 60 分钟 sleep 到期、release / profile 构建等检查；没有真实 iPhone / 蓝牙 / CI 自动化时不得写“已验证”。

已知限制：服务端匹配是受控词表 + 同义词 + 词面权重（`service/src/modules/launch/library-match.ts`），不是向量语义模型；当前曲库 / 推荐结果的相关性需人工抽检。封面位是内置 3 张策划图按 trackId 稳定哈希选择，不是服务端封面。sleep timer / 音量 / mute 不持久化，进程被杀后丢失；bootstrap / flags / fallback 缓存是恢复线索而非服务端事实。`launchAppVersion` 是代码常量，设置页版本显示与商店版本可能漂移。`flutter test` 中包含 legacy 用例，不能把总数当作 lean-launch 的覆盖人数。
