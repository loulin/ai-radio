# Midnight FM — The Quiet Frequency

> 在城市沉睡的时候，总有一个声音还醒着。

本文件是 AI Radio Web 端的视觉与体验基线。产品不是功能并列的音乐播放器，而是一间打开即进入的深夜电台空间：听，或者说。实现位于 [`products/ai-radio/web`](../../web/)，运行端口为 `:3320`。

## 1. 四种状态，一间房

| 状态 | 用户在此刻的问题 | 画面中心 | 主操作 |
| :--- | :--- | :--- | :--- |
| **Welcome** | 今晚，从哪开始？ | 深夜书桌窗景、品牌与一句「今晚，听点什么。」 | 开始收听 / 和暖暖说话 |
| **On Air** | 此刻在听什么？ | 曲名、气质短句、一条会流动的声波 | 鼠标靠近声波才出现的暂停键 |
| **Voice** | 暖暖还在吗？ | CONNECTED 时间、「暖暖」、「嗯，我在听。」、实时声波 | 结束对话 |
| **Discover** | 想找点别的？ | 左侧 456px 毛玻璃抽屉：点歌 / 曲库 / 歌单 / 电台 / 设置 | 从 MENU 或右下唱片进入 |

四者是同一张摄影底片上的四种光线，不是五个功能页面。主界面永远只保留当下的核心动作；点歌、曲库、歌单、房间切换与声场设置全部收进 Discover。Discover 的背景仍是同一个房间，盖上半透明深绿玻璃并降低亮度。

### 状态流

```text
Welcome ── 开始收听 ──▶ On Air ── MENU / 和暖暖说话 ──▶ Voice
   │                      ▲                               │
   │                      └──────────── 结束对话 ─────────┘
   └── 和暖暖说话 ──▶ Voice ── 结束对话 ──▶ Welcome
On Air ── MENU ──▶ Discover（点歌 / 曲库 / 歌单 / 电台 / 设置）
On Air ── 右下角唱片 ──▶ Discover · 歌单
```

## 2. 1440 × 900 设计稿

以下画面由实际运行的 React 界面在 1440 × 900 视口下生成，使用固定示例会话「雨夜末班车」以保持状态可复现。截图属于本地验收产物，不进入 Git；统一存放在仓库根目录 `tmp/ai-radio/design/screenshots/`（`tmp/` 已由根 `.gitignore` 忽略，可整体清理）。

一张总览对应四态体验图：**一间深夜的房，四种呼吸**。

| 状态 | 本地截图文件（不入库） | 说明 |
| :--- | :--- | :--- |
| 四态总览 | `00-experience-map-2200x1400.png` | 一间深夜的房，四种呼吸。 |
| 01 Welcome | `01-welcome-1440x900.png` | 只有背景、品牌、文案与两个入口；菜单是低权重的二级入口。 |
| 02 On Air | `02-onair-1440x900.png` | 首页的操作按钮退场，标题和声波成为唯一焦点。 |
| 03 On Air · 控制层 | `03-onair-controls-1440x900.png` | 鼠标移到声波附近，中央才并排浮现 54px 半透明暂停键与连麦点播（麦克风）键。 |
| 04 Discover | `04-discover-1440x900.png` | 左侧毛玻璃抽屉从屏幕边缘滑入，背景留出一层被压低的窗景。 |
| 05 点歌 | `05-request-1440x900.png` | 大文本框、四个灵感、可展开的人声/歌词/时长。 |
| 06 电台 | `06-stations-1440x900.png` | 公共电台与私人房间以两张夜景窗卡呈现。 |
| 07 Voice | `07-voice-1440x900.png` | 同一个房间更暗、更虚；没有头像、气泡、同心圆或发光球。 |
| 13 歌单 · 歌词 | `13-playlist-lyrics-1440x900.png` | 原有歌词、下载、下一首、队列与点歌入口移入抽屉，仍可随时取用。 |

移动端 390 × 844 基线在同目录下留档为 `08-welcome-390x844.png`、`09-onair-390x844.png`、`10-onair-controls-390x844.png`、`11-discover-390x844.png`、`12-voice-390x844.png`。

## 3. 视觉系统

### 3.1 色彩

| Token | 色值 | 用途 |
| :--- | :--- | :--- |
| Night / 夜色 | `#172722` | 房间的阴影与基底，不做蓝紫渐变 |
| Moss / 苔绿 | `#263B33` | 玻璃染色的中间层 |
| Ivory / 象牙 | `#E9E1D3` | 主文字、播放实体键、波形主线 |
| Fog / 雾灰 | `#B3A894` | 次级文案与安静的小标签 |
| Copper / 铜橙 | `#C47A55` | 电台信号：FM、ON AIR 圆点、声波端部、活动指示 |

底色全部来自摄影；禁止发光球、霓虹灯、科技感粒子和蓝紫渐变。

### 3.2 字体

| 角色 | 字体 | 用法 |
| :--- | :--- | :--- |
| 中文展示 | **Noto Serif SC** 300–700 可变字重，本地自托管 | 主标题、曲名、抽屉标题、诗句式文案 |
| 英文品牌 | **Cormorant Garamond** 300–700 可变字重，本地自托管 | `MIDNIGHT FM` 品牌字、斜体 FM；拉开 0.155em 字距 |
| 克制的小标签 | **DM Sans** 300–700 + 系统中文字体 | ON AIR、MENU、英文 overline、数字与表单 |

- 首屏标题在 1440px 下约 103px（`clamp(58px, 7.15vw, 108px)`）；「今晚，」为 63% 象牙，后半句为全亮象牙。
- 抽屉标题 `clamp(34px, 3vw, 44px)`；曲名 `clamp(48px, 5.55vw, 86px)`。
- 字距用于排版节奏，不把每段文字变成居中的标语。英文 overline 的字距为 0.25–0.34em，中文正文保持 0.03–0.06em。

字体文件与 OFL 许可位于 `web/public/fonts/` 与 `web/public/fonts/licenses/`。

### 3.3 摄影与景深

- 主场景是一张项目原创生成的夜间书桌窗景（`web/public/atmosphere/atmosphere_live.jpg`），桌面端镜像构图，让台灯落在右下，左侧留给文字。
- 整屏铺满（`object-fit: cover`）；用一层低饱和、偏绿的颜色罩与暗角，把色温压到夜色里。
- Welcome → On Air：仅把亮度从 0.77 降到 0.58、轻微推近，仍是同一张底片。
- Voice：亮度降到 0.49、4.5px 景深虚化，窗灯只剩毛玻璃后的暖斑。
- 纹理是一层很轻的胶片颗粒，所有降级都不使用渐变光效来伪装摄影。

### 3.4 材质

| 元素 | 规则 |
| :--- | :--- |
| 播放键 | 82px，象牙白半透明实体，内圈 1px 细线，轻微压暗的内阴影，像安静的唱机控制件 |
| 麦克风入口 | 60px，`rgba(15,30,25,.20)` 玻璃底 + 1px 象牙描边，无实心填充 |
| 毛玻璃抽屉 | 宽 456px；深绿黑 82–87% 不透明；`backdrop-filter: blur(30px) saturate(118%)`；仅靠内侧 26px 圆角；1px 暖白低透明描边 |
| 抽屉分隔 | 只用 1px 发丝线与纸面式列表，不把每个菜单项包成胶囊或卡片 |
| 右下唱片 | 54px 半透明圆形唱片图形，默认 68% 不透明；悬停展开 270px 的「正在播放 / 接下来播放」小票 |

### 3.5 动态图形

声波是唯一长期运动的符号。

- 组件：`web/src/components/SignalWave.tsx`。Canvas 读取 `AnalyserNode.getByteFrequencyData`，按频段平滑后叠加一条低频波形。没有音频时仍有很轻的呼吸，暂停或静音时收成一条细线。
- 广播态：象牙 → 铜橙的 1.4px 细线，上下不对称的丝带填充；Voice 态：主线 1.7px，包络随用户音量扩散。
- 声波在 On Air 入场时从细线逐渐打开；标题 720ms 淡入上移，旧状态 360ms 淡出，只改变光线的强弱，不做页面翻转。
- `prefers-reduced-motion` 下停止动画，只绘制一帧静止的线。

## 4. 交互规则

### 4.1 Welcome

1. 首屏只保留两个主操作：**开始收听**（82px 象牙实体 + 细线播放符号）；**和暖暖说话**（60px 透明玻璃 + 1px 描边）。不出现下载、收藏、下一首、音量和进度条。
2. 播放按钮按下 0.955 缩放（120ms），悬停 1.035 上浮 2px 并出现一圈很轻的控制环。
3. 顶部只有 `MENU`（三横线）；24 HOURS · ALWAYS HERE 在左下角，作为收束的音量。
4. 浏览器音频上下文不会在打开页面时自动开始；`useRadioAudio(roomSlug, { autoStart: false })` 等用户点击「开始收听」后才建立广播流。
5. 麦克风权限只在点击「和暖暖说话」时请求：`useLiveMic` 的 `getUserMedia` 不会在挂载时调用。

### 4.2 On Air

1. 不见播放器控件：没有进度条、音量条、收藏、下载、切歌或「下一首」。
2. 画面中心只有：`NOW PLAYING · 00:42` 的小标签、曲名、两段式气质短句、声波、「声音正在流动 / 24H BROADCAST」与「暖暖正在陪你听 / NIGHT SESSION」。
3. **桌面**：鼠标移到声波附近（约 880×185px 的热区）时，中央才并排出现两枚 54px 半透明圆钮：暂停 / 继续，以及连麦点播（和暖暖说话）。移开即淡出。
4. **点击/触摸**：点击声波让控制层显形并停留 4.8 秒；触摸屏没有 hover，轻点一次显示，再点所需按钮执行暂停 / 恢复或进入 Voice。4.8 秒后自动隐去，不把控件留在画面上。
5. **键盘**：在 On Air、且焦点不在输入框/按钮/链接内时，`Space` 或 `MediaPlayPause` 切换暂停与恢复。Tab 聚焦到隐藏的控件时会在其所在控制组中显示按钮。
6. 红点只在从播放态切换为暂停态时变成灰点，并显示 PAUSED；ON AIR 与曲名区域的语义由 `aria-live` 传达。
7. 所有播控逻辑仍走 `radioApi.pause` / `resume`；暂停时本地 AudioContext 断开，恢复时重新接入。
8. 连麦点播复用 Welcome 的连麦入口：从 On Air 进入 Voice，结束或租约到期后回到 On Air 并继续收听。麦位被其他听众占用时按钮禁用并以低透明度保留在位。

### 4.3 Voice

1. 从 Welcome 的麦克风、Discover 抽屉里的「和暖暖说话」或 On Air 声波悬停控件里的连麦点播进入；Voice 本身仍是全屏的临时状态，不常驻在播放界面上。
2. 此时只留下：`CONNECTED · mm:ss`（或连接中）、大字「暖暖」、「嗯，我在听。」、一条真实麦克风驱动的声波、「结束对话」。
3. 没有 AI 头像、对话气泡、文本输入框、同心圆或发光球。
4. 连接失败时用同一片夜色显示一句说明与「再试一次」；权限被拒绝时不会继续假装在听。
5. 结束或麦克风租约到期后，回到进入 Voice 前的状态：从 Welcome 来则回 Welcome，从 On Air 来则回 On Air（并继续收听）。
6. 麦克风只上行到原媒体链路，不接回扬声器；监听用的 AnalyserNode 是本地的、只读。

### 4.4 Discover

- **MENU** 从左侧滑入 456px 的毛玻璃抽屉，280ms；点遮罩、Esc 或右上角 CLOSE 可关闭。
- 主导航五项，统一编号 01–05：点歌、曲库、歌单、电台、设置。每一项是发丝线分隔的文字行，带一行 `MAKE A REQUEST` 等英文索引与一句说明；不使用卡片宫格。
- 抽屉底部有「和暖暖说话」玻璃入口与当前频率 / 正在收听的摘要。
- **右下唱片** 默认只占 54px，68% 不透明；悬停/聚焦展开「NOW PLAYING / 接下来播放」小票，点击进入歌单。Voice 和 Welcome 隐藏它。
- 点歌表单保留原有全部能力：自由描述、四个快捷感觉、人声风格、语言、时长和歌词；提交后显示排队位次、ETA 与「等新歌 / 先听老歌」选择。
- 曲库保留搜索、可播/已归档/全部筛选、固定收藏、下载、播放与重新制作；歌单保留正在播放、接下来播放、正在制作与取消点歌。
- 电台页用公共电台（`atmosphere_on_air.jpg`，城市夜景）与私人房间（`atmosphere_library.jpg`，林地夜色）两张带文案的项目原创生成窗卡；设置页在私人房间中承载声场调节，在公共房间中说明声场由电台统一编排，并始终提供本机音量与静音。
- 抽屉为 `role="dialog" aria-modal="true"`，焦点被限制在抽屉内；关闭后焦点回到 MENU 触发按钮。打开时主舞台设为 `aria-hidden`。

### 4.5 响应式

- 断点：`max-width: 760px` 进入移动端排版；`max-width: 390px` 隐藏 MENU 文本只留三横线；`max-height: 720px` 收紧首屏与 On Air 的垂直节奏。
- 390 × 844 下：标题分成「今晚，/ 听点什么。」两行；两个入口同一行，尺寸 72px / 58px；`entry__sub` 隐藏；右侧菜单只留三横线；On Air 声波宽 95vw、高 148px。
- 抽屉在移动端宽 100vw，圆角与右边框归零。任何视口都不能出现横向滚动条。
- 安全区：`100svh` + `viewport-fit=cover`；内容在 620px 以下不强行压缩，允许纵向滚动。

### 4.6 多语言

- 首期十种界面语言：简体中文、English、日本語、한국어、Español、Français、Deutsch、Português、Русский、العربية。顶部在 MENU 旁显示当前语言短码（`中`、`EN`、`日`、`한`、`ES`、`FR`、`DE`、`PT`、`RU`、`ع`）；点击打开设置中的语言选择区。
- 设置区以两列发丝线选项列出十种语言；当前语言有铜橙下划线，并更新 `aria-pressed`。切换即时生效，同步 `html lang` / `dir`、`localStorage`（`midnight_fm_locale`）与 URL（`?lang=<locale>`，简体中文不写查询参数）。首次访问无偏好时按 `navigator.languages` 匹配，未匹配回退简体中文。
- 所有界面文案——标题、按钮、表单、空态、Toast、错误反馈与无障碍标签——经 `web/src/i18n/` 的强类型消息表渲染；十种语言共享同一组 key 与占位符。曲名、描述、歌词、点歌输入和 DJ 回复属于内容，保持原始语言。
- `العربية` 使用 `dir="rtl"`：抽屉从右侧进入，唱片入口移至左下，方向图标镜像，数字英文品牌短语用 `dir="ltr"` 隔离；阿拉伯语字距收敛为 0.01em。日语、韩语、阿拉伯语使用相应的本地字体回退栈。
- Welcome 主标题的安静半句与明亮半句各占一行，保证各语言排版节奏一致；长语言可在必要时缩小字号但不出现横向滚动或遮挡。
- 语言消息表：`web/src/i18n/zh-CN.ts` 为源语言与 key 定义，`en.ts` 等九份为对应 locale；`i18n/index.tsx` 提供 `useI18n()`、locale 探测、持久化与 `translateMessage()`。新增界面文案必须补齐十种语言。

## 5. 文案边界

固定英文品牌文案：`MIDNIGHT FM`、`A RADIO FOR THE HOURS BETWEEN`、`THE NIGHT IS STILL YOUNG`、`OPEN THE FREQUENCY`、`24 HOURS · ALWAYS HERE`、`24H BROADCAST`、`NIGHT SESSION`，以及 `EXPLORE THE NIGHT` 等栏目英文索引。它们作为设计中的英文刊头，不随界面语言变化；其余界面文案全部进入多语言消息表（见 4.6）。

所有动态曲名优先取 track.title（空则退回 caption 首句）；气质短句取 caption 的首个短句与 vocal_style 的组合（`src/lib/radioPresentation.ts`）。不把整段提示词原样塞进主标题下方。

## 6. 实现地图

| 文件 | 职责 |
| :--- | :--- |
| `web/src/App.tsx` | 四态状态机、真实 API / WS 接线、点歌 / 曲库 / 歌单 / 电台 / 设置内容 |
| `web/src/styles.css` | 全部设计 token、摄影 grading、玻璃、排版、响应式与动效 |
| `web/src/components/NightAtmosphere.tsx` | 同一张摄影底片的四态重新调光 |
| `web/src/components/SignalWave.tsx` | Canvas 声波；频谱包络与上下丝带 |
| `web/src/components/NightDrawer.tsx` | 抽屉外壳、遮罩、焦点圈定与返回焦点 |
| `web/src/components/RadioDock.tsx` | 右下唱片入口与悬停小票 |
| `web/src/components/PrivateRoomControls.tsx` | 私人房间声场调节（音乐、暖暖、压低、雨声、人格、音色、睡眠定时） |
| `web/src/hooks/useRadioAudio.ts` | 新增 `autoStart` 选项，默认不会在挂载时自动启动 |
| `web/src/hooks/useLiveMic.ts` | 连麦时向界面暴露本地 `AnalyserNode`，不进入下行混音 |
| `web/src/lib/radioPresentation.ts` | 时间码、超长 elapsed 折叠、曲目气质短句 |
| `web/src/i18n/` | 十种语言消息表、locale 探测 / 持久化、`useI18n()` 与占位符插值 |
| `web/public/fonts/` | 自托管字体、OFL 许可 |
| `web/public/atmosphere/` | 三张项目原创生成的运行时夜景图（`atmosphere_live.jpg`、`atmosphere_on_air.jpg`、`atmosphere_library.jpg`） |

## 7. 资源基线

运行时图像均为项目原创生成素材，来源与许可记录见 [app/ASSETS.md](../../app/ASSETS.md)，与 `app/assets/images/` 中的同名文件保持一致；字体许可位于 `web/public/fonts/licenses/`。未经确认可再分发许可的参考图、运行图副本与本地验收截图不属于仓库资产，统一只在根 `tmp/ai-radio/` 下留档（已忽略，可清理）。

产品范围与功能清单见 [PRD · Web 前端页面与交互规范](../product/prd.md#5-web-前端页面与交互规范)。交互验收口径按第 4 节逐项覆盖：首屏两个动作、播放后主动退场、声波唤出控制、麦克风按需授权、抽屉可达但不抢焦点。
