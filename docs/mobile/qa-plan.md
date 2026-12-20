# Midnight FM Flutter App QA 计划

> 状态：lean-launch 实现 · 截至 2026-12-19
> 范围：`products/ai-radio/app` 的三 Tab launch 客户端。此前五屏 / 四 Tab、连麦、PCM、生成队列的验收矩阵不适用于 lean-launch 发布；请勿把旧 golden 或旧页面测试当作当前验收。

## 1. 质量门槛

1. 静态与自动测试：`cd products/ai-radio/app && flutter analyze --no-pub` 无 issue；`flutter test --no-pub` 全部通过。2026-12-19 的实测结果是 **256 tests passed**；完整套件只包含当前 lean-launch 测试与 App Store 配置回归测试。
2. lean-launch 关键路径在 `test/core/launch/`、`test/core/audio/`、`test/features/launch/` 有自动化：bootstrap / flags / 门禁、时间线、sleep、guest、Liked / Recent、just_audio port、audio_service handler、暂停锁存、封面缓存。
3. 发布签核必须包含真机验证，而不只是 `flutter test`：Android 真机（已记录基线：Pixel 8 / Android 17 debug APK）与至少一台物理 iPhone；实体扬声器 / 耳机、蓝牙媒体键、来电与路由中断、锁屏控制在 CI 中无法证明。没有完成的项必须写“未验证”，不能写“通过”。
4. P0 = 0；未关闭的 P1 必须有影响、规避方式与负责人。Round 5 的 Android 系统媒体键 P0 在 Pixel 8 上已通过（2026-12-19 内部设备验证记录，未随仓库分发）；F1（session 激活被拒却仍宣称为 playing）已修复并有回归测试。

## 2. 测试分层

| 层 | 工具 / 入口 | 当前覆盖 |
| :--- | :--- | :--- |
| 单元（纯逻辑） | `flutter_test` | `ServerClock` / 位置数学 / 边界决策 / fallback 周期、API DTO 校验、flags / bootstrap 解析与 TTL、sleep 计时、guest token、本地库 |
| 受控集成（fake 驱动） | `flutter_test` + `fakeAsync` + provider override | `TimelineController` 与 fake `TimelineAudioPort`；`JustAudioTimelinePort` 与 fake player/session；`RadioAudioHandler` 与真实 controller / container；暂停锁存与迟到异步 |
| Widget | `flutter_test` + `ProviderScope` overrides | 启动门禁 / 欢迎 / 三 Tab、Request 结果与轮询、Library 搜索 / 分页 / 本地书架、举报 / 设置、sleep sheet、共享回调 |
| 集成（真服务） | `integration_test/launch_e2e_test.dart` | 本地 API 3300 / 3320、真实 HTTP 时间线与原生音频：进入、播放进度推进、暂停 / 恢复回直播点、点歌、Library、举报、设置、legal |
| 设备 / 手工 | Android 17 Pixel 8、iPhone 17 Pro 模拟器、物理 iPhone 等 | 系统媒体键、AudioTrack / FGS / wake lock、锁屏 / 后台边界、通知封面、实体音频路由、真实长 sleep、发布构建 |

单元 / Widget 不访问真实网络；`timelineAudioPortProvider`、`launchTransportProvider`、bootstrap fetcher / store、share / link adapter 都可被 override。集成测试直接从 `LaunchRadioApp` 挂载 `ProviderContainer`，**不执行 `main.dart` 的 `AudioService.init`**，所以它不能证明系统媒体面或 handler 的 FGS 行为。

## 3. 自动化覆盖与必须断言

| 领域 | 关键测试文件 | 必须断言 / 覆盖 |
| :--- | :--- | :--- |
| bootstrap 与 flags | `launch_bootstrap_test.dart`、`launch_flags_test.dart`、`features/launch/launch_auto_sync_test.dart` | 网络 → 缓存 → 内置 fallback；非法 payload 不覆盖缓存；ETag 304；TTL 不低于 60 s；5/15/30/60 s jitter backoff；`maintenance` / `release` 的可选覆盖；store URL 非默认值 |
| API | `launch_api_test.dart` | `/v1/station/now` schema=1 与错误；library 的 q / limit / offset；session 从 JSON 取 token 且不发 Web header；prompt 与 track_id 两种请求；Bearer + Idempotency-Key；相似候选；get request 只带 Bearer；report；ProblemDetails / 网络 / 超时 / malformed |
| 时钟与时间线数学 | `timeline_math_test.dart` | 半 RTT 对时、单调推进与 clamp、只读进度、boundary tolerance、同 track 的新 version 只置 pending、不同 track 切段、fallback 循环与 gap |
| 直播控制器 | `timeline_controller_test.dart`、`timeline_sleep_timer_test.dart`、`timeline_background_stall_test.dart` | 开始 / seek 到 live offset；同 track poll 不重启；不同 track / 边界切歌；失败 → fallback → 回 live；暂停锁存；sleep fade / 到期 / 手动恢复；后台挂起 stall 判定；`onGateCleared` |
| 暂停锁存跨层 | `test/core/audio/handler_invariants_test.dart` | load / play 的任意 await 期间暂停，续体不得 seek / play 或覆盖 paused；迟到的 poll / port error 不得复活；sleep 到期不回播；resume 中被暂停则取消；初始 / 手动恢复的 port 失败 settle 到 `error`，handler `playing=false`、`processingState=error`、controls 为 play |
| 音频 port | `just_audio_timeline_port_test.dart` | `setActive(true)` 在 player.play 之前；session 缺失 / 激活被拒抛 `StateError` 且不调用 play；自己 pause 释放 session；系统 pause / becoming noisy 暂停并释放；duck 到 30% 再恢复但不自动续播；completed 每 load 一次；own pause 不广播；error 锁存 |
| audio_service handler | `radio_audio_handler_test.dart`、`radio_audio_handler_artwork_test.dart` | `playingIntent` 只在 playing 或 busy-with-track 时为 true；冷启动 loading 无曲目不报 playing；pause / play 只有两个控制；seek / skip 是空操作；metadata / subtitle / 空 item 清理；artwork 用 `file://` 临时文件、按 id 稳定选图、并发切歌不覆盖新曲目 |
| 本地与 UI | `local_library_test.dart`、`launch_request_library_test.dart`、`launch_shell_test.dart`、`launch_sleep_timer_debug_test.dart` | Like 跨容器持久化、Recent 新到前 / 去重 / 截断 20 / 连续 5 s 才记录 / 损坏数据跳过；三 Tab 与门禁；Request 的 library_match / queued / no_match；Library 搜索 debounce 与分页；举报 / 设置 / legal；`library_browse` 隐藏 Library |

### 3.1 跨层验收断言（必须成立）

1. **暂停即锁存**：手动暂停（包括 buffering 中已有曲目时）、外部中断暂停、sleep 到期后，任何异步续体（load / seek / play / poll / boundary / recovery）都不得把 phase 改回 playing 或重启声音；只有显式 Play 才能 `resume()`。
2. **恢复回直播**：直播 `resume()` 必须重新 `GET /v1/station/now`，按新 offset 加载并播放；禁止用冻结位置继续。暂停处 UI 必须可见 `Play rejoins the live station.`，按钮语义是 Play / Pause，不是 seek。
3. **进度只读**：进度条、语义标签与系统媒体面都没有 seek / skip；系统 `seek/skip` 请求是 no-op。`Up next` 是文本，没有假 Next 按钮。
4. **同场不抖动**：同 track 的 15 s 轮询不得重启当前音频；新 schedule version / `upcoming_tracks` 只热替换当前项之后的未播队列，距边界不足 2.5 s 时跳过并等原生切歌后的轮询再补齐；服务端快照 `started_at_ms` 早于当前队列段时不得回跳，并按 1.6 s 间隔最多补拉 3 次；之后再次排到历史里出现过的同 id 曲目必须按新段正常同步。
5. **边界不静音**：有后续可播项时由原生队列 `currentIndex` 自动切歌并触发队尾补齐，不 `stop()` / 不重建播放器；watchdog 上限取当前曲目 `durationStream` 上报的原生时长（换曲重置，未上报回退 `duration_sec`），+2.5 s 宽限内不截正在播放的尾奏，元数据结束后的 position 回调不会取消已排 watchdog；若原生到达实际曲末仍未自动推进（物理 iPhone 锁屏实测路径），watchdog 通过 `advanceToNextQueueItem` / `seekToNext` 推动同一原生队列并触发索引更新，不重建播放器；无后续项时 250 ms ticker、边界 timer 与 port completed 任一路径都能推进，边界只取一次，失败最多 3 次取 now 后进 fallback；热替换失败 / 原生队列突变时 controller 的本地队列不得越过原生实际状态；busy-with-track 的 handler 仍报告 playing intent 以保住 Android FGS。
6. **唯一焦点**：只有一个 `just_audio` player；`handleInterruptions=false`、`handleAudioSessionActivation=false`；只有 `audio_session` 激活 / 失活。中断结束绝不自动恢复。
7. **失败不伪装**：audio_session 缺失或 `setActive(true)` 返回 false 必须抛错并最终 settle 到 `error`，不得显示 playing / 不得留 playing intent。首次 start 仍按既定策略重试 live、尝试 fallback 后才错误（可短暂 busy，但最终状态必须诚实）。
8. **sleep 语义**：最后 30 s 用有效音量线性渐弱；到期静音暂停，60 s 后仍须保持暂停且无自动恢复；手动 Play 回直播并恢复音量；取消恢复音量。sleep 状态不持久化。
9. **门禁**：维护 / 更新门禁优先于主页面，维护优先于更新；门禁解除自动 `onGateCleared`（sleep hold 除外）。`library_browse` 关闭隐藏 Library；`text_song_request` 关闭显示停用说明且无请求按钮；`report_button` 关闭隐藏 Report。
10. **本地数据不是服务端事实**：Liked / Recent 仅本设备，不调任何写入接口；Recent 5 s 阈值、20 条上限、去重为最新；重装 / 清数据丢失是预期。
11. **guest 与幂等**：首次点歌才签发 token；点歌 / 拉取请求 401 会清 token、强制刷新并带同一幂等键重放一次；举报只用 `peekToken()` 复用已有 token，不新建会话，带 token 遇 401 改为无 Bearer 重试一次；正常重试保留点歌幂等键；token 到期前 60 s 视作过期；token 不写日志、不进入分享 URL。
12. **通知状态**：handler 的 `playingIntent` 不等于 audible playing；冷启动未拿到曲目前不能报告 playing；仅有 Play / Pause 控制；无 track 且已有旧 item 时必须清空；artUri 是 app 临时目录的 `file://` 文件，不是 `android.resource://`。

## 4. 当前状态矩阵（验收时按格检查）

| 场景 | 期望 | 已有自动化 |
| :--- | :--- | :--- |
| 首次安装 / 未确认欢迎 | 显示 `Start listening`、`18+ only`、`AI-generated music`、法务链接；无 18+ checkbox；一次点击响应即开始 `start()`，并记住欢迎确认 | Widget / 集成 |
| bootstrap 不可用但缓存有效 | 用上一次有效 bootstrap；无缓存用内置 fallback，不崩溃 | 单测 |
| maintenance 开启 | 维护门禁 + message + `Check again`；不构建主界面；恢复后自动 `onGateCleared`（sleep hold 除外） | Widget / 单测 |
| 低于 `min_supported_version` | 更新门禁；只有提供了该平台 https store URL 时才显示 `Update the app`；不伪造链接 | Widget / 单测 |
| 正常直播 | `Live`，曲目 / caption / `AI-generated music`、只读进度、Pause；真实 port position 与 state 同时推进 | 集成 / controller |
| 本地暂停 | `Paused` + `Play rejoins the live station.`；游标冻结；再播放回最新 `/now` offset，不回旧 offset | Widget / controller / 集成 |
| 断网 / 轮询失败 | 首次失败 900 ms 重试，连续 2 次进 fallback；后台保留 timer / 原生事件；回前台或 15 s poll 恢复 live | controller / 单测 |
| fallback | `Live signal unavailable — playing our backup playlist. We'll switch back automatically.`；空 / 坏 manifest 进 error，不假装播放；能回 live 时自动切回 | controller / Widget |
| 音频错误 / 长时间不动 | 前台 7 s watchdog 后 `reconnecting`；后台不误判；重试耗尽进 fallback / error；错误页可重试且自动 15 s 重试（暂停时不自动） | controller / 单测 |
| sleep timer | 15 / 30 / 60 分钟；倒计时 `Sleep timer · mm:ss`；可 cancel；最后 30 s 渐弱；到期暂停并保持；手动 Play 回直播。仅 `kDebugMode` 的 45 s 选项用于验收，不是生产选项 | controller / Widget / 真机（45 s） |
| 文本点歌 | 空 / >300 被禁；提交后 `library_match` / `queued` / `no_match`；queued 显示排队 / ETA 并 9 s 轮询；no_match 展示最多 3 个真曲目候选可直接请求；422 显示本地文案 | Widget / 集成 |
| 曲库 | 首屏 loading / 数据 / 空 / 错误 / 重试；输入 320 ms debounce；每页 30，接近底部 260 px 取下一页；同 query 乱序旧响应不覆盖新结果 | Widget / API 单测 |
| Liked / Recent | Library 的子书架 `Songbook` / `Liked N` / `Recent N`；Liked 切换持久化；Recent 仅连续播放 5 s 后出现；空态有说明；本设备范围清楚 | Widget / 单测 |
| 请求 / 举报 403 | 触发 flags `refreshNow()`；显示对应停用文案，不清空输入 | Widget / 单测 |
| 分享 | On Air / Request 结果分享按钮生成 `webOrigin/?track=<uuid>`；取消 / 失败有本地 SnackBar，不崩溃 | Widget |

## 5. 设备与手工验证矩阵

### 5.1 已有证据（2026-12-19；内部记录未随仓库分发）

| 环境 | 已验证范围 | 证据索引 |
| :--- | :--- | :--- |
| Pixel 8 / Android 17，debug APK | 一键起播；MediaSession 元数据；`state:started` AudioTrack + media button session + `isForeground=true` + PARTIAL_WAKE_LOCK；`media_session dispatch` 与 `KEYCODE_MEDIA_PLAY_PAUSE` 均暂停 / 恢复；暂停 / sleep 到期后 AudioTrack paused 且 FGS / wake lock 释放；手动恢复回最新 live；锁屏后台跨自然边界；45 s debug sleep 实测增益渐弱、到期保持 >60 s 不自动恢复；通知封面 file URI / largeIcon（artwork 修复后最终 build） | 2026-12-19 内部设备验证记录（未随仓库分发） |
| iPhone 17 Pro 模拟器 / iOS 26.5 | 一键进入；冷启动首个 Now Playing 已有 title；title rate 0 → rate 1 + artwork；锁定跨边界 105 s 的日志里只有一个边界停顿（1.949 s）；artwork 修复后 smoke | 同上 iOS 日志；模拟器不渲染可见的锁屏 / 控制中心媒体控件 |

### 5.2 必须手工、尚无通过证据的矩阵

| 场景 | 必测内容 | 当前状态 |
| :--- | :--- | :--- |
| 物理声学输出 | 外放 / 有线 / 蓝牙实际能听到，音量与音质、无持续爆音；不能只看 `dumpsys audio` | **未验证**（无耳朵确认） |
| 物理 iPhone | 锁屏 / 控制中心 Now Playing 可见、封面与文字、远程 Play/Pause、后台 >2 个边界、手动暂停 / 恢复回直播 | **未验证**（仅模拟器日志） |
| 有线 / 蓝牙遥控 | 3.5 mm / USB-C / AVRCP 的播放键、暂停键、上下曲键行为、拔出自动暂停 | **未验证**（仅 Android ADB / keyevent） |
| 来电 / 其它音频抢占 / duck | 中断时暂停；duck 时降至 30% 并恢复；中断结束不自动重播；回 App 后手动 Play 回直播 | **未验证**（只有 fake port 单测） |
| 路由切换 / becoming noisy | 拔耳机 / 断开蓝牙后暂停并释放焦点；切换输出不突兀 | **未验证** |
| 真实 15 / 30 / 60 分钟 sleep 到期 | 真等一次，验证最后 30 s 渐弱、到点暂停、几分钟后不自动恢复、手动 Play 回直播 | **未验证**（仅 45 s debug 路径与假时钟单测） |
| Android 其他 OEM / 版本 | 后台限制、厂商省电、FGS 入口、媒体键路由 | **未验证**（只测 Pixel 8 / Android 17） |
| release / profile 构建 | manifest merge 后仍无 `RECORD_AUDIO` / mic feature；签名安装、FGS、媒体键正常 | **未验证**（只核对 debug APK 的最终权限） |
| 公网部署 | HTTPS bootstrap / api / cdn / web origin、真实 R2 / CDN、证书、商店 URL | **未验证**（本地栈 + 模拟器 / 真机本地服务） |

手工发布签核至少一台物理 iPhone 与一台 Android 真机；Android 还需至少一个蓝牙或线控耳机。若某次发布验证无法完成某项，在交付回复和发布记录中逐项写明未验证与风险，不得用“模拟器已验证”替代。

## 6. 已知限制与测试解释

- **F1 已关闭**：`setActive(true)` 为 false / session 缺失时现在会抛 `StateError`，controller settle 到 `error` 且 handler `playing=false`。当前回归在 `just_audio_timeline_port_test.dart` 与 `handler_invariants_test.dart`。不要把 F1 重新写成未修复，但也不要删掉这两条不变量测试。
- **没有真实 iPhone / 蓝牙 / 音频可听性 CI**：平台焦点、AudioTrack 注册、媒体键路由、FGS 和可见 Now Playing 不能在 fake 中证明。后续“全绿”必须指出这些边界。
- **测试范围**：`flutter test` 只收集当前 `test/core/launch`、`test/core/audio`、`test/features/launch`、`test/design_system_test.dart`、`test/app_store_config_test.dart`。旧五屏 / 房间 / PCM / 麦克风 / 旧视觉 golden 源码与测试均已移除。
- **格式基线**：Round 5 报告记录 `dart format --output=none --set-exit-if-changed` 仍有既有 / 无关差异，未把它作为门禁；当前要求的自动门禁是 `flutter analyze` 与 `flutter test`。不要在文档中宣称全库已 `dart format` 干净。
- **检索与曲库质量**：服务端 `/v1/library?q=` 与点歌匹配是受控词表、同义词和词面权重（`library-match.ts`），不是向量语义模型；`total` 可能很宽。需要人工抽检标题 / caption / 语言与相关度，不能把“语义检索已实现”写成效果已全面验证。
- **封面不是歌曲真实封面**：当前没有服务端 artwork 字段；通知 / Now Playing 的 3 张 curated 图是按 trackId 稳定选取的占位 artwork，Android 通过 app 临时目录的 `file://` 缓存提供。
- **客户端常量**：设置页 `Version $launchAppVersion (1)` 读代码常量；store URL 为空时更新门禁不显示商店按钮。sleep / mute / volume 只在进程内，进程重建丢失；本地 Liked / Recent 不跨设备同步。
- **搜索 / 匹配协议的异步顺序**：Library 用 `_generation` 丢弃旧请求响应；Request 的 queued 轮询会持续约 18 分钟或直到终态，页面销毁时取消；轮询网络失败沿用上一条状态，不把旧结果当最终结果。
- **服务端事实**：开发者签出的本地工作区可以验证客户端静态 / 单测与代码契约，不能声称公共服务、R2、真实商店或所有机型已经验证。

## 7. 2026-12-19 最终验证记录（快照）

```bash
cd products/ai-radio/app
flutter analyze --no-pub
# No issues found!
flutter test --no-pub --reporter=expanded
# +256: All tests passed!
```

同次复核还运行了 Web 测试（21 个文件 / 197 项通过）与 `pnpm typecheck`，并完成 Android debug APK 与 iOS 模拟器构建；最终 APK 重装后验证过一键播放、通知 artwork 与媒体键的当日内部记录（未随仓库分发）。这些结果只对应 2026-12-19 快照；其他开发机/机器请按第 5、第 7 节命令重跑，未验证项如第 5.2 节所列。
