# Midnight FM 内容与政策（当前 lean launch）

| 项目 | 值 |
| :--- | :--- |
| 文档状态 | **Current**；截止 2026-12-19（America/Los_Angeles） |
| 适用 | Native Flutter launch、Web launch、launch v1 API |
| 相关 | [PRD](./prd.md) · [交互规范](./interaction-spec.md) |

本文记录当前已实现的 AI 披露、内容来源与质量、用户输入规则、举报/下架、数据与隐私边界。**未实现的能力不得当作承诺**；不确定处明确写 TBD。

## 1. 内容来源与定位

- Midnight FM 的曲目是 **AI 生成的音乐**。Wave 1 lean-launch 发布使用已生成曲库（Songbook）轮播；没有真人主播或实时来电，人声（如有）是合成人声。
- 每首曲目的服务端 `is_ai_generated` 字段在 API 中输出；`GET /v1/station/now` 的 `track.is_ai_generated` 为 true（`launch-timeline.service.ts:389-408`）。客户端也默认 `isAiGenerated = true`。
- 当前默认 `live_song_generation.enabled = false`：文字请求只做曲库语义匹配；不会现场生成新歌。`queued` 的 UI/接口分支仍在，但不属于当前默认路径。
- **质量现状（重要缺口）**：曲库元数据是自动生成的 title/caption/tag，语义检索是受控词表 + 同义词 + 词重合打分，不是 embedding；无人工听审；库中含多语言演唱、旧标签与模板句式。2026-12-19 的内部运行态盘点（未随仓库分发）曾记录 599 首（99 旧 + 500 新），其中不少曲目语言为中文。该数量是运行时数据，不是产品承诺。
- 当前的音乐封面是客户端本地 3 张氛围图，按 track id 确定性选择为 Now Playing artwork（`selectMediaArtName`，`radio_audio_handler.dart:12-26`）；API 没有 per-track artwork 或歌词字段。无歌词页面、无来源说明页面。
- 当前没有 UGC 音频上传、人工编辑推荐池、付费内容或广告。

## 2. AI 披露（必须保持，文案须与代码一致）

AI 披露必须在实际路径里可见，不能只放在设置深处。当前文案：

| 位置 | 文案 | 代码 |
| :--- | :--- | :--- |
| Welcome | `AI-generated music` | `launch_shell.dart:675-683` |
| On Air | `AI-generated music` | `launch_on_air_view.dart:224-233` |
| Request | `AI-generated music` | `launch_request_view.dart:412-418` |
| Library | `Every song here is made with AI.` | `launch_library_view.dart:372-378` |
| Settings（Native） | `Every song you hear is created with artificial intelligence. It may surprise you or be inaccurate — enjoy it as entertainment.` | `launch_settings_sheet.dart:96-104` |
| 分享落地 | `AI-generated music` | `TrackLanding.tsx:109` |
| Settings（Web） | `Every song and every lyric on Midnight FM is made with AI.` | `SettingsDrawer.tsx:25-28` |

规则：

- 不在同一屏重复堆叠多个 AI 标签（每个主画面一处）。
- 任何新页面/新内容卡片必须说明 AI 属性；不得宣称真人演唱、真人主播或「现场创作」。
- 法律页与 Settings 只描述 lean-launch 发布：没有真人主播或实时来电，人声（如有）是合成人声；`launch_legal_page.dart` 与 `LegalPage.tsx` 明确本版本不提供 voice call-in 或麦克风录音，App 不请求麦克风访问。

## 3. 年龄与可接受使用

- **18+ only**：Welcome 脚注可见 `18+ only`（`launch_shell.dart:731-739`）；法律页 Privacy 有 `18+ only` 章节、Terms 的 `Eligibility` 明确需满 18 岁。**没有**阻塞式年龄勾选框或身份验证（按产品决定移除 checkbox，仅保留告知）——见 PRD §11，商店分级需法务确认。
- 用户提交文字给公共节目，不保证私密。法律条款写明不得提交违法、仇恨、骚扰、露骨色情、暴力、误导、侵权或他人隐私信息；服务可过滤、拒绝、缩短或移除请求，并有每日限额（Terms `Your requests`）。
- 请求文字最多 **300 字符**（客户端与服务端都校验，`launch_request_view.dart:455-484`、`launch-validation.ts:74-83`）。空白被 trim 后视为空。
- 为避免生成滥用，服务端有内容过滤：检测涉及未成年人的性内容、性暴力、自残/自杀指导、暴力/恐怖主义/武器指导、仇恨/极端主义、真实歌手模仿/声音克隆等词表（中英混合，含艺人名）；命中返回 422 `CONTENT_FILTERED`（`content-filter.ts`）。该过滤是词表子串/边界匹配，**不是完整语义审核**；不命中不代表内容被人工放行。
- 请求匹配结果中的匹配/候选都来自真实曲目；不自动用随机歌替换请求。

## 4. 请求、匹配与生成（内容层面）

| outcome | 内容含义 | 用户看到 |
| :--- | :--- | :--- |
| `library_match` | 按受控语义匹配到曲库曲目；服务端把它放入这个公共节目「下一个可用时段」 | 标题、caption、队列位置/ETA；`degraded` 时附加原因（如 "New songs aren't being made right now, so we picked the closest match from the library."） |
| `no_match` | 没找到可接受匹配；不调度随机歌 | `No match for that one yet.` + 最多 3 条 `similar_tracks`；用户须点 `Request` 才提交 `track_id` |
| `queued` | 仅当实时生成开启且通过 quota/worker/queue 门槛（当前默认关闭） | `Your song is in the studio.` 等文案（Native 保留该分支） |

- 匹配会排除最近 8 首与已在 upcoming 的曲目，优先未排程曲目；用户发请求后可得到排队位次和 ETA，但节目表可能重排（`launch-request.service.ts:517-540`、`launch-timeline.service.ts:474-518`）。
- `degraded` 原因有：配额耗尽、已有生成、队列满、关闭实时生成、worker 离线、kill switch 等（`launch-outcome.ts:23-63`）。前端将其翻译成用户可读原因，不展示原始 code。
- 「实时生成」的现有法律/文案提及（例如 Terms 的 create、`live_song_generation` flag）在当前默认下不可达。不要把生成队列、进度、等待策略写成当前行为。

## 5. 举报与内容运营

### 5.1 用户侧（已实现）

- 入口：On Air More → `Report this track`；Library 行 More → `Report`。只在 `report_button.enabled` 为 true 时显示。
- 必须选择 **6 个原因之一**（无预选）：`Copyright infringement`、`Sexual content`、`Hate or harassment`、`Violence or threats`、`Misinformation`、`Something else`。
- 详情选填，≤1000 字符；提示 `Tell us what's wrong — including if this imitates a real artist or person.`
- 提交 POST `/v1/report`；服务端返回 `{id, status: received, created_at}`。成功文案：`Thanks — we'll take a look.` / `If it breaks our rules, we'll remove it from the station.` / `Ref. {id 前 8 位}`。
- 限流：每 IP 每日 20 次（`launch-counters.ts:3`）；客户端显示 `Too many reports from this connection today. Please try again tomorrow.`。
- 当前 Native UI 只发送 `track_id`。API 也接受 `request_id`（二选一或都填，校验见 `launch-validation.ts:170-210`），但 launch 中没有举报请求的入口；这是已知缺口。
- 举报可以不带 guest token（服务端 `optionalGuest`）；带 token 时记 `guest_token_id`。不显示举报者身份。

### 5.2 服务端与运营（已实现部分）

- 报告存 `launch_reports`，初始 `status = 'received'`（`launch-request.service.ts:825-865`）。没有自动下架。
- 内部（受 token 保护的 `/internal/v1/launch/takedown`）支持 `action: take_down | restore` 与可选 `reason`（≤500）。这是运维接口，不是面向用户的审核后台。
- 下架后：`/v1/station/now` 的下一个计划排除该 track；曲库/搜索/匹配/`/v1/tracks/:id` 过滤；CDN 返回也会检查 `launch_track_takedowns`（`launch-timeline.service.ts`、`launch-request.service.ts`、`launch-cdn.controller.ts`）。已开始播放的当前段与重排策略需由内部逻辑处理（不保证立刻切断正在播的段）。
- 未实现的可视化审核台、处理 SLA、申诉流程、审核人权限模型：**TBD**。举报成功文案承诺 "we'll remove it from the station" 的是运营后的可能结果，不表示自动下架。
- 内部还提供 flags/reschedule/status 等接口；用户永远看不到这些术语。

## 6. 数据与隐私（据 lean-launch 实现与法律文本）

| 数据 | 收集/保存 | 位置/期限 |
| :--- | :--- | :--- |
| 请求文本 prompt | 用户提交时保存（trim；最多 300） + outcome/status/timestamps + request id | 服务端数据库；未来匹配/公开节目可见；法律说明「可能公开播出」 |
| 可选请求字段 | Web `More options`（style/language/length）可能随请求存；Native 不发送 | 服务端；当前默认只做匹配不生成 |
| 举报 | reason、可选 details（≤1000）、track_id 或 request_id、guest token id | 服务端 `launch_reports`；直到审核所需 |
| Guest pass | 随机签名 token，30 天；不含姓名/邮箱。Native Keychain/Keystore（备选内存）；Web HttpOnly cookie `ai_radio_guest` | 设备侧；过期或 401 重发；法律称可用 email 请求访问/纠正/删除 |
| 限流 | 以带 secret 的 HMAC(IP, scope, UTC 日) 为键的日计数；不是明文 IP | 服务端；日计数当日有效；另有普通技术日志（IP/UA/时间戳等） |
| Liked / Recent | 曲目快照、id 等；只本设备，不发后端 | Native SharedPreferences；Web localStorage；Recent ≤20；卸载/清除即消失 |
| 配置缓存 | bootstrap、flags、fallback manifest | 本设备；不是账号数据；可清 |
| 分享 | 生成 `?track=<uuid>` 链接；未独立记录分享点击 | 无后端分享记录 |
| Presence | **不收集/不显示在线人数**；没有 analytics SDK 调用 | — |

- 法律承诺：不出售个人信息、不用于跨上下文行为广告；基础设施供应商处理数据；数据权利联系 `{supportEmail}`（默认 `radio-support@lodejs.org`）。见 `launch_legal_page.dart` / `LegalPage.tsx`。
- 当前客户端代码未发现 analytics/telemetry SDK；这来自静态核查，不是法律认证。
- 分享落地 `/v1/tracks/:id` 只返回公开 track 元数据，**不返回他人的请求 prompt**（`launch-request.service.ts:948-970`）。
- 用户清空本地存储/卸载会删除 Liked/Recent/本地 guest token；服务端历史请求/举报不会因此自动删除（法律称可 email 请求）。这是隐私文本与客户端能力的边界。

## 7. 内容质量与编辑治理（当前缺口 / 建议）

这些是**建议或开放问题**，不是已实现能力：

1. **人工听审**：随机抽听 50–100 首，按曲风/唱腔/声线/开头质量淘汰；保留评分表。当前无此流程/字段。
2. **元数据一致性**：清理旧标签（如 `ace-music`）、重复 energy 维度、模板化 caption；核对 language/vocal_style 与真实演唱。
3. **语义检索**：当前词表/同义词方案对复杂表达有限；Library total 可能过大。考虑 embedding + BM25、阈值/分档（"Best match"）、给出 30–50 条真实英文请求回归集。当前均未实现。
4. **编辑控制**：没有人工队列排序/插播/审核台；只有内部 reschedule/takedown 与 flags，运营 SOP、权限和审计缺失。计划中的排队与紧急下架需补充操作规范。
5. **内容语言**：UI 已支持十种语言，但曲库包含多语言演唱；需决定海外站是否只保留英文/纯音乐，或明示标签/筛选。UI 没有语言/纯音乐筛选控件（虽 API 有 `language` 字段）。
6. **可发现性**：没有歌词、曲目来源、作者/制作信息页或封面数据；只有 title/caption/tags 与本地氛围图。若要长期运营，建议补单曲详情与来源说明，并考虑分享落地加 "Request it again"（未实现）。
7. **安全审核**：内容过滤是有限词表；无模型审核/人工复审。需要确定在实时生成如果重新开启前的审核与投诉响应流程。
8. **法律一致性**：Web 与 Native 的隐私政策/条款正文仍是两套写法；修改其中一套时必须同步审查另一套，见 PRD §11。

## 8. 证据索引

`app/lib/src/features/launch/launch_shell.dart`、`launch_on_air_view.dart`、`launch_request_view.dart`、`launch_library_view.dart`、`launch_settings_sheet.dart`、`launch_report_sheet.dart`、`launch_legal_page.dart`、`app/lib/src/core/launch/timeline_controller.dart`、`local_library.dart`、`guest_session.dart`；`web/src/launch/TrackLanding.tsx`、`SettingsDrawer.tsx`、`LegalPage.tsx`、`RequestDrawer.tsx`；`service/src/modules/launch/content-filter.ts`、`launch-validation.ts`、`launch-request.service.ts`、`launch-outcome.ts`、`launch-config.ts`、`launch-internal.controller.ts`、`launch-counters.ts`、`guest-token.ts`。历史审计工作记录未随仓库分发，不作为正式规范依据。
