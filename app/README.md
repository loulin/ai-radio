# Midnight FM — Flutter App

**状态：lean-launch 客户端，2026-12-19（对照 `app/lib/src` 源码）。** `lib/main.dart` 只挂载 `LaunchRadioApp`，客户端源码只包含当前 lean launch 路径。旧版 RadioApp、五屏、PCM、麦克风与 WebSocket 源码及相关依赖已从 App 移除。产品范围见 [PRD](../docs/product/prd.md) 与 [交互规范](../docs/product/interaction-spec.md)，顶层说明见 [产品 README](../README.md)。

## 当前客户端表面

- 入口：欢迎页只有一个主操作 `Start listening`，没有阻塞式 18+ 勾选框（18+ 仅在法务 / 页脚）。界面文案全英文。当前 Android manifest 显式移除 `RECORD_AUDIO`，iOS 无麦克风用途声明；App 没有语音或麦克风入口。
- 三个标签页：`On Air`、`Request`、`Library`（`Library` 随 `library_browse` flag 显示）。
- `On Air`：当前曲目、简介、`AI-generated music`、只读直播进度、`Up next`（纯文本）、播放 / 暂停、静音、`Save to Liked` / `Remove from Liked`、分享、`More options`（`Share this track`、`Sleep timer`、`Report this track`）。
- `Request`：文字点歌，提交后显示服务端真实结果、队列位置 / ETA 与可选 `similar_tracks`；曲库行的主操作是 `Request`，`Report` 收在 overflow 菜单。
- `Library`：`Songbook`、`Liked`、`Recent`。`Songbook` 来自 `GET /v1/library`；Liked / Recent 只保存在本设备（SharedPreferences）。Recent 最长 20 条、最新优先、按 id 去重，连续播放满 5 秒才记录。
- `Sleep timer`：15 / 30 / 60 分钟或取消；最后 30 秒音量线性渐弱，到点暂停并保持暂停。之后手动 `Play` 重新拉取直播时间轴并恢复音量。
- `Share`：通过 `share_plus` 发送 `webOrigin/?track=<uuid>` 链接；`url_launcher` 打开外部链接与支持邮箱。

## 时间轴与播放架构

`TimelineController`（Riverpod `Notifier`）拥有唯一的播放状态；UI 不直接操作音频端口。

```text
LaunchApi (GET /v1/station/now, 每 15 s 轮询)
  -> TimelineController (时钟 / 边界 / 重连 / fallback / 睡眠 / 本地状态)
  -> TimelineAudioPort -> JustAudioTimelinePort -> just_audio (m4a)
  -> RadioAudioHandler -> audio_service / Now Playing
```

- 传输：普通 HTTP `m4a`，不建立 PCM 或房间 WebSocket。`audio_path` 由 bootstrap 的 CDN origin 解析。
- `JustAudioTimelinePort` 使用 `just_audio`，`audio_session` 是唯一音频焦点与会话激活持有方。`handleInterruptions=false`、`handleAudioSessionActivation=false`，焦点只由 `audio_session` 管理；打断结束后绝不自动恢复；`becomingNoisy`（如拔耳机）会暂停。
- 时钟：`GET /v1/station/now` 的 RTT 中点用于校正服务端时钟；进度按单调时钟推进，并用端口上报位置重新锚定。每 15 s 轮询；曲目中间轮询只更新 `Up next` 与 `pendingScheduleVersion`，不重启音频；只在曲目边界应用新 `schedule_version`；新曲目 id 则切换到新的直播位置。
- 严格直播：用户进度只读，UI 不暴露 seek / skip。`resume()` 在 live source 下必须重新请求 `/v1/station/now`，按新快照定位到当前直播点，而不是从暂停时冻结的 `positionSec` 续播。
- 失败与 fallback：live 连接最多尝试 2 次，重试间隔进入 `reconnecting`；失败或轮询失败达到阈值后，使用按时钟对齐的 `/manifests/fallback.json`（`Backup playlist`），并自动尝试恢复直播。fallback 进度也按服务端时钟对齐。
- 暂停闩锁：`_pausedByUser || _sleepHoldPaused || phase == paused` 为真时，在途异步结果（轮询、恢复、边界、重试）必须在 await 后重新检查，不得加载 / 开始音频或覆盖 paused 状态。app 回到前台不会绕过用户暂停或睡眠到期暂停。

### 时间轴状态

`TimelinePhase`：`idle`、`loading`、`buffering`、`playing`、`paused`、`reconnecting`、`fallback`、`error`；`TimelineSource`：`live`、`fallback`。`isPlaying` 包含 `playing` 与 `fallback`。

| 阶段 | 含义 | 主要出口 |
| :--- | :--- | :--- |
| `idle` | 尚未 `start()` | `loading` |
| `loading` | 启动，读取 bootstrap / API，状态文案 `Tuning in…` | `buffering`、`reconnecting`、`fallback`、`error` |
| `buffering` | 加载 CDN URL、对齐 seek、等待端口开始 | `playing`、`paused`、`error` |
| `playing` | 直播片段播放中 | `paused`、边界切换、`fallback`、`error` |
| `paused` | 用户暂停或睡眠定时到期；提示 `Play rejoins the live station.` | `buffering`（重新取 `/now`）或 `error` |
| `reconnecting` | live 连接尝试之间的重试态 | `playing`、`fallback`、`error` |
| `fallback` | 时钟对齐的备用播放列表 | 自动尝试恢复 live、`paused`、`error` |
| `error` | 明确失败（无信号、播放不可用、服务端 gate） | 重试 / `Play` 重新开始 |

### 系统媒体（Now Playing）

- `main.dart` 在启动时通过 `AudioService.init` 注册 `RadioAudioHandler`；Android 声明 `AudioService` 前台服务（`mediaPlayback`）与 `MediaButtonReceiver`。
- `MediaItem` 含曲名、简介、时长、`isLive`、来源（`Midnight FM · On Air` / `Midnight FM · Backup`）与封面。封面从 `media_art_lamp.jpg`、`media_art_city.jpg`、`media_art_forest.jpg` 按 `trackId` 确定性选择，写入临时目录后以 `file://` 的 `artUri` 提供给系统。
- 只暴露播放 / 暂停（以及停止 -> 本地暂停）。`seek`、`skipToNext`、`skipToPrevious` 为空实现，不假装支持。
- `playingIntent = state.isPlaying || (state.isBusy && state.hasTrack)`：有真实曲目而处于忙碌态时维持系统 `playing` 意图，避免 Android 前台服务在曲目边界退出；冷启动还没曲目时不会这样声明。`paused` / `idle` / `error` 才表示非播放状态。

## 数据、配置与本地状态

| 数据 | 存放 | 说明 |
| :--- | :--- | :--- |
| Bootstrap | SharedPreferences 缓存 + 内置 fallback | 网络优先，2.8 s 超时；Release 强制 HTTPS；配置 `api_origin`、`cdn_origin`、`web_origin`、法务链接、维护与版本门槛。 |
| Flags | SharedPreferences + 内存 + 后台静默刷新 | `GET /v1/config`；缺失时使用安全默认（`radio_playback`、`text_song_request`、`report_button`、`library_browse` 为 true，其余高成本项 false）；状态错误时保留上次好配置并退避重试。 |
| Guest token | `flutter_secure_storage`（不可用时内存） | `POST /v1/session` 签发的匿名 token；仅用于点歌 / 举报等写操作，不是用户账号。 |
| Liked / Recent | SharedPreferences | 每设备独立，无后端同步。 |
| 睡眠定时 | 内存 | 倒计时 + `setVolume` 渐弱；不持久化。 |

`launch_bootstrap.dart` 内置 release 默认 `https://radio.lodejs.org`、`https://radio-api.lodejs.org`、`https://radio-cdn.lodejs.org`；debug 与测试使用 `127.0.0.1`。

平台网络策略：Android 的 `src/main/res/xml/network_security_config.xml` 只允许 HTTPS；`localhost` / `127.0.0.1` / `10.0.2.2` 的明文例外只存在于 `src/debug/res/xml/network_security_config.xml`，release/profile 不包含该例外。iOS 本地开发所需的 `NSAllowsLocalNetworking` 仍保留在主 `Info.plist`，当前未按构建配置拆分 release plist；release 对 bootstrap / API / CDN 的 HTTPS 约束由 `LaunchEnvironment` 内置生产地址和 `requireHttps` 校验保证，而不是 ATS 级隔离。

## 运行

```bash
cd products/ai-radio/app
flutter pub get
flutter run
```

Debug 默认 bootstrap 为 `http://127.0.0.1:3320/bootstrap.json`，API 与 CDN 为 `http://127.0.0.1:3300`，web origin 为 `http://127.0.0.1:3320`。在 Android 真机 / 模拟器上先执行：

```bash
adb reverse tcp:3300 tcp:3300
adb reverse tcp:3320 tcp:3320
flutter run
```

可用 `--dart-define` 覆盖 `AI_RADIO_BOOTSTRAP_URL`、`AI_RADIO_API_ORIGIN`、`AI_RADIO_CDN_ORIGIN`、`AI_RADIO_WEB_ORIGIN`。运行时 API / CDN / web origin 来自取到的 `bootstrap.json`；后三个 define 同时作为内置 fallback 的地址。

## 测试与验证

```bash
flutter analyze
flutter test
flutter test integration_test/launch_e2e_test.dart -d <device-id>
```

集成测试需要本地服务与 web 栈已启动；Android 上先做上面的 `adb reverse`，iOS 模拟器直接访问 `127.0.0.1`。单测覆盖：bootstrap / flags / API 解析、时间轴数学与轮询、严格直播恢复、睡眠定时、本地 Liked/Recent、`just_audio` 端口与音频焦点、`RadioAudioHandler` 的无障碍 / 不变量 / 封面，以及各 launch 页面的 Widget 测试。

验证边界（2026-12-19 快照）：`flutter analyze --no-pub` 通过，`flutter test --no-pub` 256 passed；这些结果需在各自开发机按上面的命令重新执行，不代表其他机器自动通过。仍需要真机人工确认的项目包括实体 iPhone 锁屏 / 控制中心、真实扬声器听感、有线或蓝牙按键、来电 / 路由切换、真实 15/30/60 分钟到期，以及生产部署 / 商店提交。法务页已说明人声（如有）为合成，且 App 不含麦克风录音权限或插件。

## 目录

```text
lib/main.dart                         入口；初始化 audio_service 并挂载 LaunchRadioApp
lib/src/app/launch_radio_app.dart     lean launch 根 Widget
lib/src/core/launch/                  bootstrap、flags、API、guest session、时间轴控制器、just_audio port、本地曲库
lib/src/core/audio/radio_audio_handler.dart  audio_service handler 与 Now Playing 元数据 / 封面
lib/src/features/launch/              On Air / Request / Library、设置、举报、睡眠定时、法务页面
lib/src/design_system/                Warm Signal tokens、主题、组件
assets/images/                        氛围背景与媒体封面（media_art_*.jpg）
assets/fonts/                         Noto Serif SC、Noto Sans SC、Inter
test/                                 launch 单元 / Widget 测试与 App Store 配置回归测试
integration_test/launch_e2e_test.dart 本地栈端到端
```

App 源码树中不再保留 `core/room`、`core/realtime`、`core/mic`、`core/audio/pcm_*` 或旧 `features/{on_air,request,live,queue,library}`；`pubspec.yaml` 也不再包含已退役的麦克风 / PCM / WebSocket 依赖。

## 资源与许可

字体、背景与媒体封面的来源说明见 [ASSETS.md](./ASSETS.md)。Noto Serif SC、Noto Sans SC 与 Inter 采用 SIL Open Font License 1.1，许可文本随 `assets/fonts/OFL-*.txt`。
