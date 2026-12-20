# Midnight FM 移动端 UX 规范

> **状态**：lean-launch · 截至 2026-12-19。
> **范围**：`lib/main.dart` 挂载的 `LaunchRadioApp` / `LaunchShell`，对应 `features/launch/`、`core/launch/`、`core/audio/radio_audio_handler.dart` 的当前行为。UI 结构、token 与文案见 [UI 设计规范](./ui-spec.md)；产品范围见 [PRD](../product/prd.md) 与 [交互规范](../product/interaction-spec.md)。
> **约定**：`已验证` = 仓库测试有断言（2026-12-19 快照 `flutter test --no-pub` 256 passed）；`设计基线` = 规范要求但无 launch 专用断言；`TBD` = 未确认。任何开发机请自行重跑测试。

## 1. 体验原则

1. **一次点击就开播**：首屏是 Welcome 与 `Start listening`；没有年龄复选框、没有表单、没有登录。
2. **严格直播**：所有听众共享同一个直播点。暂停只停本设备；Play 必须用新的 `/v1/station/now` 回到当前直播点；进度只读；没有 seek / skip。
3. **一屏一个主动作**：On Air 是播放 / 暂停（只在有曲目且非 busy 时），Request 是提交，Library 是搜索或对该行 Request。
4. **状态永远有名字**：每种 phase 都有一个状态词；不会出现 `undefined`、空标题或无声的 loading。
5. **不丢输入**：错误保留编辑内容与可重试的动作；可重试请求沿用同一 `Idempotency-Key`。
6. **本地就是本地**：Liked / Recent 只在设备上，界面写明 `saved on this device only`。
7. **安静反馈**：内联卡、行内文字、短 SnackBar；没有弹窗确认或大红色 toast。
8. **不造假**：不显示听众人数，不编 ETA，不伪造商店链接，不使用假 skip / seek。
9. **AI 如实说明**：每个屏幕只保留一次克制标注。

## 2. 信息架构与导航

```text
启动
  └ splash
     ├ bootstrap 错误 → Try again
     ├ maintenance gate（自动恢复）
     ├ update gate（可选 store link / support / Check again）
     └ welcome（首次）→ Start listening
        └ 主壳，默认 On Air
           ├ On Air ─┬ heart → Liked（本设备）
           │          ├ share → OS share sheet
           │          ├ More sheet ─ share / Sleep timer sheet / Report sheet
           │          └ 睡眠倒计时行 → Cancel
           ├ Request ── 结果卡 → share；no_match → 候选 Request
           ├ Library（library_browse）─ Songbook / Liked / Recent
           │          └ 行 overflow → Report sheet
           └ 顶栏 Settings sheet → Privacy Policy / Terms of Use
         法律页：welcome / On Air footer / Request footer / Settings 入口
```

- 底部 Tab 顺序：`On Air`、`Request`、`Library`（第三项受 flag 控制）。没有第四个 Tab，也没有独立页面栈。
- 默认 Tab 是 `On Air`；Tab 第一次被访问才构建，之后 `IndexedStack` 保活。切 Tab 会收起键盘、不打断音频。
- `Library` 消失时若当前选中 Library，自动回 `On Air`；`Request` 永远在，即使点歌被关闭（显示不可用说明）。
- 没有 App 自有 deep link / URL scheme；分享链接 `/?track=<uuid>` 由 Web 落地页承接（不在移动端范围）。

## 3. 进入流程与门

### 3.1 启动数据

- **bootstrap**：`LaunchBootstrapRepository.load()` 网络优先（2.8s timeout）→ 上次有效 cache → 内置 fallback（本地调试 origin）。bootstrap 提供 api / cdn / web origin、legal URLs、supportEmail、min / latest version、maintenance、fallbackPlaylistUrl。
- **flags**：先读内存 / SharedPreferences 缓存（无条件立即渲染），再静默 `GET /v1/config` 校准；没有有效缓存才等网络；失败时保留上次有效 config，并退回 `LaunchFlags.safeDefault()`。
- **静默刷新**：前台周期 = max(TTL, 60s)（`effectiveTtlSec` 下界 60）；失败 backoff 5 → 15 → 30 → 60s（±20% jitter）；App resumed 立即刷新，paused 停 timer；ETag 条件请求 / 304 保留原 config。UI 从不展示 config loading 或同步按钮。
- `safeDefault()`：`library_browse`、`text_song_request`、`report_button` 为开；`live_song_generation`、`voice_call_in`、`ai_dj_live_voice`、`private_room`、`browser_webgpu_generation`、`official_ace_api`、`cloud_live_relay`、`paid_subscription` 为关。

### 3.2 门顺序与恢复

1. **Splash**（welcome 确认态读取中或 bootstrap loading）。
2. bootstrap 为 `null` → bootstrap 错误页（`The signal is quiet.` / `Try again`）。
3. `maintenance.enabled`（flags 的 `maintenance` 优先，否则 bootstrap）→ maintenance gate。`Check again` 立即重取；后台 flags 轮询也会自动重试；清除后 `_gateWasActive` 触发 `onGateCleared()`，无需点击即可回电台（已确认 welcome 时直接进入播放）。
4. `compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0` → update gate。`Check again` 同 refresh；store URL 来自 flags.release 的 `ios_store_url` / `android_store_url`，为空则不显示按钮。
5. welcome 未确认 → Welcome。
6. 主壳。若已有 welcome 确认，主壳 `_autoStartRequested` 自动 `start()`；首次则 `Start listening` 同一次手势内 `start()`。

### 3.3 Welcome 与记忆

- 首次打开显示 Welcome（品牌 / 一句氛围文案 / `AI-generated music` / `Start listening` / 无账号说明 / Privacy · Terms / `18+ only`）。
- **没有**年龄复选框，也不要求勾选同意。`Start listening` 永远可点。点击后 `_welcomeConfirmed = true`、`controller.start()`、`prefs.setBool('ai_radio_launch_welcome_confirmed_v1', true)`（best-effort；失败只会导致下次仍显示 welcome）。
- 点 Welcome 上的 Privacy / Terms 打开法律页，返回仍留在 welcome。
- 之后启动不再显示 welcome（除非读取失败 / 清数据）。

### 3.4 Feature flags 与 UI

| flag | UI 效果 | 关闭时 |
| :--- | :--- | :--- |
| `library_browse.enabled` | 显示 Library Tab 并在首次进入时请求 `/v1/library` | 去掉 Library Tab；不请求曲库；选中的 Library 回 On Air |
| `text_song_request.enabled` | Request 表单可提交；Library 行 Request 可点 | Request Tab 仍在 → `Requests aren't available right now.` 说明块；Library 行 Request 置灰；不会发 `/v1/requests` |
| `report_button.enabled` | On Air More 显示 `Report this track`；Library 行显示 ⋯ → `Report` | 两个入口都隐藏（行尾占位空 44） |
| `maintenance.enabled` / `maintenance.message` | maintenance gate | — |
| `release.min_supported_version` / `latest_version` / `ios_store_url` / `android_store_url` | update gate | store URL 缺省不显示按钮 |
| 其它（`radio_playback`、`live_song_generation`、`voice_call_in`、`ai_dj_live_voice`、`private_room`、`browser_webgpu_generation`、`official_ace_api`、`cloud_live_relay`、`paid_subscription`、`kill_switch`） | **launch UI 不消费** | 不显示任何对应界面。`radio_playback` 关闭通过 `/v1/station/now` 的 503 进入 On Air 错误态 |

- flag 变化随时生效（无需重启 / 刷新）；没有 flag 管理或状态文本。
- `kill_switch` 等字段仅由配置解析，不在 launch UI 出现。

## 4. 严格直播的状态模型

### 4.1 状态

`TimelineState`（`core/launch/timeline_controller.dart`）字段：`phase`、`source`（live / fallback）、`trackId`、`title`、`caption`、`durationSec`、`positionSec`、`nextTitle`、`isMuted`、`volume`、`isFallbackFromLive`、`sleepRemainingSec` 等。派生 getter：`hasTrack = trackId != null && title.isNotEmpty`；`isPlaying = phase == playing || phase == fallback`；`isPaused = phase == paused`；`isBusy = loading | buffering | reconnecting`；`isError = phase == error`；`isFallback = source == fallback`。

| `phase` | 含义 / 进入条件 | 状态词 | 主体 |
| :--- | :--- | :--- | :--- |
| `idle` | 初始，`start()` 之前 | `Tuning in…` | 加载块 |
| `loading` | `start()` / `retry()` 后等首个 now | `Tuning in…` | 加载块 |
| `buffering` | 已拿到 now，加载 / seek CDN 音频（live 或 fallback） | `Tuning in…` | 曲目主体；Play 显示 loading ring 并禁用 |
| `playing` | live 段在播 | `Live` | 曲目主体；主按钮 Pause |
| `paused` | 用户暂停 / 外部暂停 / 睡眠到期 | `Paused` | 曲目主体；`Play rejoins the live station.`；主按钮 Play |
| `reconnecting` | 初次连接重试或播放中断恢复中（≤2 次） | `Reconnecting…` | 有曲目时保留曲目；Play 禁用 + loading ring；无曲目时是加载块 |
| `fallback` | 备用歌单在播 | `Backup playlist` | 曲目主体 + fallback 通知 |
| `error` | 失败或服务器 gate（maintenance / playback disabled） | `Off air` | 错误块 + `Try again` |

### 4.2 转换图

```text
idle → loading → (now ok) → buffering → playing
                 └ (2 次失败) → fallback
playing --pause（本设备）--> paused --play--> buffering --fresh now--> playing
playing --中断 / 错误--> reconnecting → buffering → playing
reconnecting（2 次失败）→ fallback
playing --poll 失败 ×2 / now 不可达--> fallback
fallback --每 15s 试 live，成功--> buffering → playing
playing / fallback --睡眠到期--> paused（计时清空，不自动恢复）
error --15s 定时 / Try again--> loading → …
服务器 gate --> error
```

### 4.3 不变量（实现与验收必须同时成立）

| # | 不变量 | 依据 |
| :--- | :--- | :--- |
| I1 | **暂停只停本设备**：不调用任何房间 / 控制面 pause / resume endpoint | `pause()` / `resume()` 只操作 audio port 与本地状态；测试断言不请求 `/api/v1/rooms` |
| I2 | **Play 一定重新取 now**：`resume()` 先 `fetchNow()`，按 `liveOffset = serverNow − startedAt` 计算 offset 再 load。失败 → `error`，**不** 用暂停前冻结 offset 播放 | `timeline_controller.resume`；`timeline_controller_test` 三条 resume 测试 |
| I3 | **进度只读**：没有 `Slider` / 进度手势 / seek 控件；`Live progress` 只有语义 | `launch_on_air_view`；`launch_shell_test` 点击进度条不 seek、无 Slider |
| I4 | **暂停闩锁**：`_pausedByUser`、`_sleepHoldPaused` 或 `phase == paused` 时，任何晚到的 async 结果 / 旧 poll / port 事件 / 错误都不能重新开始音频或翻回 playing；只有显式 Play 能解除 | `_pauseLatched` 每处 await 后复查；`handler_invariants_test` |
| I5 | **睡眠到期不自动回来**：最后 30 秒音量按剩余比例线性下降 → 0；到期 `phase = paused`、`sleepRemainingSec = null`；不再请求 now，直到手动 Play。手动 Play 后音量恢复 1.0 | `timeline_sleep_timer_test`；设备 45s debug 路径证据 |
| I6 | **外部暂停**（音频焦点丢失 / 拔耳机 / 系统 pause）→ `paused`，位置冻结，不自动恢复 | `_onPortEvent.paused` |
| I7 | **App resume 不解除暂停**：已暂停时 `onAppResumed` 直接 return；playing 时做一次 `_pollNow`；error → retry；fallback → 试 live。后台时暂停 stall watchdog，但 boundary timer / 原生事件仍工作 | `timeline_controller.onAppResumed/onAppBackgrounded` |
| I8 | **fallback 自动回 live**：连续 2 次 now 失败 / 2 次 poll 失败 → 备用歌单（内存 → SharedPreferences → 网络 2.8s）；每 15s poll 自动重试 live，成功后回 `playing` | `_enterFallback`、`_attemptLiveRecovery`；`launch_shell_test` fallback |
| I9 | **边界换歌不靠 UI**：250ms ticker、一次性 boundary timer（+60ms）、原生 completed 事件都在；15s `now` 轮询在曲中只记 `pendingScheduleVersion` / nextTitle，**不**重启音频；到边界才应用新 schedule | `_handleBoundary`、`_pollNow`、`decideTimelineUpdate` |
| I10 | **系统媒体意图 ≠ 即时出声**：`playing = isPlaying` 或（`isBusy` 且 `hasTrack`）；有曲目时 busy 维持 playing=true，无曲目时 busy 也是 false；只有 paused / idle / error 算不在播。`controls` 只一个 pause / play；`systemActions` 为空；`seek` / `skipToNext` / `skipToPrevious` 为空实现 | `radio_audio_handler.dart`；`handler_invariants_test` |

### 4.4 时序参数（源码常量）

| 参数 | 值 | 说明 |
| :--- | :--- | :--- |
| ticker | 250 ms | 推进位置显示 |
| now poll | 15 s | live 时；错误时也按此节奏自动 retry |
| stall watchdog | 7 s | 仅前台且有真实 port position 后 |
| live connect attempts | 2 | 之间等 350 ms；失败 → fallback |
| poll failures | 2 | 第一次 900 ms 后重试；第二次 → fallback |
| fallback fetch timeout | 2.8 s | manifest 获取 |
| sleep fade window | 30 s | 线性 `remainingMs / 30000` |
| Recent 阈值 | 5 s | 真正播放满 5 秒才算 Recent |
| 搜索去抖 | 320 ms | 曲库搜索 |
| 曲库页大小 | 30 | 距底 260 px 触发加载更多 |
| 点歌结果轮询 | 9 s，最多 120 次 | queued 时；scheduled / completed / failed 停止 |

### 4.5 严格直播如何被传达

- **进入前**：Welcome 写明 `AI-generated music`、`18+ only`；没有“点播重播 / 逐首选择”的暗示。
- **播放中**：状态词 `Live`，进度以 `m:ss / m:ss` + 语义 `Live progress` 显示，无拖拽；`Up next` 只是文字，不可点；没有 `Next` / `Skip`。
- **暂停**：状态词 `Paused`，下面固定一行 `Play rejoins the live station.`；主按钮语义 `Play`。暂停时位置冻结，不暗示“继续从 0:58”；恢复后位置跳到新的直播 offset。
- **fallback**：`Backup playlist` 状态 + `Live stream unavailable — playing our backup playlist. We'll switch back automatically.`；不谎称仍在 live。
- **法律**：Terms 的 `The service` 写明 read-only progress + 不能 seek / skip + Play 回到当前直播点。
- **系统媒体**：只有 play / pause 控件；没有可见 seek bar；远程 seek / skip 是 no-op。
- **禁止的措辞**：`resume from where you left off`、`continue listening from…`、`seek`、`skip ahead`、`previous track`、`rewind`、`next up plays immediately` 等。

### 4.6 事件 → 结果（状态矩阵）

| 事件 | 当前状态 | 结果 |
| :--- | :--- | :--- |
| `start()` | idle / error | `loading` → now → `buffering` → `playing`；失败 2 次 → fallback |
| now ok | loading | `buffering` → `playing`（live） |
| 用户 Pause | playing / fallback / busy-with-track | `paused`（闩锁）；位置冻结；之后 timer / async 不再启动 |
| 用户 Play | paused | `buffering` → 新 `now` → `playing` / fallback 时钟位置；失败 → `error` |
| 用户 Play | error | `retry()` → `loading` |
| 用户 Play | idle | 无动作（首次开播走 `start()`） |
| 边界 | playing | pending now 或新 now → 下一首 live 段；失败 → fallback 或 reconnecting |
| poll 失败 ×2 | playing（live） | fallback |
| port 中断 / error | playing | `reconnecting` → 重试 → `playing` 或 fallback |
| 睡眠到期 | any with track | `paused`，sleep 清空；不自动恢复 |
| 外部暂停 | playing | `paused`；不自动恢复 |
| App resume | paused（闩锁） | 不变 |
| App resume | playing | 一次 `_pollNow()` |
| `/v1/station/now` 503 / maintenance | any | `error` + 自动 / 手动 retry；503 还会触发 flags 重新校准 |
| flags: library off | 当前 Library | Tab 消失，回 On Air |
| flags: text request off | 已打开 Request | 显示不可用说明；不发送请求 |

## 5. On Air 流程

### 5.1 首次进入

1. Welcome 点 `Start listening`（或已确认 welcome 的启动）→ `controller.start()`。
2. 状态 `Tuning in…` → 加载块。`GET /v1/station/now` 成功后按服务器 RTT 时钟计算 offset，load CDN 音频并 seek → `playing`，状态 `Live`。
3. 页面显示标题、字幕、`AI-generated music`、声波、只读进度、时间、控件、`Up next`（有值时）、法律链接。

### 5.2 操作

| 操作 | 结果 / 规则 |
| :--- | :--- |
| Pause | 停本设备音频；`phase = paused`；位置冻结；显示 `Paused` + `Play rejoins the live station.`；不调用服务端 |
| Play（paused） | 必须重新拉 `/v1/station/now` 并按当前直播 offset 加入；跨过曲目边界会直接是新曲目；失败保持 `error`，不播旧位置 |
| Play（error） | `retry()` |
| mute | 只影响本设备音量（0）；图标与语义切换；不持久化，App 进程重启后恢复非静音 |
| heart | 把当前曲目快照写入本设备 Liked（再点移除）；不写服务端；图标 / 状态立即切换 |
| share | 打开 OS 分享面板，URL `webOrigin/?track=<trackId>`；文本见 §9 |
| More | 打开 More sheet：`Share this track` / `Sleep timer` / `Report this track`（flag） |
| sleep countdown Cancel | `setSleepTimer(null)`：清倒计时并把音量恢复到 fade 前（`_sleepFadeFactor = 1`，应用 mute 后的有效音量） |
| Up next 文本 | 只读，不可点 |
| 切 Tab | 音频继续；无状态丢失 |

### 5.3 失败与恢复

- **正在播放且 now 不可达**：最多 2 次 poll 失败 → fallback 歌单继续出声（状态 `Backup playlist`，通知文本）。15 秒后台轮询会尝试 live 并自动切回。
- **播放中断 / port 报错**：`Reconnecting…`，重试 2 次；失败 → fallback。
- **服务器 gate**（maintenance / playback disabled / feature disabled 503）：`Off air`；状态点 danger；错误块；每 15 秒自动 retry；`Try again` 可立即试。
- **不可恢复的 port / 加载错误**：`error`；没有播放意图；Play 按钮不出现（错误块只有 `Try again`）。
- **前台 stall watchdog**：app 在前台并收到过真实 port position 后 7 秒没有推进 → 重新取 now 并校正。后台暂停这个 watchdog（避免 iOS 锁屏无位置事件时误判）；后台由原生队列继续播放，原生 `currentIndex` / completed / error 事件仍驱动状态，边界 timer 只作队列 watchdog。

## 6. Request（文字点歌）流程

### 6.1 状态机

```text
编辑（空 → Send disabled）
  └ 输入 1..300 → Send enabled → submitting（锁定，收键盘）
       ├ 成功 → 结果卡：library_match / queued / no_match
       │    ├ queued → 每 9s 原地 GET /v1/requests/:id → scheduled / completed / failed 停止
       │    └ no_match → (可选) 1..3 个候选 → 点 Request → POST {track_id} → 新结果
       └ 失败 → 内联错误卡（可重试时 Try again，沿用 idempotency key）
```

### 6.2 提交规则

- 输入 trim 后 1–300 字符才能提交；否则按钮 disabled（无额外报错文案）。
- 每次提交收起键盘。`_submitting` 期间输入 disabled、按钮 loading `Sending request…`。
- 提交时清空上一次结果与错误；旧轮询停止。
- 首次提交才创建 guest session（`POST /v1/session`）；401 刷新 token 后重试一次。
- 可重试错误（网络、HTTP ≥500、unauthorized）保留同一 `Idempotency-Key`；不可重试错误重置；用户修改已提交的 prompt 后也重置 key。
- 成功返回后 `_submittedPrompt = text`，输入内容保留；若用户改字再提交，视为新请求（新 key）。
- 轮询：每 9 秒，最多 120 次；只在 outcome == queued 且有 requestId 时启动。轮询请求带 Bearer guest token。

### 6.3 结果与下一步

- `library_match`：显示结果标题（`You're next.` / `You're in line.` / degraded `A library pick for now.`）、可选曲名 caption、时间文案、分享结果曲目（有 track 时）。`degraded` 时显示原因文案（见 ui-spec §6.4），并以“library pick”措辞，不显示 `DEGRADED`、code。
- `queued`：显示 `Your song is in the studio.` 或 `Your song is on the way.`、状态标签、队位 / ETA；轮询 `Updating automatically`。**没有**队列页、取消按钮或 `等新歌` / `先听旧曲`。
- `no_match`：`No match for that one yet.` + 建议改写文案；有 `similarTracks` 时显示 `Closest on the shelf` 候选（最多 3 条）；每条可 Request（按 `track_id`，新 idempotency key），成功后结果卡换成新 outcome。无候选也不留死路：仍可改输入再试。
- `no_match` / `queued` 的结果不会有额外“成功 toast”；状态通过卡片变化表达。
- 结果曲目有 track：显示 `Share this track`；没有 track 则不显示。
- 结果可以出现 `failed`（`Couldn't be made`）文案，但没有取消 / 重试失败请求的按钮。

### 6.4 错误

- 错误卡标题固定 `Request not sent`，正文为面向用户的英文（映射见 ui-spec §6.3），不显示 raw code / message。
- retryable 时显示 `Try again`；点击再次提交当前输入。
- flag 关闭：Request 页替换成说明块，无输入和提交；Tab 保留。
- 403 / 503 / maintenance 时会触发 flags 重新校准（背景），可能自动让 Request 变成不可用态。

## 7. Library 流程

### 7.1 进入与搜索

- 首次进入 Library（或切到 Songbook）会在首帧后自动 `GET /v1/library?limit=30&offset=0`（有查询才带 `q`）；不要等其他 Tab 请求。
- 搜索：输入后 320ms 去抖；键盘 Search / submitted 立即发请求；`Clear search` 立即清空并重载。新请求使旧响应失效（generation 计数器）。
- 计数来自于服务端 `total`：`N songs in rotation`（q 为空）/ `N songs found`（有 q）；首次加载显示 `Loading the songbook…`；刷新且有旧列表时计数字旁 12px spinner。
- 滚动近底（距底 <260px 且 `items.length < total`）自动加载下一页；失败在底部显示 `Couldn't load more · Try again`，或按 `Load more tracks` 手动；不重复插入同 id。
- Songbook 支持 `RefreshIndicator` 下拉刷新。
- Liked / Recent 是本设备数据，不发网络请求；顶部说明 `saved on this device only`。

### 7.2 行操作

| 操作 | 行为 |
| :--- | :--- |
| Request | `POST /v1/requests`，body `{track_id}`；等价于把一个已存在曲目排到下一个可用位置；每行独立 busy（`Requesting…`）、成功消息、错误 |
| heart | 加入 / 移出本设备 Liked；在 Liked 列表中立即可见；不请求服务端 |
| ⋯ → Report | 打开 Report sheet（trackId = 该行；subject = 标题） |

- Request 成功文案：`Requested` +（若有）`Next in line` 或 `#{n} in line` +（若有）`about {eta}` → `Requested · Next in line · about 12 seconds.`；没有队位信息时 `Requested — added to the show.`。
- Request 失败文案：404 / `TRACK_NOT_FOUND` → `This track isn't available right now.`；网络 → `Couldn't reach the station. Check your connection and try again.`；限流 → `This connection has reached its limit for today. Please try again tomorrow.`；flag / 403 → `Requests aren't available right now. Please try again later.`；maintenance / 503 → `The station is taking a short break. Please try again soon.`；其它 → `The station had trouble with that request. Please try again.`。非成功 outcome → `That track couldn't be added right now. Please try again.`。
- 不可重试错误不保留 idempotency key；可重试（网络 / ≥500 / unauthorized）会保留。
- 行 Request 在 `text_song_request.enabled == false` 时 disabled；Report 在 `report_button.enabled == false` 时整个 overflow 不出现。
- **没有** 预览 / 立即播放 / 试听；**没有** pin / regenerate / 下载 / 歌词。

### 7.3 Liked / Recent 规则

- 存储：SharedPreferences `ai_radio_local_favourites_v1` / `ai_radio_local_recent_v1`，JSON 数组；解析时逐项校验，损坏条目跳过，重复 id 去重。
- 切换 heart 时：Liked 立即添加或移除；新添加排最前。本设备数据 best-effort 写入；内存状态为准。
- Recent：曲目实际 `isPlaying` 且 `hasTrack` 连续满 5 秒才加入；同一 id 去重并移到最前；最多 20 条；暂停 / 换曲重置计数。
- 空态见 ui-spec §7.4；本地行复用同一行组件，缺失的 trackNo 不显示序号。

## 8. 睡眠定时流程

### 8.1 入口与设置

`On Air → More → Sleep timer` → sheet；选项 `15 minutes` / `30 minutes` / `60 minutes`（debug build 另见 `45 seconds (debug)`）。点选项立即 `setSleepTimer(Duration)`，sheet 不关闭。选择会覆盖上一个 deadline；`Cancel` / `Cancel timer` 清掉。

### 8.2 可见状态

- 计时中，sheet 内：`Sleep in mm:ss`（tabular）与 `Cancel timer` 按钮。
- On Air 中：`Sleep timer · mm:ss` 行 + `Cancel`；`sleepRemainingSec == null` 时该行消失。
- 倒计时用单调 clock 计算，不随 wall clock / 时区。App 在后台或系统 suspend 后恢复时按 deadline 重新计算（不重新起步）。
- 定时器不持久化：进程被杀 / 重启后丢失。

### 8.3 到期行为（核心不变量）

1. 最后 30 秒：`sleepFadeFactor = remainingMs / 30000`，与 mute 相乘后应用到 audio port 音量；倒计时继续显示。
2. 到 deadline：`phase = paused`，`sleepRemainingSec = null`，音量 0；`_sleepHoldPaused = true` 进入暂停闩锁。
3. **不自动恢复**：到期后无 now 请求、无 load、无 timer 重新启动。画面显示 `Paused` + `Play rejoins the live station.`。
4. 手动 Play：清 `_sleepHoldPaused`、重置 fade factor、重新拉 `now` 回到当前直播点，并把音量恢复到之前音量（未 mute 时 1.0）。
5. 取消（到期前）：清 deadline、fade factor 恢复 1.0、应用音量；继续播放不中断。
6. 静音与 fade 合并：mute 时有效音量 0；取消 fade / 取消 mute 后按各自状态恢复。
7. 定时器与播放状态独立：暂停中也继续倒计时；到期仍为 Paused（有曲目时）并清空 timer。
8. 后台 / 锁屏：`audio_service` 的 handler 继续随状态同步；设备证据（round5）显示 45s debug timer 到期暂停且不自动恢复。**15/30/60 真实等待未在设备上验证**。

## 9. Settings、法律、Share、Report

### 9.1 Settings

- 任何主壳 Tab 的顶栏 Settings 图标 → Settings sheet。内容只有：AI 说明、Privacy Policy、Terms of Use、Support 邮箱、`Version 1.0.0 (1)`。
- 点 Privacy / Terms 关闭 sheet 并 push 法律页；返回回主壳（不是回 sheet）。
- 点 Support 邮箱 → `mailto:`（`url_launcher` external）。
- 没有其它设置、没有账号 / 登出 / 语言 / 音量 / flag / 诊断。

### 9.2 法律页

- 全屏 paper 阅读页，220ms fade。入口见 §2。`Back` 返回。
- Privacy 与 Terms 均为英文、`Last updated: December 2026`；内容见 ui-spec §8.4。
- Privacy 的 `Voice call-in and your microphone` 明说本版本不提供连麦或麦克风录音，App 不请求麦克风访问（不要误读为可用入口）。

### 9.3 Share 流程

- 入口：On Air 的 share 图标；More sheet 的 `Share this track`；Request 结果卡的 `Share this track`（有 track 时）。
- URL：`launchTrackShareUri(webOrigin, trackId)` → `webOrigin` 去掉 path / query / fragment，再 path `/` + query `track=<uuid>`，即 `https://<web-origin>/?track=<uuid>`（debug 是 `http://127.0.0.1:3320/?track=…`）。
- 分享文本（用真实换行分隔）：第一行 `{title} — Midnight FM`，第二行是 trim 后的 caption（为空时省掉这一行），最后一行是 URL；`subject = title`；`sharePositionOrigin` 用触发上下文。
- 经 `share_plus` OS 分享面板；成功与否不阻塞页面。失败时 `SnackBar`：`Couldn't open the share sheet.`；`_sharing` 期间按钮禁用防重复。
- 被分享的链接由 Web 的 `?track=` 落地页承接；App 本身不注册 deep link，不处理 `?track=`。

### 9.4 Report 流程

- 入口：On Air More → `Report this track`；Library 行 ⋯ → `Report`。两处都带 trackId；不带 requestId。
- 表单：`Reason` 必选（6 项，无预选）、`Details (optional)` ≤1000 字符（可空）；未选 reason 时 Submit disabled。
- 提交：`POST /v1/report` `{track_id, reason, details}`；有 token 时带 Bearer；401 时若无 token 也允许无认证提报。提交中禁用表单，按钮 loading `Sending report…`。
- 成功：`Thanks — we'll take a look.` + `If it breaks our rules, we'll remove it from the station.` + `Ref. {id 前 8 位}` + `Done`（关闭）。
- 失败：留在表单，错误文本（网络 / 限流 / 其它）；无成功态；可再次提交。
- 不用选原因就提交、不显示未选中的错误、不弹确认弹窗。

## 10. 后台、系统媒体与中断

- `main.dart` 在 `runApp` 前 `AudioService.init` 注册 `RadioAudioHandler`，并 `attachRadioAudioHandler` 监听 timeline 状态；widget tests 直接挂 app 不会走这段。
- **Now Playing**：标题、字幕（`Midnight FM · On Air` / `Midnight FM · Backup`）、时长、caption、稳定 artwork、`isLive`；无曲目时清除旧 metadata。
- **远程控制**：`play()` → idle 时 `start()`，paused 时 `resume()`（fresh now），error 时 `retry()`，其余忽略；`pause()` → `pause()`；`stop()` → `pause()` 后 stop。`seek` / `skipToNext` / `skipToPrevious` 空实现；`systemActions` 为空。
- **processing state**：error → error；busy → buffering；有曲目 → ready；否则 idle。播放意图 `playing = isPlaying || (isBusy && hasTrack)`（见 I10）。
- **中断**：audio focus 丢失 / 外部 pause → port pause 事件 → `paused`；不会自动恢复（用户必须再按 Play）。App pause → `flags.onAppPaused()`（停 timer）、`timeline.onAppBackgrounded()`（暂停 stall watchdog）；resume → `flags.onAppResumed()` 刷 config、`timeline.onAppResumed()`。
- **跨曲目 / 锁屏**：有后续可播曲目时，当前与后续曲目提前装入原生队列，正常情况由系统原生切到下一项并经 `currentIndex` 事件刷新状态与锁屏元数据。物理 iPhone 锁屏下 AVQueuePlayer 可能到达曲末却不自动推进，边界 watchdog 会在 +2.5 s 检查 `currentIndex`（上限按当前曲目原生上报时长校准，换曲重置），未推进时对同一原生队列调用 `seekToNext` 促使续播，不停止/重建播放器；无后续项时保留边界 timer 与原生 completion 事件。iOS 锁屏行为必须以物理 iPhone 回归为准，模拟器与 fake timer 单测不能证明后台续播。
- **通知**：Android `audio_service` 使用通知 channel `org.lodejs.radio.playback`、`androidNotificationOngoing = true`、`androidStopForegroundOnPause = true`。

## 11. 反馈与错误策略

- **整屏** 只用于启动门与 On Air 不可恢复 error；**内联卡** 用于 Request 错误与 Library 加载错误；**行内文本** 用于 Library 行 Request / Report 错误与 query 空结果；**SnackBar** 仅用于 share 失败。
- **加载**：按钮 loading 文案 + disabled；On Air busy 时 Play 显示 ring 并 disabled；曲库首次 loading 居中；刷新中显示小 spinner 但保留旧内容。
- **成功**：结果卡 / 行内消息 / sheet 成功态；不弹成功 toast。
- **取消**：`Cancel`（睡眠）明确；不需要确认对话框。
- **幂等**：请求提交的 retry 保留相同 `Idempotency-Key`；Library 行重试同理（可重试时）。
- **文案禁止**：服务端原始 `message`、错误 code、ops 术语和旧产品词汇（见 ui-spec §9）。

## 12. 状态矩阵与验收措辞

### 12.1 状态矩阵

| 场景 | 触发 | 预期 UI | 预期行为 |
| :--- | :--- | :--- | :--- |
| 首次启动 | welcome 未确认 | Welcome → 点一次后 On Air | 同一次点击开始播放；记住 welcome；无 18+ 复选框 |
| 再次启动 | welcome 已确认 | 短暂 splash → On Air | 自动 start（无需点击） |
| On Air playing | now 成功 | `Live`、曲名 / 字幕 / progress / 控件 | 15s poll；边界换歌 |
| 点暂停 | 任意 playing | `Paused` + `Play rejoins the live station.`；位置冻结 | 本地暂停，无服务端 pause |
| 点 Play | paused | `Tuning in…` → `Live` | 新 `/v1/station/now`；跳到当前直播点；不回旧 offset |
| 回前台 | paused | 仍旧 paused | 不自动恢复 |
| now 不可达 | 2 次失败 | `Backup playlist` + fallback 通知 | 播 fallback；自动试回 live |
| 睡眠到期 | timer 0 | `Paused`，sleep 行消失 | 无自动 rejoin；手动 Play 才回 live 并恢复音量 |
| 服务器 gate | 503 / maintenance | `Off air` 错误块 / maintenance gate | 每 15s 自动重试；flags 刷新 |
| Request 成功 match | library_match | 结果卡 headline + ETA | 无队列管理；可分享结果 |
| Request no_match | 有 candidates | `Closest on the shelf` 候选 | 点候选 Request → POST track_id |
| Library search | 输入 q | 计数 `N songs found` | 320ms 去抖；空态 + Clear search |
| Library Request | 点行 Request | 行内 `Requested …` / 错误 | POST {track_id}；不重复提交 |
| Recent | 实际播放满 5s | Recent 列表最前 | 最多 20；仅设备 |
| Flag library off | 配置更新 | 无 Library Tab | 不请求 /v1/library |
| Flag text_request off | 配置更新 | Request 页说明块 | 无输入 / 提交 |
| Report | 选 reason 后提交 | 成功态 `Thanks — …` | POST /v1/report（track_id） |

### 12.2 验收措辞（Given / When / Then）

| # | 验收措辞 | 现有断言（摘要） |
| :--- | :--- | :--- |
| A1 | Given welcome 未确认且无 gate，When 打开并点一次 `Start listening`，Then 进入 On Air 并开始 live 播放，且没有 18+ 复选框；再次启动不显示 welcome。 | `launch_shell_test.dart` |
| A2 | Given On Air playing，When 点 Pause，Then 显示 `Paused` 与 `Play rejoins the live station.` 且位置冻结、无网络 seek；When 点 Play，Then 用新 `/v1/station/now` 的 offset 重新 seek 并 `playing`。 | `launch_shell_test.dart`、`timeline_controller_test.dart` |
| A3 | Given 正在播放，When 点进度条，Then 不 seek、没有 `Slider`；语义节点 label 为 `Live progress`，value 为 `m:ss of m:ss`。 | `launch_shell_test.dart` |
| A4 | Given 已选 15/30/60 分钟定时，Then sheet 与 On Air 有倒计时、可 Cancel；到期渐弱后 `Paused` 且 60s 内无 now 请求 / 无自动恢复；手动 Play 才 `playing` 且音量恢复。 | `timeline_sleep_timer_test.dart`、`launch_shell_test.dart` |
| A5 | Given 当前曲目，When 点 heart，Then Liked 立即包含该曲、Library → Liked 可见本设备说明；实际播放满 5s 后 Recent 含该曲。 | `launch_shell_test.dart`、`launch_request_library_test.dart` |
| A6 | Given Request，When 提交 prompt，Then `library_match` 显示 headline / track / ETA；`queued` 9s 轮询并在 scheduled 后更新文案；`no_match` 显示候选且候选可发出 `{track_id}`。 | `launch_request_library_test.dart` |
| A7 | Given Library 行，When 点 Request，Then POST `/v1/requests` body 只有 `{track_id}` 并带 guest token；成功显示以 `Requested` 开头的队位文案；404 → `This track isn't available right now.` | `launch_request_library_test.dart` |
| A8 | Given Library，When 搜索 / 空结果 / 失败，Then 去抖 320ms、`N song(s) found`、`Nothing on this shelf yet.` + Clear search、加载错误有 Try again 并可恢复。 | `launch_request_library_test.dart` |
| A9 | Given 当前曲目，When 点 share，Then 调 OS 分享，URL 为 `{webOrigin}/?track={trackId}`；Request 结果 share 的 URL 同样按 track id 构造。 | `launch_shell_test.dart`、`launch_request_library_test.dart` |
| A10 | Given `library_browse=false`，Then 没有 Library Tab 且无 `/v1/library` 请求；`text_song_request=false`，Then Request Tab 仍在并只显示不可用说明；`report_button=false` 时两处 Report 消失。 | `launch_request_library_test.dart`、`launch_shell_test.dart` |
| A11 | Given 动态 maintenance / update gate，Then 主壳不可用；config 清除 gate 后无需点击自动回电台（已确认 welcome 时直接播放）；离线 config 用 last good / safeDefault 继续且之后自动恢复。 | `launch_auto_sync_test.dart` |
| A12 | Given live 失败，Then 显示 `Backup playlist` 及通知并自动切回；Given 503 playback disabled，Then `Off air` + `Try again`，恢复后自动（或点击）回 `playing`。 | `launch_shell_test.dart`、`launch_auto_sync_test.dart` |
| A13 | Given Settings，Then 只出现 AI 说明、Privacy / Terms、Support 邮箱、`Version 1.0.0 (1)`；不出现 flags / TTL / RTT / Resync 等；邮箱点击产生 `mailto:`。 | `launch_shell_test.dart` |
| A14 | Given Report，When 未选 reason，Then Submit 不可用；选 reason 提交成功显示 `Thanks — we'll take a look.` 与 Ref；失败留在表单并显示错误。 | `launch_shell_test.dart` |

## 13. UX 做 / 不做

**做**

- 先给状态词，再给动作。加载 / 暂停 / fallback / 错误各有明确名字。
- 恢复只走显式 Play；任何后台 / 重试 / 事件都不得自动打破暂停。
- 错误留输入、留位置、可重试；幂等键保证重复提交安全。
- 用本设备数据的地方写 `saved on this device only`。
- 用 `track_id` 做候选 / 曲库行点歌；不要猜名字或提交额外字段。
- 展示 ETA 时用服务端返回的 `queuePosition` / `etaSeconds`；没有就省略或 `Later in the show.`。

**不做**

- 不做「续播」「倒回」「跳下一首」「拖动进度」「试听」。
- 不为了“反馈”添加 loading 弹窗、确认弹窗或假进度。
- 不显示 fake presence / listener count / 商店链接。
- 不在 Request 失败后只给 Toast 而不留表单；不静默丢弃输入。
- 不在 flag 关闭时留着可点的 Request / Report；也不隐藏 Request Tab 而不解释。
- 不把「AI 主播」「暖暖」「连麦」「歌单」「PCM」写回文案。
- 不做 flag 可见面板、debug 面板（除 `kDebugMode` 的 45s sleep 选项）。

## 14. 未验证 / TBD

- 393×852 launch 界面的 golden 没有。当前视觉布局是源码与 token 的设计基线。
- 动态字体 / `textScaler` 放大、小屏、平板、横屏的布局未断言；Library 未套 `maxWidth 520`（宽屏 TBD）。
- 读屏器（TalkBack / VoiceOver）实际播报顺序未做设备验证；只有 `Live progress` 的语义有断言，其它语义来自代码。
- 真实等待 15 / 30 / 60 分钟到期未在设备验证（用 45 秒 debug 选项验证了同一 timer / fade / pause 代码路径）。
- 实体 iPhone 锁屏 / 控制中心可见控件、蓝牙 / 线控 / 拔耳机 / 来电打断、真实出声未验证（round5 报告列为 manual QA）。
- Web `?track=` 落地页的行为不属于本文范围。

这些边界不影响上文所列自动化断言；任何新实现或验收不得把 TBD 当作已确认行为。

完整的范围外清单见 [README §4](./README.md#4-不在-lean-launch)：AI 主播 暖暖、连麦、PCM、私享房、MOSS、生成队列 UI、五屏 / 四 Tab、多语言以外的已退役能力等全部 **不在 lean-launch**。
