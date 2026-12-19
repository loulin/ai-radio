# 浏览器 WebGPU 生成 ACE-Step 1.5：与 AI Radio 的结合调研

> **Historical research (pre-lean-launch, not current product).** This document predates the lean launch and does not describe the current product. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

- **日期**：2026-12-18
- **性质**：调研与接入建议（未进入实现）
- **对象**：Hugging Face Diffusers.js / Songpress Studio 与 AI Radio 的生成链路

## 1. 结论

1. **Songpress Studio 和 AI Radio 当前用的不是同一个模型。** Songpress 使用
   `ACE-Music/acestep-v15-xl-turbo-diffusers`（ACE-Step 1.5 XL Turbo），通过
   `@huggingface/diffusers`（Diffusers.js）在浏览器 WebGPU 上运行；开发机上的 ACE Music
   服务当前启用的是 **ACE Music V1 Flash**（`/api/info` 显示 `flash_precision: 4-bit`、
   `lm_backend: mlx`，`/api/models/installed` 显示 `flash: true`、`step15: []`）。
   要使用 1.5 XL Turbo，可以在 ACE Music 服务内安装并切换模型，这和是否放进浏览器是两件事。
2. **浏览器生成不能替代 24 小时公共电台的服务端生成。** 自动补歌（autofill）没有浏览器页
   可依赖，公共电台的一首歌只生成一次即可服务所有听众，移动端没有 WebGPU，听众关掉页面
   就得重来。服务端必须保留默认生成与兜底能力。
3. **可作为一条可选的「浏览器本地生成通道」接入。** 仅 Web 端、仅点歌者本人、明确同意后启用：
   浏览器通过能力探测后，为自己的 `SongRequest` 租用任务、在本地生成，把音频回传服务端；
   服务端照旧校验、转码、写入 `Track` 并进入现有播放/曲库链路。失败、超时、标签页关闭
   都回到现有 ACE Music Worker 重跑。状态、队列、ETA、混音、播放都不需要改语义。
4. **「更简化」只在单人本地模式成立。** 若产品目标仍是一个 24 小时共享电台，架构不会因
   此简化，反而多出浏览器执行器、租约和回退路径；它能省的是部分推理负载，不是整台 GPU 主机。
   若只需要一个单人「浏览器写歌」体验，可以另做一个不依赖 ACE 服务的本地 Studio。

## 2. Songpress Studio 的事实（2026-12-18 查看）

| 项目 | 事实 |
| :--- | :--- |
| 模型 | `ACE-Music/acestep-v15-xl-turbo-diffusers`，ACE-Step 1.5 XL Turbo，MIT 许可；HF 元数据 4.17B 参数 |
| 运行库 | `@huggingface/diffusers`（Diffusers.js，preview）+ `@huggingface/kernels` 的 WebGPU kernels |
| 生成参数 | 8 个去噪 step；48 kHz 立体声；示例 60 秒；支持 `prompt`、`lyrics`（`[Verse]` / `[Chorus]`）、`audio_duration`、`bpm`、`keyscale`、`vocal_language`、`seed` |
| 首次下载 | 官方标 10.8 GB；Space 打包的组件字节之和是 10.92 GB：text_encoder 1.19 + condition_encoder 1.22 + transformer 8.34 + vae 0.17 GB |
| 硬件前提 | 浏览器必须支持 WebGPU；官方推荐 Chrome / Edge（或其他 Chromium）；页面需 HTTPS 或 localhost |
| 提速选项 | `chrome://flags/#enable-unsafe-webgpu` 打开 experimental WebGPU（subgroup matrix）后最快；不开也能跑但更慢 |
| 内存策略 | `from_pretrained(..., { device_map: "cpu" })` + `enable_model_cpu_offload()` 可降低峰值显存；依赖浏览器 IndexedDB 存权重，重复调用更慢。默认 `webgpu` 则直接把权重流式送上 GPU |
| 官方性能口径 | M4 Max + Chrome + 实验特性下，60 秒歌曲单步去噪 593 ms；8 步约 4.7 秒。该数不含模型加载、shader 编译、prompt 编码与解码 |
| 「15 秒整首」 | 发布时的说法，不是跨设备保证。首次下载、加载、用户的 GPU 性能都不在承诺内 |
| 工程状态 | preview：API 可能变；官方建议 pin 精确版本；有 `checkAvailability`（不下载权重）、`progress_callback`、`AbortSignal`、`dispose()` |
| 许可 | 模型权重 MIT；Diffusers.js Apache-2.0。许可结论以模型卡与库仓库为准 |

参考：[Diffusers.js 发布博客](https://huggingface.co/blog/diffusersjs)、
[Diffusers.js 仓库](https://github.com/huggingface/diffusers.js)、
[Songpress Studio](https://huggingface.co/spaces/webml-community/songpress-studio)。

## 3. AI Radio 当前的生成链路

- Web 端以 `x-client-session-id` 提交 `SongRequest`（状态 `queued → generating → ready → playing → played`，另有 `cancelled` / `failed`）。同一 session 同一时刻只允许一个活跃点歌。
- `media-worker` 的 `ACEMusicWorkerLoop` 通过内部接口 `lease-next` 领取任务；租约 60 秒，
  10 秒心跳续租；失败可重试（`max_attempts`）。`RadioDirector` 以租约和 `attempt_count` 作为
  排队事实源；ETA 按 worker 实测吞吐校准。
- Worker 单次流程：`TrackCopyGenerator` 生成标题/可选歌词 → `HttpACEMusicBackend` 调同机运行的
  ACE Music HTTP 服务（`/api/sessions` → 轮询 events → 下载 flac）→ ffmpeg 转 Opus 128k →
  写入本地音频存储 → `completeSongRequest` 创建 `Track`。
- 播放（公共电台与私人房间）、mixer、WebSocket 快照、Flutter App 都只依赖 `SongRequest` /
  `Track` 与控制面 API，不依赖推理在哪台设备上完成。

本地现状（2026-12-18 读取开发机上的 ACE Music 服务）：当前模型为 ACE Music V1 Flash（4-bit、MLX），
`step15` 未安装。历史验收里，20–30 秒歌曲约 9–12 秒完成；这与官方 60 秒 ACE-Step 1.5 的
「<15 秒」不是同一模型、时长与测试条件，不能直接对比。

## 4. 为什么不能拿浏览器直接替换服务端

| AI Radio 的既有前提 | 浏览器生成带来的冲突 |
| :--- | :--- |
| 一首歌生成一次，全房间共享同一条流 | 多个听众点同一首，各自的浏览器会重复计算；服务端只算一次 |
| 24 小时有人无人都在播 | autofill 和后台保底没有浏览器页面可依赖；关页即中断 |
| Flutter App 与移动浏览器 | 没有可用的 WebGPU 与大显存，仍需服务端 |
| Worker 是受信内部进程，租约/心跳在服务端 | 浏览器是不可信客户端，需要会话绑定的新领取接口；内部 token 不能下放 |
| 生成前由 media-worker 的文本模型定标题/歌词 | 若浏览器只做音频生成，copy 生成步骤仍需留在服务端并先完成 |
| 音频要转码、验证、入库，元数据要记进 `Track` | 浏览器上传的是不可信输入：要限大小、ffprobe 校验、服务端转码，不能信客户端上报 |
| 不只 Chrome：WebUI、移动端、Safari 等都要可用 | WebGPU/显存/存储配额/浏览器版本差异大；能力差异不能成为主流程前置 |

## 5. 推荐的接入方式：可选的「浏览器本地生成通道」

### 5.1 原则

- 控制面仍是唯一事实源：排队、优先级、ETA、重试、`Track` 入库、播放与混音全部不变。
- 只有 **Web 端、点歌者本人、明确选择** 的请求可走浏览器。公共电台的 autofill、语音工具、
  移动端、其他听众的请求仍走服务端 Worker。
- 先灰度 **Web 私人房间（1v1）**，先只用 60–120 秒歌曲；公共电台先不开。
- 先做 feature flag，默认关闭；浏览器不可用不是错误，直接走服务端即可。

### 5.2 建议时序

```mermaid
sequenceDiagram
  participant UI as Web 浏览器
  participant CP as 控制面
  participant MW as media-worker / ACE
  UI->>CP: 提交 SongRequest（execution_preference=browser）
  CP->>MW: copy 生成（标题、可选歌词）保持服务端
  CP-->>UI: 请求排队，等待浏览器领取
  UI->>CP: claim（x-client-session-id）原子获取租约
  Note over UI: WebGPU + checkAvailability 通过<br/>用户已同意下载 / 加载模型
  UI->>UI: AceStepPipeline ... 8 steps → RawAudio.toBlob()
  UI->>CP: 上传 WAV + 完成结果
  CP->>MW: ffprobe 校验、转 Opus、入库
  CP->>CP: completeSongRequest → Track → 播放队列
  Note over UI,CP: 任意失败 / 关页 / 租约过期 → 回到 queued，由现有 ACE Worker 重跑
```

1. **能力探测**：网页缺 `navigator.gpu` 时不提供入口；点击后再调用
   `AceStepPipeline.checkAvailability(model_id)`（只查能力，不下载权重）。也要检查
   `navigator.storage.estimate()` 是否有足够配额（走 CPU offload 时必需）。
2. **用户同意后才加载**：明确显示「首次约 10.8 GB 下载、需要 WebGPU、关闭此页会转回服务器」。
   加载用 `progress_callback` 报进度；按阶段展示 `text_encoder → condition_encoder → transformer → vae`。加载失败可按错误类型提示（WebGPU、存储、OOM）。
3. **建单**：沿用现有建单接口，加 `execution_preference`（`server` 默认 / `browser`）。
   控制面完成标题与歌词的 copy 解析后，任务才进入可被浏览器领取的状态。
4. **领取租约**：浏览器用同一个 `x-client-session-id` 原子领取自己的请求，服务端发一次性
   lease token、最终 lyrics、seed、时长、bpm、key、模型 revision。`leaseNextRequest` 必须与
   浏览器领取共用同一行锁事务，并且只允许一侧拿到，避免同曲被跑两次。
5. **本地生成**：`AceStepPipeline.from_pretrained(...)`（复用已加载的 pipeline）；
   `pipe({...params, num_inference_steps: 8, generator: new Generator().manual_seed(seed)})`。
   进度回到房间快照；可取消。`RawAudio.toBlob()` 得到 WAV。
6. **回传**：上传 WAV 到新的、会话鉴权的上传接口；服务端做大小限制、ffprobe 校验、
   Opus 128k 转码、存储，然后沿用现有 `completeSongRequest` 写 `Track`。
7. **回退**：下载/加载失败、OOM、device lost、心跳丢失、标签页关闭、取消、上传失败或
   超过时限，都把 `SongRequest` 放回 `queued` 并由服务端 Worker 继续。过期租约沿用现有的
   回收机制。客户端不能自己决定「成功」。

### 5.3 需要补的边界（不改变现有玩法）

- `SongRequest` 增加执行通道（如 `execution_lane: server | browser`、浏览器租约 / session
  绑定字段）；`leaseNextRequest` 对浏览器通道有领取期限，过期后允许服务端领取。
- 新公共接口（名称仅示意）：浏览器 claim / heartbeat / release / result。它们用
  `x-client-session-id` 鉴权并绑定请求 id，不暴露任何 internal token。
- 结果上传按不可信输入处理：只接受该 session 正在 `generating` 的请求；限制字节数；
  服务端 ffprobe 检查 48 kHz / 2ch / 时长；服务端转 Opus；用请求 id 做幂等；不信任客户端上报
  的时长、标题、曲目参数。
- 在 `generationParamsJson` 记录执行通道、模型仓库 + revision（或 library 版本）、seed、
  「diffusers.js」引擎标记，便于复现和排查。
- ETA 与吞吐校准按通道分别统计；browser 失败退回 server 时不改变请求的 createdAt 和公平性。
- 客户端是预览依赖：把 `@huggingface/diffusers` 的精确版本固定，模块放独立 Worker 并用动态
  `import()`，避免进入首屏包；体积较大的权重只从 HF 拉。

### 5.4 能力不足时的交互

- 不支持 WebGPU：入口置灰并说明「将使用电台 GPU 生成」，不要隐藏点歌功能。
- 存储不足 / 私密窗口 / 配额失败：给出原因并自动走服务端。
- 显存不足（device lost / out of memory）：提示可勾选 CPU offload 重试，或直接「交回电台生成」。
- 下载模型和生成都允许取消；切到别的任务前提示「使用浏览器本地生成时请保持此页打开」。
- 默认走服务端。用户主动勾选后才可能发起 10.8 GB 下载，不在加载页面时预下载。

## 6. 什么样的「简化」是可以做的

| 目标 | 方案 | 判断 |
| :--- | :--- | :--- |
| 24h 公共电台继续无人值守运行 | 保留服务端 ACE Worker + autofill | 必须保留 |
| 降低公共电台的 GPU 负载 | 浏览器通道分流 Web 用户的点歌 | 可试点；仍要服务端兜底，省不了整台主机 |
| 缩短等待 / 提升体验 | 浏览器本地生成 + 进度反馈 | 值得实测；当前服务端 20–30s 歌曲约 9–12s，不一定更快 |
| 部署更简单 | 独立单用户本地 Studio：只有浏览器 + 静态站点，Diffusers.js 生成，下载 WAV | 成立，但这不再是 24h 共享电台，近似 Songpress Studio |
| 「完全不要 GPU 主机」 | 把现有 24h 电台全部改成浏览器生成 | 不成立：autofill、移动端、关闭页面都会破坏产品语义 |

## 7. 实施前的验证清单

1. **基准**：同一张卡、同一提示词、同一时长（60 秒），测首次下载（10.8 GB）、冷加载（含
   shader 编译）、热调用的时间；记录 `checkAvailability` 结果、失败原因与 `progress_callback`。
   至少覆盖：Apple Silicon Mac 上的 Chrome、Windows NVIDIA Chrome/Edge、集成显卡、Safari / Firefox；
   另测一个低内存设备与手机（用于确认「直接回退服务端」）。
2. **内存与存储**：默认 `webgpu` 与 `device_map:"cpu"` + offload 两种；OOM 后是否能恢复；
   IndexedDB 配额、清理、缓存被驱逐后重载；私密窗口。
3. **生命周期**：生成中刷新/关页/进后台/断网；租约过期后服务端接管；上传中断；取消；
   同一请求不会被浏览器与服务端同时执行。
4. **安全**：别的 session 不能领取/提交；越权 request id；超长、非音频、错误时长上传被拒；
   重放上传幂等。
5. **音频**：48 kHz 双声道、时长与参数符合；服务端转 Opus 128k 后与现在播放链路兼容；
   同一 seed 至少可复现到听感一致（不同引擎的数值不完全一致，不承诺比特级一致）。
6. **观测**：按通道记 `time_to_ready`、下载量、生成耗时、上传耗时、失败原因、回退率；
   先拿到真实设备数据，再决定是否扩大开放范围。

## 8. 参考

- [Introducing Diffusers.js — Hugging Face Blog](https://huggingface.co/blog/diffusersjs)
- [Diffusers.js repository / AGENTS.md](https://github.com/huggingface/diffusers.js)
- [Songpress Studio Space](https://huggingface.co/spaces/webml-community/songpress-studio)
- [ACE-Step 1.5 XL Turbo 模型卡](https://huggingface.co/ACE-Music/acestep-v15-xl-turbo-diffusers)
- [ACE Music V1 Flash 模型卡](https://huggingface.co/ACE-Music/ACE-Music-V1-Flash)
- 本仓库：`media-worker/app/ace_worker/worker.py`、`service/src/modules/director/radio-director.service.ts`
  （生成队列、租约、心跳与 `completeSongRequest`）
