# Midnight FM Flutter App 架构设计

> 状态：lean-launch 实现 · 截至 2026-12-19
> 范围：`products/ai-radio/app`。入口 `lib/main.dart` 只挂载 `LaunchRadioApp` → `LaunchShell`；下文“当前”均指这条发布路径。此前按单一房间、控制面 WebSocket、PCM 直播与连麦编写的移动端架构已不适用，本文替换该口径。

## 1. 产品边界与系统上下文

Midnight FM 是 AI 生成音乐的深夜直播电台（海外 lean launch）。当前 App 面向 iOS / Android 竖屏手机，UI 文案支持十种语言（默认英文，阿拉伯语 RTL；法律正文保持英文并有本地化提示）。产品没有账号：全部听众共享同一条由服务端调度的时间线；App 是这条时间线的消费者，不是调度权威。点歌时才懒创建一个匿名 guest token，用于限流和请求归属；举报优先复用已有 token，不为了举报新建会话。它不构成用户档案。

```text
LaunchEnvironment → bootstrap.json → apiOrigin / cdnOrigin / webOrigin / 法务与门禁参数
LaunchApi → /v1/config /v1/session /v1/station/now /v1/library /v1/requests /v1/report
just_audio → cdnOrigin 上的 .m4a 音频；失败时读 fallback manifest / 播放备份曲目
TimelineController → RadioAudioHandler → audio_service → 系统媒体卡片 / 媒体键 / 前台服务
```

- 当前没有 WebSocket 控制流、没有媒体面 WebSocket、没有 PCM 解码或麦克风采集路径。历史源码和旧接口不代表当前可达能力，见第 9 节。
- 只消费 `/v1/*`、`bootstrap.json`、fallback manifest 与 CDN 音频；不直连 PostgreSQL、MOSS、ACE Music 或媒体 worker。
- 所有 REST `/v1/*` 的基地址来自 bootstrap 的 `api_origin`（`launch_api.dart` 中 `launchApiProvider`）；音频和 fallback manifest 地址由 `cdn_origin` / `fallback_playlist_url` 解析（`launch_bootstrap.dart`）。
- UI 状态全部来自 `TimelineState`、`FlagsSnapshot`、`BootstrapResolution` 与本地书架状态；页面通过 provider 调用 API，不直接构造 HTTP 客户端、也不持有播放器。

## 2. 分层与装配

| 层 | 位置 | 职责 |
| :--- | :--- | :--- |
| 入口 / 系统集成 | `app/lib/main.dart`、`app/lib/src/app/launch_radio_app.dart` | 创建根 `ProviderContainer`，注册音频服务，挂载 `LaunchRadioApp`；不经过旧 `RadioApp` |
| 外壳 / 页面 | `lib/src/features/launch/` | 启动门禁、欢迎页、On Air / Request / Library 三个 Tab、sleep timer / report / settings 面板、搜索与点歌交互 |
| 时间线应用状态 | `lib/src/core/launch/timeline_controller.dart`、`timeline_math.dart`、`timeline_port.dart` | 直播时间线状态机；RTT 对时、轮询、曲目边界、fallback、sleep timer、音量、恢复 |
| 数据与启动边界 | `lib/src/core/launch/launch_api.dart`、`launch_bootstrap.dart`、`launch_flags.dart`、`guest_session.dart`、`local_library.dart`、`launch_links.dart` | 显式 DTO / JSON 校验、HTTP 端口、bootstrap 与 flags 缓存、guest token、本地书架、分享链接 |
| 音频适配 | `lib/src/core/launch/just_audio_timeline_port.dart` | 单个 `just_audio` 播放器、`audio_session` 焦点、中断与路由事件、播放器事件映射 |
| 系统媒体面 | `lib/src/core/audio/radio_audio_handler.dart` | `audio_service` handler：MediaItem / 播放控制 / Android 前台服务意图 / 封面文件缓存 |
| 设计系统 | `lib/src/design_system/` | 主题、字体、背景、按钮等纯表现组件，不读取网络或时间线状态 |

依赖方向是 `features → core / design_system`、`core/audio → core/launch`；`core/launch` 不反向依赖 `features`。所有外部 SDK 都被 `TimelineAudioPort`、`LaunchTransport`、`BootstrapFetcher`、`GuestTokenStorage` 等窄接口包住，单元与 Widget 测试通过 provider override 注入 fake。

### 2.1 根 provider 与装配

| Provider | 类型 / 作用 |
| :--- | :--- |
| `launchEnvironmentProvider` | 从编译期 define 解析 bootstrap / api / cdn / web 地址与是否 release（`LaunchEnvironment.fromEnvironment`） |
| `launchBootstrapControllerProvider` | `AsyncNotifier<BootstrapResolution>`：网络 → 上次有效缓存 → 内置 fallback；解析后提供 `api_origin` 等 |
| `launchApiProvider` | `FutureProvider<LaunchApi>`：等 bootstrap 完成后，用其 `apiOrigin` 与 `DioLaunchTransport` 构造客户端 |
| `launchFlagsControllerProvider` / `launchFlagsProvider` | 缓存优先、条件 GET 同步 `/v1/config`；失败保留最后有效配置，控制刷新节奏与恢复；`launchFlagsProvider` 在未加载时给 safe defaults |
| `guestSessionProvider` | 懒创建的单飞 guest token 服务；安全存储优先、内存兜底 |
| `timelineAudioPortProvider` / `timelineMonotonicMsProvider` / `timelineControllerProvider` | 真实 `JustAudioTimelinePort`、单调时钟、根 `TimelineState`；测试覆盖 port 与时钟 |
| `localLibraryControllerProvider` | 本设备 Liked / Recent 状态与持久化，并每秒检查时间线播放时长 |
| `trackShareServiceProvider` / `externalLinkLauncherProvider` | `share_plus` 与 `url_launcher` 适配器 |

`main.dart` 在 `runApp` 前创建 container 并调用 `AudioService.init`，把**同一个** container 传给 `RadioAudioHandler`，再用 `attachRadioAudioHandler` 订阅 `timelineControllerProvider`。Widget 测试直接挂 `LaunchRadioApp`，不经过 `main.dart` 和 `audio_service`。

## 3. 状态所有权

| 事实 | 权威来源 | App 内所有者 | 持久化 / 刷新 |
| :--- | :--- | :--- | :--- |
| 当前曲目、started/ends、offset、next、schedule version | 服务端 `GET /v1/station/now` | `TimelineState`（`TimelineController`） | 不持久化；启动、每 15 s 轮询、边界、恢复时重新取 |
| 本设备播放 / 暂停 / buffering / fallback / error | 客户端时间线状态机 | `TimelineState` + 内部锚点 | 不持久化；进程重建后需用户或自动启动重新加入直播 |
| 维护、最低版本、功能 flags、TTL、store URL | `bootstrap.json` 与 `GET /v1/config` | `LaunchFlagsController`、`LaunchShell` | SharedPreferences 缓存最后有效文档；过期仍先显示再后台校验 |
| 匿名 bearer token | `POST /v1/session` | `GuestSession` | Keychain / Android Keystore（失败时仅本进程内存）；到期前 60 s 视为需刷新 |
| Liked、Recently played | 仅本设备 | `LocalLibraryController` | SharedPreferences；Recent 最多 20 条 |
| 欢迎页是否已确认 | 仅本设备 | `LaunchShell` | SharedPreferences boolean |
| sleep 剩余时间、mute、音量、fade 因子 | 仅本进程 | `TimelineController` 内部 + `TimelineState` | 不持久化 |
| 点歌 / 举报结果、搜索词、排队位置 | 页面 / 请求响应 | 页面 state | 页面内短期；queued 结果按 request id 轮询 |
| 系统媒体卡片 | 由 `TimelineState` 派生 | `RadioAudioHandler` | 不独立存储；只镜像权威状态 |

规则：服务端提供曲目调度与可播放性；本地 Liked / Recent 只是设备内快照，不回写服务端，也不承担授权、计费或删除事实。客户端不推算服务端权威时间，只用 RTT 校正后的本地单调时钟做展示插值，并在轮询 / 恢复时重新校准。

## 4. 时间线状态模型

`TimelineState` 的关键字段：`phase`、`source`（`live` / `fallback`）、`trackId`、`title`、`caption`、`durationSec`、`positionSec`、`playerPositionSec`、`nextTitle`、`scheduleVersion`、`pendingScheduleVersion`、`rttMs`、`serverOffsetMs`、`isMuted`、`volume`、`errorMessage`、`sleepRemainingSec`。派生：`isPlaying = playing || fallback`、`isBusy = loading || buffering || reconnecting`、`hasTrack`、`progress`。

| phase | 含义 | isPlaying | isBusy |
| :--- | :--- | :---: | :---: |
| `idle` | 尚未开始 | 否 | 否 |
| `loading` | 首次启动 / 切换到 fallback manifest | 否 | 是 |
| `buffering` | 正在 load / seek / play 当前段，或等待 fallback gap | 否 | 是 |
| `playing` | 正在播放服务端直播段（`source=live`） | 是 | 否 |
| `fallback` | 正在播放备份清单（`source=fallback`） | 是 | 否 |
| `paused` | 本地暂停、系统音频暂停或 sleep 到期保持 | 否 | 否 |
| `reconnecting` | 播放中断 / 轮询恢复中的过渡态 | 否 | 是 |
| `error` | 无法播放、服务端门禁或恢复失败 | 否 | 否 |

### 4.1 加入直播与展示

1. `start()` 先取 bootstrap / `LaunchApi`，绑定 port，再计时 `GET /v1/station/now`。`offset` 由 `serverNowMs - startedAtMs` 得出并 clamp 到 `[0, duration]`，随后 `port.loadQueue([当前曲目, 后续可播曲目最多 2 首], initialPosition: offset)`、`play`。成功进入 `playing`；`/now` 连续失败两次（间隔 350 ms）则尝试 fallback。
2. 每次取 `now` 在请求前后读本地单调钟：`rtt = t1 - t0`，`serverTimeAtAnchor = server_time_ms + round(rtt / 2)`，锚点为响应时刻 `t1`；后续 `serverNow = anchor + max(0, monoNow - anchorMono)`。未同步时退化为 wall time。这里是一次样本的半 RTT 估计，不做多轮最小 RTT 或漂移滤波。
3. `positionSec` 在 250 ms ticker 上由本地锚点推进并 clamp；`playerPositionSec` 只来自真实 port position 事件，收到后会重锚点。UI 进度条和语义均为只读（`Live progress`），没有用户 seek 手势。
4. 每 15 s 轮询 `now`，但暂停锁存、边界处理、轮询进行中或正在加载时跳过。同 track 的轮询不重启当前音频：更新 RTT / `nextTitle`，并在 `schedule_version` 或 `upcoming_tracks` 变化时通过 `port.replaceUpcoming(expectedCurrentIndex)` 热替换当前项之后的未播项；距当前项边界不足 2.5 s 时跳过替换，由原生切歌后的索引事件触发新轮询再补齐。服务端快照若 `started_at_ms` 早于当前队列段则视为旧快照、不得回跳，并按 1.6 s 间隔最多补拉 3 次（短音频不必等满 15 s）；track id 指向更后的新段则按新 `now` 的实时 offset 切歌。重复曲目按排片开始时间判断，不拿整段历史 id 查重。
5. 有预排队后续项时，切歌由原生播放队列的 `currentIndex` 变更驱动：`JustAudioTimelinePort` 转发 `currentIndexStream`，controller 将 `trackId`、标题、时长、锚点与 `scheduleVersion` 更新为新项并立即轮询补齐队尾；全程不 `stop()`、不 `setUrl()`。无下一首可排队（旧服务端、fallback gap 或队尾耗尽）时保留边界路径：250 ms ticker、按剩余时长的一次性 timer（+60 ms）或 port 的 `completed` 事件触发，直播最多 3 次取 `now`（间隔 350 ms），仍失败进入 fallback。有下一首时边界 timer 是 +2.5 s 的 watchdog，并随真实 port position 重锚；watchdog 上限取当前曲目 `durationStream` 上报的原生时长（每次换曲重置为 null，未上报则回退 `duration_sec`），元数据结束后仍到的 position 回调只保留/重排既有 timer，不会把 watchdog 取消。它先从原生 `currentIndex` 补偿延迟的索引事件，若 iOS 锁屏下 AVQueuePlayer 确实到达曲末却没有自动推进，则调用 `port.advanceToNextQueueItem()`（just_audio `seekToNext`）促使同一原生队列进入下一项，不 `stop()` / 不重建播放器；两次短重试后仍无进展才走完整边界恢复。真实原生 `completed` 事件不因本地位置估算而被丢弃。

### 4.2 暂停锁存与严格直播

实现中的锁存条件为 `_pausedByUser || _sleepHoldPaused || phase == TimelinePhase.paused`。它是跨异步流程的硬约束：

- 手动暂停（含在 `loading/buffering/reconnecting` 且已有曲目时）立即冻结位置、置 `paused`、取消边界 timer、暂停 port；此后任何旧的 load / seek / play / poll / resume 回调都必须重新看到锁存并停止，不得把状态改回 playing 或 restart 音频。
- 只有显式播放手势（页面 Play 或系统媒体 Play）能 `resume()`。直播恢复会清锁存、重新 `GET /v1/station/now`，按当下 live offset 重新加载并加入；绝不从冻结 offset 继续。失败保持 `error`，旧 offset 不会被复用。fallback 的 resume 按同一 manifest 时钟重新取当前点。
- 外部暂停（非 duck 的 audio_session 中断、`becoming noisy`）由 port 暂停并发出 `paused`，controller 冻结游标并进入 `paused`；中断结束和 App 回前台都不自动恢复。回前台时 `onAppResumed()` 在锁存为真时直接返回。
- sleep timer 是独立锁存：`_sleepDeadlineMonoMs` 由单调钟计时，最后 30 s 把有效音量从 1 线性降到 0（再乘 mute / 用户音量）；到期设置 `_sleepHoldPaused` 与 `_pausedByUser`、`sleepRemainingSec=null`、暂停 port 并保持暂停。取消恢复音量；到期后手动 Play 重新加入直播并恢复音量。sleep timer、音量和 mute 不跨进程持久化。
- `onGateCleared()` 在锁存为真（包括 sleep hold）时不会自动恢复；动态门禁解除后正常情况下由 shell 调用它自动重试。

### 4.3 fallback 与恢复

- fallback manifest 的加载顺序：内存 → SharedPreferences（`ai_radio_launch_fallback_manifest_v1`）→ `bootstrap.fallbackPlaylistUrl`（2.8 s 超时）。manifest 以 `epoch_ms` 为起点、按各 track `duration_sec` 和 `gap_ms` 循环，`cursorAt(serverNow)` 得到当前 track、offset 与 gap。没有可用 manifest 时进入 `error`，不是空白播放。
- 直播连接两次失败、轮询连续两次失败（中间一次 900 ms 重试）、边界三次取不到下一段、恢复两次失败，都会进入 fallback。fallback 状态每 15 s 的 poll timer 会尝试 `_attemptLiveRecovery()`，成功即切回 live；轮询获取 `now` 遇服务端门禁时仍留在 fallback，同时提升 `serverRefreshSignal` 让 flags 重新校验。
- 音频错误 / 位置停滞进入 `reconnecting`：直播侧最多两次（第二次前 500 ms）重新取 `now` 并按 live offset 重载；仍失败进 fallback。fallback 侧重新加载 manifest 并按时钟重入，失败进 error。
- 前台 stall watchdog：只在此前确实收到过 port position 时启用，若 7 s 没有推进则触发恢复。App 进后台时挂起该 watchdog（iOS 锁屏时位置流可能停止，不能误判）；后台由已加载的原生队列继续播放，原生错误 / `currentIndex` / `completed` 仍驱动状态，边界 timer 仅对无后续队列的旧路径直接恢复，对有后续项时只作宽容的队列 watchdog。回前台不解除暂停锁存，但会刷新 live 状态或尝试 fallback→live。
- poll timer 在 `error` 相每 15 s 静默 `retry()`，在 fallback 相尝试回到 live。服务端门禁错误（`MAINTENANCE_MODE` / `PLAYBACK_DISABLED` / `FEATURE_DISABLED` / 403 / 503）会停音、进入 `error` 并递增 `serverRefreshSignal`；shell 看到信号或 live 恢复后主动 `refreshNow()` flags。
- 所有路径由单一 `_disposed` 守卫；provider dispose 取消 timer / 订阅并静默暂停 port。异步续体都要重查 disposed、当前 track / source 与暂停锁存，防旧响应覆盖新状态。

## 5. 音频与平台集成

### 5.1 单一播放链

`JustAudioTimelinePort` 持有一个 `AudioPlayer`，构造时显式设置 `handleInterruptions: false` 与 `handleAudioSessionActivation: false`，所以 `audio_session` 是唯一的 session 配置 / 激活 / 失活所有者，`just_audio` 不成为第二个音频焦点所有者。port 在 `play()` 前调用 `setActive(true)` 等待结果；session 不存在或激活被拒时抛 `StateError`，controller 捕获后进入 error，不留下“playing 但没声音”的状态。

- `audio_session` 配置为 `AudioSessionConfiguration.music()`；自有 `pause()`、系统暂停、`becoming noisy` 与 `dispose()` 都释放 session；非 duck 中断开始即暂停，duck 时把音量降到原值的 30%，duck 结束后还原；中断结束永不自动恢复。
- `loadQueue()` 先 `stop()` 旧源，再 `setVolume`、`setAudioSources`（`initialIndex=0`、`initialPosition=offset`），将当前曲目与后续曲目装入同一个原生队列；`play()` 只发起播放请求，不等待整首歌结束。`replaceUpcoming(urls, expectedCurrentIndex: n)` 仅在原生 `currentIndex == n` 时执行事务式队尾替换：先 append 新队尾，再从后向前逐项移除旧队尾，每步检查原生索引；冲突或异常时按原始快照恢复旧队列并回滚追加项，返回是否应用，绝不调用 `stop()`。`advanceToNextQueueItem()` 也串行在队列 mutation chain 中，通过 just_audio `seekToNext` 推动卡住的队列。`currentIndexStream` 转发原生索引变化，并重置事件 mapper 的完成 / 错误锁存；`completed` / error / paused 仍按原有事件契约传回。
- `JustAudioTimelineEventMapper` 每次 load 重新布置：completed 每源只锁存一次，新源重置；自有 `pause()` 不当作外部暂停，外部暂停仍发出 `paused`；error 每个错误 episode 锁存一次，新 load 重置。
- 音频是 CDN 上的普通 AAC / `.m4a` 媒体文件（服务端也提供 `.opus` 路径，当前 App 只消费 `audio_path` 的 `.m4a`）。不存在 PCM ring buffer、20 ms 帧或 WebSocket 音频。

### 5.2 系统媒体面、媒体键与前台服务

`RadioAudioHandler` 继承 `BaseAudioHandler`，由 `audio_service` 挂在系统 Now Playing / 锁屏 / Android 通知媒体卡。它没有 seek 或 skip 能力：`seek()`、`skipToNext()`、`skipToPrevious()` 都是空操作；UI 只有 `MediaControl.play` 或 `MediaControl.pause`，`systemActions` 为空。`play()` 按当前相转给 `start()`、`resume()` 或 `retry()`；`pause()` 转 `pause()`；`stop()` 先暂停再 `super.stop()`。

`updateFromTimeline()` 的映射规则：

- `playingIntent = state.isPlaying || (state.isBusy && state.hasTrack)`。只在读取到真实曲目且处于 buffering / loading / reconnecting 时保持“想播放”，让 audio_service 在前台服务中跨曲目边界不被退出；冷启动尚无曲目时 `loading` 不应报告 playing。`paused` / `idle` / `error` 为 false，processingState 相应为 ready / buffering / idle / error。这表示**播放意图**，不表示此刻声音已经出来。
- 媒体元数据由 `mediaKey`（trackId、title、caption、duration、source、isAiGenerated）去重。`MediaItem` 含 `id=trackId`、`album=Midnight FM`、`title`、`artist`（`Midnight FM · On Air` 或 `Midnight FM · Backup`）、`duration`、`caption` 与 `isLive: true`。无 track 时若存在旧 item 则清空，冷启动不主动发 null。
- 封面没有服务端字段：封面位是内置 3 张策划图片（`assets/images/media_art_{lamp,city,forest}.jpg`），`selectMediaArtName(trackId)` 按 id 稳定散列选取。`artUri` 通过 `path_provider.getTemporaryDirectory()` 写到 app 临时目录的 `midnight_fm_<art>.jpg` 再以 `file://` 提供（Android audio_service 不接受 `android.resource`）；asset 字节只加载一次并按长度复用，晚到的加载只在该 mediaKey 仍是当前曲目时补写 artUri。这是封面位复用，不是歌曲真实封面。

Android 侧在 `AndroidManifest.xml` 注册 `audio_service` 的 `AudioService`（`foregroundServiceType=mediaPlayback`）与 `MediaButtonReceiver`，运行时由 audio_service 创建 `MediaSession`；`AudioService.init` 在 `main.dart` 中设置通知渠道 `org.lodejs.radio.playback`、`androidNotificationOngoing: true`、`androidStopForegroundOnPause: true`。audio_service 按 handler 的 playing intent 进入 / 退出前台服务并持有 wake lock。**媒体键路由的系统前提**是应用拥有已 started 的 `AudioTrack`：Android 用 `AudioPlaybackConfiguration` 的 active 状态选择 media button session。当前 just_audio / Media3 路径在 Pixel 8 / Android 17 的 `dumpsys` 中已出现 `state:started` 的 AudioTrack、指向本应用的 Media button session、`isForeground=true` 与 PARTIAL_WAKE_LOCK；暂停与 sleep 到期会变为 paused 并释放 FGS / wake lock。Unit fake 无法证明这条系统链路，只能由真机验证。

### 5.3 平台声明与权限

- Android：使用 `INTERNET`、`MODIFY_AUDIO_SETTINGS`、`WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK`。`RECORD_AUDIO` 通过 manifest merger 的 `tools:node="remove"` 移除（依赖仍可能带进来）；lean-launch 版本没有麦克风权限、没有录音路径。`src/main` 的网络安全配置只允许 HTTPS，`localhost` / `127.0.0.1` / `10.0.2.2` 明文例外只存在于 `src/debug` 资源；release/profile 不包含该例外。
- iOS：`Info.plist` 带 `UIBackgroundModes: audio`，没有 `NSMicrophoneUsageDescription`。主 `Info.plist` 仍保留本地开发所需的 `NSAppTransportSecurity.NSAllowsLocalNetworking = true`，当前未按 build configuration 拆分；release 的 bootstrap / API / CDN HTTPS 约束由 `LaunchEnvironment` 与 `requireHttps` 校验保证。`Podfile` 与 Xcode 工程最低为 iOS 15.0。
- release 构建默认只使用 HTTPS bootstrap / api / cdn / web origin；debug 默认指向开发者本机的本地服务。

## 6. 启动、flags 与发布门禁

`LaunchEnvironment` 是编译期环境；`LaunchBootstrapRepository` 按 **network（2.8 s 超时）→ 上次有效 SharedPreferences 缓存 → 内置 fallback** 返回，`LaunchBootstrap.parse` 校验 schema=1、URL、邮箱、semver 与必需字段；只有有效文档才写缓存。内置 fallback 用当前环境的 origin 构造 api/cdn/web、`fallback_playlist_url`（`<apiOrigin>/manifests/fallback.json`）、支持邮箱，并令 min/latest 为 `launchAppVersion`（当前 `1.0.0`）。

`LaunchFlagsController` 冷启动若内存 / 磁盘有上次有效 config，则立即显示（即使过期也标记 stale）再后台校验；无缓存才等网络，失败给 `LaunchFlags.safeDefault()`。`GET /v1/config` 用 `If-None-Match`，304 只刷新时间戳；其余成功响应整体替换并写缓存。刷新间隔取 `max(ttl_sec, 60s)`；失败保留 last good 并有 5 → 15 → 30 → 60 s、20% jitter 的重试；同一时刻只有一个 in-flight 请求；App 进后台停 timer，回前台立即刷新。安全默认里 `radio_playback=true`、`text_song_request=true`、`report_button=true`、`library_browse=true`；`live_song_generation`、`voice_call_in`、`ai_dj_live_voice`、`private_room` 等均为 false，且 UI 不消费这些旧能力。

shell 的门禁顺序与覆盖规则（`launch_shell.dart`）：

| 条件 | 显示 | 来源 / 行为 |
| :--- | :--- | :--- |
| 欢迎确认未加载，或 bootstrap 首次加载中 | `_LaunchSplash` | 不需要单独加载页文案 |
| bootstrap 无结果 | `_LaunchBootstrapError` + 重试 | 网络失败通常已被 repository 转成缓存或内置 fallback |
| 维护开启 | 维护门禁，`Check again` 触发 flags 与 bootstrap 重取 | `flags.maintenance?.enabled ?? bootstrap.maintenanceEnabled`，message 同理 |
| `compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0` | 更新门禁；仅在对应平台 store URL 非空时出现 `Update the app` | `flags.release?.minSupportedVersion ?? bootstrap.minSupportedVersion` 与 latest 同理；store URL 只从可选的 `flags.release` 取，绝不伪造 |
| 首次安装尚未确认 | 欢迎页，`Start listening`；无 18+ 勾选框，页脚是 `18+ only`，另显示 `AI-generated music` | 一次点击在同手势中调用 `TimelineController.start()`，并写 SharedPreferences |
| 已确认欢迎且无门禁 | 三 Tab 外壳 | 启动后 post-frame 自动 `start()`；后续冷启动不再显示欢迎页 |

门禁优先级：维护门禁先于更新门禁；门禁期间即使有 `_autoStartRequested` 也不会构建主页面；门禁解除后 `_gateWasActive` 触发 `onGateCleared()`（不要求再点击；sleep hold 除外），并让恢复逻辑重新加入直播。`serverRefreshSignal` 增加或从重连 / 错误 / fallback 恢复成 live 时，shell 会额外 `refreshNow()` flags，但不暴露任何调试 / flags / TTL / RTT / schedule 文案。

主界面总是有 `On Air` 和 `Request` 两个 Tab；`Library` 仅在 `library_browse.enabled` 为真时出现，flag 关闭时即使当前选中也会退回 `On Air`。`report_button.enabled` 控制 Report 入口；`text_song_request.enabled` 控制 Request 表单与 Library 行内 Request，Request Tab 始终存在但会显示停用说明。页面访问用 `_visited` 懒构建并保留在 `IndexedStack` 中。

## 7. 本地偏好、guest 会话与分享

| 数据 | Key / 存储 | 行为 |
| :--- | :--- | :--- |
| 欢迎已确认 | SharedPreferences `ai_radio_launch_welcome_confirmed_v1` | 成功确认即写；失败不影响本次启动 |
| Liked / Recent | SharedPreferences `ai_radio_local_favourites_v1`、`ai_radio_local_recent_v1` | `SavedTrack` JSON 快照；严格逐条校验，损坏条目跳过；写失败仍保留内存状态 |
| guest token | `flutter_secure_storage` key `ai_radio_guest_token_v1`；`InMemoryGuestTokenStorage` 兜底 | `GuestSession` 单飞发 `POST /v1/session`；临近到期 60 s 刷新；401 时失效并强制刷新一次；token 过期则重取 |
| bootstrap / flags / fallback manifest 缓存 | SharedPreferences 对应 key | 仅作启动可恢复缓存，见第 4、6 节 |

`LocalLibraryController` 的 Recent 规则：每秒读 `TimelineState`，只在 `isPlaying && hasTrack` 时累计同一 trackId；连续播放 5 s 后写入一次（`localLibraryRecentThreshold`），切歌或停止累计重置。`addRecent` / `toggleFavourite` 都以 id 去重：Recent 最新在前、最多 20 条；Liked 无数量上限，新收藏插到最前。只有本设备，不写服务端；重装 / 清数据丢失，不能作为跨设备事实。

`GuestSession` 使用内存缓存 → storage。点歌及轮询自己请求的接口在需要时通过 `ensureToken()` 取 token，并以 `Authorization: Bearer <guest_token>` 发送；举报走 `peekToken()`，只复用已有 token，不会为举报新建会话，无 token 时用无认证请求。点歌 / 拉取请求遇 401 会 `refreshAfterUnauthorized()` 并保留同一幂等键重放一次；举报带 token 遇 401 会改为不带 Bearer 重试一次。不把 token 放进日志或分享链接。App 的 session body 不发 `client_session_id` 或 `device_id`，也不发送会让 Web 走 cookie 分支的 `X-Radio-Client`；它从 JSON body 读 `guest_token`。

`launch_links.dart` 仅做两件事：把 `bootstrap.webOrigin` 组成 `/?track=<uuid>` 分享链接（`share_plus` 传标题、caption、URL）；用 `url_launcher` 打开可选商店 URL 与 `mailto:` 支持邮箱。没有 Universal Link 要求，也不为点赞 / 最近 / sleep / 分享做后端写入。

## 8. 失败处理摘要

| 失败 | 客户端行为与恢复 |
| :--- | :--- |
| bootstrap 获取失败 | 用缓存，或用内置 fallback；无网络、超时、非法 schema 都在 repository 内转为这一层级 |
| `/v1/config` 获取 / 解析失败 | 保留 last good（或 safe defaults），按 5/15/30/60 s jittered backoff 重试；不弹全屏错误，不阻塞已加载 UI |
| `/v1/station/now` 启动失败 | 2 次（350 ms 间隔）→ fallback manifest → fallback 循环；每 15 s 尝试回 live |
| 轮询或边界取 `now` 失败 | 单次轮询 900 ms 后重试；连续 2 次 / 边界最多 3 次后进 fallback；每 15 s 尝试恢复 live |
| 可听播放卡住 / port error / completed 异常 | 前台 7 s 位置不前进才判停滞，进入 `reconnecting` 并重取 now；后台不启用位置静止判定。port error 走同一路径 |
| 服务端维护 / 禁播 / 403 / 503 | 停音进 `error`，递增 `serverRefreshSignal`，让 shell 刷新 flags；门禁解除后可自动恢复；本地 `onGateCleared` 仍尊重 sleep / 用户暂停锁存 |
| 点歌 / 拉取请求 401 | 点歌 `invalidate()` 后强制刷新 token，再重放原请求一次（保留同一个 Idempotency-Key）；举报有 token 时改为无 Bearer 重试一次 |
| API 校验 / 网络错误 | 统一转成 `LaunchApiException`（含 ProblemDetails 或 `NETWORK_ERROR`）；页面显示本地英文文案，不展示原始异常、code 或 detail |
| audio_session 不可用或被拒 | `JustAudioTimelinePort.play()` 抛 `StateError`；controller 把 load/seek/play 失败转 `error` 并停 port，不报告 playing intent（F1 回归，已有测试） |
| `AudioService.init` 失败 | `main.dart` 捕获并 `debugPrint('Midnight FM: audio service unavailable: …')`，继续运行 UI / 音频主路径，但没有系统媒体面集成的保证 |

## 9. lean-launch 明确不包含（NOT in current launch）

以下均不属于 2026-12-19 的 lean-launch 发布面。旧代码、旧 DTO、flags 字段或旧 md 文档中出现它们，不代表当前可达功能；旧文档的 5 屏 / 4 Tab 流程同样不是当前信息架构。

| 项目 | 状态 |
| :--- | :--- |
| AI 主播「暖暖」、AI DJ / TTS 串场、MOSS-Live / 语音主持 | **NOT current launch**。`ai_dj_live_voice` 仅作为兼容 config 字段被解析，默认禁用；当前 UI 无此入口 |
| 连麦 / `voice_call_in` / 麦克风采集 / 实时语音聊天 | **NOT current launch**。`voice_call_in` 默认 false，Android 移除录音权限，iOS 无麦克风用途声明 |
| 控制面 `/ws/rooms/*`、`room.snapshot` 等实时事件、房间快照 | **NOT current launch**。当前无任何 WebSocket 连接；直播状态只来自 `/v1/station/now` |
| 媒体面 WebSocket、48 kHz PCM16 流、PCM ring buffer、20 ms 帧 | **NOT current launch**。当前只通过 HTTP(S) 播放 AAC `.m4a` |
| `/api/v1/rooms/:roomSlug/*` 旧房间 API（state、play-cached、skip、pause/resume、mic、tracks/regenerate/pin…） | **NOT current launch**。当前 App 不调用，也不通过 `AppConfig` 旧配置文件装配 |
| 私有房间、多房间、房间切换；`private_room` / active room slug | **NOT current launch**。只有单一共享直播时间线 |
| 五屏（On Air / Request / Live / Queue / Library）、底部四 Tab、生成队列 UI、队列等待策略页、独立 Library 页面 | **NOT current launch**。当前是 On Air / Request / Library 三 Tab；Library 内仅 Songbook / Liked / Recent 三个子书架 |
| 连麦页、直播页上的 queue 页、PCM 直播播放 | **NOT current launch**。旧 `features/{live,queue,on_air,...}`、`RadioApp`、`core/{room,realtime,mic,audio/audio_controller,pcm_*}` 源码已从 App 移除 |
| 生成队列推进、完整参数点歌 UI（title / lyrics / vocal_style / language / target_duration_sec / wait_policy） | **NOT current launch UI**。这些字段仍在服务端请求契约中；App 只发送 `prompt` 或 `track_id`，未提供这些输入控件或队列页。默认 `live_song_generation.enabled=false`；如服务端启用，queued 结果以请求轮询呈现，不是单独队列界面 |
| 账号登录、个人档案、云端 Liked / Recent | **NOT current launch**。无账号；Liked / Recent 仅本设备 |
| 可拖动 seek、用户跳歌、从上一次暂停 offset 无缝续播、离线缓存下载 | **NOT current launch**。进度只读，暂停属于本设备，Play 重新取 `/now` 加入直播 |
| 服务端真实专辑封面、听众数 / presence、推送通知、Web 控制台等价物 | **NOT current launch**。封面位复用内置 3 张图片；没有在线人数入口 |

lean-launch 只读 `launch_bootstrap.dart` 中的 `AI_RADIO_BOOTSTRAP_URL` / `AI_RADIO_API_ORIGIN` / `AI_RADIO_CDN_ORIGIN` / `AI_RADIO_WEB_ORIGIN`；旧 `AppConfig` 与 `AI_RADIO_CONTROL_URL` / `AI_RADIO_MEDIA_URL` / `AI_RADIO_ROOM_SLUG` 已不在 App 中。
