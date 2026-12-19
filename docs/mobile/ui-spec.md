# Midnight FM 移动端 UI 设计规范

> **状态**：lean-launch · 截至 2026-12-19。本文描述 `lib/main.dart` 挂载的 `LaunchRadioApp` → `LaunchShell` 及其三个 Tab 视图、sheet、法律页，以及 `radio_audio_handler.dart` 的 Now Playing 资产。
> **约定**：引号内的字符串是代码里的界面原文（英文、含 `…` 与 `—`），实现与测试不要改写；正文为简体中文。行为与验收见 [UX 规范](./ux-spec.md)；产品范围见 [PRD](../product/prd.md) 与 [交互规范](../product/interaction-spec.md)。
> **标注**：**已验证** = 当前测试有断言；**设计基线** = 规范定义但无 launch 专用自动化断言；**TBD** = 未确认，不要自行补全。

## 1. 设计方向

Midnight FM 的界面是深夜电台的编辑式极简播放器：单列、文字优先、1px 细线分隔、一个信号橙强调色。它不是卡片瀑布、数据看板、社交 feed 或拟物收音机。

- **两种固定表面**（`RadioSurface`，`design_system/radio_tokens.dart`）：`night` 用于 On Air、Library、splash / gates、全部 sheet；`paper` 用于 Request 与法律阅读页。表面的选择由屏幕决定，不跟随系统 light / dark。
- **App 内没有专辑封面**：曲名就是视觉主体。整屏只有低对比氛围背景（§2.5）；系统媒体控件另外使用方形 artwork（§2.6）。
- **强调色只做小面积**：状态点、进度、选中下划线。没有发光、渐变按钮、彩色标签或投影。
- **一屏一个主动作**。次要操作收在 `More` 或 overflow。
- 界面文案支持十种语言：`en`、`zh-CN`、`ja`、`ko`、`es`、`fr`、`de`、`pt`、`ru`、`ar`；Settings → Language 可切换，阿拉伯语按 RTL 布局。法律正文保持英文并显示本地化提示。
- 设计基线：393 × 852 竖屏；24 页面边距、56 顶栏、56 底部 Tab、44 最小点击区。

## 2. 设计 token

### 2.1 颜色

| Token | 值 | 用途 |
| :--- | :--- | :--- |
| `nightBase` | `#111B18` | night 表面底色 |
| `nightRaised` | `#1A2723` | night 次级层（sheet、input 等） |
| `nightText` | `#F1E7D6` | night 主文字 |
| `nightMuted` | `#ADA697` | night 次要文字、编号、元数据 |
| `nightLine` | `#F1E7D6` 22%（`0x38`） | night 1px 细线 |
| `paperBase` | `#E9DFD2` | paper 表面底色 |
| `paperRaised` | `#F0E7DC` | paper 次级层 |
| `paperText` | `#17221F` | paper 主文字 |
| `paperMuted` | `#625D53` | paper 次要文字（4.97:1 on base） |
| `paperLine` | `#17221F` 18%（`0x2E`） | paper 1px 细线 |
| `signal` | `#C46A3C` | 两表面共用的唯一强调色 |
| `signalInk` | night = `#C46A3C`；paper = `#974C25` | 小字号强调文字（≥4.5:1） |
| `danger` | night = `#D08A76`；paper = `#9B4A3A` | 错误语义 |
| `ivory` | `#F1E7D6` | 主 CTA / 播放键填充 |
| `ink` | `#17221F` | 象牙底上的文字 |
| `pine` | `#20362D` | Request 主按钮填充 |
| `onPine` | `#F1E7D6` | pine 上的文字 |

- 颜色只从 `RadioTokens` / `RadioPalette` 取；页面不得散落 hex（`radio_tokens.dart`）。
- `design_system_test.dart` 断言：两表面 `text/base ≥ 7:1`，`muted/base`、`signalInk/base`、`danger/base ≥ 4.5:1`；`line` 带 alpha。
- 信号状态必须同时有文字：状态点旁永远有状态词（§5.2）。不要只靠颜色。

### 2.2 字体

字体族：`Noto Serif SC`（标题）、`Noto Sans SC`（正文 / 控件）、`Inter`（label / mono），由 `design_system/radio_fonts.dart` 与 `pubspec.yaml` 打包。

| Token（`RadioTypography`） | 字号 / 行高 | 字重 | 用途 |
| :--- | :--- | :--- | :--- |
| `displayXl` | 52 / 1.08 | 400 | Welcome hero |
| `displayL` | 42 / 1.12 | 400 | 页 / 路由标题；On Air 曲名用 38 / 1.16 |
| `titleM` | 24 / 1.35 | 500 | 结果标题、sheet 标题 |
| `titleS` | 20 / 1.30 | 500 | 曲目行标题、Up next |
| `body` | 15 / 1.60 | 400 | 正文、输入 |
| `bodySmall` | 14 / 1.55 | 400 | 紧凑正文 |
| `caption` | 12 / 1.50 | 400 | 元数据、提示 |
| `label` | 11 / 1.40，字距 +1.76 | 500 | `RadioEyebrow` 大写小标（法律页） |
| `mono` | 12 / 1.40，tabular | 400 | 时间、倒计时、`#trackNo` |
| `button` | 15 / 1.20 | 500 | 主 CTA 文案 |
| `brandItalic` | 15 / 1.50，serif italic | 400 | 品牌斜体句 |

屏幕使用的覆盖值：Welcome hero 52 / 1.04；On Air 曲名 38 / 1.16；Request 与 Library 页头 34 / 1.14；gate 标题 34；sheet 标题 24–26；状态行 12.5；On Air 时间 12.5 mono；Library 计数 11.5 mono；tab 标签 14 / 1.2。

### 2.3 间距、形状、线

- 8pt 标尺：`4 / 8 / 12 / 16 / 24 / 32 / 40 / 56`（`RadioSpacing`）。
- 页面水平边距 24（`pageHorizontal`）；可滚动内容底部留 24–36；`maxContentWidth = 520`，On Air / Request / 法律页用 `Center` 居中限宽（Library 例外，见 §11）。
- 顶栏高 56；底部 Tab 高 56 + 底部 safe inset；主按钮高 56；播放键 default 64（On Air 用 68）；最小点击区 44。
- 圆角：容器保持方角；主 CTA 为全圆角胶囊（`stadium`）；播放键与静音键是圆形；进度条圆角 2；sheet 顶部拖拽条 36×3 圆角 2；Request 灵感 chip 圆角 4。没有卡片容器。
- 线：1px 细线（hairline）分隔；图标 1.5px 描边（`RadioStroke`）；列表行底边为 `palette.line` 70% alpha。
- 无 `elevation` / shadow / blur（sheet 遮罩除外：`Colors.black` 62%）。`splashFactory = NoSplash`。

### 2.4 动效

| Token | 时长 | 用途 |
| :--- | :--- | :--- |
| `signalPulse` | 2800 ms | `SignalDot` 呼吸（opacity 0.62→1，scale 0.82→0.99） |
| `waveDrift` | 3200 ms | `SignalWave` 幅度 ±12% 慢漂移 |
| `pageFade` | 220 ms | 法律页 push 的淡入淡出、surface 背景 `AnimatedSwitcher` |
| `tabFade` | 200 ms | 保留 token（当前 Tab 无单独动画） |

- 状态词切换 180 ms 的 `AnimatedSwitcher`。
- `MediaQuery.disableAnimations`（Reduce Motion）为真时：淡入淡出时长归零、`SignalDot` / `SignalWave` 停住（不再重复动画）。应用层对 surface 切换 / 状态词 / 路由 fade 同样做了处理；`design_system_test.dart` 直接断言的是 dot / wave 的静止。
- 时间数字用 tabular figures；进度由 250 ms ticker 驱动，但显示格式 `m:ss` 每秒才变。
- 没有弹跳、旋转、粒子、自动滚动或假随机频谱。

### 2.5 背景

`AtmosphereBackdrop` 叠层：纯色底 → 程序化 motif（CustomPaint）→ 可选图片 → 渐变 scrim → 内容。图片 `BoxFit.cover`，`ResizeImage(width: logicalWidth × dpr, allowUpscaling: false, ≤4096)`，对语义树排除；图片解码失败则只显示 motif（有 graceful fallback）。

| 位置 | 图片 | motif | 生效 scrim |
| :--- | :--- | :--- | :--- |
| On Air / splash / welcome / gates | `assets/images/atmosphere_on_air.jpg` | `cityNight` | On Air 0.65；splash 0.65；welcome 0.65；gates 0.65 |
| Request | `assets/images/atmosphere_paper.jpg` | `paperLeaves` | 0.52 |
| Library | `assets/images/atmosphere_library.jpg` | `nightTrees` | 0.65 |
| 法律页 | `assets/images/atmosphere_paper.jpg` | `paperLeaves` | 0.48 |

调用处传 0.68 / 0.72 / 0.74 / 0.76 等值，但 `AtmosphereBackdrop` 统一 clamp 到 `40–65%`，上表是生效值。scrim 是竖向三段渐变（`opacity×0.82 / ×0.94 / ×1.12`，逐段 clamp 到 0.40–0.65）。`design_system_test.dart` 断言 scrim 每段 alpha ∈ [0.40, 0.65]。

### 2.6 Now Playing artwork（系统媒体面，不是 App 内 UI）

- 三张方形图：`assets/images/media_art_lamp.jpg`、`media_art_city.jpg`、`media_art_forest.jpg`。`selectMediaArtName(trackId)` 用 `h = (h*31 + codeUnit) & 0x7fffffff` 后 `% 3` 选定，同一 track 永远同一张。
- `RadioAudioHandler.updateFromTimeline` 写 `MediaItem`：`id=trackId`、`album='Midnight FM'`、`title=曲名`、`artist='Midnight FM · On Air'` 或 `'Midnight FM · Backup'`、`displayTitle`、`displaySubtitle`、`displayDescription=caption`、`duration`、`isLive=true`、`extras {source, is_ai_generated}`。
- 先发 artUri 为空的 item，再把图字节写入临时目录 `midnight_fm_<artName>.jpg` 并用 `file://` URI 更新（不使用 `android.resource://`）。图片加载中切歌时不得把旧图挂到新 track（有测试）。
- 系统媒体控件只显示一个 play / pause；`seek`、`skipToNext`、`skipToPrevious` 为空实现，`systemActions` 为空。不允许在系统面显示 seek bar。

## 3. 应用壳与导航

```text
LaunchRadioApp (theme = night, themeAnimationDuration = 0)
└─ LaunchShell
   ├─ splash | bootstrap error | maintenance gate | update gate | welcome gate
   └─ main scaffold
      ├─ backdrop (AnimatedSwitcher 220ms, keyed by RadioSurface)
      ├─ SafeArea(bottom:false) → Column[ _LaunchTopBar(56), Expanded(IndexedStack) ]
      └─ bottomNavigationBar: _LaunchTabBar(56 + bottom inset)
```

### 3.1 顶栏

- 高 56；左 padding 24，右 12。左侧 `Midnight FM`（`titleS` / 20 / letterSpacing 0.2，`palette.text`）。
- 右侧 44×44 的 `Icons.tune_rounded`（20px，text 90%）ink 点击；Semantics `button` + label `Settings`。整块导航只在主壳出现（gate / welcome 没有顶栏）。
- 顶栏不随内容滚动。

### 3.2 底部 Tab 栏

- 高 56 + `MediaQuery.padding.bottom`；底色 `palette.base` 95%；顶部 1px `palette.line`。
- 顺序固定：`On Air`、`Request`，`Library` 仅当 `library_browse.enabled` 时作为第三项出现。
- 每项 `Expanded`；上方 4×4 选中点（`palette.signal`，未选中透明），间隔 7，下面 14px 标签（未选中 `palette.muted` / 400，选中 `palette.text` / 500，letterSpacing 0.3）。
- Semantics：`button`、`selected`、`label` 为 tab 文案。
- 无图标、无计数徽标。

### 3.3 Tab 切换与表面

- 默认 `On Air`。选择 Tab 会关闭输入焦点；不打断音频（状态在 provider 中）。每个 Tab 的内容第一次被访问后才构建，之后由 `IndexedStack` 保活（`_visited` 集合）。
- `Request` Tab 永远是 Tab 之一，即使 `text_song_request.enabled == false`：页面显示不可用说明（§6）。
- 当 `libraryAvailable == false`：Tab 列表去掉 Library；若当时选中 Library，`effectiveTab` 回退 `On Air`。`Library` 页面也不会构建 / 请求 `/v1/library`。
- 表面：`Request` → `paper`；`On Air`、`Library` → `night`。切 Tab 时 backdrop 用 220ms 交叉淡入；状态栏图标随表面切换明暗；`Theme` 由 `RadioSurfaceScope` 提供相应 palette。

### 3.4 覆盖层清单

| 名称 | 入口 | 形态 | 关闭方式 |
| :--- | :--- | :--- | :--- |
| `On Air` More sheet | On Air 右下 `More options`（⋯） | modal bottom sheet，night | 点菜单项（执行后关闭）、点遮罩、系统返回 |
| Sleep timer sheet | More sheet → `Sleep timer` | modal bottom sheet，night | 右上 `Close sleep timer`、遮罩 / 返回 |
| Settings sheet | 顶栏 Settings | modal bottom sheet，night，max 92% 高 | `Close settings`、遮罩 / 返回 |
| Report sheet | More sheet → `Report this track`；Library 行 overflow → `Report` | modal bottom sheet，night，max 90% 高 | `Close report`、成功后的 `Done`、遮罩 / 返回 |
| Legal page | welcome / On Air footer / Request footer / Settings 的 Privacy Policy、Terms of Use | 全屏 push，paper，220ms fade | 左上 `Back` 或系统返回 |

所有 modal sheet：`useSafeArea: true`、透明背景、遮罩 `Colors.black 62%`、容器 `palette.raised` + 顶部 1px `palette.line`、顶部 36×3 拖拽条（`palette.line`）。没有圆角。

## 4. 门与 Welcome

顺序（`launch_shell.dart`）：splash → bootstrap 错误 → maintenance → update → welcome → 主壳。维护 / 更新门由 `/v1/config` 的动态值驱动，可在使用中出现或消失；消失后不要求点击，自动恢复（`onGateCleared`）。

### 4.1 Splash

- night 背景（onAir 图，scrim 0.65）。中心：`Midnight FM`（36）、16px 细线 spinner（signal）、`Tuning in…`（caption，muted）。
- 显示条件：welcome 确认态仍在读取，或 bootstrap 还在加载。不可交互。

### 4.2 Bootstrap 错误

- `_GateFrame`：night 背景；内容居中，宽度 ≤420，padding 28；顶部 `Midnight FM` 20（text 80%），间隔 52 后：
  - `The signal is quiet.`（34 displayL）
  - `We couldn't reach the station. Check your connection and try again.`（body）
  - `Try again` PrimaryPillButton（宽 ≤240）

### 4.3 Maintenance 门

- `We're tuning the signal.`（34）
- `message.trim()`；为空时显示 `The station is taking a short break.`；message 来自 flags.maintenance.message 或 bootstrap.maintenanceMessage。
- `The station will be back on its own. No need to do anything.`
- `Check again` 细下划线文字按钮（44 最小高）。

### 4.4 Update 门

- `A new version is on the air.`（34）
- `Midnight FM {latestVersion} is ready. This version ({launchAppVersion}) is no longer supported — please update the app to keep listening.`
- 仅当该平台（iOS / Android）的 store URL 存在且非空时显示 56 高 PrimaryPillButton `Update the app`（宽 ≤240）；**不得伪造商店链接**。
- `Need help? {supportEmail}`（可点，`mailto:`；semantics `Email support at {email}`）。
- `Check again` 文字按钮。
- 进入条件：`compareLaunchVersions(launchAppVersion, minSupportedVersion) < 0`；`launchAppVersion = '1.0.0'`。

### 4.5 Welcome 门

night 背景（onAir，scrim 0.65），`SingleChildScrollView`，padding 28 / 28 / 28 / 24，最小高度 = 可用高度 −52。自上而下：

| 顺序 | 文案 | 样式 |
| :--- | :--- | :--- |
| 1 | `Midnight FM` | displayXl 52 / 1.04，letterSpacing −0.8 |
| 2 | `A late-night station for the quiet hours. Songs for the long way home.` | body 16 / 1.65，text 80% |
| 3 | `AI-generated music` | caption 12.5，text 62% |
| 4 | `Start listening` | 全宽 PrimaryPillButton（ivory），无复选框，立刻可点 |
| 5 | `No account needed · No name or email required` | caption 12 居中，muted |
| 6 | `Privacy Policy` · `Terms of Use` | 下划线 caption 11.5，垂直 padding 8（没有 44 最小高度约束） |
| 7 | `18+ only` | caption 11.5，muted（只是页脚说明，不是门槛） |

- **没有** `I'm 18 or older.` 复选框或任何年龄确认控件。一次点击 `Start listening` 立刻 `controller.start()`，并记住已通过 welcome（`ai_radio_launch_welcome_confirmed_v1`，best-effort）。
- 已确认过的后续启动：通过门后主壳自动 `start()`（不再要求点击）。
- Welcome 上的法律链接打开法律页；返回后仍在 welcome。

## 5. On Air

`LaunchOnAirView`：单个 `SingleChildScrollView`，padding `(24, 4, 24, 28)`，`Center` + `maxWidth 520`。

### 5.1 结构（自上而下）

| 顺序 | 区块 | 内容 / 文案 | 说明 |
| :--- | :--- | :--- | :--- |
| 1 | 状态行 | 7px `SignalDot` + 状态词 | 见 §5.2；dot 的 semanticLabel 是 `Station status: {label}`，旁边另有可见文字 |
| 2 | 暂停提示 | `Play rejoins the live station.` | 仅 `phase == paused` 时显示（caption 12，muted） |
| 3 | fallback 通知 | `Live stream unavailable — playing our backup playlist. We'll switch back automatically.` | 仅 `hasTrack && isFallback`；caption 12，1.55 |
| 4 | 错误 / 加载 / 曲目主体 | 见 §5.5 / §5.6 | `isError` 优先；否则无曲目 → 加载；否则曲目主体 |
| 4a | 曲名行 | 曲名（displayL 38 / 1.16，≤3 行 ellipsis） + 右侧 heart 与 share | heart 是 `LineIconButton`（heart，44）；share 是 `IconButton`（ios_share，20） |
| 4b | 字幕 | caption 字段，body 15，text 78%，≤3 行 | 空则省略 |
| 4c | AI 标注 | `AI-generated music` | caption 12，muted 86% |
| 4d | 声波 | `SignalWave(height: 46)`，text 70%，progress signal | 纯装饰，`ExcludeSemantics` |
| 4e | 进度 | 4px `LinearProgressIndicator` | 外层 Semantics `Live progress`，value `m:ss of m:ss` |
| 4f | 时间 | 左当前 `m:ss`（12.5 mono），右总长 `m:ss`（muted） | padding-top 8 |
| 4g | 控件排 | 左 mute 44 圆 · 中 PlayPause 68 · 右 More 44 | §5.3 |
| 4h | 睡眠倒计时 | 床图标 16 + `Sleep timer · mm:ss` + 右侧 `Cancel` | 仅计时中；取消立即清计时 |
| 4i | Up next | 1px 线 + `Up next` + 下一首标题（18 titleS，≤2 行） | 仅 `nextTitle` 非空；**纯文字，不可点** |
| 4j | 页脚 | 1px 线 + `Privacy Policy` · `Terms of Use` | 44 高点击带，下划线 caption 11.5 |

### 5.2 状态行与状态词

`_statusLabel(state)` 的结果就是可见文本；`SignalDot` 的颜色 / 动画也随之变化。

| `TimelinePhase` | 状态词 | dot 颜色 | dot 动画 |
| :--- | :--- | :--- | :--- |
| `idle` / `loading` / `buffering` | `Tuning in…` | muted | 否 |
| `playing`（live） | `Live` | signal | 是 |
| `playing`（fallback 来源）/ `fallback` | `Backup playlist` | signal | 是 |
| `reconnecting` | `Reconnecting…` | muted | 否 |
| `paused` | `Paused` | muted | 否 |
| `error` | `Off air` | danger | 否 |

- 同时只显示一个状态词。`Paused` 时下面必有 `Play rejoins the live station.`。
- 不使用 `FALLBACK` / `LIVE` 等大写标签。

### 5.3 控件

| 位置 | 控件 | 行为 | 语义 |
| :--- | :--- | :--- | :--- |
| 左 | 静音 44 圆形（`raised` 55% 填充、line 描边） | `toggleMute()`；icon `volume_up_rounded` / `volume_off_rounded`（20） | `Mute audio` / `Unmute audio` |
| 中 | `PlayPauseButton` 68 | `isPlaying` → `pause()`；`paused` → `resume()`；`error` → `retry()`。`isBusy` 时显示 ink 细 ring 并禁用 | label `Pause` / `Play`；`enabled` 显示 |
| 右 | More ⋯ 44 | 打开 More sheet | `More options` |
| 标题右 | heart（`LineIconButton`，isToggle） | 当前 track 加入 / 移出 Liked | `Save to Liked` / `Remove from Liked`，toggled |
| 标题右 | share（图标 20） | 系统分享当前曲目；进行中禁用 | `Share track` |

- **没有** 下一首 / skip 按钮；**没有** 进度 seek（没有 `Slider`，无手势）；**没有** 音量滑杆（只有 mute）。
- `isBusy` 包含 loading / buffering / reconnecting。busy 时 Play 键 disabled（loading ring），但曲目区仍保留。
- `isPlaying` 包含 `fallback` phase。

### 5.4 只读进度

```text
Semantics(label: 'Live progress', value: '0:58 of 3:20')
  └ ExcludeSemantics → 4px LinearProgressIndicator（value = position/duration）
SignalWave → ExcludeSemantics（装饰）
左侧 Text 当前时间；右侧 Text 总时长（formatTimelineTime）
```

- `value` 为 `'{formatTimelineTime(safePositionSec)} of {formatTimelineTime(durationSec)}'`。
- 位置 clamp 到 `[0, durationSec]`；`durationSec <= 0` 时显示 0:00 / 0:00。
- 没有点击、拖动、长按处理。`launch_shell_test.dart` 断言点击进度条不会触发 seek 且 phase 不变；并断言画面没有 `Slider`。

### 5.5 错误态

`isError` 时替换曲目主体（状态行仍在上方并显示 `Off air`）：

1. `The signal is quiet.`（34 displayL）
2. `state.errorMessage`，缺省为 `We couldn't reach the station. We'll try again shortly.`（body，text 78%，1.6）
3. `Trying again on its own.`（caption，muted）
4. `Try again`（下划线 caption 12.5，44 高）→ `controller.retry()`

- 错误期间没有 PlayPause / heart / share。
- 错误状态由 15 秒轮询自动 `retry()`；`Try again` 只是立即触发。
- 服务器 gate 文案：maintenance → `The station is taking a short break. We'll try again shortly.`；playback / feature disabled → `Playback is paused for a moment. We'll try again shortly.`
- 其它错误消息见 `timeline_controller.dart`（例如 reconnect 失败 `Couldn't rejoin the live station. Check your connection and try again.`）。

### 5.6 加载态（无曲目）

`!isError && !hasTrack` 时：上 padding 54，居中显示 `SignalWave(progress: 0.12, height: 46, width: 190, showProgressDot: true)`、20px spinner、`Tuning in…`（bodySmall，muted）。没有标题、控件或虚假进度。

### 5.7 On Air More sheet

菜单项（最小高 54，左 icon 19 muted，间隔 14，body 文案，24 水平 padding）：

| 顺序 | 文案 | 条件 |
| :--- | :--- | :--- |
| 1 | `Share this track` | 始终 |
| 2 | `Sleep timer` | 始终 |
| 3 | `Report this track` | 仅 `report_button.enabled` 且有 onReport |

选择后 sheet 关闭：1 → 分享当前曲目；2 → 打开 Sleep timer sheet；3 → 打开 Report sheet。

## 6. Request

`LaunchRequestView`：`SingleChildScrollView`，padding `(24, 6, 24, 32)`，`Center` + maxWidth 520。paper 表面。

### 6.1 结构

| 顺序 | 区块 | 文案 / 内容 |
| :--- | :--- | :--- |
| 1 | 页头 | `Request a song`（34 displayL 1.14）；说明 `Tell us what you want to hear in the quiet hours. A feeling, a scene, a line — we'll find it a place on the air.`（body 15，82%，1.6） |
| 2 | 可用时：输入 | 容器 `raised` 86% + line 边框，padding `(16,12,16,4)`；多行 TextField（min 3 / max 4 行），提示 `A slow song for a rainy drive home…`；`maxLength: 300`，右下计数器；`textCapitalization.sentences`；cursor signal；提交中 disabled |
| 3 | 灵感 | Wrap 间隔 18 / 0；3 个下划线 caption 12.5，各 44 高：`Sunlit acoustic folk` → `Morning sunlight acoustic indie folk`；`Rainy lo-fi` → `Rainy midnight lo-fi for studying`；`Coming home` → `A warm song about coming home`。点击会**替换**输入并把光标放到末尾。Semantics `Try idea: {label}` |
| 4 | 主按钮 | `Send request`；loading `Sending request…`；pine 填充、全宽、56 高。空 / 全空白 / >300 / 提交中 disabled |
| 5 | 错误卡 | 见 §6.3 |
| 6 | 结果卡 | 见 §6.4 |
| 7 | 页脚 | 26 gap → 1px 线 → 10 → `AI-generated music` → (可选) `Privacy Policy` · `Terms of Use` |

当 `text_song_request.enabled == false`：显示标题、说明、然后直接显示不可用块（没有输入 / 灵感 / 按钮 / 结果）：

- `Requests aren't available right now.`（titleM 24）
- `Keep listening — the station is still on air. Check back a little later.`（bodySmall 14，82%，1.6）
- 页脚仍然显示（AI 标注、法律链接）。

### 6.2 交互约束

- 输入 trim 后 1–300 字符才能提交；`LengthLimitingTextInputFormatter(300)` 与 `maxLength` 双重限制。
- 提交时收起键盘、停掉轮询、清空旧结果；提交中 `_submitting` 锁。
- 提交成功后输入内容不清空（`_submittedPrompt` 记录已提交文本）；用户改字后清掉错误并重置 idempotency key。
- 首个子提交才创建 guest session（`POST /v1/session`）；每条新请求新 `Idempotency-Key`；可重试错误沿用同一个 key；401 时刷新 token 后重试一次。
- `queued` 结果每 9 秒 GET `/v1/requests/:id` 轮询，最多 120 次；状态变 `scheduled` / `completed` / `failed` 或 outcome 非 queued 时停止。轮询中显示 12px spinner + `Updating automatically`。
- 没有队列管理页、没有取消请求、没有 `等新歌` / `先听旧曲` 选择。

### 6.3 错误卡

容器：signal 7% 底、danger 45% 边框、padding `(14,12,14,10)`。顺序：error_outline 16 图标 + `Request not sent`（caption，danger，500）→ 正文（bodySmall，text 86%）→ 若 retryable，`Try again` 下划线按钮（44 高）。

错误文案映射（`_requestErrorCopy`）：

| 条件 | 文案 |
| :--- | :--- |
| 网络 | `Couldn't reach the station. Check your connection and try again.` |
| `CONTENT_FILTERED` / `INVALID_PROMPT` / HTTP 422 | `That request was blocked by our content rules. Try different words.` |
| 限流（`isRateLimited` / `IP_RATE_LIMITED` / `TOKEN_TEXT_QUOTA_EXHAUSTED` / `SESSION_RATE_LIMITED`） | `This connection has reached its limit for today. Please try again tomorrow.` |
| feature disabled / 403 | `Requests aren't available right now. Please try again later.` |
| maintenance / 503 | `The station is taking a short break. Please try again soon.` |
| unauthorized | `Something went wrong on our side. Please try again.` |
| 其它 API 错误 | `The station had trouble with that request. Please try again.` |
| 未预期异常 | `Couldn't reach the station. Check your connection and try again.` |

可重试：网络、HTTP ≥500、unauthorized。不可重试错误会重置 idempotency key。

### 6.4 结果卡

结果卡顶部 1px 线、padding-top 20。标题（`requestResultOutcome`）26 titleM：

| outcome | 条件 | 标题 |
| :--- | :--- | :--- |
| `library_match` | degraded | `A library pick for now.` |
| `library_match` | 非 degraded，`effectiveQueuePosition == 1` | `You're next.` |
| `library_match` | 其它 | `You're in line.` |
| `queued` | request.status 为 scheduled / completed | `Your song is on the way.` |
| `queued` | 其它 | `Your song is in the studio.` |
| `no_match` | — | `No match for that one yet.` |

`library_match` 细节：degraded 原因文案 →（若有 track）曲名 20 + caption ≤3 行 → 时间文案 →（若有 track）`Share this track` 下划线。

`queued` 细节：正文按 status：
- failed → `That one didn't come together. Try another idea.`
- scheduled / completed → `It's ready — here's where it lands in the show.`
- 其它 → `We'll add it to the show as soon as it's ready.`
然后：track 标题（若有）→ Wrap：状态标签 + 时序文案；轮询中 `Updating automatically` 行。

状态标签：queued → `In the studio`；generating → `Being made`；scheduled / completed → `On the way`；failed → `Couldn't be made`；缺省 → `In the studio`。

`no_match` 细节：`Try a mood, a genre, or an instrument — or rephrase it.`；若有 `similarTracks`：小标 `Closest on the shelf`（caption 12 muted）+ `These real tracks are near your idea. Request one directly.` + 候选行（每条上 1px 线、曲名 18、caption ≤2 行、右侧 `Request` / busy `Requesting…`，44 高，Semantics `Request {title}`）。候选错误以 danger bodySmall 显示。点击候选走 `POST /v1/requests {track_id}` 并把结果替换成新 outcome。

时序文案（`_timingCopy`）：

| 情况 | 文案 |
| :--- | :--- |
| position == 1 | `Plays right after this song.` / `Plays right after this song — about {eta}.` |
| position > 1 | `#{n} in line.` / `#{n} in line · about {eta}.` |
| 无 position、有 eta | `About {eta} from now.` |
| 其它 | `Later in the show.` |

`_queueSummary` 用于 queued：`Next in line` 或 `#{n} in line` + `about {eta}` 用 ` · ` 连接；空则 `Later in the show`。`_humanEta`：<60 → `N second(s)`；<3600 → 四舍五入到分钟、clamp 1–59 → `N min`；否则 `N hr` 或 `N hr M min`。

degraded 原因文案：

| disabledReason | 文案 |
| :--- | :--- |
| `TOKEN_QUOTA_EXHAUSTED` / `TOKEN_TEXT_QUOTA_EXHAUSTED` / `GLOBAL_QUOTA_EXHAUSTED` | `You've reached today's limit for new songs, so we've queued a library pick instead.` |
| `ACTIVE_GENERATION_EXISTS` | `You already have a song in the studio. Here's a library pick in the meantime.` |
| `QUEUE_FULL` | `The studio is busy right now, so we've queued a library pick instead.` |
| `LIVE_GENERATION_DISABLED` / `KILL_SWITCH_FORCE_LIBRARY_ONLY` / `KILL_SWITCH_STOP_ALL_AI_GENERATION` / `WORKER_OFFLINE` / `FEATURE_DISABLED` / 其它 | `New songs aren't being made right now, so we picked the closest match from the library.` |

若有 `result.track`（最多 1 条），结果卡最后显示 `Share this track`（44 高，下划线，Semantics `Share {title}`）。

## 7. Library

`LaunchLibraryView`：Column；顶部标题区 padding `(24,6,24,0)`；下面是 `Expanded` 的列表（Songbook 可下拉刷新）。night 表面。

### 7.1 结构

1. `The songbook.`（34 displayL 1.14）
2. `Every song here is made with AI.`（bodySmall 14，74%，1.55）
3. 子 Tab 行：`Songbook` · `Liked {n}` · `Recent {n}`（3 个按钮，44 最小高，selected 下划线 1.5 signal；13px，选中 text 500）
4. 若 Songbook：搜索框 48 高（search 图标 18 + hint `Search titles, moods, or tags` + 非空时 `Clear search` 44 按钮）→ 计数字（mono 11.5 muted）
5. 若 Liked / Recent：`{n} liked · saved on this device only` / `{n} recent · saved on this device only`（mono 11.5 muted）
6. 列表区域

计数文案：`Loading the songbook…`（首次加载）；空查询 → `{total} songs in rotation`；有查询 → `{total} songs found`；`1 song` 单数。请求刷新中且有旧条目 → 计数字右 12px spinner。

### 7.2 曲目行（`_LibraryRow`）

- 每条：padding 上下 16，底 1px 线（line 70%）。
- 左：`#{trackNo}`（mono 11，muted，与标题顶对齐）。
- 中：曲名（titleS 20，≤2 行 ellipsis）→ caption（bodySmall 14，73%，≤2 行）→ 元数据（caption 11.5，muted）：`{m:ss}  ·  {voice}`（voice 无效时只有时长）。`_humanizeVoice` 将 `vocal_style` 归一化为 `… voice`；含 `ace` / `music` / 非 ASCII 或长度不足 3 时省略。
- 操作行（下方）：左 `Request`（44 高，12.5，signalInk；busy 变 `Requesting…` muted 并禁用；`text_song_request.enabled` 为 false 时禁用 / 置灰）；右 44 高 heart（active = signal）；最右 44 高 ⋯（仅 `report_button.enabled` 时出现），PopupMenu 内唯一项 `Report`。
- 行内反馈：成功 `Requested …` caption 12；失败 danger caption 12。
- heart 语义：toggled，label `Save {title} to Liked` / `Remove {title} from Liked`；request 语义 `Request {title}`；overflow tooltip `More options for {title}`。
- 没有缩略图；没有播放按钮；没有试听；没有 pin / regenerate / 归档筛选。

### 7.3 Songbook 列表状态

| 状态 | 呈现 |
| :--- | :--- |
| 首次加载（`_loading && _items.isEmpty`） | 240 高居中：22 spinner + `Loading the songbook…`（bodySmall muted） |
| 加载失败（`_error != null && _items.isEmpty`） | 左对齐：`We couldn't open the library.`（26 titleM）+ 错误文案 + 56 高内 `Try again` PrimaryPill（宽 ≤200，height 48） |
| 空结果（`_items.isEmpty`） | 180×48 `SignalWave` → `Nothing on this shelf yet.` →（无查询）`Nothing in the songbook yet. Check back soon.` /（有查询）`No songs match “{q}”. Try a mood, a title, or clear the search.` → 有查询时 `Clear search` 文字按钮 |
| 有数据 | ListView，padding `(24,4,24,36)`；底部 footer：加载中 spinner 18；失败 `Couldn't load more · Try again`；不到 total `Load more tracks`；否则 8 高 |

错误文案：network → `Couldn't reach the station. Check your connection and try again.`；flag / 403 → `The songbook is closed for now. Please check back soon.`；maintenance / 503 → `The station is taking a short break. Please try again soon.`；其它 → `The library couldn't be loaded. Please try again.`。

分页：每页 30（`_pageSize`）；滚动到距底 260px 内且 `_items.length < _total` 时自动加载下一页；新查询把 generation 加一以丢弃过期响应；搜索去抖 320ms；提交搜索立刻加载；`RefreshIndicator` 可下拉刷新（`palette.signal` / `raised` 底、displacement 24）。

### 7.4 Liked / Recent

- 与 Songbook 用同一行组件；数据来自 `localLibraryControllerProvider`（SharedPreferences，`ai_radio_local_favourites_v1` / `ai_radio_local_recent_v1`）。
- Liked 空：`No liked songs yet.` + `Tap the heart on a track to save it on this device.`
- Recent 空：`Nothing played yet.` + `Tracks show up here after they start playing. Saved on this device only.`
- Recent 在曲目实际播放满 `5 秒` 后记录，按 id 去重，最新在前，最多 20 条；Liked 无上限。两处都只在设备上。
- 本地行由 `SavedTrack.toLibraryTrack()` 还原：没有 `trackNo` 时显示 `#0`，没有 `vocalStyle`（元数据只有时长）——这是 lean-launch 实现边界，不是设计功能。
- 初次读取完成前本地列表按空列表渲染（无独立 loading 态）。

## 8. Sheets 与法律页

### 8.1 Sleep timer sheet

- padding `(24,10,24,24)`，max 80% 高，可滚动。标题 `Sleep timer`（24），右 `Close sleep timer` 44。
- 说明：`The sound fades out over the last 30 seconds, then pauses. Press play again to rejoin the live station.`（bodySmall，82%，1.6）
- 计时中：边框盒 → `Sleep in mm:ss`（body，tabular）+ `Cancel timer` 44 按钮（signalInk 下划线）。
- 选项行（min 52，底 1px line 55%）：`15 minutes`、`30 minutes`、`60 minutes`；Semantics `Sleep timer {label}`。`kDebugMode` 还显示 `45 seconds (debug)`（release 不显示）。
- 选项 **不会** 关闭 sheet；选择后 `setSleepTimer(Duration)` 立即开始倒计时。
- 打开 sheet 不会启动 / 停止播放。到点后状态为 `Paused`（见 UX §8）。

### 8.2 Settings sheet

- max 92% 高，可滚动，padding `(24,10,24,28)`。标题 `Settings`（26），右 `Close settings` 44。
- AI 说明（`settingsAiDisclosure`，body 15 / 1.65，84%）：`Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.`
- 线 → `Privacy Policy` / `Terms of Use` 两行（≥52 高，body，右 chevron 20）→ `Support`（caption 11.5）+ 邮箱正文（体下划线，`mailto:`）→ 24 gap → `Version 1.0.0 (1)`（caption 12 muted，来自 `launchAppVersion` 与硬编码 `(1)`）。
- 只有以上内容。**没有** feature flags、诊断、resync、TTL / RTT、账号、登出、语言或音量设置。

### 8.3 Report sheet

- padding `(24,10,24,24)`；随键盘 inset 上推；max 90% 高。标题固定 `Report this track`（24），右 `Close report` 44。
- 主体：`Reporting: {subjectLabel}` prefix → `Reason` 小标 → 6 个单选行（每行 min 48，圆点 22，选择后 signal 内点 + 勾 16，选中 500）→ `Details (optional)` → 多行输入（max 1000，hint `Tell us what's wrong — including if this imitates a real artist or person.`）→ 错误文本（若有）→ `Submit report`（loading `Sending report…`）→ `Reports help us keep the station safe.`
- 6 个原因（code → label）：`copyright` → `Copyright infringement`；`sexual_content` → `Sexual content`；`hate_harassment` → `Hate or harassment`；`violence` → `Violence or threats`；`misinformation` → `Misinformation`；`other` → `Something else`。**没有预选**；未选时 Submit disabled。
- 错误：网络 → `Couldn't reach the station. Check your connection and try again.`；限流 → `Too many reports from this connection today. Please try again tomorrow.`；其它 → `We couldn't send your report. Please try again.`
- 成功：`Thanks — we'll take a look.`（titleM）+ `If it breaks our rules, we'll remove it from the station.` + `Ref. {前 8 个字符}`（mono 11）+ `Done` PrimaryPillButton。
- 入口：On Air More sheet（trackId = 当前曲目）或 Library overflow（trackId = 该行曲目）；lean-launch 的调用都不传 requestId。

### 8.4 法律页（`LaunchLegalPage`）

- paper 背景（`AtmosphereBackdrop.request`，scrim 0.48）；全屏 `Scaffold`。
- 顶行：`Back` 44 按钮（arrowLeft）+ eyebrow `MIDNIGHT FM · LEGAL`；滚动内容 padding `(24,16,24,40)`，`Center` maxWidth 520。
- `Privacy Policy` / `Terms of Use` 标题 36 displayL → `Last updated: December 2026` → 1px 线 → intro → 各 section（heading 19 titleS + bodySmall 84% / 1.65）→ 线 → `Midnight FM · AI-generated music · 18+ only` → `Contact: {supportEmail}`。
- 章节：Privacy — `18+ only`、`Listening to the station`、`Song ideas and your guest pass`、`Reports and moderation`、`Rate limits and hashed identifiers`、`Voice call-in and your microphone`、`AI-generated content`、`Sharing and service providers`、`Your choices and contact`；Terms — `Eligibility`、`The service`、`AI-generated content and licence to listen`、`Your requests`、`Reporting and moderation`、`Acceptable use`、`Disclaimers`、`Limitation of liability`、`Changes and termination`、`Contact`。
- Terms 的 `The service` 明写当前严格直播语义：`The station is a live broadcast: the progress display is read-only, you cannot seek or skip ahead, and pressing play after a pause rejoins the live station at its current point.`
- Privacy 的 `Voice call-in and your microphone` 说明本版本不提供连麦或麦克风录音，App 不请求麦克风访问。
- 支持邮箱来自 bootstrap `legal.support_email`（fallback `radio-support@lodejs.org`）。

## 9. 文案系统

### 9.1 原则

- **英文是源文案与默认语言**；句式短、语气克制、可操作。源码英文 key 通过各语言 JSON catalog 翻译，缺项回退英文。非英文界面不得只硬编码英文文案。
- 一个屏幕只保留一次 AI 标注：Welcome / On Air / Request 用 `AI-generated music`，Library 用 `Every song here is made with AI.`，Settings 用完整说明。
- 不展示服务端原始 message 或错误 code（`QUEUE_FULL` / `WORKER_OFFLINE` / `TRACK_NOT_FOUND` / `DEGRADED` / `FALLBACK` 都不允许出现在 UI）。测试断言了其中若干不出现。
- 不用运营 / 技术黑话（`Feature flags`、`Resync`、`TTL`、`RTT`、`authorized`、`Playback`、`Requests` 等不得出现在 Settings）。
- 不使用「AI 主播」「暖暖」「连麦」「歌单」「PCM」「在线人数」等旧产品词汇。
- 不虚构社交媒体数字、不写「继续上次的位置」「延后播放」「倒回」等与严格直播冲突的承诺。

### 9.2 核心固定文案

| 概念 | 文案 |
| :--- | :--- |
| 品牌字标 | `Midnight FM`（顶栏用原大小写，不是全大写） |
| 三个 Tab | `On Air` / `Request` / `Library` |
| 状态 | `Live` · `Backup playlist` · `Paused` · `Tuning in…` · `Reconnecting…` · `Off air` |
| 暂停说明 | `Play rejoins the live station.` |
| fallback 说明 | `Live stream unavailable — playing our backup playlist. We'll switch back automatically.` |
| AI 标注 | `AI-generated music` / `Every song here is made with AI.` |
| Welcome CTA | `Start listening` |
| Welcome 副标 | `No account needed · No name or email required` |
| 年龄 | `18+ only` |
| 点歌 CTA | `Send request` → `Sending request…` |
| 点歌输入提示 | `A slow song for a rainy drive home…` |
| 曲库搜索 | `Search titles, moods, or tags` |
| 空曲库 | `Nothing on this shelf yet.` |
| 睡眠说明 | `The sound fades out over the last 30 seconds, then pauses. Press play again to rejoin the live station.` |

进展 / 错误等完整字符串见 §4–§8 的各表。

### 9.3 时间与格式

- 播放时间 `formatTimelineTime`：`floor` 秒后 `m:ss`（超过 60 分钟不进位到 hh，分钟继续累加）；非正数或非有限值 → `0:00`。
- 睡眠倒计时 `formatSleepCountdown`：`mm:ss`，两位分钟，最大 60 → `60:00` 开始；负数归零。
- ETA：见 §6.4 的 `_humanEta`。
- 省略号用单字符 `…`；破折号用 `—`；引号使用弯引号（曲库空结果 `“{q}”`）。
- 计数单复数：`1 song ...` / `2 songs ...`；`1 second` / `2 seconds`。

## 10. 无障碍

### 10.1 语义表（源码实现）

| 元素 | Semantics |
| :--- | :--- |
| Settings 图标 | button，`Settings` |
| 底部 Tab | button + selected + label 文案 |
| 状态点 | `Station status: {label}`（旁边另有可见 text） |
| PlayPause | button，enabled，label `Play` / `Pause`，busy 时 disabled + loading label |
| 静音 | button，`Mute audio` / `Unmute audio` |
| heart（On Air） | button，toggled，`Save to Liked` / `Remove from Liked` |
| Share（On Air） | button，`Share track` |
| More | button，`More options` |
| 进度 | `container: true`，label `Live progress`，value `m:ss of m:ss` |
| 声波 | `ExcludeSemantics`（纯装饰） |
| 灵感 chip | button，enabled，`Try idea: {label}` |
| 主按钮 | PrimaryPillButton 以可见 label 为 semantics（加载时 visible 文案变，但 sem label 仍是 `Send request` / `Submit report`） |
| 结果 share | `Share {title}` |
| 候选曲目 Request | enabled，`Request {title}` |
| 搜索清除 | `Clear search` |
| 曲库行 Request | enabled，`Request {title}` |
| 曲库 heart | toggled，`Save {title} to Liked` / `Remove {title} from Liked` |
| 曲库 overflow | tooltip `More options for {title}` |
| 睡眠选项 | `Sleep timer {label}` |
| 举报原因 | button，selected，enabled，label |
| 关闭按钮 | `Close settings` / `Close sleep timer` / `Close report` / `Back` |
| 法律链接 / footer | button，label（`Privacy Policy` 等） |

- 点击区 ≥44×44（`RadioSpacing.minTap`）；列表行可点区域 44；`MaterialTapTargetSize.padded`。例外：Welcome 的 Privacy / Terms 链接没有 44 最小高约束（只有垂直 padding 8）——与目标不一致，属 lean-launch 实现缺口。
- 状态用「点 + 文字」双通道，不依赖颜色。
- 没有每秒的 live region；时间文本是普通 `Text`，不主动播报。
- `LineIconButton` 提供 label + `Tooltip`（`Tooltip` 在 `ExcludeSemantics` 之外并 `excludeFromSemantics: true`）；share / settings 等 `Semantics` + `IconButton` 只有 label，没有 tooltip 文案。

### 10.2 验证状态

- **已验证**：`design_system_test.dart` 断言对比度门槛、`LineIconButton` 的 44 点击区与语义、Reduce Motion 下 dot / wave 静止、scrim 范围；`launch_shell_test.dart` 断言 `Live progress` 语义标签存在。
- **设计基线（未有 launch 专用断言）**：完整语义表、焦点顺序、读屏器实际播报（TalkBack / VoiceOver）。
- **TBD**：动态字体（`textScaler`）放大后是否溢出 / 截断；当前无相关测试，布局依赖 `maxLines` + ellipsis 与可滚动页面。

## 11. 响应式与适配

- 基准：393 × 852 竖屏。`main.dart` 用 `SystemChrome.setPreferredOrientations([portraitUp])` 锁定竖屏。
- 水平：页面水平边距 24 → 393 宽下内容宽 345。On Air / Request / 法律页把内容放进 `Center` + `maxWidth 520`；**Library 没有 maxWidth 包裹**，宽屏会铺满（设计意图应限宽，lean-launch 实现为 TBD）。顶栏与 Tab 栏也不限宽，铺满视口。
- 纵向：顶栏 56 + 内容区（Scroll）+ Tab 栏 56 + 底部 safe inset。On Air 与 Request 整页滚动（底部 padding 28 / 32）；Library 顶部块固定、列表区域 `Expanded` 自己滚动。
- 长文本：曲名最长 3 行（On Air）或 2 行（列表）；caption / title 都 `TextOverflow.ellipsis`；元数据 2 行。
- 安全区：主壳 `SafeArea(bottom:false)` 包顶栏和内容；Tab 栏自带底部 padding；sheet 用 `useSafeArea`；法律页用 `SafeArea`。
- 键盘：Request 是可滚动页；Report sheet 把 `MediaQuery.viewInsets.bottom` 加到容器的 bottom padding；Settings / Sleep sheet 可滚动。
- 大字体 / 小屏 / 横屏：当前没有专门测试或实现；iOS 构建只支持 iPhone 竖屏。不要把它当作已保证的兼容性。
- **没有 golden 基线**。当前界面视觉以源码与 token 为设计基线。

## 12. UI 做 / 不做

**做**

- 使用 `RadioPalette` / `RadioTypography` / `RadioSpacing` / `RadioMotion`；新增颜色先入 token。
- 按 §5–§8 的层级和源码字符串实现；不要重写文案。
- 暂停时一定显示 `Play rejoins the live station.`；进度语义 `Live progress`；时间用 `formatTimelineTime`。
- 错误保持输入，以内嵌卡 / 行内文本呈现；不弹戏剧化对话框。
- 遵守 Reduce Motion；给每个图标按钮 44 点击区与语义；状态点必须配文字。
- 以 flag 控制：`library_browse` → Library Tab；`text_song_request` → Request 表单；`report_button` → 两个 Report 入口。

**不做**

- 不加 seek / Slider / 可拖进度 / skip / next / preview。
- 不写「从暂停处继续」「回到刚才的位置」。
- 不显示原始错误 code、服务端 `message`、运营术语或 `Feature flags`。
- 不加登录、账号、密码、在线人数、社交数据。
- 不加音量滑杆（控制器有 `setVolume` 但 UI 没有入口；只有 mute）。
- 不加生成队列 / 歌单 / 等待策略 / 取消请求 / pin / 重新制作 / 下载 / 歌词。
- 不加语言切换；不按系统主题切 surface；不伪造商店链接（只有配置给出才显示 Update 按钮）。
- 不在 release 显示 debug 项（`45 seconds (debug)` 仅 `kDebugMode`）。
- 不复用旧版 `TextBottomNav` / `TrackRow` 的默认中文文案——它们不用于 launch（`features/launch` 未引用）。

## 13. 不在 lean-launch 的 UI

- AI 主播「暖暖」区域 / 主播头像 / 语音字幕 / 连麦入口 / 麦克风按钮 / `连麦`全屏页。
- 直播间 / 歌单 / 生成队列 / 队列位置页 / 五屏布局 / 四 Tab 文案（`直播`、`点歌`、`歌单`、`曲库`）。
- `PINNED` 徽标、pin 按钮、`重新制作`、归档 / `随时可播` 筛选、`已归档` 行。
- 全屏语音 / PCM 声波（真实频谱）、在线人数（`listener_count`）、多语言 UI、`AI-GENERATED` 全大写徽标、`FALLBACK` / `DEGRADED` 徽标。
- 应用内诊断页、feature flag 面板、`Resync`。这些只在旧组件 / 旧文档中存在，launch 不展示。
- 私享房 / 多房间、MOSS 语音主持（`ai_dj_live_voice` / `voice_call_in`）、生成队列界面。完整范围外清单见 [README §4](./README.md#4-不在-lean-launch)。

旧版屏幕、`radio_app.dart`、PCM 与 `core/mic` 源码已从 App 源码树和依赖中移除；`main.dart` 只挂载当前 `LaunchRadioApp`。
