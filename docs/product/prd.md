# Midnight FM 产品需求文档（PRD）

| 项目 | 值 |
| :--- | :--- |
| 文档状态 | **Current · lean launch**（2026-12-19 仓库快照）；本文替换旧版「对话式 AI 音乐电台」PRD，旧描述不代表 lean-launch 发布。 |
| 事实日期 | 2026-12-19（America/Los_Angeles） |
| 适用客户端 | Flutter iOS / Android（`products/ai-radio/app`）、Web（`products/ai-radio/web`） |
| 适用 API | `/v1/config`、`/v1/station/now`、`/v1/library`、`/v1/requests`、`/v1/requests/:id`、`/v1/tracks/:id`、`/v1/report`、`/v1/session` |
| 事实来源 | 该快照源码与自动测试（见文末「证据索引」）；未验证项在 `9` 单独列出。 |
| 配套文档 | [交互规范](./interaction-spec.md) · [内容与政策](./content-and-policy.md) · [文档索引](./README.md) |

> 本文的「当前」「launch」均指本表日期时的 lean launch。未实现或默认关闭的能力均标为 **NOT in current launch**，不按可用功能描述。

## 1. 产品定位

**Midnight FM 是一个 AI 生成的深夜电台。** 所有人共享同一条正在播出的节目流；没有账号；可听直播、用文字向曲库点歌、在本设备保存喜欢与最近听过的歌，并可设睡眠定时、分享当前歌曲。

- **要解决的问题**：深夜或独处时想要「放点声音就好」，但不想做歌单、选曲、登录或跟主播互动；也希望一句话能影响接下来播出的公共节目。
- **定位**：单站、单节目流、无账号、以曲库轮播为主体、文字点歌为唯一节目参与方式的精简海外发布。
- **不是**：点播平台、私人房间、语音主播产品、社交网络、生成工具控制台。

### 1.1 目标用户与使用情境

- **受众**：18 岁以上成年听众（Welcome 脚注与法律页的 `18+ only`）；界面支持十种语言（英文默认，阿拉伯语 RTL），法律正文保持英文并显示本地化提示。
- **不要求**：账号、姓名、邮箱、个人资料或付费（`paid_subscription` 默认关闭）。
- **典型情境**：睡前；夜间通勤；独处或低注意力时的背景播放；想给公共节目留一个「今晚想听的感觉」。

### 1.2 Jobs to be done

| Job | 当前路径 | 成功判据 |
| :--- | :--- | :--- |
| 立刻有声音 | Welcome 的 `Start listening` → On Air | 首次点击即进入加载并出声；没有年龄勾选框，无需注册。 |
| 一直听下去 | On Air 的只读直播进度；每 15 秒校验直播时间线 | 播完自动进入下一首；无需手动「下一首」。 |
| 临时安静 | On Air 的暂停 | 只停本设备；再次播放必须重新对齐直播，不是续播旧秒数。 |
| 提出一个想法 | Request 的单段文字 + `Send request` | 匹配曲目进入共享节目队列；无匹配时最多 3 个可点候选，不静默乱播。 |
| 找到某一首 | Library → Songbook 搜索/翻页 | 可按 track id 请求该曲目；不是即时播放或预听。 |
| 保存当下 | On Air 的爱心；Library 的 Liked / Recent | 仅存本设备，无后端个人资料。 |
| 睡着后安静结束 | 睡眠定时 15 / 30 / 60 分钟 | 最后 30 秒渐弱，到点暂停；不会自动恢复。 |
| 把歌告诉别人 | 当前曲目或请求结果的分享 → `/?track=<uuid>` | 分享落地页可解析已离开直播的曲目，仅展示公开元数据。 |
| 报告有问题的曲目 | On Air 的 More → `Report this track`；Library 行内 More → `Report` | 可选原因（无预选）+ 可选详情；服务端保存报告。 |

### 1.3 心智模型

1. **一整条公共电台在往前走**，不是各自的播放列表。`/v1/station/now` 给出全站共用的曲目、`started_at_ms`、`duration_sec`、`server_time_ms`、`schedule_version` 和 `next_track`；客户端按该虚拟时间线对齐。
2. **本设备只能暂停自己的声音**，不能停电台，也不能改变别人的位置；点击播放就是「重新调到直播」。
3. **点歌是进入未来的公共队列**，不是立即插入或私人点播。匹配后进入下一个可用时段；位置/ETA 来自服务端，之后会随节目表重排。
4. **喜欢与最近是设备私有的记忆**，不构成账号，不跨设备同步，也不改变全站推荐。
5. **AI 是明示的内容属性**，不是可选标签。

## 2. 产品原则（必须保持）

| 原则 | 说明 | 对实现的约束 |
| :--- | :--- | :--- |
| **Strict live** | 共享直播时钟是唯一现实来源，进度只是展示。 | 进度不可拖动；没有 seek / skip；暂停本地化；恢复时重新请求 `/v1/station/now` 并按当前偏移加入。不得承诺「从刚才那一刻继续」。 |
| **AI disclosure** | 用户始终知道听到的是 AI 生成内容。 | Welcome、On Air、Request、Library、Settings、分享落地页各有一处克制说明；见 [content-and-policy.md](./content-and-policy.md)。 |
| **No account** | 收听、收藏、最近都不需要登录。 | 仅点歌/举报路径惰性申请匿名 guest pass；不是账号。收藏/最近只写本设备。 |
| **Quiet nights** | 把操作与噪声降到最低。 | 单一夜间主画面；不显示在线人数、社交互动或生成队列；不使用虚假频谱。 |
| **One primary action** | 每个画面只有一个明确主行动。 | Welcome：`Start listening`；On Air：中央 Play/Pause；Request：`Send request`；Library：每行 `Request`；Report：`Submit report`。 |
| **Honest degradation** | 无法提供直播时解释清楚并保持可用。 | 直播失败进入备份播放列表并明示；都不可用才显示 `Off air`。不伪造成功，不静默改播随机结果。 |

## 3. 范围与功能开关

### 3.1 lean-launch 发布包含

- 首次 Welcome + 18+/AI 告知（无年龄复选框）与法律页面入口。
- On Air：当前曲目、caption、AI 标记、只读进度与时间、静音、暂停/播放、More（分享/睡眠/举报）、Up next、睡眠倒计时、爱心、分享。
- Request：单段文字（最多 300 字符）、快捷想法、明确的 match / no match / 队列结果、候选曲目按 track id 请求。
- Library：Songbook（搜索、分页、刷新）、Liked、Recent；每行可 `Request`、爱心、More → `Report`。
- 设备本地 Liked/Recent；Recent 最多 20 首，实际连续播放达到阈值后写入（Native 5s，Web 3s）。
- 睡眠定时 15/30/60 分钟（仅 debug 有 45 秒）、30 秒淡出、到点暂停、需手动播放才重新加入直播。
- 分享：`/?track=<uuid>` 落地页；当前曲目与请求结果可分享。
- Settings / Privacy / Terms；支持邮箱；版本号。
- Server-controlled config：维护门、最低支持版本门、自动恢复、离线缓存与安全默认值。
- 系统媒体集成：Android 通知 / iOS 锁屏 Now Playing 元数据与 remote Play/Pause、后台播放。
- 举报（6 个原因 + 最多 1000 字符详情）。

### 3.2 默认开关（2026-12-19 服务端初始配置）

服务端初始值见 `products/ai-radio/service/src/modules/launch/launch-config.ts:200-238`；客户端安全默认见 `launch_flags.dart:421-474`。这些是默认值，可由内部接口更新。

| Flag | 默认 | lean-launch 可见行为 |
| :--- | :--- | :--- |
| `radio_playback.enabled` | true | `/v1/station/now` 可服务；关闭时返回服务端门控错误，客户端显示错误并可重试。 |
| `text_song_request.enabled` | true | Request 表单可用；Library 行 `Request` 可用。关闭时 Request tab 仍可见但显示不可用说明；Library 的 Request 按钮禁用。 |
| `text_song_request.mode` | `library_match` | 仅曲库匹配；文本匹配不会进入实时生成。 |
| `library_browse.enabled` | true | Native 显示 Library tab；Web 显示 Library 入口。关闭时隐藏，服务端 `/v1/library` 与 `/v1/tracks/:id` 失效。 |
| `report_button.enabled` | true | 显示 On Air / Library 举报入口；关闭时隐藏。 |
| `live_song_generation.enabled` | **false** | lean-launch 发布不提供实时生成。UI 保留 `queued` 结果分支，但默认不可达。 |
| `voice_call_in.enabled` | **false** | **NOT in current launch**：无连麦、无麦克风入口。 |
| `ai_dj_live_voice.enabled` | **false** | **NOT in current launch**：无实时 AI 主持人/语音。 |
| `private_room.enabled` | **false** | **NOT in current launch**：仅公共单站。 |
| `browser_webgpu_generation` / `official_ace_api` / `cloud_live_relay` / `paid_subscription` | 均 **false** | 不暴露 UI；无付费/订阅。 |
| `kill_switch.stop_all_ai_generation` / `stop_voice_call_in` / `force_library_only` | false | 服务端可改；生成相关当前不影响用户，因为实时生成本已关闭。 |
| `maintenance.enabled` | false | true 时全屏维护门；动态清除后自动回直播。 |
| `release.min_supported_version` / `latest_version` | `1.0.0` / `1.0.0` | 低于最低支持版本显示更新门。 |
| `release.ios_store_url` / `android_store_url` | 空字符串 | 空时不显示商店按钮；不伪造链接。 |

补充约束：

- 客户端安全默认将高成本能力设为关闭（`launch_flags.dart:421-474`）。配置未加载或失败也不会开启这些能力。
- 开关字段本身不会创建 UI。lean-launch 只消费上表列出的入口；打开 `voice_call_in` 不会出现麦克风。
- `text_song_request.max_per_token_per_day`（默认 5）是契约字段；当前服务端请求路径未消费该计数器。发布前需补齐或移除（见 `11`）。
- 静默刷新：冷启动先展示缓存并后台重校验；前台约每 `max(ttl, 60s)` 秒；失败退避 5→15→30→60s（带抖动）；回前台立即刷新；切后台暂停定时器（`launch_flags.dart:839-949`）。界面不出现「同步配置」操作。

### 3.3 明确不在 lean-launch 发布（NOT in current launch）

| 能力 | 状态/说明 |
| :--- | :--- |
| AI 主持人「暖暖」、语音人格、会说话的主播 | **NOT in current launch**。无可听 host、无 MOSS 会话；法律与 Settings 不宣称 host/voice，法律说明本版本不提供 voice call-in 或麦克风录音、不请求麦克风访问。 |
| 连麦 / 语音点歌 / 麦克风 / 实时语音对话 | **NOT in current launch**。`voice_call_in`、`ai_dj_live_voice` 默认关闭，launch UI 无入口。 |
| PCM / WebSocket 直播流、旧房间实时事件 | lean-launch 用 `/v1/station/now` + CDN HTTP 音频文件；旧代码与依赖已从 App 移除。 |
| 私人房间 / 独立电台 | **NOT in current launch**。 |
| 生成队列 UI、生成进度、等待策略 `wait` / `old_first`、实时 AI 生成 | **NOT in current launch**；默认生成关闭；`queued` 分支不是默认用户路径。 |
| 旧 5 屏 / 4 tab 信息架构 | 退役；Native 当前为 Welcome + 3 tabs（On Air/Request/Library）+ modal sheets。 |
| 多语言 UI（10 种语言） | **已支持**：`en`、`zh-CN`、`ja`、`ko`、`es`、`fr`、`de`、`pt`、`ru`、`ar`；Settings 可选择、本地持久化，`?lang=` 可覆盖；阿拉伯语 RTL；法律正文英文。 |
| Seek、跳过、上一首、播放队列页、歌词、下载、预听/试听 | **NOT in current launch**；只有只读进度与 `Up next` 文本。 |
| 在线人数 / 社交 presence | 未实现；不显示假数字。 |
| 账号、登录、跨设备资料、付费订阅 | 无。 |
| 用户可见的编辑/审核后台 | 不在 launch 客户端范围；服务端有内部维护/下架接口（`launch-internal.controller.ts`）。 |
| 正式 App Store / Play 链接 | 默认空；只有配置 HTTPS URL 才出现按钮。 |

## 4. 名词表

| 术语 | 含义与约束 |
| :--- | :--- |
| **Station / 公共电台** | 唯一全站共享节目流；不存在频道或私人电台选择。 |
| **Now / `StationNow`** | `GET /v1/station/now` 响应：当前曲目、起止时间、当前偏移、`schedule_version`、下一首。 |
| **Live offset** | 由服务端时间与曲目开始时间推导的当前播放秒数；客户端用单调时钟本地推进并周期校正。 |
| **Schedule version** | 节目表版本号。当前曲目播放中即使轮询到更大版本，也不提前切歌，只在边界应用。 |
| **Track** | AI 生成音乐资产：id、序号、标题、caption、时长、AI 标记、audio_path 等。 |
| **Library / Songbook** | 可浏览、搜索的可用曲库；不等于当前播放队列。 |
| **Request / SongRequest** | 文字请求或 track-id 直接请求；`outcome` 为 `library_match` / `queued` / `no_match`。 |
| **Queue placement** | `queue_position` / `eta_seconds`，服务端按当前节目表给出的 upcoming 位置与预计开始时间；可能随重排变化。 |
| **候选（`similar_tracks`）** | `no_match` 时最多 3 条相近的真实曲目；必须用户单独点 `Request` 才排队，绝不自动排队。 |
| **Guest pass** | 点歌/举报限流用的 30 天随机凭证，不含姓名邮箱。Native 存 Keychain/Android Keystore，Web 存 HttpOnly cookie `ai_radio_guest`；不是账号。 |
| **Liked / Recent** | 仅本设备。Liked 为手动爱心；Recent 是在实际连续播放达到阈值后自动记入，最多 20 条、新到旧、按 id 去重。 |
| **Fallback / Backup playlist** | 直播失联时的备用时间线：按 manifest 的时钟循环播放，每 15 秒尝试恢复直播，并明示备份状态。 |
| **On Air** | Native 第一 tab／直播主页。 |
| **Share landing** | Web `/?track=<uuid>` 页面，通过 `GET /v1/tracks/:id` 读取公开元数据；下播后仍可解析。 |
| **Report** | 用户提交的曲目举报；6 选 1 原因、详情可选；不展示举报人身份。 |
| **Maintenance / Update gate** | 服务端驱动的全屏门；自动解除，Native 自动重新接线。 |

## 5. 功能需求（可验收行为）

完整状态、文案与边界见 [interaction-spec.md](./interaction-spec.md)。

| 编号 | 需求 | 现状与证据 |
| :--- | :--- | :--- |
| FR-01 | 启动先解析 bootstrap、配置与门控；维护/版本门优先于 Welcome；门自动解除后回电台。 | 已实现：`launch_shell.dart:163-260`、`launch_flags.dart:839-949`。 |
| FR-02 | 首次 Welcome 展示品牌、定位、AI 披露、`Start listening`、`No account needed · No name or email required`、法律链接、`18+ only`；**无** 18+ 复选框。 | 已实现：`launch_shell.dart:622-752`；`launch_shell_test.dart`。 |
| FR-03 | 点 `Start listening` 同一次手势开始加载直播；Native 记住 Welcome，下次直接进入 On Air；Web 每次载入仍点一次 `Start listening`。 | 已实现：`launch_shell.dart:99-113`；Web `RadioRoom.tsx:195-208`。 |
| FR-04 | 直播：`GET /v1/station/now` → 按当前 offset 加载音频 → 播放；进度只读并随单调时钟推进；15s 轮询不打断当前歌，只在边界应用新表。 | 已实现：`timeline_controller.dart:596-916`、`timeline_math.dart:170-207`。 |
| FR-05 | 暂停仅本设备；恢复必须 fetch 最新 `now` 并 seek 到当前直播偏移；没有 seek / skip / 上一首。 | 已实现：`timeline_controller.dart:1451-1553`、`radio_audio_handler.dart:89-98`。 |
| FR-06 | 直播失败先有限重连，再进 Backup playlist；恢复直播后自动切回；备份也失败才 `Off air`。 | 已实现：`timeline_controller.dart:596-667`、`1003-1368`。 |
| FR-07 | Request：1–300 字符自由文本；无账户可用；成功显示匹配曲目与队列位次/ETA（若有）；无匹配显示最多 3 个候选且需用户点选；错误有明确说明。 | 已实现：`launch_request_view.dart:95-342`、`launch_api.dart:764-819`、`launch-request.service.ts:423-604`。 |
| FR-08 | 点歌/候选/曲库行请求均带 `Idempotency-Key`；guest token 惰性申请、过期/401 后刷新重试；不持久化账号资料。 | 已实现：`guest_session.dart:157-255`、`launch_request_view.dart:107-130`、`launch_library_view.dart:224-295`。 |
| FR-09 | Library：Songbook 搜索（服务端语义匹配）、分页 30、刷新、空/错/加载态；`Songbook` / `Liked` / `Recent` 三书架；本地书架明示 `saved on this device only`。 | 已实现：`launch_library_view.dart`；`launch-request.service.ts:867-946`。 |
| FR-10 | 每行有 `Request`、爱心、More→`Report`；非预览播放。`track_id` 进入同一公平 next-slot 路径；成功后显示服务端返回的位次/ETA。 | 已实现：`launch_library_view.dart:224-345`、`launch-request.service.ts:485-515`。 |
| FR-11 | Liked/Recent 仅存本设备；Recent 最多 20、去重、新到旧；实际连续播放达到阈值才记入（Native 5s、Web 3s）；不写后端。 | 已实现：`local_library.dart:11-17`、`290-324`；Web `RadioRoom.tsx:34-36`、`183-190`。 |
| FR-12 | 睡眠定时 15/30/60（debug 45s）；显示 `Sleep timer · MM:SS` 与取消；最后 30s 线性淡出；到点暂停且不自动重连；手动播放恢复全音量并重取直播；取消恢复音量。 | 已实现：`launch_sleep_timer_sheet.dart:11-169`、`timeline_controller.dart:466-571`、`1479-1553`；`timeline_sleep_timer_test.dart`。 |
| FR-13 | 分享当前曲目/请求结果：`webOrigin` + `/?track=<uuid>`；Native 调 OS 分享；Web 用 Web Share 或复制链接；失败有可见反馈。 | 已实现：`launch_links.dart:7-48`、`launch_on_air_view.dart:37-71`、`web/src/launch/share.ts`。 |
| FR-14 | 分享落地：`/?track=<uuid>` 调 `/v1/tracks/:id`；显示标题/caption/时长/声线（如可读）、AI 标注、是否 On air；`Listen live`；下播仍可解析；下架/不可用明确失败。 | 已实现：`TrackLanding.tsx`、`launch-request.service.ts:948-970`。 |
| FR-15 | Settings：AI 告知、Privacy、Terms、Support 邮箱、Version、Language 选择（10 种语言）；无 ops 术语、无账号；法律页为全屏英文阅读页并显示本地化提示。 | 已实现：`launch_settings_sheet.dart`、`launch_language_sheet.dart`、`launch_legal_page.dart`；`launch_localization_test.dart`。 |
| FR-16 | 举报：On Air More 或 Library 行 More 进入；6 个原因无预选；详情 ≤1000；成功后显示参考号；失败留在表单。 | 已实现：`launch_report_sheet.dart`、`launch_shell_test.dart`。 |
| FR-17 | 维护门显示配置消息；版本门显示版本并可点商店链接（仅 URL 非空）或邮件支持；都有 `Check again`；自动解除/重试后回电台。 | 已实现：`launch_shell.dart:854-1016`。 |
| FR-18 | 配置/bootstrap 缓存、离线安全默认与 fallback；回前台刷新配置；播放错误/门控变化触发静默配置刷新。 | 已实现：`launch_bootstrap.dart:446-488`、`launch_flags.dart:839-949`、`launch_shell.dart:163-186`。 |
| FR-19 | 后台/系统媒体：Android 前台服务、iOS audio 后台模式；Now Playing 显示标题、caption、时长、来源；仅 Play/Pause（无 seek/skip）；缓冲/重连保持播放意图但暂停后不自动重启；中断不自动恢复。 | 已实现：`main.dart:24-45`、`radio_audio_handler.dart`、`just_audio_timeline_port.dart:240-271`；真机边界见 `9`。 |
| FR-20 | 不显示在线人数、无广告、无 analytics SDK；无生成队列；界面支持十种语言（见 FR-15）。 | 代码搜索与 `3.3`。 |

## 6. 信息架构（摘要）

- **Native App**：Splash → 门（维护/更新，如有）→ Welcome（首次）→ 主壳：顶栏 `Midnight FM` + Settings，底部 3 tabs：`On Air`、`Request`、`Library`（`library_browse` 关闭时隐藏 Library）。另有 More sheet、Sleep timer sheet、Settings sheet、Report sheet、全屏法律页。详见 [interaction-spec.md](./interaction-spec.md)。
- **Web**：同一套单站体验，但 Welcome / On Air 是主舞台；Request、Library、Settings 以侧边 drawer 打开；`?track=` 是独立落地页；`/privacy`、`/terms` 是独立路由。**Web 没有原生那样的 3 个底部 tab。** 这是 lean-launch 实现差异。
- 三个顶层领域为 **On Air / Request / Library**；Settings、Sleep、Report、Legal 是模态/次级页，不是第四主 tab。

## 7. 非功能需求与实现边界

仅列有代码或测试依据的约束；没有量化承诺的写 TBD，不编造 SLA。

| 维度 | lean-launch 实现/要求 | 证据 |
| :--- | :--- | :--- |
| 启动超时 | Bootstrap 获取超时 2800ms；失败回退到上次有效缓存，再无则内置 fallback（使用当前环境 origin）。 | `launch_bootstrap.dart:16`、`446-488`。 |
| 直播时延预算 | `/v1/station/now` 超时 2600ms；用 RTT/2 估计服务器时钟中点，之后按本地单调时钟推进并周期 re-anchor。 | `launch_api.dart:665-672`、`timeline_math.dart:40-68`。 |
| 同步节奏 | now 轮询 15s；ticker 250ms；卡顿检测 7000ms（仅前台）；首次轮询失败 900ms 重试；连接最多 2 次；边界最多 3 次 fresh-now。 | `timeline_controller.dart:236-243` 及对应方法。 |
| 备用播放 | Fallback manifest 顺序：内存 → SharedPreferences → 网络（2800ms 超时）；按服务端时钟在循环表中定位；每 15s 试恢复 live。 | `timeline_controller.dart:1040-1237`、`timeline_math.dart:271-376`。 |
| 配置 TTL | 服务端 `ttl_sec = 60`；客户端有效刷新不低于 60s；退避带 20% 抖动；失败保留上一份有效配置。 | `launch-config.ts:126`、`launch_flags.dart:666-700`、`839-949`。 |
| 可用性 / SLA | **TBD**。没有产品级 uptime、并发、P95 延迟目标或容量承诺。 | — |
| 数据与隐私 | 无账号；guest token 30 天（Native Keychain/Keystore；Web HttpOnly cookie）；请求文本 ≤300、举报详情 ≤1000 被保存；限流用带密钥的 IP 日哈希；Liked/Recent 仅本设备，随卸载/清站点数据消失。 | `guest_session.dart`、`guest-token.ts:4`、`launch-validation.ts`、法律正文。 |
| 内容合规 | 18+ only；AI-generated 披露；提交文本先过内容过滤（CSAM/性暴力、自残指导、暴力/恐怖、仇恨、真人歌手模仿等词表）。 | `content-filter.ts`、`launch_legal_page.dart:44-131`。 |
| 无障碍（设计意图） | 关键控件有显式语义标签；进度播报为 `Live progress` 而非 seek；触控目标多用 44×44；Web 进度用 `role="progressbar"` 与 live value text。**无完整 WCAG 审计；TBD。** | 各视图 Semantics；`RadioRoom.tsx:339-356`。 |
| 本地化 | 十种语言，英文默认；Settings 语言选择、本地持久化、`?lang=`；阿拉伯语 RTL；法律正文保持英文并有提示。 | `launch/i18n.tsx`、`app/lib/src/i18n/`、catalog 测试。 |
| 遥测 | launch 客户端代码未发现 analytics/telemetry SDK 调用；法律页声明不出售数据、无跨上下文广告追踪。无独立合规认证。 | 静态搜索；法律文本。 |

## 8. 内容、AI 与政策（摘要）

- 所有曲目都来自 AI 生成曲库；Welcome、On Air、Request、Library、Settings、落地页均披露。详见 [content-and-policy.md](./content-and-policy.md)。
- 18+ 要求出现在 Welcome 脚注与法律页，不做阻塞复选框或年龄验证；商店/地区年龄分级合规为开放项（`11`）。
- 点歌文字会被服务端保存并可进入公共节目；Web Request drawer 与 Native Request 输入框上方均提示可能公开广播、不要填写个人信息。
- 报告由服务端保存为 `received`；运营可通过内部受保护的下架接口处理，客户端没有审核后台。下架曲目从 station now、曲库、请求匹配、分享元数据与 CDN 排除。
- 非 AI 的人工策展/用户投稿内容不在 lean-launch 发布。

## 9. 验证状态与已知未验证项（截至 2026-12-19）

**已有自动测试/代码覆盖（不声称真机实听）**：Welcome/单次点击开始/再次进入/暂停后恢复 live/只读进度/静音/分享 URL/爱心/睡眠入口/举报/Settings/维护与更新门/fallback（`app/test/features/launch/launch_shell_test.dart`）；时间线边界、轮询、fallback、sleep、后台假卡顿、audio handler 不变量与 artwork 缓存（`app/test/core/launch/*`、`app/test/core/audio/*`）；请求/曲库/本地库/自动同步（`launch_request_library_test.dart`、`local_library_test.dart`、`launch_auto_sync_test.dart`）；Web 对应测试在 `web/src/launch/*.test.*`。

**已观察但未完全验证（不得宣称已通过）**：

- **Android 系统媒体按键（已修复，2026-12-19）**：原 `audioplayers` 的 MediaPlayer/setPlaybackParams 路径已换成 `just_audio`/Media3；Pixel 8 / Android 17 真机记录到 `AudioPlaybackConfiguration ... state:started`、`Media button session is com.midnightfm.ai_radio`，`cmd media_session dispatch pause/play` 与 `KEYCODE_MEDIA_PLAY_PAUSE` 均可暂停/恢复，FGS 与 wake lock 在跨曲边界后保持。见 2026-12-19 内部设备验证记录（未随仓库分发）；实体有线耳机与蓝牙按键仍需人工验证。
- 睡眠定时**真实 15 分钟到期**未做真机等待验证（已有假时钟单测）。
- 实际出声/音量/音质、物理耳机/蓝牙按键、来电/静音/路由切换、iOS 实体机锁屏控制中心，未完整验证。
- 最终重建后的 Recent、完整 UI 冒烟、生产部署（R2/HTTPS/商店 URL）未验证。
- iOS 模拟器不渲染锁屏 Now Playing 控件；只验证了元数据写入日志。

## 10. 发布验收 / Definition of Done

发布签字前逐项满足；每项都要有命令/测试/设备结果记录（本文件不是验收报告）。

- [ ] 首次启动（无缓存）：Splash → Welcome；可见 `AI-generated music`、`Start listening`、`No account needed · No name or email required`、`18+ only`、Privacy/Terms；没有年龄勾选框；点一次即加载直播。
- [ ] 已有 Welcome 确认时 Native 直接进 On Air 并自动播放；Web 每次打开仍一键 `Start listening` 且不需登录。
- [ ] 直播状态可读：标题、caption、AI 标注、只读进度、时间、源码状态（Live / Paused / Backup playlist / Reconnecting… / Off air）与文案正确；没有 seek、skip、上一首、队列页、歌词、下载、人数。
- [ ] 暂停只停本设备、进度冻结、显示 `Play rejoins the live station.`；再次播放发 fresh `/v1/station/now` 按当前 offset 加入；跨边界则新曲目生效。
- [ ] 边界/版本：同曲目 mid-track 的 `schedule_version` 不重启音频；边界先 pendingNow，否则最多 3 次 fresh-now；失败转 backup 并明示。
- [ ] Fallback：两次连接失败或两次轮询失败进入备份（`Backup playlist` + notice）；按 manifest 时钟循环；每 15s 或回前台尝试 live；都不可用才 `The signal is quiet.` + `Off air`，`Try again` 可用。
- [ ] 睡眠：15/30/60（debug 45s）；显示 `Sleep timer · MM:SS`；最后 30s 淡出；到点暂停且不自动拉流/恢复；手动 Play 重取 now、恢复全音量；`Cancel timer`/`Cancel` 可用；后台/锁屏同语义。
- [ ] 点歌：300 限制；空/超长禁用；loading 防重复；网络错误保留同 idempotency key 重试；成功后 position/ETA 来自真实响应；`library_match` 标题与 degraded 原因相符；`no_match` 不自动排队，最多 3 候选，点选 `track_id` 后更新；限流/内容过滤/功能关闭错误对应副本。
- [ ] Library：三个书架；搜索防抖 320ms、空/无结果/错误/重试/分页可用；每行 `Request` 的 busy、成功、`TRACK_NOT_FOUND`、限流、网络/服务器错误正确；爱心持久化；Report 只在 More；无预听/立即播放。
- [ ] Liked/Recent：仅本设备；Recent 达阈值后进入、去重、新到旧、≤20；卸载/清除后消失；UI 明示 `saved on this device only`；损坏数据不崩溃。
- [ ] 分享：On Air/请求结果地址 `webOrigin/?track=<uuid>`；caption 空/非空时文案正确；Web Share 失败/Abort 的 fallback 与提示正确；落地页下播后仍可解析、显示 On air now、`Listen live` 进入直播。
- [ ] 举报：6 原因无预选；详情选填 ≤1000；失败留表单；成功显示参考号；`report_button` 关闭时入口消失；未选原因不可提交。
- [ ] Settings/Legal：AI 告知、Privacy、Terms、支持邮箱、Version 与 Language 选择；可返回；无账号/调试入口。
- [ ] 维护/更新门：消息与配置相符；清除后自动回直播；低于最低支持版本被挡住；仅 URL 非空显示商店按钮；`Check again` 与邮件可用。
- [ ] 配置/离线：冷启动用缓存；失败退避不闪 loading；回前台立即刷新；bootstrap/config 失败不崩溃、不开高成本能力。
- [ ] 媒体/后台：Now Playing metadata 与当前曲目/来源同步；Remote Play/Pause 走 strict-live；seek/skip 被忽略；缓冲/重连保持播放意图；暂停/睡眠到期后任何回调都不能自动开播；真机验证通过（Pixel 8 / Android 17 的媒体键、FGS、wake lock 已有 2026-12-19 记录；实体耳机/蓝牙与物理 iPhone 仍为人工未验证项）。
- [ ] 无 analytics SDK；无假在线人数；无已退役入口。
- [ ] 文档一致性：`max_per_token_per_day` 的契约/实际行为一致（见 `11`）。

## 11. 已知缺口与建议开放问题

> 这些是 lean-launch 实现的边界，不是已实现功能。不要写进对外能力宣传。

**P0 / 发布门**

1. **已关闭（2026-12-19）**：Android 系统媒体按键路由已随 just_audio/Media3 迁移修复并在 Pixel 8 上通过 ADB dispatch 与 KEYCODE_MEDIA_PLAY_PAUSE 复验；实体耳机 / 蓝牙键仍是人工未验证项。见 2026-12-19 内部设备验证记录（未随仓库分发）。
2. 真机睡眠 15 分钟到期、实际可听输出、物理耳机/蓝牙/来电中断、iOS 实体机锁屏控制，需要人工验证后才可对外宣称。

**产品与文案不一致**

3. **Web 与 Native 信息架构/细节不一致**：Native 是 3 tabs + modal sheets；Web 是 On Air 主舞台 + Request/Library/Settings drawer、无底部 tabs。Native 记住 Welcome，Web 不记住。Native Recent 阈值 5s，Web 3s。Web Request 保留可选 `More options`（Style or voice / Language / Length）与不同快捷想法；Native Request 只有 prompt。Web 有音量滑杆，Native 只有 mute。Web Settings/Legal 文案与版本显示方式不同。需要决定统一，或长期标注平台差异。
4. **Request 公开广播提醒**：Native 在启用 Request 时于输入框上方显示 `Your request may shape the public broadcast. Please don't include personal details.`；Web drawer 保留自身提示。后续改文案时两处要同步审查。
5. **已关闭（2026-12-19）**：旧 host/voice 措辞已清理。Settings 与 Legal 只描述 AI 生成的音乐、歌词与字幕，并明确本版本不提供 voice call-in 或麦克风录音、不请求麦克风访问。
6. **版本号硬编码**：Native Settings 显示 `Version 1.0.0 (1)`，来自 `launchAppVersion` 常量而非构建号；发布前对齐。
7. **曲库内容/语义检索**：当前是词表 + 受控标签 + 同义词打分（`library-match.ts`），不是 embedding；Library total 可能很大；曲库含多语言演唱与旧元数据；无人工听审、无歌词/来源说明。需要团队做抽听、标签清理、阈值管理和旧曲去留决策。
8. **`text_song_request.max_per_token_per_day` 未消费**：默认 5 只是配置字段；当前还看到 per-IP 请求限流 20/日。要么实现 per-guest 计数并补错误文案，要么删字段。
9. **举报/审核**：无用户可见审核台；服务端 `launch_reports` 停在 `received`；内部下架接口存在但无流程/SLA 说明。API 支持 `request_id` 举报，但 lean-launch UI 只传 `track_id`。需要明确谁审、多久处理、理由与恢复。
10. **音乐封面**：Now Playing 用本地 3 张按 track id 确定性选出的氛围图（`selectMediaArtName`）；API 无 per-track artwork 字段，不是真实封面。
11. **无歌词 / 无队列页 / 无在线人数 / 无社交**：均为已知产品缺口；「Up next」只有标题。
12. **年龄/儿童合规**：18+ 仅脚注与法律文本、无实际年龄验证；目标地区商店分级与隐私合规需法务确认。
13. **本地库局部显示**：从 On Air 收藏/最近写入的 `SavedTrack` 无 `trackNo`，UI 仍会拼出 `#0`（`launch_library_view.dart` 用 `track.trackNo`；`SavedTrack.fromTimeline` 未提供）。需隐藏无序号行或补全 metadata。
14. **无障碍与性能指标**：没有完整 WCAG 审计，没有性能/延迟/容量 SLA。需单独定义，不在当前 PRD 编造。

## 12. 证据索引

- 入口与主壳：`app/lib/main.dart`、`app/lib/src/app/launch_radio_app.dart`、`app/lib/src/features/launch/launch_shell.dart`
- 直播时序：`app/lib/src/core/launch/timeline_controller.dart`、`timeline_math.dart`、`just_audio_timeline_port.dart`
- Flags / bootstrap / API：`launch_flags.dart`、`launch_bootstrap.dart`、`launch_api.dart`
- Local library：`local_library.dart`、`guest_session.dart`、`launch_links.dart`
- 界面：`launch_on_air_view.dart`、`launch_request_view.dart`、`launch_library_view.dart`、`launch_sleep_timer_sheet.dart`、`launch_settings_sheet.dart`、`launch_report_sheet.dart`、`launch_legal_page.dart`
- 系统媒体：`app/lib/src/core/audio/radio_audio_handler.dart`、`app/lib/main.dart`
- Web launch：`web/src/launch/LaunchApp.tsx`、`RadioRoom.tsx`、`RequestDrawer.tsx`、`LibraryDrawer.tsx`、`TrackLanding.tsx`、`useTimelinePlayer.ts`、`share.ts`、`flags.ts`
- 服务端：`service/src/modules/launch/launch-config.ts`、`launch-public.controller.ts`、`launch-request.service.ts`、`launch-timeline.service.ts`、`launch-outcome.ts`、`launch-validation.ts`、`content-filter.ts`
- 测试：`app/test/features/launch/*`、`app/test/core/launch/*`、`app/test/core/audio/*`、`app/integration_test/launch_e2e_test.dart`、`web/src/launch/*.test.*`
- 未决事项以本文 §11 为准；历史工作记录未随仓库分发，不作为正式文档依据。
