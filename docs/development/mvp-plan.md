# AI Radio MVP 开发与验收计划

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 AI Radio 的目录规划、分阶段开发里程碑（M1–M4）与各阶段运行态验收标准。

## 1. 目录结构规划

全部业务代码与文档收敛在项目根目录下：

```text
.
  docs/
    README.md
    product/prd.md
    architecture/
      system-architecture.md
      domain-and-data-model.md
      database-schema.sql
      realtime-and-tool-contracts.md
      adr-001-tech-stack.md
    development/mvp-plan.md
  service/                    # NestJS 控制面（PostgreSQL + MikroORM）
    src/
      modules/
        station/              # Station 与 Room 配置
        director/             # Radio Director 单写者状态机与播控
        queue/                # Generation Scheduler / ETA / Worker 租约
        catalog/              # Track 缓存检索、热池保护与配额淘汰
        live-bridge/          # Live Tool 代理与连麦锁管理
        realtime/             # WebSocket 房间状态广播
      migrations/             # MikroORM CLI 生成的数据库迁移
  media-worker/               # Python 媒体与推理面（FastAPI + asyncio）
    app/
      live_gateway/           # 连麦音频接入、VAD/打断、LiveProviderAdapter
      mixer/                  # 单次混音、Ducking、Crossfade 与节目流扇出
      ace_worker/             # ACE Music 推理适配、FFmpeg Opus 转码、租约循环
      storage/                # AudioStore 抽象（LocalDiskAudioStore）
  web/                        # Web 网页前端（React + TypeScript + Vite）
    src/
      features/
        player/               # 节目流播放与进度/歌词展示
        request-panel/        # 文字点歌与 wait/old_first 切换
        queue-history/        # 播放队列、生成队列(ETA)与历史曲库
        live-mic/             # 举手连麦、麦克风采集与 DJ 字幕
```

## 2. 分阶段里程碑与交付内容

### M1：控制面状态机、PostgreSQL 与 Mock Worker 闭环
- **交付范围**：
  - 搭建 `service`（NestJS + MikroORM）并接入本地 PostgreSQL（`ai_radio` 库），通过 MikroORM CLI 生成并校验首版迁移。
  - 实现 `Radio Director`、`Generation Scheduler`、`Track Cache & Quota Manager`、`REST API` 与 `WS /ws/rooms/:roomSlug`。
  - 提供内置可切换的 Mock Worker（模拟 `10s` 生成耗时与预置本地测试音频），跑通完整生命周期。
- **运行态验收**：
  - `pnpm -C service run typecheck` 与单测全部通过；
  - 迁移在空库执行 `up` + `check` 无漂移；
  - 并发提交点歌验证：同一 `client_session_id` 第 2 个活跃请求被拒绝；`old_first` 立即插入最匹配历史曲目；队列 ETA 随完成耗时自动校准；超配额淘汰仅删音频文件并保留曲目元数据。

### M2：Python Audio Mixer 与 ACE Music Worker 真实接入
- **交付范围**：
  - 搭建 `media-worker` 框架，实现 `LocalDiskAudioStore`、`ACE Music Worker` 真实推理调用与 FFmpeg `Opus 128kbps` 转码（生成后清理临时 float32 文件）。
  - 实现 `Audio Mixer`：单房间单次混音、曲末 `2.5s` 交叉淡化、下行音频流输出，以及与控制面的 `/internal/v1/*` 双向联动。
- **运行态验收**：
  - 提交自然语言点歌后，ACE Worker 实际生成成曲并落盘 `storage_key`，`Radio Director` 在自然切歌点无缝切入播放；
  - 实测 `throughput_ratio` 正确回写 `worker_metrics` 并刷新前端 ETA；
  - 连续播放 3 首以上曲目无爆音、无断流，Worker 异常重启后未完成任务在租约到期后自动重调度。

### M3：Live Gateway 与 AI DJ 实时语音连麦
- **交付范围**：
  - 实现 `Live Gateway` 与 `LiveProviderAdapter` 适配层（结合参考项目的实时音频收发、VAD/打断处理与 Tool Calling 编排）。
  - 打通浏览器举手连麦（`mic/acquire` → `mic_lease_token` → 上行纯人声流）与 AI DJ 语音输出进入 `Audio Mixer` 触发自动 ducking（`-14 dB`）。
  - 接入全部 7 个 Live Agent 工具及实时 `radio_state_brief` 上下文注入。
- **运行态验收**：
  - 2 个浏览器标签页同时在线：A 连麦时 B 无法抢麦；A 口头点歌触发 `request_song`，DJ 语音播报排队位置与 ETA，A 口头选择“先听旧的”触发 `set_wait_policy("old_first")` 立即切入缓存旧歌；
  - DJ 说话与听众说话期间音乐自动 ducking，说完恢复；连麦听众插话可打断 DJ 播报；
  - 确认节目音乐不回送至 Live API（无自激循环触发误识别）。

### M4：Web 控制台联调与 24h 连续播放稳定性验证
- **交付范围**：
  - 完成 `web` 单页控制台（播放器 + 歌词、举手连麦、文字点歌、双队列实时 ETA、历史曲库重播/原配方再生/收藏防淘汰）。
  - 实现电台空闲时历史池轮播与低优先级自动补歌。
- **运行态验收**：
  - `pnpm -C web run build` 通过；
  - 连续无干预运行与多听众并发收听验证，确认无内存泄漏、无队列卡死、磁盘配额预警与淘汰策略按预期触发。
