# AI Radio 容器化开发环境

> **Historical design (pre-lean-launch, not current product).** This document describes the retired conversational AI host / PCM / room design. Current product: [PRD](../product/prd.md) · [Interaction spec](../product/interaction-spec.md).

本文档定义 AI Radio 在本地以容器运行控制面与 Web 的拓扑、镜像构建方式、运行命令与验收结果。媒体面（media-worker）与 ACE Music 保持宿主机进程，不在本编排范围内。

## 1. 范围与拓扑

| 组件 | 运行位置 | 端口 | 说明 |
| :--- | :--- | :--- | :--- |
| PostgreSQL 16 | 容器 `postgres` | 容器 `5432` | 控制面权威存储，数据持久化到 compose 卷 |
| control-plane service | 容器 `service` | 容器 `3300` | NestJS + MikroORM，启动前执行 migration 与 seed |
| web | 容器 `web` | 容器 `3320` | React 19 + Vite 开发服务器，提供页面并代理 API/WS |
| media-worker | 宿主机进程 | `127.0.0.1:3310` | Python 媒体/混音面，需要访问宿主机 ACE Music 与 MOSS |
| ACE Music | 宿主机进程 | `127.0.0.1:23765` | 音乐生成推理服务，仅在宿主机可用 |

```text
host browser ── 127.0.0.1:13320 ──▶ web (Vite :3320)
                                     ├─ /api, /ws/rooms ─────────────▶ service:3300
                                     └─ /stream, /ws/media ──▶ host.docker.internal:3310

service:3300 ── postgres:5432
            └─ host.docker.internal:3310 ──▶ media-worker（宿主机）──▶ ACE Music 127.0.0.1:23765 / MOSS
```

`service` 与 `web` 通过 compose 网络内的服务名解析控制面，通过 `host.docker.internal` 访问宿主机媒体面；两个容器均声明 `extra_hosts: host.docker.internal:host-gateway`，因此 Linux 上的 Docker Engine 与 macOS/Windows 的 Docker Desktop 使用同一份编排。

## 2. 端口

宿主机端口刻意避开 AI Radio 默认的 `3300`/`3310`/`3320` 以及其它 Postgres 容器占用的 `5432`，全部绑定在 `127.0.0.1`，并可通过环境变量覆盖：

| 服务 | 容器端口 | 宿主机默认端口 | 覆盖变量 |
| :--- | :--- | :--- | :--- |
| postgres | `5432` | `55433` | `AI_RADIO_POSTGRES_PORT` |
| service | `3300` | `13300` | `AI_RADIO_SERVICE_PORT` |
| web | `3320` | `13320` | `AI_RADIO_WEB_PORT` |
| media-worker（宿主机） | — | `3310`，由 `VITE_MEDIA_HOST`/`MEDIA_WORKER_HOST` 指向 | `AI_RADIO_MEDIA_WORKER_HOST`、`AI_RADIO_MEDIA_WORKER_PORT` |

## 3. 前置条件

- Docker Engine 24+ 或 Docker Desktop，`docker compose` v2。
- 本仓库根目录即独立 pnpm workspace：`pnpm-workspace.yaml` 声明 `service`、`web`，`pnpm-lock.yaml` 是唯一 lockfile。修改 `service/package.json` 或 `web/package.json` 后需在仓库根重新生成该 lockfile，镜像构建使用 `--frozen-lockfile`，lockfile 与 `package.json` 不一致时构建会失败。
- 可选：宿主机运行 media-worker 以验证 `/stream`、`/ws/media` 代理与点歌链路：

  ```bash
  cd media-worker
  ACE_BACKEND=mock CONTROL_PLANE_HOST=127.0.0.1 CONTROL_PLANE_PORT=13300 \
    .venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 3310
  ```

  `CONTROL_PLANE_PORT` 必须与 `AI_RADIO_SERVICE_PORT` 一致（默认 `13300`；若按 `3300` 覆盖容器端口，则这里也填 `3300`）。macOS 的 Docker Desktop 可将 `host.docker.internal` 转发到宿主机 loopback 服务；Linux 上 `host-gateway` 指向 docker bridge 网关，媒体面必须监听 `0.0.0.0` 才能被容器访问。

## 4. 快速开始

```bash
./scripts/container.sh up
```

该命令执行 `docker compose -f infra/compose/ai-radio.dev.yml up -d --build --remove-orphans`，成功后输出：

- Web 控制台：`http://127.0.0.1:13320`
- 控制面健康检查：`http://127.0.0.1:13300/health`
- 房间状态：`http://127.0.0.1:13300/api/v1/rooms/main/state`

验收与停止：

```bash
./scripts/container.sh verify   # 等待健康检查、查询 migration 与 seed 结果
./scripts/container.sh down     # 停止容器，保留数据库卷
./scripts/container.sh reset    # 停止并删除数据库卷后重新启动
```

## 5. 实现说明

### 5.1 镜像

| 文件 | 作用 |
| :--- | :--- |
| [`infra/compose/ai-radio.dev.yml`](../../infra/compose/ai-radio.dev.yml) | 独立 compose 项目 `ai-radio-dev`：postgres + service + web，网络 `ai-radio-dev`，卷 `ai-radio-dev_ai-radio-postgres-data` |
| [`infra/docker/service.Dockerfile`](../../infra/docker/service.Dockerfile) | 两阶段构建：过滤安装 `@ai-radio/service...` 依赖、`nest build`，运行阶段以 `node` 用户启动 |
| [`infra/docker/web.Dockerfile`](../../infra/docker/web.Dockerfile) | 单阶段开发镜像：过滤安装 `@ai-radio/web...` 依赖，运行 Vite dev server |
| [`infra/docker/service-entrypoint.sh`](../../infra/docker/service-entrypoint.sh) | 迁移 → seed → 启动 Nest |
| [`infra/docker/service.Dockerfile.dockerignore`](../../infra/docker/service.Dockerfile.dockerignore) / [`web.Dockerfile.dockerignore`](../../infra/docker/web.Dockerfile.dockerignore) | 以仓库根目录为构建上下文时排除 `.env`、`node_modules`、`dist`、虚拟环境、媒体面与文档 |

约束与取舍：

- 基础镜像 `node:24-bookworm-slim`，`pnpm` 固定为根 `package.json` 声明的 `10.33.0`（通过 `npm install -g pnpm@10.33.0` 固定版本，不依赖 corepack 在线元数据）。
- Dockerfile 使用 Docker Engine 内置的 Dockerfile 前端，不声明 `# syntax=` 指向 `docker/dockerfile`，构建过程不解析外部前端镜像，网络受限时仍可重复构建。
- 依赖安装只针对单个 workspace 包：`pnpm install --filter @ai-radio/service... --frozen-lockfile --ignore-scripts`（web 同理），使用仓库根 `pnpm-lock.yaml`，不在镜像内改写依赖。
- 构建上下文为仓库根目录（本产品独立 workspace），`COPY` 只包含 `pnpm-lock.yaml`、`pnpm-workspace.yaml`、对应包的 `package.json`、源码与构建配置；`service/.env`、`media-worker/`、`docs/` 不进入构建上下文，也不会烘焙进镜像。构建上下文实测约 270–400 KB。
- 镜像内文件统一归属非特权 `node` 用户（uid/gid 1000），运行阶段不使用 root。
- service 运行阶段保留工作区依赖（含 devDependencies），以便直接执行仓库声明的 `mikroorm:migration:up` 与 `seed` 脚本；这是本地开发镜像的体积取舍，生产镜像需要单独的依赖裁剪。
- web 镜像是 Vite 开发服务器而非静态产物镜像，代码以镜像快照为准；修改 `web/src` 后需重新 `build`/`up`。

### 5.2 service 启动流程

入口脚本按顺序执行并从 `/workspace/service` 启动：

1. `pnpm run mikroorm:migration:up`：应用 `src/migrations` 中未执行的迁移，记录到 `mikro_orm_migrations`。
2. `pnpm run seed`：按 `slug` 幂等写入默认电台 `midnight-fm` 与公共房间 `main`。
3. `node dist/main.js`：NestJS 监听 `0.0.0.0:3300`。

`AI_RADIO_RUN_MIGRATIONS=0`、`AI_RADIO_RUN_SEED=0` 可分别跳过前两步，用于复用已有数据库或故障排查。容器健康检查请求 `http://127.0.0.1:3300/health`，`start_period` 为 60 秒以覆盖迁移与 seed 时间；`web` 通过 `depends_on: service: condition: service_healthy` 等待控制面就绪。

### 5.3 web 代理

`web` 容器以 `pnpm exec vite --host 0.0.0.0 --port 3320 --strictPort` 启动，`vite.config.ts` 在启动时读取环境变量：

| 环境变量 | compose 取值 | 代理路径 |
| :--- | :--- | :--- |
| `VITE_CONTROL_HOST` / `VITE_CONTROL_PORT` | `service` / `3300` | `/api`、`/ws/rooms`（含 WebSocket） |
| `VITE_MEDIA_HOST` / `VITE_MEDIA_PORT` | `host.docker.internal` / `3310` | `/stream`、`/ws/media`（含 WebSocket） |

媒体面未运行时，`/api` 与页面仍可用，`/stream` 与 `/ws/media` 由 Vite 返回代理错误，属于预期行为。

## 6. 配置项

| 变量 | 默认值 | 用途 |
| :--- | :--- | :--- |
| `AI_RADIO_POSTGRES_USER` / `AI_RADIO_POSTGRES_PASSWORD` / `AI_RADIO_POSTGRES_DB` | `postgres` / `ai-radio-local-dev` / `ai_radio` | 容器数据库账号与库名，同时注入 service |
| `AI_RADIO_POSTGRES_PORT` | `55433` | 宿主机映射的 Postgres 端口 |
| `AI_RADIO_SERVICE_PORT` | `13300` | 宿主机映射的控制面端口 |
| `AI_RADIO_WEB_PORT` | `13320` | 宿主机映射的 Web 端口 |
| `AI_RADIO_MEDIA_WORKER_HOST` / `AI_RADIO_MEDIA_WORKER_PORT` | `host.docker.internal` / `3310` | service 与 web 访问宿主机媒体面的地址 |
| `AI_RADIO_INTERNAL_TOKEN` | `ai-radio-local-internal-token` | 控制面与媒体面之间的内部令牌，需与 media-worker 的 `INTERNAL_TOKEN` 一致 |
| `AI_RADIO_RUN_MIGRATIONS` / `AI_RADIO_RUN_SEED` | `1` / `1` | 是否在容器启动时执行迁移 / seed |
| `AI_RADIO_IMAGE_TAG` | `dev` | 镜像标签 |

compose 中的默认值仅用于本地开发。需要自定义凭据时通过 shell 环境或 `--env-file` 传入，不把 `.env` 加入构建上下文或提交到仓库。

## 7. 常用命令

```bash
# 渲染最终 compose 配置
docker compose -f infra/compose/ai-radio.dev.yml config

# 构建 / 启动 / 查看状态
docker compose -f infra/compose/ai-radio.dev.yml build
docker compose -f infra/compose/ai-radio.dev.yml up -d
docker compose -f infra/compose/ai-radio.dev.yml ps
docker compose -f infra/compose/ai-radio.dev.yml logs -f --tail=200 service web

# 直接查询数据库
docker compose -f infra/compose/ai-radio.dev.yml exec postgres \
  psql -U postgres -d ai_radio -c 'select slug from stations; select slug from rooms;'

# 修改源码后重建对应镜像
docker compose -f infra/compose/ai-radio.dev.yml build service && \
  docker compose -f infra/compose/ai-radio.dev.yml up -d service
```

## 8. 验证记录（2026-12-15）

环境：Docker Engine 29.10.1 / Compose v5.8.1，macOS，仓库根 `playground`。

| 检查 | 命令 | 结果 |
| :--- | :--- | :--- |
| 配置渲染 | `docker compose -f infra/compose/ai-radio.dev.yml config` | exit 0，解析出 3 个服务、端口 `55433/13300/13320`、`host.docker.internal=host-gateway` |
| 镜像构建 | `docker compose ... build` | `ai-radio-service:dev`、`ai-radio-web:dev` 构建成功；构建上下文 271 KB / 397 KB；`pnpm install --frozen-lockfile` 分别解析 515 / 76 个包，`nest build` 通过 |
| 启动顺序 | `docker compose ... up -d` | postgres `healthy` → service `healthy` → web 启动，全部容器 `healthy` |
| 控制面健康 | `curl http://127.0.0.1:13300/health` | `{"status":"ok","service":"ai-radio-control-plane"}` |
| 房间状态 | `curl http://127.0.0.1:13300/api/v1/rooms/main/state` | HTTP 200，返回 `slug=main`、`station.slug=midnight-fm` |
| Web 页面 | `curl -D- http://127.0.0.1:13320/` | HTTP 200，返回 `index.html`（标题 `Midnight FM · 24h AI Radio`）；Vite `v8.4.4` 启动耗时约 0.1 s |
| Vite 转换 | `curl http://127.0.0.1:13320/src/main.tsx` | HTTP 200 |
| Web → `/api` 代理 | `curl http://127.0.0.1:13320/api/v1/rooms/main/state` | HTTP 200，与控制面一致 |
| Web → `/stream` 代理 | 宿主机 media-worker（`:3310`）运行后 `curl -m 3 http://127.0.0.1:13320/stream/rooms/main/live.pcm` | HTTP 200 |
| Web → `/ws/media` 代理 | `websockets.connect('ws://127.0.0.1:13320/ws/media/rooms/main/listen')` | 握手成功 |
| Web → `/ws/rooms` 代理 | `websockets.connect('ws://127.0.0.1:13320/ws/rooms/main')` | 握手成功 |
| service → 宿主机媒体面 | 容器内 `fetch('http://host.docker.internal:3310/media/v1/health')` | HTTP 200，`ace_backend=http`、`moss_ready=true` |
| 迁移 | `select name from mikro_orm_migrations` | `Migration20261215000001_InitialSchema` |
| seed | `select slug from stations; select slug from rooms` | `station:midnight-fm`、`room:main` |
| 清理 | `container.sh down` | 容器与网络移除，`13300/13320/55433` 释放；数据库卷 `ai-radio-dev_ai-radio-postgres-data` 保留；宿主机 media-worker 由宿主机自行管理，不属于本栈 |

验证在 service 完成 MikroORM 7 迁移（`metadataProvider: ReflectMetadataProvider`、`allowGlobalContext: true`）之后执行；`/api/v1/rooms/main/state` 直连与经 Web 代理均为 HTTP 200。

## 9. 已知限制与故障处理

- **媒体面未容器化**：media-worker 依赖宿主机 ACE Music（`127.0.0.1:23765`）、MOSS 出站连接与本地音频目录，v1 保留宿主机进程；`service`、`web` 通过 `host.docker.internal` 访问它。
- **Linux 上的媒体面监听地址**：`host.docker.internal` 在 Linux 解析到 docker bridge 网关，media-worker 必须监听 `0.0.0.0:3310`（现有 `scripts/dev.sh` 固定 `127.0.0.1`，容器联调时使用 `uvicorn --host 0.0.0.0`）。
- **无源码热更新**：容器运行镜像内的源码快照，未挂载 bind mount；修改 `service/src` 或 `web/src` 后需重新 `build`。
- **web 镜像是开发服务器**：Vite dev server 仅用于本地联调，不是生产静态产物或反向代理方案。
- **数据库数据**：卷 `ai-radio-dev_ai-radio-postgres-data` 保留 seed 后的数据；需要干净库时执行 `container.sh reset` 或 `docker compose ... down -v`。
- **迁移文件变更后启动报 `42P07`（duplicate table）**：数据库卷中 `mikro_orm_migrations` 记录的是旧迁移名，新迁移会被当作未执行而重复建表。使用 `container.sh reset`（等价于 `docker compose ... down -v` 后重新 `up`）重建数据库，或手动对齐迁移记录；不要在没有确认数据归属时删除卷。
- **独立仓库与嵌入 monorepo 的差异**：本仓库根目录就是 AI Radio 的 pnpm workspace；作为 `playground` 的 subtree 发布时，所有命令仍以子树根为工作目录。不要在外层仓库根直接执行本产品的 `pnpm install`。
- **lockfile 与 package.json 不同步导致构建失败**：镜像内使用 `--frozen-lockfile`。修改 `service/` 或 `web/` 依赖后需在仓库根更新 `pnpm-lock.yaml`；依赖升级进行中直接重建可能拿到中间态源码，待升级完成后重试：

  ```bash
  docker compose -f infra/compose/ai-radio.dev.yml build
  docker compose -f infra/compose/ai-radio.dev.yml up -d
  ./scripts/container.sh verify
  ```

- **内部令牌一致性**：容器内 `INTERNAL_TOKEN` 与宿主机 media-worker 的 `INTERNAL_TOKEN` 不一致时，`/internal/v1/*` 调用返回 401；通过 `AI_RADIO_INTERNAL_TOKEN` 统一覆盖。
