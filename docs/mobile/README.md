# Midnight FM 移动端（Flutter）文档

> **状态**：lean-launch 移动端 · 截至 2026-12-19。
> **事实源**：`products/ai-radio/app/lib/src/` 2026-12-19 时的仓库源码（`lib/main.dart` → `LaunchRadioApp` → `LaunchShell`）及其 `test/`。本目录的 [UI 设计规范](./ui-spec.md) 与 [UX 规范](./ux-spec.md) 只描述这一实现。
> 界面文案是代码中的英文原文；正文为简体中文。

## 1. lean-launch 产品

Midnight FM 是一档 AI 生成内容的深夜直播电台（lean overseas launch）。

- **无账号**：不要求姓名、邮箱或登录。文字点歌提交时惰性创建匿名 guest pass（`POST /v1/session`，令牌存 Keychain / Android Keystore，`core/launch/guest_session.dart`）；举报不强制创建会话。
- **单一共享电台，严格直播**：所有听众听同一个直播点；暂停只停本设备，恢复必须重新拉取 `GET /v1/station/now` 回到当前直播位置；进度只读，没有 seek，也没有 skip / next。
- **三个底部 Tab**：`On Air` / `Request` / `Library`。`Library` 受 `library_browse` flag 控制；`Request` 始终可见，flag 关闭时显示不可用说明。
- **本设备个人书架**：当前曲目可存 Liked；Liked 与 Recent 只存本设备，Recent 最多 20 条、按最近播放去重排序（`core/launch/local_library.dart`）。
- **睡眠定时**：15 / 30 / 60 分钟，最后 30 秒渐弱，到点暂停且不自动恢复；手动 Play 重新回到直播。
- **文字点歌**：≤300 字符的自然语言输入；结果为 `library_match`、`queued` 或 `no_match`，`no_match` 可显示最多 3 个可点的候选曲目。
- **曲库**：服务端语义搜索、分页；每行可直接 Request（按 `track_id`）、点爱心存 Liked、从 overflow 菜单 Report。
- **分享**：当前曲目或请求结果经系统分享面板发出 Web 落地 URL `origin/?track=<uuid>`。
- **系统 Now Playing**：Android 媒体通知、iOS 锁屏 / 控制中心显示曲名、字幕、时长与 artwork（按 track id 稳定选图），只提供 play / pause 远程控制。
- **英文界面**：没有多语言切换；没有登录、在线人数或社交数据。

## 2. 文档导航

| 文档 | 内容 |
| :--- | :--- |
| [UI 设计规范](./ui-spec.md) | 固定表面与 token、3 Tab 壳层、门、三屏结构、sheet、文案系统、无障碍、响应式、UI 做 / 不做 |
| [UX 规范](./ux-spec.md) | 信息架构、入口与门流程、严格直播状态模型、点歌 / 曲库 / 睡眠 / 分享 / 举报流程、状态矩阵、验收措辞 |
| [产品需求文档](../product/prd.md) | 产品范围与需求（由产品文档维护） |
| [产品交互规范](../product/interaction-spec.md) | 端到端交互（由产品文档维护） |

本目录的 [architecture.md](./architecture.md)、[technical-plan.md](./technical-plan.md)、[qa-plan.md](./qa-plan.md) 已按 2026-12-19 lean-launch 实现重写；旧五屏 / 四 Tab / 连麦 / PCM 只作为未挂载 legacy 记录，不是 lean-launch 实现。

## 3. lean-launch 范围（源码入口）

| 能力 | lean-launch 实现 | 源码入口 |
| :--- | :--- | :--- |
| 启动门 | splash → bootstrap 错误 → maintenance / update → welcome → shell | `features/launch/launch_shell.dart` |
| 导航 | 顶部 wordmark + Settings；底部 3 个文字 Tab；`IndexedStack` 保活 | 同上 |
| On Air | 当前曲目、字幕、AI 标注、只读进度、本设备播放 / 静音、heart、share、More、睡眠倒计时、Up next、法律链接 | `features/launch/launch_on_air_view.dart` |
| Request | ≤300 字符文本点歌、3 个灵感、提交结果、候选曲目、轮询、分享结果曲目 | `features/launch/launch_request_view.dart` |
| Library | Songbook / Liked / Recent 子 Tab、语义搜索、分页、行 Request、heart、Report overflow | `features/launch/launch_library_view.dart` |
| 模态 sheet | More（share / sleep / report）、Sleep timer、Settings、Report | 同名 `launch_*_sheet.dart` |
| 法律页 | 全屏纸面 Privacy Policy / Terms of Use | `features/launch/launch_legal_page.dart` |
| 播放状态机 | HTTP timeline、RTT 时钟、轮询、边界换歌、fallback、重连、静音、睡眠定时 | `core/launch/timeline_controller.dart`、`timeline_math.dart` |
| 系统媒体 | `audio_service` handler、Now Playing 元数据、artwork、远程 play / pause | `core/audio/radio_audio_handler.dart`、`core/launch/just_audio_timeline_port.dart` |
| 分享 / 外链 | OS share sheet、`mailto:`、store URL | `core/launch/launch_links.dart` |
| 本设备书架 | Liked / Recent（SharedPreferences） | `core/launch/local_library.dart` |
| Flags / bootstrap | 配置缓存、TTL 静默刷新、维护 / 更新门、功能开关 | `core/launch/launch_flags.dart`、`launch_bootstrap.dart` |

## 4. 不在 lean-launch

以下内容**不属于 lean-launch 产品**；即使源码中仍有旧文件或服务端仍解析某些 flag，也不应在 UI / UX 文档或验收中把它们当作当前能力。

| 旧版 / 其他能力 | lean-launch 状态 |
| :--- | :--- |
| AI 主播「暖暖」、AI 语音主持、主播字幕 | 不在 lean-launch。界面没有 host 区域、主播身份或语音字幕。 |
| 语音连麦、麦克风、MOSS live、`voice_call_in`、`ai_dj_live_voice` | 不在 lean-launch。launch UI 不消费这两个 flag。 |
| 五屏（直播 / 点歌 / 连麦 / 歌单 / 曲库）与四 Tab（直播 / 点歌 / 歌单 / 曲库） | 不在 lean-launch。只有 3 Tab；`features/{live,on_air,queue,request,library}` 与 `app/radio_app.dart` 未挂载。 |
| 歌单页、播放队列管理、生成队列页面、`等新歌` / `先听旧曲`、取消请求 | 不在 lean-launch。 |
| 48 kHz PCM WSS 收听流、16 kHz 上行、房间 WebSocket、实时频谱 | 不在 lean-launch。播放走 HTTP timeline + CDN 音频文件。 |
| 私享房、多房间、登录 / 资料、在线人数 / `listener_count` | 不在 lean-launch。 |
| seek、skip、next、进度拖拽、试听 | 不在 lean-launch。 |
| 固定 pin、重新制作、下载、歌词、归档筛选 | 不在 lean-launch。 |
| 多语言 UI、RTL、语言切换 | 不在 lean-launch。UI 只有英文。 |
| 实时新歌生成 / 生成队列 UI | 不在 lean-launch。请求结果仍可能显示 `queued` 文案并轮询 `/v1/requests/:id`，但没有队列页面或等待策略。 |
| 应用内诊断、Feature flags、Resync、TTL / RTT 面板 | 不在 lean-launch。Settings 只有 AI 说明、法律链接、支持邮箱、版本号。 |
| App 自有 deep link / Universal Link | 不在 lean-launch。App 未注册 URL scheme 或 VIEW intent；分享链接由 Web 落地页承接。 |
| 横屏 / 平板优化 | 未提供。`main.dart` 将方向锁定为 `portraitUp`。 |

## 5. 事实源与验证边界

2026-12-19 最终复核已运行 `flutter analyze --no-pub`（无问题）和 `flutter test --no-pub`（**482 passed**）；Web 测试 20 个文件 / 163 项通过、`pnpm typecheck` 通过。以下为仓库内可复跑的验证资产（在其他开发机请自行重跑）：

| 验证资产 | 覆盖 |
| :--- | :--- |
| `test/features/launch/launch_shell_test.dart` | Welcome 一次点击开播、On Air 元数据 / 只读进度、本设备 pause→fresh now 恢复、mute、Report、Settings / legal、maintenance / update 门、fallback、error → retry、heart、share URL、sleep timer、mailto |
| `test/features/launch/launch_request_library_test.dart` | 点歌 `library_match` / `queued` / `no_match` 与候选、错误映射、flag 关闭态、曲库搜索 / 空 / 错、行 Request、Report overflow、Liked / Recent |
| `test/features/launch/launch_auto_sync_test.dart` | flag 静默周期刷新、ETag 304、resume 刷新、动态 gate 自动清除、离线重试、503 → 自动恢复 |
| `test/features/launch/launch_sleep_timer_debug_test.dart` | debug-only 45 秒选项 |
| `test/core/launch/*` | timeline controller / math、sleep timer、local library、API、bootstrap、flags、guest session、just_audio port |
| `test/core/audio/*` | audio handler 与 `playingIntent` / pause 不变量、artwork file URI 与并发换歌 |
| `test/design_system_test.dart` | 两套 palette 对比度门槛、字体 / token、组件语义与 Reduce Motion、scrim 0.40–0.65 |
| `integration_test/launch_e2e_test.dart` | 真后端 / 设备集成流程（需另行运行） |

2026-12-19 的内部设备验证记录（未随仓库分发）记录了 Android Pixel 8 与 iOS 模拟器的媒体键、Now Playing、artwork、睡眠渐弱 / 到期不自动恢复；实体 iPhone 锁屏控件、蓝牙 / 线控按键、真实出声与 15 / 30 / 60 分钟真实等待仍是人工未验证项。

当前 **没有** lean-launch 界面的 golden 基线：`test/visual/goldens/` 是旧版五屏的截图，不适用于本规范。393×852 的布局、动态字体、读屏器实际播报顺序没有针对 launch 界面的自动化断言（详见 ui-spec §11）。

## 6. 工程命令

```bash
cd products/ai-radio/app
flutter pub get
flutter analyze
flutter test
```

Debug 构建默认：bootstrap `http://127.0.0.1:3320/bootstrap.json`，API / CDN `http://127.0.0.1:3300`，Web `http://127.0.0.1:3320`。可用 `--dart-define` 覆盖 `AI_RADIO_BOOTSTRAP_URL`、`AI_RADIO_API_ORIGIN`、`AI_RADIO_CDN_ORIGIN`、`AI_RADIO_WEB_ORIGIN`（`core/launch/launch_bootstrap.dart`）。

字体与背景资产许可见 [`app/ASSETS.md`](../../app/ASSETS.md)。
