# ADR-001：后端采用 NestJS 控制面 + Python 媒体与 ACE Worker 双服务架构

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

- **状态**：已采纳
- **日期**：2026-12-15
- **适用范围**：本仓库

## 1. 背景

AI Radio 同时包含两类差异显著的工作负载：
1. **业务控制面**：房间状态机、公平排队与租约调度、PostgreSQL 事务与迁移、缓存淘汰配额、REST API、WebSocket 广播，以及后续接入 `playground` 平台能力（`platform/iam`、`platform/authz`）。
2. **媒体与 AI 推理面**：ACE Music 本地 GPU 音乐生成（Python/PyTorch/MLX 生态）、FFmpeg 转码、实时 PCM 混音/ducking/crossfade，以及与 Live API 的低延迟双向语音流桥接。

需要决定后端采用单一 Python 进程，还是拆分为 NestJS 控制面 + Python 媒体/ACE Worker。

## 2. 方案对比

| 维度 | 方案 A：纯 Python 单体（FastAPI） | 方案 B：NestJS 控制面 + Python 媒体/ACE Worker（采纳） |
| :--- | :--- | :--- |
| **与 `playground` 仓库复用** | 无法直接复用仓库内成熟的 NestJS + PostgreSQL + MikroORM 工具链与后续 `platform/iam` SDK | 控制面完全复用仓库工程基线（TypeScript 严格类型、MikroORM 迁移、Docker compose 规范） |
| **音频与推理生态集成** | 最直接 | Python 侧专注 Live Gateway、Audio Mixer 与 ACE Music Worker，生态同样零阻碍 |
| **状态一致性与扩展性** | 业务状态与音频事件循环耦合在同一进程，GIL 与音频缓冲易相互干扰 | 控制面无状态 I/O 与媒体面实时音频/GPU 推理天然隔离；未来多 Worker 池与多房间拆分无需重写 |
| **初期开发成本** | 最低（单语言、无内部 HTTP/WS 契约） | 略高（需定义 `/internal/v1/*` 内部契约），但契约本身就是未来多节点扩展的必经边界 |

## 3. 决策

采纳 **方案 B（NestJS 控制面 + Python 媒体/ACE Worker）**：

- **控制面 (`service/`)**：使用 NestJS + TypeScript + PostgreSQL + MikroORM。全系统所有业务表写入仅通过控制面完成。
- **媒体与推理面 (`media-worker/`)**：使用 Python 3.11+（FastAPI / asyncio）托管 `Live Gateway`、`Audio Mixer` 与 `ACE Music Worker`，通过版本化内部契约（`/internal/v1/*`）与控制面通信，不直接读写 PostgreSQL。
- **前端 (`web/`)**：使用 TypeScript + React/Vite，面向控制面获取状态与提交点歌，面向媒体面接入音频广播与连麦。

## 4. 后果与约束

- **正面影响**：
  - 数据库 Schema、事务锁与迁移完全受 MikroORM 统一管理，避免双语言各自维护模型导致漂移。
  - 媒体面崩溃或重启不会损坏业务状态；GPU 推理重负载不会阻塞 WebSocket 状态广播和点歌响应。
- **需承担的成本**：
  - 需要在开发前期即定义清晰的 `/internal/v1/*` 控制面↔媒体面契约，并在本地启动脚本中同时编排两个进程与 PostgreSQL。
