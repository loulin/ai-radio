# 曲目标题与可选歌词生成架构规范

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 **AI Radio** 的曲目短标题与按需歌词生成模块（`TrackCopyGenerator`）的边界、随机化策略、校验与降级规则、内部协议契约和上线配置。

## 1. 设计目标与核心边界

在没有独立文案生成链路时，音频 Worker 会直接截取点歌描述前缀作为曲目标题（`prompt[:24]`），导致同一时段自动选曲的标题高度重复，且在移动端与 Web 端封面区出现生硬截断。

本模块在音频生成前生成短标题，并在显式开启后为用户点歌生成可选歌词：

1. **模型接入限定**：通过 OpenAI 兼容 HTTP 接口的公共子集（`POST /v1/chat/completions`，可选 `GET /models`）接入文本模型。`response_format`、`seed`、`reasoning_effort`、`chat_template_kwargs` 等扩展参数并非所有兼容服务都接受，启用前必须按目标服务逐项验证，不承诺任意 OpenAI 兼容服务开箱可用。
2. **耗时有界、失败降级**：文本生成位于音频生成之前，会带来一段受总预算约束的串行耗时。生成器在连续失败时熔断；模型未启用、超时、返回非法 JSON 或服务不可达时使用确定性兜底标题，音频生成仍继续。文本失败不会导致点歌失败，但已消耗的时间不会回退。
3. **自动电台不生成歌词**：`source_type = "autofill"` 只生成（或兜底）短标题，不生成、不注入歌词。这不等于强制纯器乐：是否带人声仍由既有预设、请求字段与 `vocal_style` 决定，本模块不修改它们。
4. **用户点歌按需生成**：仅当听众主动点歌（`voice` / `text` / `regenerate`）、未填歌词、语言不是 `instrumental`，且文本模型已启用并显式选择 `requested_random` 或 `requested_only` 时，才按策略生成短歌词；听众手写歌词始终原样保留。

## 2. 系统链路

```text
Control Plane (NestJS)
  POST /internal/v1/workers/lease-next
  返回 task: { id, source_type, prompt, lyrics, vocal_style, language, target_duration_sec, recent_titles[<=20] }
        │
        ▼
Media Worker (Python) — ACEMusicWorkerLoop._process_task
  1. TrackCopyGenerator.generate(task)
     ├─ 从 24 个意象锚点的无放回 deck 取 1 个（耗尽重洗）；轮换标题句式；从 recent_titles 提取高频实字
     ├─ 在总预算内调用文本模型（JSON 输出、单次 HTTP 超时；连续失败熔断）
     ├─ 清洗、按语言规则校验并与 recent_titles 去重；全废时在剩余预算内重试 1 次
     ├─ 按歌词模式决定是否生成可选歌词（autofill / instrumental / 已有用户歌词跳过）
     └─ 模型不可用时走确定性兜底标题；兜底同样经过校验与 recent_titles 去重
  2. ACEMusicBackend.generate(ace_task)
     └─ 将最终 lyrics（听众手写 > 随机生成 > 空串）送入 ACE Music 生成音频
  3. POST /internal/v1/workers/requests/{id}/complete
     └─ 回传 title、lyrics（若有）、title_source
        │
        ▼
Control Plane (NestJS) — completeSongRequest
  ├─ finalLyrics = 请求已有歌词优先，否则本次生成歌词
  ├─ spec_hash 以 finalLyrics、规范化 prompt、vocal_style、language、duration bucket 等计算
  ├─ 服务端推导 lyrics_source（user / llm / none），写入 generationParamsJson
  └─ Track.lyrics = finalLyrics（无需新增表列）
```

## 3. 防同质化与随机化策略

仅靠调高 `temperature` 无法解决大模型在相同音乐描述下的模式坍塌（反复输出“雨夜、咖啡、微光”等高频词）。本模块采用四层轻量扰动：

| 层次 | 机制 | 作用 |
| :--- | :--- | :--- |
| **输入锚点扰动** | 维护 24 个具象生活物件词库（如旧磁带、便利店热饮、末班地铁、走廊声控灯），进程内洗牌形成无放回 deck，逐个取出；耗尽重洗并避免跨轮相邻重复 | 让不同请求使用不同的叙事切入点 |
| **句式轮换** | 在 5 种构词结构（动宾短语、时间/地点切片、双名词并列、物件白描、轻叙事半句）间顺序轮换 | 减少中文模型反复落回“XX 的 XX”单一句式 |
| **动态高频词黑名单** | 从最近 20 首 `recent_titles` 中统计出现次数 ≥ 2 的汉字实字（排除常用虚词，最多取 Top 8）作为本轮 `avoid_overused_chars` | 作为提示词中的避用提示，降低惯性用词 |
| **多候选去首位 + 采样参数** | 单次生成 3 个候选，配合 `temperature=0.9`、`top_p=0.92`、`presence_penalty=0.7` 与随机 `seed`；通过校验后**优先从非首位候选中随机选取** | 避开模型最套路化的第 1 候选，增加变化 |

这些是提示词与采样层面的扰动，不是质量保证：锚点 deck 与句式游标是进程内状态，重启或多实例各自重置，不能保证跨进程唯一；每个 deck 周期内无放回、但耗尽后可能重新使用；采样参数由服务端尽力传递，兼容服务可能忽略或拒绝；模型也可能忽略提示。是否采用最终以第 4 节校验为准。

## 4. 校验规则与容错降级

### 4.1 标题规则

- **通用宽度**：CJK 及非 ASCII 字符记 `2`，ASCII 字符记 `1`；默认硬上限 `TITLE_HARD_WIDTH = 20`（最多 10 个汉字或 20 个英文字符），下限 `4`。所有语言都先过这一步。
- **语言规则**：按 `language` 使用独立的提示与校验。中文提示 4–8 个汉字，受通用视觉宽度约束；英文提示 2–4 个词，技术禁用词（`ai`、`gpt`、`qwen`、`ace`、`llm`）按**词边界**匹配（`Rain` 等普通单词不会因含 `ai` 被误判）；日文使用独立的日文提示与字符/视觉宽度校验，不复用中文汉字数或英文词数阈值。
- **字符清洗与禁用**：NFKC 规范化并移除换行、书名号、引号、括号、`#`、前导编号与末尾标点后再校验；拒绝包含上述技术标识词、空值、过短或超宽的候选。
- **去重校验**：与 `recent_titles`（同电台最近 20 首，按创建时间倒序）做规范化精确比对及 `SequenceMatcher` 相似度比对（`>= 0.72` 判重）。覆盖率仅限最近 20 首，不是全局唯一约束。
- **重试与兜底**：若首次 3 个候选全部未通过校验，在剩余总预算内仅执行 1 次标题重试；若仍失败、超时或网络/协议异常，使用确定性兜底 `fallback_title(prompt)`：去掉括号注释与时间戳、取首个分句并按视觉宽度截断，空结果回退为默认标题 `夜色未晚`。**兜底标题也走同一套标题校验与 `recent_titles` 去重**，不因来自兜底而直通；不合格时继续按确定性兜底流程重选。

### 4.2 歌词规则

- **触发矩阵**：`TEXT_MODEL_ENABLED=false` 时不调用模型、不生成歌词，但已有用户歌词仍原样保留；下表按模型已启用说明：

| 请求来源 | 听众已填歌词 | `language = instrumental` | `TEXT_MODEL_LYRICS_MODE` | 实际行为 |
| :--- | :---: | :---: | :--- | :--- |
| `autofill`（自动电台） | 任意 | 任意 | 任意 | **不生成歌词**；不修改既有 `vocal_style` 或预设，是否纯器乐由请求本身决定 |
| `voice` / `text` / `regenerate` | **是** | 任意 | 任意 | **原样保留听众歌词**（`lyrics_source = "user"`） |
| `voice` / `text` / `regenerate` | 否 | **是** | 任意 | **不生成歌词**（`lyrics_source = "none"`） |
| `voice` / `text` / `regenerate` | 否 | 否 | `off`（默认） | 不生成歌词 |
| `voice` / `text` / `regenerate` | 否 | 否 | `requested_random` | 按 `TEXT_MODEL_LYRICS_PROBABILITY`（默认 `0.35`）随机决定是否生成 |
| `voice` / `text` / `regenerate` | 否 | 否 | `requested_only` | 每次符合条件都尝试生成 |

`requested_random` 与 `requested_only` 是显式开启项（opt-in），默认值为 `off`。

- **结构与格式**：模型输出 `verse1`、`chorus`、`verse2` 三个短句数组（按目标时长每段 3–4 行：`<= 75s` 为 3 行，`> 75s` 为 4 行），由程序拼接为 `verse1 → chorus → verse2 → chorus` 纯文本，段间空行，**不附加 `[Verse]` / `[Chorus]` 结构标签**，避免音乐模型把标签念出。中文行 4–18 字，日文行 4–24 字，英文行 6–72 字符；字段长度或行数不合规则即丢弃歌词、保留标题，并继续音频生成。
- **单次请求覆盖**：请求的 `lyrics_mode` 可取 `default`（走全局 `TEXT_MODEL_LYRICS_MODE`）、`generate`（无用户歌词、非纯音乐、非 autofill 时强制本次生成歌词，即使全局是 `off` 也尝试）、`none`（本次不生成歌词）。用户 `lyrics` 原文始终优先；`autofill` 与 `instrumental` 仍绝不生成歌词。
- **听众指定歌名**：`requested_title` 会见成为最终 Track 的 `title`，`title_source = "user"`，不受模型标题校验/去重规则改写；未指定时才走 LLM / fallback 标题。歌名不参与 `spec_hash`，但带 `requested_title`（或显式 `lyrics_mode=generate`）的提交会跳过精确缓存命中，避免复用旧歌名或旧歌词。

### 4.3 总预算、重试与熔断

- **总预算**：每次 `generate(task)` 有覆盖模型解析（`GET /models`）、首次 chat completion 与可选标题重试的总时间预算。`TEXT_MODEL_TIMEOUT_S` 是单次 HTTP 调用超时；`TEXT_MODEL_TOTAL_BUDGET_S`（默认 8.0）约束整次生成，每次调用同时受剩余预算限制，耗尽后采用兜底标题。
- **最多重试一次**：仅在首次 3 个候选全部未通过校验时重试 1 次标题；歌词不单独重试。重试受同一总预算约束。
- **连续失败熔断**：超时、连接错误、非 2xx、非法 JSON 或结构校验失败会累计失败；达到阈值后，Worker 进程内熔断器打开，在冷却期内跳过模型调用直接走兜底，冷却结束后再探测并在成功后恢复。熔断状态按进程隔离，多实例不共享，重启后清零。
- **输入边界**：点歌描述、标题、歌词等用户数据只作为 user 消息的 JSON 负载，不拼进 system prompt；模型输出按 JSON 字段与长度规则校验后才可采用。
- **降级结果**：兜底标题仍经第 4.1 节的校验与去重；有用户歌词时保留用户歌词，否则不生成歌词（`lyrics_source = "none"`）。文本侧失败不改变后续音频生成流程。

## 5. 缓存身份与歌词随机性

`spec_hash` 是实际音频合成规格的身份，而不是点歌描述的身份。控制面在 `completeSongRequest` 中使用**最终歌词**（请求原歌词优先，否则本次生成歌词）连同规范化 prompt、`vocal_style`、`language`、duration bucket 等计算 SHA-256。`title` 不参与 `spec_hash`。

- 听众提供固定歌词且其余规格相同时，可稳定命中既有缓存。
- 未提供歌词且生成了随机歌词时，最终歌词因次而异，`spec_hash` 随之变化，因此不会命中旧缓存，而是生成并保存新曲目。提交阶段的精确缓存查找按请求实际提供的歌词匹配（未提供即空歌词），所以同一 prompt 的无歌词点歌也不会命中此前带生成歌词的条目。
- 这是有意的取舍：缓存复用让位于“音频与最终歌词一致”，不能为了命中缓存而改用旧歌词或复用歌词不符的音频。代价是随机歌词会增加新曲目、生成量与存储占用。
- 若需要稳定复用同一规格，应由听众提供固定歌词，或将 `TEXT_MODEL_LYRICS_MODE` 设为 `off`（不生成歌词时最终歌词为空，同类规格的 `spec_hash` 稳定）。缓存命中时直接复用原曲目及其标题，不重新生成标题。

## 6. 内部 Worker 契约扩展

扩展控制面与 `media-worker` 之间的内部协议，`song_requests` 新增 `requested_title`、`lyrics_mode`、`target_bpm`、`target_musical_key` 列（见 database-schema.sql / migration）：

- **`POST /internal/v1/workers/lease-next`** 响应 `task` 新增字段：
  - `source_type`: `'voice' | 'text' | 'regenerate' | 'autofill'`
  - `requested_title`: `string | null`（听众指定歌名）
  - `lyrics_mode`: `'default' | 'generate' | 'none'`
  - `target_bpm`: `number | null`；`target_musical_key`: `string | null`（显式传给 ACE Music 的 `bpm` / `keyscale`）
  - `recent_titles`: `string[]`（同电台最近 20 首曲目标题，按创建时间倒序）
- **`POST /internal/v1/workers/requests/:id/complete`** 请求体新增可选字段：
  - `lyrics`: `string | null`（本次生成或送入音频的歌词）
  - `title_source`: `'llm' | 'fallback' | 'user'`（`user` 表示听众指定歌名）
  - `lyrics_source` 不作为 Worker 的权威输入：控制面按请求原歌词与最终歌词推导（有请求原歌词 → `user`；否则有生成歌词 → `llm`；否则 `none`），并写入 `generationParamsJson`。请求已有歌词时，控制面始终保留请求歌词，`spec_hash` 使用最终歌词。

## 7. 上线与配置

### 7.1 环境变量

默认关闭：`TEXT_MODEL_ENABLED=false`、`TEXT_MODEL_LYRICS_MODE=off`。在 `media-worker/.env` 中配置：

| 环境变量 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `TEXT_MODEL_ENABLED` | `false` | 文本模型总开关。`false` 时不发起模型请求，标题走确定性兜底（仍校验与去重），不生成歌词 |
| `TEXT_MODEL_BASE_URL` | `http://127.0.0.1:8000/v1` | OpenAI 兼容服务地址 |
| `TEXT_MODEL_NAME` | `""`（自动探测） | 模型 ID；留空时请求 `GET /models` 取首个可用模型（计入总预算） |
| `TEXT_MODEL_API_KEY` | `""` | 可选 Bearer Token；只从环境注入，严禁提交到仓库或写入日志 |
| `TEXT_MODEL_TIMEOUT_S` | `8.0` | 单次 HTTP 调用超时秒数 |
| `TEXT_MODEL_TOTAL_BUDGET_S` | `8.0` | 覆盖 `/models`、首次调用与可选重试的整次生成总预算 |
| `TEXT_MODEL_DISABLE_THINKING` | `true` | 尝试附加 `enable_thinking: false`、`reasoning_effort: "none"`；是否生效取决于服务端 |
| `TEXT_MODEL_LYRICS_MODE` | `off` | 歌词策略：`off` \| `requested_random` \| `requested_only`；后两者的显式开启才生成歌词（对 `autofill` 不生效） |
| `TEXT_MODEL_LYRICS_PROBABILITY` | `0.35` | `requested_random` 模式下的生成概率（`0.0` ~ `1.0`） |
| `TITLE_HARD_WIDTH` | `20` | 标题最大视觉宽度（CJK=2, ASCII=1） |

### 7.2 启用顺序与试听门槛

- 保持默认配置上线不依赖外部文本模型。先设置 `TEXT_MODEL_ENABLED=true` 并提供已验证的 `TEXT_MODEL_BASE_URL` / `TEXT_MODEL_NAME`，此时只启用标题生成；要生成歌词，再显式把 `TEXT_MODEL_LYRICS_MODE` 设为 `requested_random`（配合 `TEXT_MODEL_LYRICS_PROBABILITY`）或 `requested_only`，二者选其一。
- 当前**未实现 shadow / 影子模式**，也没有自动质量回归；一旦开启歌词模式，真实用户点歌就会受影响。开启前必须在测试环境或测试电台打开，**人工试听**并与 `off` 做 A/B 对照：检查标题是否超宽、截断、重复或泄漏技术词，歌词是否贴合描述且不违背指定的 `vocal_style`，以及实际时长、生成耗时和失败率是否明显退化。
- 试听确认后再以较低概率逐步放量；试听不通过或出现异常时，把 `TEXT_MODEL_LYRICS_MODE` 退回 `off`（或关闭 `TEXT_MODEL_ENABLED`）。

### 7.3 模型服务网络与密钥

- `TEXT_MODEL_BASE_URL` 默认仅指向本地回环地址。只有模型服务仅监听 `127.0.0.1` / `::1` 且无鉴权时，才可以不配置 API Key。
- 跨主机部署或调用云端服务时，必须使用 HTTPS 并配置 `TEXT_MODEL_API_KEY`；不要把无鉴权模型端口暴露到公网或不可信局域网。
- `TEXT_MODEL_API_KEY` 只经环境变量注入，禁止写入仓库、示例配置、日志或验收报告；日志只记录 `request_id`、标题、`title_source`、`lyrics_source` 与耗时毫秒数，不打印完整歌词、完整提示词或密钥。
