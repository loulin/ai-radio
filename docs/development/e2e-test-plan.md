# AI Radio 端到端验收测试方案

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档描述 `scripts/acceptance.py` 的用途、运行方式、用例预期、超时语义与已知限制。脚本是仓库内的独立验收入口，只通过 HTTP 与 WebSocket 访问运行中的服务，不修改控制面、媒体面、Web 或基础设施代码，也不负责启动、停止或迁移服务。

## 1. 目标与范围

脚本面向本地开发环境、容器化控制面环境和真实 ACE Music 环境，用于快速回答以下问题：

- 控制面与媒体面是否健康，房间快照是否符合当前 DTO 结构。
- 房间 WebSocket 是否在连接后发送 `room.snapshot`，且信封与载荷结构正确。
- 同一 `X-Client-Session-Id` 的第二个活跃点歌是否返回 `409 SESSION_ACTIVE_REQUEST_LIMIT`。
- 点歌是否按 `queued → generating → ready → playing` 推进，并在超时内进入播放。
- 生成完成后，媒体 PCM WebSocket 是否持续输出 1920 字节、48 kHz 单声道、20 ms 的非静音帧。
- 暂停与恢复是否正确改变 `playback_state`，且暂停期间 `elapsed_seconds` 冻结。
- 麦克风租约是否可申请/释放，第二个会话是否被 `409 MIC_OCCUPIED` 拒绝。
- 可选：N 个不同会话并发点歌是否全部入队。
- 可选：持续 N 秒读取 PCM 与轮询状态时，是否出现静音、断流或状态异常。

脚本不覆盖浏览器 UI、Opus/Ogg 解码、MOSS DJ 语音、真实麦克风上行音频、缓存命中、`old_first`、淘汰、收藏、跳曲、自动补歌和 24 小时长稳。相关边界见第 6 节。

## 2. 前置条件与运行方式

### 2.1 Python 与依赖

脚本要求 Python 3.13，使用媒体面虚拟环境中的 `httpx` 与 `websockets`：

```bash
media-worker/.venv/bin/python -V
media-worker/.venv/bin/python -c "import httpx, websockets; print(httpx.__version__, websockets.__version__)"
```

脚本仅使用标准库、`httpx` 和 `websockets`，不需要安装额外依赖。所有命令均在仓库根目录执行。

### 2.2 环境前置条件

- 控制面已启动，默认 `http://127.0.0.1:3300`。
- 媒体面已启动，默认 `ws://127.0.0.1:3310`，并能访问同一控制面。
- 目标房间已通过迁移与 seed 创建，默认 `main`。
- 房间麦克风租约空闲；脚本不会抢占其他会话持有的租约。
- 房间音频存储未达到硬上限；否则点歌会返回 `409 STORAGE_HARD_CAP_REACHED`。
- 生成到播放用例要求房间队列基本为空，或 `--timeout` 足以覆盖当前曲目剩余时长、队列等待和生成耗时。
- 媒体进程需要 `ffmpeg` 才能解码已有曲目；真实 ACE 模式还需要可访问的 ACE Music API。

脚本不会启动、停止、迁移或 seed 服务。启动方式见 `README.md` 与 `scripts/dev.sh`。

### 2.3 单机运行

在宿主机按 README 启动控制面、媒体面与 Web 后，运行：

```bash
# 只做健康、房间状态、room.snapshot、PCM 帧格式与麦克风检查
media-worker/.venv/bin/python scripts/acceptance.py --skip-generation

# 完整生成链路，默认超时 180 秒
media-worker/.venv/bin/python scripts/acceptance.py

# 提高等待上限，并启用 5 路并发点歌与 30 秒 soak
media-worker/.venv/bin/python scripts/acceptance.py \
  --timeout 300 --concurrency 5 --soak-seconds 30
```

如果服务端口不是默认值，显式覆盖：

```bash
media-worker/.venv/bin/python scripts/acceptance.py \
  --base-url http://127.0.0.1:3300 \
  --media-url ws://127.0.0.1:3310 \
  --room main
```

`--base-url` 只接受源地址（`协议://主机:端口`），不接受路径、查询或凭据。`--media-url` 可接受媒体面源地址，或该房间完整的 `/ws/media/rooms/:room/listen` 地址；可写 `ws://`、`wss://`、`http://` 或 `https://`，脚本会自动推导健康检查与 PCM 通道所需的协议。

### 2.4 容器 stack

当前仓库的容器编排位于 `infra/compose/ai-radio.dev.yml`，由 `scripts/container.sh` 管理。它容器化 PostgreSQL、控制面与 Web，**不容器化 Python 媒体面与 ACE Music**：

| 组件 | 位置 | 默认宿主机端口 |
| :--- | :--- | :--- |
| PostgreSQL | 容器 `postgres` | `55433` |
| 控制面 | 容器 `service` | `13300`（容器内 `3300`） |
| Web | 容器 `web` | `13320`（容器内 `3320`） |
| 媒体面 | 宿主机进程 | `3310` |
| ACE Music | 宿主机进程 | 默认 `23765`（`ACE_BACKEND=http` 时） |

启动容器 stack：

```bash
./scripts/container.sh up
./scripts/container.sh verify
```

容器内控制面通过 `host.docker.internal:3310` 访问宿主机媒体面。反过来，宿主机媒体面的 `CONTROL_PLANE_PORT` 必须指向容器控制面的宿主机端口，否则 worker、混音器回调与状态不会落到同一控制面。默认容器控制面端口为 `13300`，启动媒体面时显式覆盖：

```bash
cd media-worker
ACE_BACKEND=mock CONTROL_PLANE_PORT=13300 \
  .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 3310
```

容器内的控制面与 Web 通过 `host.docker.internal:3310` 访问宿主机媒体面，因此容器模式下媒体面需要绑定 `0.0.0.0`（或容器可达的宿主机地址），不能只绑定 `127.0.0.1`。仅在开发者本地开发网络中使用该绑定，并按需通过防火墙或 Docker 网络限制来源。

然后对容器控制面运行验收：

```bash
media-worker/.venv/bin/python scripts/acceptance.py \
  --base-url http://127.0.0.1:13300 \
  --media-url ws://127.0.0.1:3310 \
  --skip-generation
```

若通过 `AI_RADIO_SERVICE_PORT`、`AI_RADIO_MEDIA_WORKER_PORT` 修改端口，`--base-url`、`--media-url`、媒体面的 `CONTROL_PLANE_PORT` 以及容器内的 `MEDIA_WORKER_PORT` 必须同步调整。若覆盖 `AI_RADIO_INTERNAL_TOKEN`，媒体面 `.env` 的 `INTERNAL_TOKEN` 必须与其一致。`scripts/container.sh verify` 只检查控制面健康、Web 首页、seed 行和迁移；媒体面与真实音频链路由本验收脚本检查。

### 2.5 Mock 与真实 ACE Music

媒体面通过 `ACE_BACKEND` 选择生成后端，不需要修改产品源码：

| 模式 | 配置 | 行为 | 验收建议 |
| :--- | :--- | :--- | :--- |
| Mock | `ACE_BACKEND=mock` | 本地合成和弦，单曲生成约 1.5–4 秒，时长上限 45 秒，不调用外部服务 | 默认开发与 CI 冒烟；`--timeout` 默认值足够 |
| 真实 ACE | `ACE_BACKEND=http`、`ACE_API_HOST=127.0.0.1`、`ACE_API_PORT=23765` | 调用同机运行的 ACE Music `/api/sessions` 与事件接口，生成时间取决于模型与队列 | 建议 `--timeout 300` 或更高；先确认 ACE 可访问且磁盘充足 |

媒体面启动时读取 `.env`，同名环境变量优先。修改后端后需要重启媒体面进程；脚本本身不修改配置、不重启服务。`GET /media/v1/health` 的 `ace_backend` 字段会写入验收输出，用于确认实际使用的后端。

MOSS-Live 不是本脚本的必需依赖。麦克风用例只验证控制面的租约与互斥，不建立 `/ws/media/rooms/:room/mic` 上行，也不要求 `moss_ready=true`。

## 3. 参数、超时与退出码

### 3.1 CLI

| 参数 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `--base-url` | `http://127.0.0.1:3300` | 控制面 HTTP 源地址 |
| `--media-url` | `ws://127.0.0.1:3310` | 媒体面源地址，或完整 `/ws/media/rooms/:room/listen` 地址；健康检查与 PCM 通道由脚本推导 |
| `--room` | `main` | 房间 slug，只允许字母、数字、`_`、`-` |
| `--timeout` | `180.0` | 生成到播放、room.snapshot 等待等检查的超时秒数 |
| `--concurrency` | `1` | `>=2` 时启用 N 个不同 session 的并发点歌；`0` 或 `1` 跳过 |
| `--skip-generation` | 关闭 | 不点歌；仍执行健康、状态、房间 WS、PCM 帧格式、麦克风与可选 soak |
| `--soak-seconds` | `0.0` | `>0` 时持续读取 PCM 并轮询状态 |
| `--session-prefix` | `acceptance` | 会话前缀，脚本会附加唯一 run id；只允许 `A-Z a-z 0-9 _ . : -`，长度 1–48 |
| `--cleanup-queued` | 关闭 | 结束后仅取消本脚本创建且仍为 `queued` 的请求；默认不删除任何请求 |

### 3.2 超时语义

| 阶段 | 实际超时 |
| :--- | :--- |
| HTTP 请求 | `clamp(--timeout, 2, 10)` 秒，连接超时最多 5 秒 |
| WebSocket 打开与 `room.snapshot` 等待 | `clamp(--timeout, 0.5, 5)` 秒 |
| 点歌后首次观察生成队列 | 最多 3 秒，且下限为 0.5 秒 |
| `queue → ready → playing` | `--timeout` 秒，从生命周期轮询开始计时（提交与同会话探测之后） |
| 并发请求全部入队观察 | 提交完成后最多 3 秒 |
| PCM 生成帧捕获 | `100 / 50 + 2` 秒；不足 100 帧即失败 |
| PCM 跳过生成帧捕获 | `50 / 50 + 2` 秒；不足 50 帧即失败 |
| 暂停冻结观察 | 0.8 秒 |
| soak | `--soak-seconds` 秒 |

### 3.3 输出与退出码

- 每个检查即时输出一行：`[PASS|FAIL|SKIP] <检查名> (<耗时>) - <证据>`。
- 结束时输出汇总表、`NOTE` 行和 `Overall: PASS|FAIL`。
- 退出码 `0`：没有 FAIL；条件性 SKIP 不影响总体 PASS。
- 退出码 `1`：至少一个 FAIL，或出现未预期异常。
- 退出码 `2`：参数错误或缺少 Python 依赖。
- 退出码 `130`：用户中断。

失败信息包含 HTTP 方法、路径、状态码和响应体前 300 个字符；超时信息包含最后状态、队列位置、已观察到的状态迁移和最近一次 `GET state` 与 `GET tracks` 响应片段。麦克风租约令牌不会写入输出。

## 4. 用例与预期

### 4.1 健康与状态

| 检查名 | 动作 | 通过条件 | 常见失败 |
| :--- | :--- | :--- | :--- |
| `health.control_plane` | `GET /health` | 2xx，`status=ok`，输出 `service` | 服务未启动、端口错误、5xx |
| `health.media` | `GET /media/v1/health` | 2xx，`status=ok`，输出 `ace_backend`、`moss_ready`、`active_mixers` | 媒体面未启动、端口错误 |
| `state.room_snapshot_structure` | `GET /api/v1/rooms/:room/state` | 快照字段与类型完整：`station`、`playback_state`、`current_track`、`play_queue`、`generation_queue`、`mic`、`listener_count` 等 | 房间不存在、字段缺失、类型变化、`next_track` 与 `play_queue[0]` 不一致、播放状态自相矛盾 |
| `ws.room_snapshot` | 连接 `/ws/rooms/:room` 并等待 `room.snapshot` | 首条匹配事件为 `room.snapshot`；信封含 `event`、`room_id`、`version`、`timestamp`、`payload`；载荷通过同一状态校验，且 `room_id` 与 `payload.id` 一致 | WS 未升级、无快照、快照结构错误、房间 ID 不一致 |

状态校验按当前 DTO 的必填字段与类型执行，并额外检查：`playback_state=playing` 必须有 `current_track` 与 `playback_started_at`；`mic.holder_session_id` 与 `mic.expires_at` 必须同时为空或同时存在；`next_track` 必须与 `play_queue` 首项一致。

### 4.2 麦克风租约

使用两个独立的 `X-Client-Session-Id`（不是两个浏览器 Cookie 会话）：

| 检查名 | 动作 | 通过条件 | 失败语义 |
| :--- | :--- | :--- | :--- |
| `mic.acquire` | 会话 A `POST /mic/acquire` | 2xx；返回非空 `mic_lease_token`、未来 `expires_at`、正确 `room_id`；`GET state.mic.holder_session_id` 指向 A | 房间已被他人占用时直接失败，不抢占；令牌只校验存在，不打印 |
| `mic.second_session_409` | 会话 B 在同一房间 `POST /mic/acquire` | `409`，`code=MIC_OCCUPIED`；持有者仍为 A | 返回 2xx 或其他错误码均失败；2xx 响应体省略以避免输出令牌 |
| `mic.release` | 会话 A `POST /mic/release` | 2xx，`ok=true`；`GET state.mic.holder_session_id=null` | 释放后仍被占用则失败；teardown 会再次尝试释放 |

麦克风用例不建立 MOSS 上行音频，也不验证 `mic_lease_token` 在 `/ws/media/.../mic` 的有效性；该部分需要 MOSS-Live 与浏览器音频链路，见已知限制。

### 4.3 点歌与播放

主请求使用唯一的 `[session-prefix:run_id]` prompt 前缀，因此不会命中已有缓存，也不会删除或复用用户数据。主请求固定 `target_duration_sec=20`、`wait_policy=wait`、`language=zh`。

| 检查名 | 动作 | 通过条件 | 失败语义 |
| :--- | :--- | :--- | :--- |
| `setup.resume_paused_room` | 仅当初始 `playback_state=paused` | `POST /playback/resume` 后不再是 `paused`；记录 note，结束时恢复 `paused` | 无法解除暂停时跳过后续点歌；不继续制造无法播放的请求 |
| `request.submit` | 会话主 `POST /requests` | 2xx（NestJS POST 通常为 201）；`outcome=queued`；`request.status` 为 `queued` 或 `generating`；请求出现在 `generation_queue`；若队列已快速排空则必须已能找到可用曲目 | 缓存命中、结构错误、队列未出现、HTTP 错误均失败 |
| `request.session_conflict_409` | 同一会话紧接第二个点歌 | `409`，`code=SESSION_ACTIVE_REQUEST_LIMIT` | `408`、`429`、其他 409 code 或 2xx 均失败；明确说明实际状态码与响应片段 |
| `request.queue_ready_playing` | 轮询 `GET state`，必要时用 `GET /tracks?q=<run_id>` 交叉确认 | 观察 `queued`/`generating`；请求离开生成队列后，caption 等于本次 prompt 的曲目 `audio_status=available`；随后 `playback_state=playing` 且 `current_track.id` 等于该曲目；在 `--timeout` 内完成 | 超时输出迁移序列、最后队列状态、当前曲目、状态与曲库响应片段 |
| `media.pcm_non_silent` | 连接 `/ws/media/rooms/:room/listen`，读取 100 帧 | 每帧 1920 字节；无文本帧或异常长度；至少 10 帧非静音；`max_rms >= 16`；当前曲目就是本次生成曲目 | 帧长度错误、断流、全静音、电平过低、当前曲目已切换均失败 |
| `playback.pause_resume` | `POST /playback/pause`，等待 0.8 秒，再 `POST /playback/resume` | 当前有曲目时：暂停后 `playback_state=paused`；0.8 秒后 `elapsed_seconds` 不变且曲目不变；恢复后 `playing` 且曲目一致 | 没有曲目时 SKIP；暂停不生效、进度继续增长、恢复失败均 FAIL |

`ready` 在服务端快照中没有独立字段：脚本以“请求离开 `generation_queue` 且出现同 caption 的可用曲目”作为 ready 证据；以 `current_track.id` 与 `playback_state=playing` 作为 playing 证据。状态读取是权威来源，`/tracks` 查询只用于交叉确认和快速完成场景。

### 4.4 并发点歌（可选）

`--concurrency N` 且 `N >= 2` 时，脚本用 N 个不同 session 并发提交 N 条唯一 prompt，固定 `target_duration_sec=15`。

| 检查名 | 通过条件 | 失败语义 |
| :--- | :--- | :--- |
| `concurrency.requests_enqueued` | 每个请求 2xx、`outcome=queued`、request id 唯一；提交后在 `generation_queue` 中观察到全部请求（或已快速转为可播放曲目） | 任一请求非 2xx、返回错误 code、request id 重复、最多 3 秒观察窗口内未入队均失败 |

该用例只验证“全部入队”，不等待 N 首全部生成或播放。未加 `--cleanup-queued` 时，这些请求会继续在后台生成并占用存储，建议在专用开发库或清空队列后再跑。

### 4.5 Soak（可选）

`--soak-seconds N` 且 `N > 0` 时，脚本建立独立的 PCM WebSocket，持续读取 N 秒，同时约每秒 `GET state` 并执行结构校验。

统计项：有效帧数、文本帧、异常帧长、静音帧与静音比例、最大 RMS/峰值、观测帧率、最大帧间隔、超过 1 秒的停顿时长、状态采样数、`playback_state` 分布、状态错误数。

以下任一条件失败：

- 出现文本帧或非 1920 字节 PCM 帧。
- 出现超过 1 秒的接收停顿。
- 帧覆盖率低于 85%（期望帧数为 `N × 50`）。
- 状态请求或结构校验报错；错误包含 HTTP 状态与响应片段。
- 状态采样包含 `playing`，但整段 PCM 全部为数字静音。

静音比例本身不单独判定失败：房间合法暂停或进入 `dj_holding` 时，PCM 仍会持续发送静音帧。输出中的 `silence_ratio`、`playback_states` 与 `stalls` 用于定位问题。

### 4.6 `--skip-generation` 行为

启用后不提交点歌，不执行暂停/恢复和并发；仍执行：

- `health.control_plane`、`health.media`。
- `state.room_snapshot_structure`、`ws.room_snapshot`。
- `mic.acquire`、`mic.second_session_409`、`mic.release`。
- `media.pcm_stream_frames`：读取 50 帧，只验证二进制、1920 字节帧格式与持续到达，不要求非静音。
- 若同时设置 `--soak-seconds`，执行 soak；静音帧在没有 `playing` 状态时允许。

对应的点歌、PCM 非静音、暂停/恢复和并发检查显示 `SKIP`，不影响总体 PASS。该模式适合部署后快速连通性检查，不能证明生成与音频内容正确。

## 5. 数据隔离、清理与恢复

- `run_id` 由 UTC 时间戳和随机 8 位十六进制组成；所有 prompt 带 `[session-prefix:run_id]` 前缀，所有 session id 带 run id，避免与用户或其他验收运行冲突。
- 唯一 prompt 使主请求和并发请求不会命中精确缓存；脚本不删除、不覆盖已有曲目、队列项或用户会话数据，只新增本次验收请求与曲目。
- 默认不取消、不删除任何请求。点歌产生的曲目、生成中的请求和队列项会保留，供人工检查；测试后按环境策略清理。
- `--cleanup-queued` 为显式 opt-in：结束时重新读取 `generation_queue`，只对本脚本创建、仍为 `queued`、且使用创建时 session id 的请求发送 `DELETE /requests/:id`。`generating`、`ready`、`playing`、`failed` 或不存在的请求一律跳过。
- 若房间初始为 `paused`，完整生成模式会临时 `resume` 以验证播放，teardown 再 `pause` 恢复。进程被强制杀死时，恢复步骤可能未执行，房间会停留在 `playing`。
- 暂停/恢复用例本身会把房间从 `playing` 暂停再恢复；结束时通常保持 `playing`。
- 并发请求和主请求在脚本结束后可能继续生成；没有自动清理生成曲目的行为。

## 6. 已知限制

- 不启动、停止、迁移、seed 或重启任何服务；这些属于部署流程。
- 不验证浏览器 UI、React 控制台、AudioWorklet、Opus/Ogg 流或 Web 端播放器。
- 不验证 MOSS-Live 的 DJ 语音、连麦上行音频、打断、音色切换、60 分钟轮换或 `verify-mic-lease` 的媒体面行为；只验证控制面租约与互斥。
- 不覆盖 `old_first`、缓存命中、`play-cached`、`regenerate`、`skip`、收藏、淘汰、自动补歌、失败重试、租约恢复等路径。
- 48 kHz 由帧结构推断：1920 字节 = 960 个单声道 int16 样本 = 20 ms，服务端应约 50 帧/秒。脚本不能独立探测实际采样率，也不能识别服务端错误重采样后仍维持相同帧长的情况。
- 生成用例固定主请求 20 秒、并发请求 15 秒、`language=zh`、`wait_policy=wait`；CLI 不暴露时长与语言。
- 生成到播放依赖房间当前状态。若前方有长曲目或大量用户队列，可能超时；应提高 `--timeout` 或在空闲房间运行。
- 麦克风被其他会话持有时直接失败；脚本不抢占、不等待租约自然过期。
- 存储达到硬上限时点歌返回 `409 STORAGE_HARD_CAP_REACHED`，脚本按失败处理并输出响应片段。
- 并发与 soak 的观察窗口有限；soak 的 85% 覆盖率与 1 秒停顿阈值用于发现明显断流，不用于测量长期抖动或内存泄漏。
- 容器编排当前只包含 PostgreSQL、控制面与 Web；媒体面与 ACE 在宿主机运行。容器控制面端口与媒体面 `CONTROL_PLANE_PORT` 不一致时，验收会表现为生成队列不推进或媒体回调缺失。
- 仅面向单房间、单媒体 worker；多房间、多 worker、跨机房代理和 TLS 客户端证书不在范围内。

## 7. 故障排查

| 现象 | 可能原因 | 处理 |
| :--- | :--- | :--- |
| `health.control_plane` 连接失败 | 控制面未启动、端口错误、容器未就绪 | 检查进程/容器与 `/health`；容器模式确认 `--base-url` 使用 `13300` |
| `health.media` 失败 | 媒体面未启动、端口错误、媒体进程崩溃 | 检查 `3310`、uvicorn 日志与媒体 `/media/v1/health` |
| 房间状态 404 / `ROOM_NOT_FOUND` | 未执行 seed 或房间 slug 错误 | 执行迁移与 seed；确认 `--room` |
| 点歌返回 409 `STORAGE_HARD_CAP_REACHED` | 音频存储达到硬上限 | 清理测试曲目或提高配额；脚本不会自动删除 |
| 点歌返回 409 `SESSION_ACTIVE_REQUEST_LIMIT` 在预期之外 | 复用了旧 session id 或旧运行残留 | 检查 `--session-prefix`；每次运行会生成新 run id，正常不应冲突 |
| 生成队列不推进 | 媒体 worker 未运行、`CONTROL_PLANE_PORT` 指向错误、ACE 不可达、worker 租约失败 | 检查媒体日志、`GET state.generation_queue`、媒体健康中的 `ace_backend`；容器模式重点核对 `13300` |
| `request.queue_ready_playing` 超时 | 前方长曲目/队列、生成慢、盘满、ACE 失败 | 查看输出中的 transitions、当前曲目与响应片段；提高 `--timeout`；检查 worker 与 ACE |
| PCM 全静音 | 房间暂停、`dj_holding`、混音器无曲目、音量异常 | 先确认 `playback_state=playing` 且当前曲目正确；skip-generation 模式允许静音 |
| PCM 帧长度错误 | 媒体面协议变化、非 PCM 消息混入 | 检查 1920 字节约定与媒体版本；脚本会输出长度分布 |
| 麦克风 `MIC_OCCUPIED` | 其他会话持有有效租约 | 等待 `expires_at` 过期或由持有者释放；脚本不会抢占 |
| soak 停顿/覆盖率不足 | 媒体进程卡顿、网络抖动、系统负载过高 | 查看 `stalls`、`max_gap`、`observed_fps` 与媒体日志；缩短 soak 复测 |
| 容器模式下媒体回调丢失 | 媒体面 `CONTROL_PLANE_PORT` 仍为 `3300` | 用 `CONTROL_PLANE_PORT=13300` 启动宿主机媒体面，或改回宿主机控制面验收 |

## 8. 静态自检

在不启动服务的情况下可执行以下检查：

```bash
PYTHONPYCACHEPREFIX=/tmp/ai-radio-acceptance-pycache \
  media-worker/.venv/bin/python -m py_compile scripts/acceptance.py
PYTHONDONTWRITEBYTECODE=1 \
  media-worker/.venv/bin/python scripts/acceptance.py --help
```

`py_compile` 验证语法，`--help` 验证 argparse 入口与参数表。两者不需要控制面或媒体面运行。运行态验收结果以脚本输出为准，本文档不记录具体环境的历史结果。
