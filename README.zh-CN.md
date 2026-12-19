# Midnight FM — AI Radio

[English](./README.md) | [简体中文](./README.zh-CN.md)

> **一座 24 小时在线的对话式 AI 公共电台。**  
> 随时打开收音机，一边听歌一边点歌，也可以随时连麦，和 AI 主播 **暖暖** 聊歌、切歌、参与选择接下来的节目。

---

## 为什么做 AI Radio？

大多数 AI 写歌工具都是「输入提示词 → 盯着进度条干等」。**Midnight FM** 把它变成了一座真正的电台——**实时对话、音频播控、歌曲生成三条链路彼此独立，互不卡顿**：

- **AI 语音主播（MOSS-Live 1.1）** — 点击「连麦聊聊」即可直接开口与 AI 主播暖暖对话：点歌、切歌、重播老歌，或者在新歌制作间隙聊聊天。
- **不中断播放的点歌队列** — 点歌自动进入公平队列并实时估算等待时间，新歌制作期间电台照常播出，绝不冷场。
- **等待方式由你决定** — 新歌还在制作时，可以自由选择**「等新歌，听暖暖聊聊」**，或者**「先放首老歌垫垫」**。
- **电台级实时混音** — 48 kHz 单路广播混音；每首歌完整播放到自然结尾，曲间保留可配置的静音停顿 `TRACK_GAP_MS`（默认 `2000ms`）再切到下一首；手动切歌仍即时响应并做短淡入淡出；暖暖播报或听众连麦时，背景音乐自动平滑压低 `-14 dB`。
- **24 小时自动 DJ** — 服务每 15 秒巡检一次，按清晨 / 午后 / 傍晚 / 深夜时段自动预生成并缓冲 1 首低优先级新歌；曲目默认时长调整为常见的 3 分 30 秒，可设置 `AUTOFILL_ENABLED=false` 关闭，或用 `AUTOFILL_TARGET_DURATION_SEC` 调整时长（15–300 秒）。
- **1000 首滚动曲库** — 收藏和在播曲目受到保护；默认上限为 1000 首 / 8 GiB，容量紧张时优先回收生成的曲目，导入的策展曲库不会被自动淘汰。

---

## 架构一览

| 模块 | 目录 | 默认端口 | 职责 |
| :--- | :--- | :--- | :--- |
| **控制面服务** | `service/` | `:3300` | NestJS + PostgreSQL（MikroORM）。负责房间状态、点歌队列与 ETA 估算、连麦麦位锁、实时 WebSocket 广播。 |
| **媒体与制歌服务** | `media-worker/` | `:3310` | Python FastAPI。负责 MOSS-Live 1.1 实时语音桥接、48 kHz 混音与闪避、ACE Music 制歌任务（支持 `mock` / `http`）及本地音频存储。 |
| **网页收音机** | `web/` | `:3320` | React 19 + TypeScript + Vite。Welcome / On Air / Voice / Discover 四态沉浸式深夜电台；毛玻璃抽屉收纳点歌、曲库、歌单、电台与声场设置。界面支持十种语言，包含 RTL 阿拉伯语。 |
| **移动端 App** | `app/` | — | Flutter（iOS / Android）。直播、点歌、连麦、歌单、曲库五屏；PCM 收听与连麦上行。见 [移动端文档](./docs/mobile/README.md)。 |

---

## 快速开始

### 环境准备

- **Node.js** 与 **pnpm**
- **PostgreSQL**（本地安装，或使用下方容器模式）
- **Python 3.11+** 与 **uv**
- *(可选)* **Flutter 3.44+**（用于移动端 App）
- *(可选)* **ffmpeg**（用于 Opus 音频转码）以及 **MOSS-Live API Key**（用于开启 AI 语音主播）

### 1. 安装 Node 依赖

从仓库根目录进入产品目录，后续命令均在 `products/ai-radio/` 下执行：

```bash
cd products/ai-radio
pnpm install --ignore-scripts
```

### 2. 初始化 PostgreSQL 与默认电台

```bash
cp service/.env.example service/.env
createdb ai_radio
pnpm -C service run mikroorm:migration:up
pnpm -C service run mikroorm:migration:check
pnpm -C service run seed
```

### 3. 配置 Python 媒体服务

```bash
cd media-worker
cp .env.example .env
uv venv && source .venv/bin/activate
uv pip install -r requirements.txt
cd ..
```

编辑 `media-worker/.env`：
- `MOSS_API_KEY`：填入你的 MOSS-Live 1.1 密钥（默认主播音色为 **暖暖** `6c3152b1-1d4f-4e49-ade3-09f447712fec`）；留空则以离线待机模式启动。
- `ACE_BACKEND`：默认 `mock`，可离线快速体验完整电台闭环；接入本地真实 ACE Music 服务时，配置 `ACE_BACKEND=http`、`ACE_API_HOST=127.0.0.1`、`ACE_API_PORT=23765`。

### 4. 一键启动三端服务

```bash
./scripts/dev.sh
```

若要连接本地真实 ACE Music 服务：

```bash
ACE_BACKEND=http ACE_API_PORT=23765 ./scripts/dev.sh
```

在浏览器打开 `localhost:3320`，点击**「开始收听」**，即可体验点歌、切歌与连麦聊歌。

---

## 本地音乐文件

可播放的音频存放在 `media-worker/data/audio/`，每首歌的 `storage_key` 都是相对该目录的路径：

```text
media-worker/data/audio/tracks/<station-id>/<audio-id>.opus
```

按曲目编号列出所有可用歌曲及其本地路径：

```bash
curl -s 'http://127.0.0.1:3300/api/v1/rooms/main/tracks?limit=100' \
  | jq -r '.items[] | select(.audio_status == "available") | "#\(.track_no)\t\(.caption)\tmedia-worker/data/audio/\(.storage_key)"'
```

`track_no` 按生成顺序递增且不会改变。已归档曲目会保留编号和元数据，但音频文件已被移除。

当前播放卡片、待播队列和曲库中的可播曲目旁都有下载按钮，文件会保存为 `<编号> - <曲名>.opus`。

---

## 容器化开发

可将 PostgreSQL、控制面与网页端运行在容器中，同时将媒体服务与 ACE Music 推理保留在宿主机（方便调用本地 GPU 与音频环境）：

```bash
./scripts/container.sh up        # 默认端口：13300 / 13320 / 55433
./scripts/container.sh verify
./scripts/container.sh down      # 停止容器并保留数据库数据卷
```

如需沿用默认开发端口，可显式覆盖：

```bash
AI_RADIO_SERVICE_PORT=3300 AI_RADIO_WEB_PORT=3320 \
  ./scripts/container.sh up
```

完整拓扑、镜像与常见问题见 [容器化开发指南](./docs/development/container-dev.md)。

---

## 检查与测试

```bash
# 控制面（NestJS）
pnpm -C service run typecheck
pnpm -C service run test

# 网页端（React + Vite）
pnpm -C web run typecheck
pnpm -C web run test
pnpm -C web run build

# 媒体与制歌服务（Python）
pytest media-worker/tests

# 移动端 App（Flutter，可选）
cd app
flutter pub get
flutter analyze
flutter test
```

---

## 相关文档

- [文档总览](./docs/README.md) — 产品需求、系统架构、数据模型与接口契约
- [MOSS-Live 1.1 接入设计](./docs/architecture/moss-live-integration.md) — 语音握手、工具调用转发与 60 分钟无感轮换
- [移动端 App](./docs/mobile/README.md) — Flutter 架构、UI/UX 规范与测试基线
- [容器化开发指南](./docs/development/container-dev.md) — 容器启动脚本、端口映射与排障说明
