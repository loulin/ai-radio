# Midnight FM 交互规范（当前 lean launch）

| 项目 | 值 |
| :--- | :--- |
| 文档状态 | **Current**；截止 2026-12-19（America/Los_Angeles） |
| 规范对象 | Native Flutter launch（`app/lib/src/features/launch/**` + `core/launch/**`）；Web launch 的差异另列于 `13` |
| 文案 | 引号内/代码样式内都是源码中的 **英文 UI 文案原文**；正文为简体中文。插值用 `{...}` 表示。 |
| 来源 | 只描述仓库源码已实现的行为；每组旁注源码/测试证据。验证边界见 [prd.md §9](./prd.md#9-验证状态与已知未验证项截至-2026-12-19)。 |

## 0. 读法与范围

- `On Air`、`Request`、`Library` 指 Native 的三个底部 tab；不是旧版的 On Air / Voice / Discover / 五屏。
- 「恢复 live」永远意味着：重新 `GET /v1/station/now` → 按最新 `offset_sec` 对齐 → 加载/seek 到该 offset → 播放；**不是**从暂停时的秒数续播。
- 「本地」= 仅本设备（SharedPreferences / Web localStorage），不写后端。
- 「默认关闭」= 服务端初始配置中的禁用能力，不得写成可用功能。

## 1. 信息架构

### 1.1 Native 主壳（`launch_shell.dart`）

```text
Splash（Tuning in…）
  → [maintenance | update gate]
  → Welcome（首次；已记住则跳过）
  → Main Shell
       顶栏：Midnight FM                      [Settings 图标]
       ┌──────────── On Air / Request / Library 页面 ────────────┐
       底部 tabs：[ On Air ] [ Request ] [ Library 仅当 library_browse ]
```

- 默认 tab：`On Air`。Request tab **始终存在**，即使 `text_song_request` 关闭（页面显示不可用说明）。Library tab 只在 `library_browse.enabled` 为真时出现；若正停在 Library 而该 flag 变 false，effectiveTab 回退到 On Air（`launch_shell.dart:263-281`）。
- 三个 tab 懒加载：Request/Library 首次进入才构建；切 tab 不重建（`_visited` + `IndexedStack`）。已输入的文字、结果与搜索状态保留。
- 顶栏右侧只有 Settings 图标（语义 label 为本地化后的 Settings；默认英文）。无菜单、账号、通知、debug 入口。
- 覆盖层：On Air More bottom sheet、Sleep timer sheet、Settings sheet、Report sheet；法律页为全屏压栈页面（paper 表面），返回回触发页。

### 1.2 三个顶层领域

| 领域 | 目的 | 主行动 | 不提供 |
| :--- | :--- | :--- | :--- |
| **On Air** | 听同一条直播；查看当前曲目 | 中央 Play/Pause | 无队列页、无 seek、无 skip、无歌词 |
| **Request** | 用文字提出想听的感觉 | `Send request` | 无生成进度页、无等待策略选择 |
| **Library** | 找歌、点歌、管理本设备书架 | 每行 `Request` | 无预听、无播放列表拖拽 |

## 2. 启动与门控（先于 Welcome）

### 2.1 Splash

- Native 进入即显示：`Midnight FM`、转圈、`Tuning in…`（`launch_shell.dart:564-620`）。
- 同时加载 Welcome 确认标记与 bootstrap。bootstrap 网络优先（2800ms 超时）；失败 → 上次有效缓存 → 内置 fallback（使用环境 origin）。只有异步结果未决议且非加载时才是 bootstrap 错误：`The signal is quiet.` + `"We couldn't reach the station. Check your connection and try again."` + `Try again`（`launch_shell.dart:1018-1054`；`launch_bootstrap.dart:446-488`）。

### 2.2 门控的优先级

1. **Maintenance**（动态 config 的 `maintenance.enabled`，否则 bootstrap 的 `maintenance.enabled`）：`_LaunchMaintenanceGate`。
2. **Update**（`compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0`）：`_LaunchUpdateGate`。
3. 否则 Welcome（若未确认）→ 主壳。

Native 维护门（`launch_shell.dart:854-908`）：

| 位置 | 文案 |
| :--- | :--- |
| 标题 | `We're tuning the signal.` |
| 消息 | 配置 `message` 非空时原样显示；空时 `The station is taking a short break.` |
| 提示 | `The station will be back on its own. No need to do anything.` |
| 按钮 | `Check again` |

Native 更新门（`launch_shell.dart:910-1016`）：

| 位置 | 文案 |
| :--- | :--- |
| 标题 | `A new version is on the air.` |
| 正文 | `Midnight FM {latestVersion} is ready. This version ({launchAppVersion}) is no longer supported — please update the app to keep listening.` |
| 商店按钮 | 仅当前平台对应 `release.ios_store_url` / `android_store_url` 非空时显示；label `Update the app`；用外部应用打开 HTTPS URL。 |
| 帮助 | `Need help? {supportEmail}`（语义 `Email support at {supportEmail}`，`mailto:`）。 |
| 重试 | `Check again`。 |

行为（`launch_shell.dart:163-260`、`launch_flags.dart:839-949`）：

- 门激活后若动态解除，Native 无需点击：配置静默刷新使门消失；从门回主壳时调用 `onGateCleared()`，继续/重试/恢复直播。首次未通过 Welcome 时仍回 Welcome。
- `Check again` 同时刷新 flags 与 bootstrap；失败不崩。不显示上次失败详情。
- 配置刷新：冷启动先缓存后网络；前台约 `max(ttl_sec, 60s)` 秒；失败 5→15→30→60s + ≤20% 抖动；回前台立即刷；后台停计时。刷新无 loading UI（`launch_flags.dart:839-949`）。
- `/v1/station/now` 返回 maintenance / playback disabled / feature disabled / 403 / 503 时，控制器进入 error 并触发 `serverRefreshSignal` 让 shell 再取配置（`timeline_controller.dart:631-667`）。

### 2.3 bootstrap 与离线

- 配置缓存：`launchBootstrapCacheKey`（bootstrap）与 `launchFlagsCacheKey`（flags）；损坏时忽略/清空。
- 没有有效配置时用 `LaunchFlags.safeDefault()`：播出/请求/曲库/举报开关 true；实时生成/语音/私房等 false；`flags_version = 0`、TTL 60s（`launch_flags.dart:421-474`）。
- 「离线」不等于离线可听：直播与 CDN 仍需网络；不可达按 §5.2 进 fallback 或 error。备用 manifest 也可来自 SharedPreferences（`timeline_controller.dart:1040-1085`）。

## 3. 首次 Welcome（`launch_shell.dart:622-752`）

| 元素 | 精确 copy / 语义 |
| :--- | :--- |
| 品牌大标题 | `Midnight FM` |
| 定位句 | `A late-night station for the quiet hours. Songs for the long way home.` |
| AI 披露 | `AI-generated music` |
| 主按钮 | `Start listening` |
| 无账号说明 | `No account needed · No name or email required` |
| 法律链接 | `Privacy Policy` · `Terms of Use` |
| 年龄脚注 | `18+ only` |

- **没有**「I'm 18 or older.」复选框或门槛勾选。点 `Start listening` 的同一次手势发起 `timelineController.start()`（`launch_shell.dart:97-104`），并异步写入 SharedPreferences（key `ai_radio_launch_welcome_confirmed_v1`）；写入失败不影响播放。
- Welcome 打开法律页后返回仍停在 Welcome。重启后 Native 若读到确认标记跳过 Welcome，进主壳后 post-frame 自动 `start()`（`launch_shell.dart:263-274`）。
- **Web 不持久化 entered**（`RadioRoom.tsx:195-208`：`entered` 是 React state）；每次打开都要点一次 `Start listening`。
- 欢迎页无账号/邮箱输入、无跳过按钮；未点主按钮前不请求播放。

## 4. On Air 的共享状态模型（`timeline_controller.dart`）

### 4.1 界面相位与文案

| 相位 / 条件 | 顶部状态标签 | 画面 |
| :--- | :--- | :--- |
| `idle` / `loading` / `buffering`（无 track） | `Tuning in…` | 居中声波 + spinner + `Tuning in…` |
| `playing`（source live） | `Live` | 曲目、进度、控件 |
| `playing`（source fallback）或 `fallback` | `Backup playlist` | 曲目 + fallback notice |
| `paused` | `Paused` | 冻结的曲目与进度；提示 `Play rejoins the live station.` |
| `reconnecting` | `Reconnecting…` | 保留已知曲目，自动重试 |
| `error` | `Off air` | `The signal is quiet.` 错误面板（§5.2） |

- 状态文本来自 `_statusLabel`（`launch_on_air_view.dart:497-515`）。控制器 `statusMessage` 不直接显示。
- `isPlaying` 为 `playing` 或 `fallback`；`isBusy` 为 `loading`/`buffering`/`reconnecting`；`hasTrack` 要求 `trackId != null` 且 title 非空（`timeline_controller.dart:123-136`）。

### 4.2 相位转换

```text
idle
  └─ start() ─→ loading ─→ buffering(track set) ─→ playing(live)
                                  └─ 失败 / 门控 ─→ error（或 reconnecting→fallback）
playing ──用户暂停/外部暂停/睡眠到期──→ paused
paused ──用户 Play / remote Play──→ buffering（fetch 新 now / fallback clock）→ playing
playing ──stall/error──→ reconnecting ──OK──→ playing
                                      └──两次失败──→ fallback
fallback ──每 15s / 回前台 尝试 live──→ playing（自动切回）
error ──每 15s 自动 / Try again──→ loading 或 retry → …
```

- 冷启动 `start()`：`loading` → `_connectLive` 最多 `maxLiveConnectAttempts = 2` 次；失败间隔 350ms，期间 `reconnecting`；两次失败 → `enterFallback('The live signal is unavailable.')`。
- 单次直播加载：`GET /now`（2.6s timeout）→ 计算 `liveOffsetFor` → 载入 CDN URL → 若 offset > 0 seek → play → `playing`。每个 await 后都检查 `_pauseLatched`，避免暂停后又被异步逻辑开声。
- 轮询 `_pollNow()`：每 15s。`track.id` 改变 → 切到新段并按其 offset；同 track → 绝不重载/重启，只记 `pendingNow`、`pendingScheduleVersion`、刷新 `nextTitle`/`rttMs`（`timeline_controller.dart:759-831`、`timeline_math.dart:170-207`）。
- 边界 `_handleBoundary`：优先用 `_pendingNow`（仅当它已是不同 track）；否则 fresh `/now` 最多 3 次（间隔 350ms），发现 track 不同即切换；始终同曲或失败 → fallback（`timeline_controller.dart:918-997`）。边界还由 250ms ticker（容差）、一次性边界定时器与 native `completed` 事件触发。
- 卡顿 watchdog：仅前台；真实 port 位置 7 秒未动 → `reconnecting` 并按 live 恢复；后台暂停该启发式，避免 iOS 锁屏停发 position 造成假卡顿（`timeline_controller.dart:871-896`、`1576-1586`）。
- fallback 期间每 15s 仍尝试 `fetchNow` 恢复 live；回前台立即尝试。fallback 边界按 manifest 循环；gap 期间显示 `buffering`。

### 4.3 Strict-live 不变量（验收核心）

1. **进度只读**：`SignalWave` + `LinearProgressIndicator` 不包手势，无 onTap；语义 label 为 `Live progress`，value 为 `{mm:ss} of {mm:ss}`（`launch_on_air_view.dart:243-267`）。控制器不向界面提供 seek；remote `seek/skipToNext/skipToPrevious` 被空实现忽略（`radio_audio_handler.dart:89-98`）。
2. **暂停是本设备行为**：`pause()` 冻结显示位置，调用 `port.pause()`；不调用房间 API、不通知服务端。
3. **恢复必须重取 now**：`resume()` 清 `_pausedByUser`；live 先 `_fetchTimedNow()` 再按 `_liveOffsetFor` 启动；失败显示 `"Couldn't rejoin the live station. Check your connection and try again."` 并留在 error。fallback 按 manifest 当前点重定位，失败显示 `"Couldn't rejoin the backup playlist. Check your connection and try again."`（`timeline_controller.dart:1479-1553`）。
4. **mid-track 的节目表变更不能重启音频**：只有 `decideTimelineUpdate` 判定 track 改变才切；版本在边界才应用。
5. **没有 skip/next 控件**；`Up next` 只是文本，可能因别人请求而变。
6. **暂停/睡眠到期的锁闩**：`_pausedByUser` / `_sleepHoldPaused` / `phase == paused` 使所有异步回调在 await 后止步，不能自动开播（`timeline_controller.dart:317-322`、`handler_invariants_test.dart`）。

## 5. On Air 页面与交互

### 5.1 布局与文案

- 第一行：状态 dot + 标签（`Live` / `Paused` / `Backup playlist` / `Reconnecting…` / `Off air` / `Tuning in…`）；
- paused 时可见 `Play rejoins the live station.`；source fallback 且 hasTrack 时可见 `Live stream unavailable — playing our backup playlist. We'll switch back automatically.`；
- 标题（最多 3 行）+ 右侧爱心、分享；caption（如有，最多 3 行）；`AI-generated music`；
- 只读声波 + 进度条 + 左 position / 右 duration（`formatTimelineTime` 为 `m:ss`）；
- 控件行：左 mute；中 Play/Pause（68px 圆，busy 时 disabled）；右 More（语义 `More options`）（`launch_on_air_view.dart:564-615`）；
- 睡眠倒计时行（如有）：`Sleep timer · {MM:SS}` + `Cancel`；
- `Up next` + `nextTitle`（如有；无下一首时整块隐藏）；
- 法律 footer：`Privacy Policy` · `Terms of Use`。
- Native 无音量滑杆；`effectiveVolume = (muted ? 0 : volume) * sleepFade`。

| 控件 | 可见 / 语义文案 | 行为 |
| :--- | :--- | :--- |
| 爱心 | 语义 `Save to Liked` / `Remove from Liked` | 以当前 `TimelineState` 快照写本设备 Liked；无 track 不动作。 |
| 分享图标 | 语义 `Share track` | 调系统分享；busy disabled；失败 Snackbar `"Couldn't open the share sheet."`。 |
| Play/Pause | 语义 `Pause` / `Play` | `togglePlayPause()`：playing→pause；paused→resume；error→retry；busy disabled。 |
| 静音 | 语义 `Unmute audio` / `Mute audio` | toggle mute；不改变暂停；与 sleep fade 相乘。 |
| More | sheet：`Share this track` / `Sleep timer` / `Report this track`（report 仅当 flag 与回调可用） | 选择后关 sheet 再执行。 |
| 睡眠行 | `Sleep timer · {MM:SS}` + `Cancel` | `setSleepTimer(null)`；行消失。 |
| `Try again` | error 面板文字按钮 | `controller.retry()`；同时仍有自动重试。 |
| 法律 | `Privacy Policy` / `Terms of Use` | 压入全屏法律页。 |

- loading（无 track）：声波 + spinner + `Tuning in…`（`launch_on_air_view.dart:404-436`）。
- error 面板：`The signal is quiet.`；正文 `state.errorMessage`（若无则 `"We couldn't reach the station. We'll try again shortly."`）；`Trying again on its own.`；`Try again`（`439-494`）。
- error 时每 15s 的 timer 自动调用 `retry()`；`retry()` 重置状态并重新 `_connectLive`。
- 时间 `formatTimelineTime` 秒数向下取整为 `m:ss`；睡眠 `formatSleepCountdown` 对剩余毫秒向上取整为 `MM:SS`。进度为 `position/duration` clamp 0..1。
- `Up next` 只是文本，不可点；可为空（`next_track` 不存在）。

### 5.2 边界、fallback 与错误文案

| 触发 | 界面文案 | 下一步 |
| :--- | :--- | :--- |
| 冷启动直播连接失败 | 可能短暂 `Reconnecting…`；进入 fallback 后 notice 见上表 | fallback 或 error |
| 直播中断/卡顿恢复 | 状态 `Reconnecting…` | 最多 2 次；失败→fallback；门控错误→error |
| /now 轮询连续 2 次失败 | 先进入 fallback notice | 进 fallback |
| fallback 中断 | 状态 `Reconnecting…` | 重载 manifest；失败→error |
| 播放阶段无法加载 | `Playback is unavailable right now. Check your connection and try again.` 或 `"Playback is unavailable right now. Please try again."` | error 自动重试 |
| 服务端 maintenance | `The station is taking a short break. We'll try again shortly.` | error 自动重试 + 刷新配置 → 维护门 |
| 服务端 playback disabled 等 | `Playback is paused for a moment. We'll try again shortly.` | error 自动重试 + 刷新配置 |
| 应用回前台 | 无额外 copy | 暂停则不动；error→retry；fallback→尝试 live；playing→立刻 poll now（`timeline_controller.dart:1589-1608`） |
| 切到后台 | — | `_appForeground=false`；不暂停播放，不停止 ticker/边界定时器；暂停 watchdog；配置 timer 暂停（`launch_shell.dart:61-75`、`launch_flags.dart:936-948`） |

## 6. 睡眠定时（`launch_sleep_timer_sheet.dart`）

入口：On Air More → `Sleep timer`。sheet 文案：

| 元素 | 文案 |
| :--- | :--- |
| 标题 | `Sleep timer`；关闭语义 `Close sleep timer` |
| 说明 | `The sound fades out over the last 30 seconds, then pauses. Press play again to rejoin the live station.` |
| 已有计时 | `Sleep in {MM:SS}` + `Cancel timer` |
| 选项 | `15 minutes` / `30 minutes` / `60 minutes`（语义 `Sleep timer {label}`） |
| Debug-only | `45 seconds (debug)`，仅 `kDebugMode` |
| On Air 行 | `Sleep timer · {MM:SS}` + `Cancel` |

规则：

1. `setSleepTimer(Duration)` 记录单调时钟 deadline；`sleepRemainingSec` 每秒向上取整更新（250ms ticker），最后 30 秒 `sleepFadeFactor` 线性降至 0，经 `setVolume` 应用并与 mute 相乘（`timeline_controller.dart:466-543`）。
2. 到点：清 deadline、`fade=0`、`_sleepHoldPaused=true`、`_pausedByUser=true`；进入 `paused`、`sleepRemainingSec=null`；调用 `port.pause()`。**不会**自动 `resume`、不重新 fetch now；回前台/门清除也不恢复（`timeline_controller.dart:545-571`）。
3. 手动 Play：清 paused/sleep hold；若无活动 deadline 则 fade 回 1；重新 fetch now 并按当前直播 offset 加入，音量恢复（`load` 用 `_effectiveVolume`）。
4. `Cancel timer` / `Cancel` → `setSleepTimer(null)`：清 deadline、fade=1、`sleepRemainingSec=null`、恢复音量；正在播放则继续。若已到期，无 Cancel 行，只显示 `Paused` 与提示。
5. 暂停期间计时仍继续；到期后仍 paused。可以重新选时长：deadline 重置、fade 重算；sheet 保持打开，On Air 只显示一个倒计时。
6. 后台/锁屏按 deadline 计，醒来补算（`handler_invariants_test.dart`）；Web 用 wall-clock + visibilitychange 补算。**真机完整 15 分钟到期尚未验证**。
7. 睡眠 latch 阻断每 15s 的 live recovery / 回前台恢复。暂停后到达的异步结果不得自动开播。
8. 设置选项 label 用复数（15 minutes），On Air 行不使用 minutes；不要在文案中承诺旧秒数续播。

## 7. Request（`launch_request_view.dart`）

### 7.1 表单与提交

| 元素 | 文案 / 约束 |
| :--- | :--- |
| 标题 | `Request a song` |
| 说明 | `Tell us what you want to hear in the quiet hours. A feeling, a scene, a line — we'll find it a place on the air.` |
| 公开广播提醒 | `Your request may shape the public broadcast. Please don't include personal details.`（启用 Request 时显示在输入框上方） |
| 输入框 | 多行，最多 300 字符；空或 >300 不可提交；hint `A slow song for a rainy drive home…` |
| 快捷想法 | `Sunlit acoustic folk` → `Morning sunlight acoustic indie folk`；`Rainy lo-fi` → `Rainy midnight lo-fi for studying`；`Coming home` → `A warm song about coming home` |
| 提交 | `Send request`（loading `Sending request…`），提交中/空/超长 disabled |
| AI 披露 | `AI-generated music` |
| 法律 | `Privacy Policy` · `Terms of Use` |

- Native 没有 vocalStyle / language / duration 输入；Web 有（`13`）。点提交前失焦键盘。
- `_submit`：先 `ensureToken()` 惰性建 guest session，再 POST `/v1/requests`，带 `Authorization: Bearer` 与 `Idempotency-Key`。首次 401 → `refreshAfterUnauthorized()` 再试一次；其它错误不自动重试。
- idempotency key 在 prompt 不变且错误可重试（network / 5xx / 401）时复用；成功或 prompt 变化后清空；不可重试错误清空。
- 成功保存 `_result`；`queued` 且有 requestId 时每 9 秒 poll，最多 120 次，直到 status 为 `scheduled`/`completed`/`failed` 或 outcome 非 queued。成功结果不自动清空。
- 候选 card 的 `Request` 调 `submitTrackRequest`，每候选新 key；busy `Requesting…`；错误放 `_candidateError`；成功用新结果替换整张卡；**不自动排队**。

### 7.2 结果文案（`_buildResult` / `_resultHeadline` / `_timingCopy`）

| outcome | 条件 | 文案 |
| :--- | :--- | :--- |
| `library_match`, `degraded=false` | position == 1 | `You're next.`；timing `Plays right after this song.`（无 ETA）或 `Plays right after this song — about {humanEta}.` |
| 同上 | position > 1 | `You're in line.`；`#{position} in line.` 或 `#{position} in line · about {humanEta}.` |
| 同上 | 无 position 有 ETA | `About {humanEta} from now.` |
| 同上 | 都无 | `Later in the show.` |
| `library_match`, `degraded=true` | — | 标题 `A library pick for now.`；先显示 degraded 原因；再显示 track title、caption、timing。 |
| `no_match` | — | 标题 `No match for that one yet.`；`Try a mood, a genre, or an instrument — or rephrase it.`；有候选时 `Closest on the shelf` + `These real tracks are near your idea. Request one directly.` + 候选卡。 |
| `queued` | status `scheduled`/`completed` | 标题 `Your song is on the way.`；正文 `It's ready — here's where it lands in the show.`；状态 `On the way`。 |
| `queued` | `queued` / `generating` | 标题 `Your song is in the studio.`；正文 `We'll add it to the show as soon as it's ready.`；状态 `In the studio` / `Being made`。 |
| `queued` | `failed` | 标题 `Your song is in the studio.`；正文 `That one didn't come together. Try another idea.`；状态 `Couldn't be made`。 |

- `humanEta`：<60s → `N second(s)`；<3600 → `N min`（四舍五入 1..59）；否则 `H hr` 或 `H hr M min`。
- `queued` 的 Wrap：状态 label + (`timingCopy` 或 `_queueSummary`)。`_queueSummary`：`Next in line` 或 `#{position} in line` 与 `about {eta}` 用 ` · ` 连接；空则 `Later in the show`。polling 中 spinner + `Updating automatically`。
- `result.track != null` → `Share this track`（语义 `Share {title}`）。
- degraded 原因（`_degradedReasonCopy`）：配额类 → `You've reached today's limit for new songs, so we've queued a library pick instead.`；`ACTIVE_GENERATION_EXISTS` → `You already have a song in the studio. Here's a library pick in the meantime.`；`QUEUE_FULL` → `The studio is busy right now, so we've queued a library pick instead.`；其它 → `New songs aren't being made right now, so we picked the closest match from the library.`
- `similar_tracks` 只来自服务端（最多 3）；前端不会自行从曲库填充。

### 7.3 错误与禁用

| 条件 | 可见文案 | 重试 |
| :--- | :--- | :--- |
| 功能关闭 | `Requests aren't available right now.` + `Keep listening — the station is still on air. Check back a little later.`；不显示表单 | 无 |
| 本地校验（空/超长） | Submit disabled，无错误 | 改输入 |
| 网络/泛化异常 | `Request not sent` + `Couldn't reach the station. Check your connection and try again.` | `Try again` |
| `CONTENT_FILTERED` / `INVALID_PROMPT` / 422 | `That request was blocked by our content rules. Try different words.` | 无重试，清 key |
| 限流 | `This connection has reached its limit for today. Please try again tomorrow.` | 无 |
| feature disabled / 403 | `Requests aren't available right now. Please try again later.` | 无 |
| maintenance / 503 | `The station is taking a short break. Please try again soon.` | 无（刷新 flags） |
| 401 刷新后仍失败 | `Something went wrong on our side. Please try again.` | 可重试 |
| 其它 API 错误 | `The station had trouble with that request. Please try again.` | 否 |

- `_errorRetryable` = network / status ≥500 / unauthorized。错误块标题固定 `Request not sent`；仅可重试时显示 `Try again`。错误与结果互斥于一次提交（submit 会先清空 result/error）。
- guest 凭证：仅请求时创建 `POST /v1/session`；30 天；无账号/邮箱。Keychain/Keystore 失败时退回进程内存。

## 8. Library（`launch_library_view.dart`）

### 8.1 结构、搜索与分页

- 标题 `The songbook.`；副标题 `Every song here is made with AI.`。
- 内层切换：`Songbook`、`Liked {n}`、`Recent {n}`；不是底部 tabs。
- 仅 `Songbook` 有搜索：hint `Search titles, moods, or tags`；语义 `Clear search`；输入 320ms debounce 后刷新；submit 立刻刷新。
- 计数：初载 `Loading the songbook…`；无 query `{total} songs in rotation`（单数 `song`）；有 query `{total} songs found`。支持下拉刷新。
- 本地书架头上：`{n} liked · saved on this device only` / `{n} recent · saved on this device only`。
- 空态：Liked → `No liked songs yet.` + `Tap the heart on a track to save it on this device.`；Recent → `Nothing played yet.` + `Tracks show up here after they start playing. Saved on this device only.`；Songbook 空 → `Nothing on this shelf yet.` + `Nothing in the songbook yet. Check back soon.`；搜索无结果 → `No songs match “{query}”. Try a mood, a title, or clear the search.` + `Clear search`。
- 首载错误（无 items）：标题 `We couldn't open the library.`；正文 `Couldn't reach the station...` / `The songbook is closed for now. Please check back soon.` / `The station is taking a short break. Please try again soon.` / `The library couldn't be loaded. Please try again.`；`Try again`。
- 分页每页 30；距底 260px 且 items < total 加载下一 30；footer `Load more tracks` / `Couldn't load more · Try again` / spinner；新查询重置 generation，丢弃过期响应；重复 id 不重复追加。无 query 的排序由服务端决定（默认 `track_no ASC, id ASC`）。

### 8.2 行内容与动作（`_LibraryRow`）

每行：`#trackNo`、title、caption、`duration · voice`（voice 见下）。行内动作：

| 控件 | 文案 / 语义 | 行为 |
| :--- | :--- | :--- |
| `Request` | 语义 `Request {title}`；busy `Requesting…`；flag 关时 disabled | `submitTrackRequest(track.id)`；逐行 busy；成功后显示 `_successCopy` 或错误。 |
| 爱心 | 语义 `Save {title} to Liked` / `Remove {title} from Liked` | 切换本设备 Liked（新增放最前，按 id 去重）。 |
| More（仅 report 可用） | tooltip `More options for {title}`；菜单 `Report` | 打开 Report sheet（target 同 track）。关闭 flag 时无菜单（保留 44 占位）。 |
| 无 | 没有 Play、试听、下载、歌词 | — |

- `_successCopy`：`Requested` + （`Next in line` 或 `#{position} in line`）+（`about {eta}`）用 ` · ` 连接并加 `.`；只有 `Requested` → `Requested — added to the show.` 例：`Requested · #2 in line · about 3 min.`
- 错误：404/`TRACK_NOT_FOUND` → `This track isn't available right now.`；网络 → `Couldn't reach the station. Check your connection and try again.`；限流 → `This connection has reached its limit for today. Please try again tomorrow.`；功能关/403 → `Requests aren't available right now. Please try again later.`；maintenance/503 → `The station is taking a short break. Please try again soon.`；其它 → `The station had trouble with that request. Please try again.`。非 success outcome → `That track couldn't be added right now. Please try again.`
- 成功/失败文字显示在该行下方；行不自动消失、不重排；无全局 toast。
- voice 展示是 humanize `vocal_style`：把 `_`/`-` 转空格、小写转首字母大写；<3 字符、非拉丁或含 `ace`/`music` 省略；不含 `voice|vocal|choir|instrumental|spoken` 时追加 `voice`。是展示派生值，不是原字段保证。

### 8.3 局部书架语义

- Liked：On Air 爱心或 Library 行爱心切换；存 `SavedTrack` 快照（id, title, caption, durationSec, audioPath, isAiGenerated, trackNo 可空）；无上限；新前。SharedPreferences keys `ai_radio_local_favourites_v1` / `ai_radio_local_recent_v1`。读取严格解析、跳过损坏/重复。
- Recent：`_onSecond` 每秒读 timeline；仅 `timeline.isPlaying && hasTrack` 才累计；同一 track id 连续累计到 `localLibraryRecentThreshold`（5s）→ `addRecent`（id 去重、前置、截断 20）。暂停/切歌/无 track 清计数。Web 阈值 3000ms 且要求 phase `playing`。
- 写入只影响本设备；未登录、未同步、不发网络。
- 从 On Air（`SavedTrack.fromTimeline`）写入的快照没有 `trackNo`；UI 仍拼 `#0`（`SavedTrack.toLibraryTrack` 把 null 归 0）。已知缺陷，见 [prd §11](./prd.md#11-已知缺口与建议开放问题) 13。
- 本地书架行同样有 `Request`、爱心、`Report`；无数据回收/清空的 UI 按钮（控制器有 `clearRecent` 但未暴露）。

## 9. 分享与分享落地

### 9.1 分享来源与 URL

- On Air：标题右侧分享图标；More → `Share this track`。Request 结果：`Share this track`（仅 `result.track` 非空）。
- URL：`{webOrigin}/?track={trackId}`（query encode；用 bootstrap `web_origin`）（`launch_links.dart`、`share.ts`）。
- Native `SharePlusTrackShareService` 的 OS 分享文本：
  - caption 空：`{title} — Midnight FM` 换行 `{url}`；caption 非空：`{title} — Midnight FM` 换行 `{caption}` 换行 `{url}`；subject = `{title}`；带 `sharePositionOrigin`。
  - 失败 SnackBar：`"Couldn't open the share sheet."`。
- Web：若有 `navigator.share` → title `"{title} — Midnight FM"`、text `"Listen to {title} on Midnight FM"`、url；成功 `Shared.`；`AbortError` 静默；其它失败→clipboard。复制成功 `Link copied.`；失败 `Couldn't copy the link. Copy it here:` + URL。提示 6 秒消失（`RadioRoom.tsx:227-234`、`share.ts`）。

### 9.2 Web `/?track=<uuid>` 落地（`TrackLanding.tsx`）

- 条件：`entered=false` 且 query 的 `track` 非空。整页在同一 Web App 内替换 On Air。
- 加载：`Finding that track…`。
- 成功：eyebrow `Shared track`；标题；caption（清洗后）；meta `duration` · `voice`（可读时）；`AI-generated music`。
  - `state.source==='live'` 且当前 track.id 等于参数 → `On air now.`
  - 否则当 timeline 已知 → `Not on air right now. The station is still broadcasting.`
  - CTA `Listen live`（进入直播，清 `?track` 参数、滚到顶）；说明 `Hear what's on the station now.`
- 错误：标题 `We couldn't find that track.`；非法 UUID → `This link doesn't point to a track.`；404/`TRACK_NOT_FOUND` → `This track isn't on the station anymore. The live radio keeps playing.`；其它 → `friendlyErrorCopy`。
- 服务端 `GET /v1/tracks/:id`：valid UUID、`audio_status='available'`、未 takedown 且 `library_browse` 开启才 200；否则 404 `TRACK_NOT_FOUND`。已下播可解析；只返回公开 metadata，**不暴露其他听众的 prompt**。
- 无商店链接、无「Request it again」/试听（未实现）。

## 10. Settings、Legal、Report

### 10.1 Settings sheet（`launch_settings_sheet.dart`）

| 元素 | 文案 |
| :--- | :--- |
| 标题 | `Settings`；关闭语义 `Close settings` |
| AI 告知 | `Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.` |
| 法律 | `Privacy Policy` / `Terms of Use`（关 sheet 并压入法律页） |
| 支持 | 小标 `Support`；邮箱 `{supportEmail}`；语义 `Email support at {supportEmail}`；`mailto:` |
| 版本 | `Version {launchAppVersion} (1)` |

- 默认 `supportEmail` = `radio-support@lodejs.org`，可由 bootstrap `legal.support_email` 覆盖。
- 无账号/登出、通知、缓存、debug、其它设置。

### 10.2 Legal（`launch_legal_page.dart`）

- 全屏英文，paper 表面；标题 `Privacy Policy` 或 `Terms of Use`；`Last updated: December 2026`；返回 `Back`；eyebrow `Midnight FM · Legal`；页脚 `Midnight FM · AI-generated music · 18+ only` + `Contact: {email}`。
- Privacy 覆盖：18+ only；收听技术日志；无账号/姓名邮箱；请求文字 ≤300 与 guest pass 在设备安全存储；举报原因/详情 ≤1000；IP 哈希限流；`Voice call-in and your microphone` 不在本版本且不请求麦克风权限；AI 生成内容；基础设施供应商；数据权利与 email；Liked/Recent 仅设备。
- Terms 覆盖：18 岁资格；服务是 live broadcast（进度只读、暂停后 play 重新加入当前点）；AI 内容与个人非商业许可；请求文字许可与禁止内容；举报；使用限制；免责声明；责任限制；变更；联系。
- 法律正文的 AI 措辞与当前实现一致：`All vocals are synthetic; there are no live human hosts or live callers.`
- Web 用独立 `/privacy`、`/terms` 与另一套 LegalPage 文案；与 Native 不完全相同。

### 10.3 Report sheet（`launch_report_sheet.dart`）

- 入口：On Air More → `Report this track`；Library 行 More → `Report`。`subjectLabel` = title 或 `Current track`。
- 标题固定 `Report this track`，关闭语义 `Close report`；`Reporting: {subjectLabel}`。
- `Reason` 无默认选择，6 个选项（语义=label）：`Copyright infringement`、`Sexual content`、`Hate or harassment`、`Violence or threats`、`Misinformation`、`Something else`（code 对应 copyright/sexual_content/hate_harassment/violence/misinformation/other）。
- `Details (optional)`：最多 1000 字符；hint `Tell us what's wrong — including if this imitates a real artist or person.`
- 提交 `Submit report` / loading `Sending report…`；未选理由/提交中 disabled；下方 `Reports help us keep the station safe.`
- 错误：网络 → `Couldn't reach the station. Check your connection and try again.`；限流 → `Too many reports from this connection today. Please try again tomorrow.`；其它 → `We couldn't send your report. Please try again.`（不显示原始 code）。
- 成功：`Thanks — we'll take a look.`；`If it breaks our rules, we'll remove it from the station.`；`Ref. {id 前 8 位}`；`Done` 关 sheet。若有 guest token 会带 Authorization，没有也可提交。
- 服务端 POST `/v1/report` 201；校验 reason 与 details ≤1000；每 IP 每日 20 次；写 `launch_reports` 返回 `received`。当前 Native 只传 `track_id`，无 request 举报入口；API 支持 `request_id`。

## 11. 维护、更新、离线与错误摘要

- 维护/更新门见 `2.2`；Web 门文案不同（`13`）。
- 断网：`/now`/audio 失败 → Fallback → `Off air`；点歌/曲库网络错误见 §7.3 / §8.2；分享失败见 §9.1；Report 失败见 §10.3。
- 没有「离线下载」或离线播放旧歌；Liked/Recent 只保存元数据（`SavedTrack` 有 audioPath，没有本地音频）。
- error 状态每 15s 自动重试；`Try again` 可立即重试。失败保持上一份有效配置。

## 12. 边界与不变量清单

| 场景 | 当前行为 |
| :--- | :--- |
| 暂停时有 async /now 在途 | await 回来检查 `_pauseLatched`，不加载/不播放；保持 paused。 |
| 在 `loading/buffering/reconnecting` 按 UI 中央按钮 | 按钮 disabled；remote pause 可进 `pause()`，若 hasTrack 则冻结并 latch；之后结果不得开播。 |
| 暂停跨越曲目边界 | 本地暂停不轮询 live；恢复时 fresh now 可能已换曲并给新 offset；绝不从旧偏移续播。 |
| 睡眠到期时正在 fallback | fade 0 → paused；sleep latch 阻断每 15s live recovery/回前台。手动 Play 重取 now 回 live（若 live 可）。 |
| 后台跨歌 | boundary timer / native completion 驱动下一段；不依赖仅前台的 ticker/watchdog。 |
| 同一首歌 mid-track 轮询 | 同 track 不 seek、不重载；只有 track 不同或 boundary 才切换。 |
| fallback 时分享/收藏 | 用正在 backup 播放的 track 快照；source 不影响 URL（按 track id）。 |
| 应用挂起醒来 | sleep 用 monotonic deadline 补算；回前台 onAppResumed 按 paused/live/fallback/error 分别处理。 |
| 音频焦点丢失/拔耳机 | audio_session 事件 → port pause；controller 收到调度的 paused → 冻结进度；事件结束不自动 resume；下一次 Play fresh now。 |
| duck（短暂降低） | 仅降到 `volume*0.3`，duck 结束恢复；不改变相位。 |
| mute 与 sleep fade | `effectiveVolume = (muted?0:volume) * fade`；取消 timer 恢复音量，mute 保持。 |
| Library flag 变 false | effectiveTab 回 On Air；Library 页不再选中。 |
| 快速改搜索 | 320ms debounce；generation 丢弃旧响应；提交立即。 |
| 快速重复点 Request | 行级 in-flight 禁止；重试复用 idempotency key。 |
| 首次无网络 | bootstrap 最终用 builtin fallback；start → live 两次失败 → fallback manifest 也可能失败 → error。 |
| `library_browse` 关闭 | Native tab 隐藏；服务端 /library 403、/tracks 404；打开中的页面回退 On Air。 |
| report 不可用 | More 中无 `Report this track`；Library 行无 overflow。 |
| 睡眠计时在 paused 期间 | 计时继续，到点处理同上；恢复播放后按新 deadline 剩余时间继续淡出。 |

## 13. Web 与 Native 的当前差异（实现事实，不是需求）

| 维度 | Native | Web |
| :--- | :--- | :--- |
| 顶层 IA | Welcome → 3 底部 tabs + sheets | Welcome → On Air + side drawers（Request/Library/Settings），无 tabs；`?track=` 走 TrackLanding |
| Welcome | `Midnight FM` + `A late-night station for the quiet hours. Songs for the long way home.` | `Stay a little longer.` + `An AI late-night station for the quiet hours. One song after another, made by machines.`；Wordmark `A RADIO FOR THE HOURS BETWEEN` |
| Welcome 记忆 | 已确认记住，下次自动进主壳/开播 | 仅 React state，不持久化，每次重载要点 `Start listening` |
| Request 可选项 | prompt + 3 ideas | prompt + `More options`（`Style or voice` / `Language` / `Length`：No preference / 1 / 1½ / 2 / 3 分钟）；另有 ideas；公开广播提醒 |
| On Air 控件 | 左 mute，中 Play/Pause，右 More；爱心与分享在标题旁 | 左 heart/share/more，中 play，右 mute + volume 滑杆；Request/Library 入口在下方 |
| More 菜单 | sheet：Share / Sleep timer / Report | popup：Report；睡眠 options 直接嵌在菜单（15/30/60 min；`Stops in MM:SS · fading out` / `Fades out over the last 30 seconds.`）；无独立睡眠 sheet |
| Library tabs | `Songbook` / `Liked N` / `Recent N` | `Browse` / `Liked` / `Recent`；计数 `N of total`；空/错文案不同 |
| Recent 阈值 | 5s | 3000ms（`RECENT_PLAY_THRESHOLD_MS`） |
| 睡眠到期 | paused；提示 `Play rejoins the live station.` | 另有 `The sleep timer ended playback. Play rejoins the live station.` |
| Settings | 长 AI 告知 + Support 邮箱 + 版本 | `Every song and every lyric on Midnight FM is made with AI.`；`No account needed · No name or email required.`；链接；版本 `WEB_CLIENT_VERSION`；无 Support 小标 |
| Legal | 内嵌英文全文；`Last updated: December 2026` | `/privacy`、`/terms` 独立路由；另一套英文全文 |
| Debug | 无 dev 入口 | `?debug=1` 显示 DebugPanel（仅开发/验收，不是产品入口） |

**Web 关键文案**：`ON AIR`；状态 `Live` / `Backup playlist` / `Paused`；`Play rejoins the live station.`；`Up next`；`The next song is being chosen.`；`Live stream unavailable — playing our backup playlist. We'll switch back automatically.`；`Buffering…`；`Press play to start listening.`；`Sleep timer`、`Cancel`、`Stops in {MM:SS}`、`fading out`、`The sleep timer ended playback. Play rejoins the live station.`；`Shared.` / `Link copied.` / `Couldn't copy the link. Copy it here:`；踩地页见 `9.2`。Request outcome 文案由 `requestOutcome.ts` 生成，与 Native 措辞不完全相同。

## 14. 验收可执行的检查点（界面层）

1. 首次 Welcome 文案逐条匹配 `3`；无 checkbox；单点 `Start listening` 后立即进入 `Tuning in…` → `Live` / fallback / error；不得出现旧品牌/五屏/旧 tab。
2. 状态标签匹配 `4.1`；`Paused` 时必见提示；source=fallback 时必见 notice；error 必见 `The signal is quiet.` + `Trying again on its own.` + `Try again`。
3. 点击进度波/进度条不改变位置；无 `Skip`、`Next`、`Previous`、`Lyrics`、`Download`、`Queue`、`Listeners` 文案。
4. More 菜单 flag 可见性；`Sleep timer` → 选项 15/30/60；debug 才有 45s；设 15 后 On Air 行出现 `Sleep timer · {MM:SS}`；点 `Cancel` 后行消失。
5. Request：300/301 字符、空提交、快速双击、断网重试、`no_match` 候选（≤3）、candidate busy 文案、限流/内容过滤；错误不显示原始 code。
6. Library：初载→列表→搜索→空结果→load more 失败→retry；Liked/Recent 空态与本地声明；行 `Request` busy/成功/错误；爱心后切到 Liked 可见；无预览播放。
7. 分享 URL/title/caption：Native 用注入 share service 验证调用一次；Web `?track` 在曲目下播后仍成功、`Listen live` 生效。
8. Report：未选理由 disabled；选理由→Submit→成功文案+Ref；失败留表单；再开无残留。
9. Settings 只有 `10.1` 的块及 Language 行；无 ops/账号/debug 文案。

## 15. 证据索引

- `launch_shell.dart`、`launch_on_air_view.dart`、`launch_request_view.dart`、`launch_library_view.dart`、`launch_sleep_timer_sheet.dart`、`launch_settings_sheet.dart`、`launch_report_sheet.dart`、`launch_legal_page.dart`
- `launch_flags.dart`、`launch_bootstrap.dart`、`launch_api.dart`、`launch_links.dart`、`local_library.dart`、`guest_session.dart`
- `timeline_controller.dart`、`timeline_math.dart`、`just_audio_timeline_port.dart`、`radio_audio_handler.dart`
- Web：`web/src/launch/LaunchApp.tsx`、`RadioRoom.tsx`、`TrackLanding.tsx`、`RequestDrawer.tsx`、`LibraryDrawer.tsx`、`SettingsDrawer.tsx`、`share.ts`、`LegalPage.tsx`、`useTimelinePlayer.ts`、`requestOutcome.ts`
- 服务端：`service/src/modules/launch/launch-request.service.ts`、`launch-timeline.service.ts`、`launch-validation.ts`、`launch-outcome.ts`、`launch-config.ts`、`content-filter.ts`
- 测试：`app/test/features/launch/launch_shell_test.dart`、`launch_request_library_test.dart`、`launch_auto_sync_test.dart`、`app/test/core/launch/*`、`handler_invariants_test.dart`、`radio_audio_handler_artwork_test.dart`、`app/integration_test/launch_e2e_test.dart`
