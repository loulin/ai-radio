# Midnight FM 视觉系统（lean launch）

**状态：当前版，2026-12-19。** 本文件取代旧版四态 Web 视觉规范，适用于当前海外精简上线的 Web 与 Flutter 客户端。产品行为以 [PRD](../product/prd.md) 与 [交互规范](../product/interaction-spec.md) 为准；移动端布局细节见 [UI 规范](../mobile/ui-spec.md)。

## 1. 设计方向

- **一座正在播出的深夜电台，不是点播播放器。** 主舞台围绕当前曲目：曲名、简介、`AI-generated music`、一条进度信号与播放 / 暂停。
- **只呈现真实可控的动作。** 直播进度只读，不出现 seek、scrub、skip 或“下一首播放”；`Up next` 是纯文本。暂停后文案是 `Play rejoins the live station.`，不暗示从原位置续播。
- **克制的语音。** 夜间松绿与暖纸两种表面、一种信号橙、1px 细线和大量留白；不出现发光球、霓虹、粒子或虚构的在线人数 / 频谱。
- **单一信息层。** On Air 只保留当前曲目与核心控制；分享、睡眠定时、举报收进 `More options`。设置是可选抽屉，不是主要导航。

## 2. 表面与色彩

Flutter 的令牌在 `app/lib/src/design_system/radio_tokens.dart`（`RadioTokens` / `RadioPalette`），组件从 `RadioSurfaceScope` 取色。`RadioSurface.night` 用于 On Air、Library 与浮层，`RadioSurface.paper` 用于 Request 与法务页。

| 角色 | Night | Paper |
| :--- | :--- | :--- |
| Base | `#111B18` | `#E9DFD2` |
| Raised | `#1A2723` | `#F0E7DC` |
| Text | `#F1E7D6` | `#17221F` |
| Muted | `#ADA697` | `#625D53` |
| Line | `#F1E7D6` 22% | `#17221F` 18% |
| Signal | `#C46A3C` | `#C46A3C`（小字用 `#974C25`） |
| Danger | `#D08A76` | `#9B4A3A` |

共享填充：`ivory #F1E7D6`、`ink #17221F`、`pine #20362D`。Web 的对应变量在 `web/src/styles.css`（`--night`、`--moss`、`--ivory`、`--fog`、`--copper`）与 `web/src/launch/launch.css`。Flutter 的图像背景覆盖 40–65% 的 scrim（默认 0.56）；Web 的叠层与渐变见其样式文件。

间距遵循 8pt 刻度：页面左右 24，内容最大宽度 520，最小触控目标 44，主按钮高 56，播放按钮直径 64。容器默认直角，只有主 CTA 与圆形控件使用圆角；线宽为 1 / 1.5。动效令牌：`signalPulse 2800ms`、`waveDrift 3200ms`、`pageFade 220ms`、`tabFade 200ms`，且必须尊重系统的减少动效设置。

## 3. 字体与图像

- **Flutter**：`Noto Serif SC` 用于展示标题与曲名（如 `displayXl 52`、`displayL 42`），`Noto Sans SC` 用于正文，`Inter` 用于英文小标签与等宽数字。字体与许可位于 `app/assets/fonts/`。
- **Web**：`web/src/styles.css` 定义 `--font-display`（Noto Serif SC）、`--font-brand`（Cormorant Garamond）与 `--font-ui`（DM Sans 等）。
- **氛围资产**：App 的 On Air、Request、Library 分别使用 `app/assets/images/atmosphere_on_air.jpg`、`atmosphere_paper.jpg`、`atmosphere_library.jpg`；Web 使用 `web/public/atmosphere/` 下的 `atmosphere_live.jpg`、`atmosphere_on_air.jpg`、`atmosphere_library.jpg` 与 `web/public/textures/grain.svg`。文字始终位于可读的 scrim 之上。
- **媒体封面**：App 的 Now Playing 使用三张内置 `app/assets/images/media_art_lamp.jpg`、`media_art_city.jpg`、`media_art_forest.jpg`，按 track id 确定性选取（`radio_audio_handler.dart` 的 `selectMediaArtName`）。它们是稳定封面，不是实时生成图。

## 4. 屏幕构成

| 屏幕 / 浮层 | 视觉重点 |
| :--- | :--- |
| 入口 | 品牌标题、`Start listening` 主操作、`AI-generated music` 披露、Privacy / Terms 链接与 `No account needed · No name or email required`。18+ 只在法务 / 页脚，不用阻塞式勾选。 |
| On Air | 状态行（`Live` / `Paused` / `Backup playlist` 等）、曲名、简介、AI 披露、只读进度与时间、播放 / 暂停、静音、喜欢、分享、`More options`、`Up next`。暂停时在状态下方显示 `Play rejoins the live station.`。 |
| Request | 暖纸表面：标题 `Request a song`、简短说明、一个输入框、提示词按钮、`Send request` 主按钮；结果卡显示真实队列位置 / ETA 或 `similar_tracks`。 |
| Library | 夜间表面，搜索框与曲库行。Flutter 标签为 `Songbook`、`Liked`、`Recent`；Web 为 `Browse`、`Liked`、`Recent`。曲库是服务端列表；`Liked` / `Recent` 是本设备列表（记录阈值：Flutter 5 秒，Web 3 秒；Recent 最多 20 条）。每行主操作 `Request`，`Report` 收在 overflow。 |
| 浮层 | `Sleep timer`（15 / 30 / 60、倒计时、取消）、`Report this track`（原因 + 可选详情）、`Settings` 与法务页沿用同一套色彩与字体令牌。 |
| 系统媒体 | Android 通知 / iOS Now Playing 复用同一标题、简介和封面；只提供播放 / 暂停。 |

Web 没有底部标签栏：`Start listening` 后进入 On Air，`Request a song` 与 `Library` 是抽屉；Flutter 使用 `On Air` / `Request` / `Library` 三个底部标签页。两种形态共享同一套状态语义；具体文案以各自源码为准。

## 5. 信号与动效

- Flutter 的 `SignalWave` 是由直播进度驱动的线形波形（`app/lib/src/design_system/signal_wave.dart`），不作为真实频谱展示。
- Web 的 `SignalWave` 在浏览器允许时接入真实 WebAudio `AnalyserNode`，不可用时使用同一视觉语言的静态 / 低频呼吸形态。
- 状态变化用轻量的淡入与颜色变化表达：`Live` 的运行态使用 signal 色，`Paused` 回落为 muted 色，`Backup playlist` 明示来源。减少动效时停止动画并保留进度文字。
- 进度条和波形只是展示；无障碍标签使用 `Live progress`，进度值写成 `time of duration`，不承诺可调节。

## 6. 实现索引

| 范围 | 文件 |
| :--- | :--- |
| Flutter tokens / 组件 | `app/lib/src/design_system/radio_tokens.dart`、`radio_theme.dart`、`signal_wave.dart`、`atmosphere_backdrop.dart` |
| Flutter launch 界面 | `app/lib/src/features/launch/launch_shell.dart`、`launch_on_air_view.dart`、`launch_request_view.dart`、`launch_library_view.dart`、`launch_sleep_timer_sheet.dart`、`launch_report_sheet.dart`、`launch_settings_sheet.dart` |
| Web launch 界面 | `web/src/launch/LaunchApp.tsx`、`web/src/launch/RadioRoom.tsx`、`web/src/launch/launch.css`、`web/src/launch/LibraryDrawer.tsx`、`web/src/launch/RequestDrawer.tsx` |
| 资产与来源 | `app/ASSETS.md`、`app/assets/images/`、`web/public/atmosphere/`、`web/public/fonts/` |
