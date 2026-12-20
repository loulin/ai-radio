# Midnight FM

[English](./README.md) | [简体中文](./README.zh-CN.md)

**AI 生成的深夜直播电台——一座共享、严格直播的电台。**

**状态：lean-launch 产品，2026-12-19。** 本 README 只描述已挂载的上线产品：`app/lib/src/app/launch_radio_app.dart`、`web/src/launch/` 与 `service/src/modules/launch`。旧的对话式 AI 主播、PCM 广播与私享房设计不属于 lean-launch 产品，仅作为历史附录保留在 [docs/README.md](./docs/README.md)。

## 当前 lean launch 是什么

Midnight FM 是一座共享电台，按时钟驱动的排期播放 AI 生成的曲目。没有账号：无需登录，也不收集姓名或邮箱。收听不需要 token；点歌、举报等写操作使用服务端签发的匿名 guest token 做限流。产品界面文案支持十种语言（默认英文）；具有约束力的法律正文仍以英文提供，并显示本地化提示。

| 方面 | 当前行为 |
| :--- | :--- |
| 入口 | 一个 `Start listening` 动作。18+ 提示只在法务页 / 页脚，不是阻塞式勾选框。 |
| On Air | 展示当前曲目、简介、只读的直播进度、`Up next`、播放 / 暂停、静音、喜欢、分享与 `More options` 菜单。它是 Flutter 的一个标签页，也是 Web 的主舞台。 |
| 严格直播 | 进度仅用于展示：没有拖动、快进、跳过或点播下一首。暂停只停止本设备。`Play`（包括系统媒体控件）会重新请求 `GET /v1/station/now`，回到当前直播位置；界面文案是 `Play rejoins the live station.` |
| 点歌 | 文字点歌表单。默认走曲库优先：命中返回 `library_match` 并排到当前曲目之后。没有可接受匹配时，返回 `no_match` 与最多三首可直接点播的 `similar_tracks`。曲库行以 `Request` 为主操作。 |
| 曲库 | Flutter 的标签为 `Songbook`、`Liked`、`Recent`；Web 抽屉为 `Browse`、`Liked`、`Recent`。搜索调用 `GET /v1/library?q=`，按标题、简介、标签、唱腔与语言排序（受控词表加同义词；不使用 embedding 模型）。Liked 与 Recent 只保存在本设备。Recent 按最新优先、按 id 去重、最多 20 条；Flutter 连续播放 5 秒、Web 连续播放 3 秒后记录。 |
| 睡眠定时 | `15`、`30` 或 `60` 分钟，也可取消。最后 30 秒渐弱至静音，随后暂停并保持暂停；之后手动 `Play` 会回到直播并恢复音量。 |
| 分享 | 把当前或刚点播的曲目分享为 `https://radio.lodejs.org/?track=<uuid>`。落地页调用 `GET /v1/tracks/:id`；曲目下播后链接仍可解析，并提供收听直播的入口。 |
| 系统媒体 | Flutter 通过 `audio_service` 提供 Android 通知 / iOS Now Playing 界面，支持远程播放 / 暂停、简介与封面（三张内置 `media_art_*.jpg` 之一按 track id 确定性选择）。Web 使用 Media Session 元数据及 play/pause/stop 处理器。两者都没有 seek 或 skip。 |
| 举报 | `Report this track` 位于 On Air 的 More options 与每个曲库行的 More options。支持原因、可选详情、限流，以及通过内部 launch API 下架。 |

当前界面实际使用的标签包括 `On Air`、`Request`、`Library`、`Songbook`、`Browse`、`Liked`、`Recent`、`Start listening`、`AI-generated music`、`Pause`、`Play`、`Up next`、`More options`、`Save to Liked`、`Remove from Liked`、`Share this track`、`Sleep timer`、`Report this track`。

### 不属于当前 lean launch 的内容

| 未上线内容 | 状态 |
| :--- | :--- |
| AI 主播暖暖、MOSS-Live 1.1、双向语音 / 连麦 | 未启用。默认配置中 `voice_call_in.enabled` 与 `ai_dj_live_voice.enabled` 为 false；当前客户端没有入口。 |
| PCM 流、48 kHz 混音、ducking、WebSocket 房间播放 | 已由 HTTP 时间轴与普通音频文件（`m4a`）替代。已退役的公开房间 REST 与 WebSocket 路由不再挂载；launch 客户端只使用 `/v1`，仅显式开启生成时保留强认证的内部 worker 桥。 |
| 私享房 / 切换房间 | `private_room.enabled=false`；launch 只有一座共享电台。 |
| 独立生成队列页面与等待策略选择 | 不在 launch 界面中。默认关闭实时生成（`live_song_generation.enabled=false`）；显式启用的部署才会有 `queued` 点歌状态。 |
| 旧五屏 App / 四态 Web | 已挂载的是 `LaunchShell`（三个标签页）与 lean Web 启动应用（On Air 主舞台加 Request、Library 抽屉）。旧屏幕源码已从 Flutter App 移除。 |
| 多语言界面 / RTL | launch 支持十种语言：`en`、`zh-CN`、`ja`、`ko`、`es`、`fr`、`de`、`pt`、`ru`、`ar`（阿拉伯语为 RTL）。Settings 提供以各语言原生名称显示的语言选择器，选择本地持久化，也支持 `?lang=`。法律正文保持英文并显示本地化提示。 |
| 浏览器 WebGPU 生成、付费订阅、cloud live relay、official ACE API | flag 默认 false。 |
| 账号、跨设备同步、在线听众数 | launch 未实现，也不展示虚构数字。 |
| 商店链接 | 仅当 `PUBLIC_IOS_STORE_URL` / `PUBLIC_ANDROID_STORE_URL` 是非空 HTTPS URL 时，更新页才显示商店按钮；默认值为空。 |

## 架构概览

| 组件 | 目录 | 本地端口 | 当前职责 |
| :--- | :--- | :--- | :--- |
| 控制面 | `service/` | `3300` | NestJS + PostgreSQL/MikroORM。`/v1` 下的 launch API、持久化虚拟时间轴、flags、guest token、点歌、举报与下架、本地 CDN 代理和 fallback manifest。 |
| Web 客户端 | `web/` | `3320` | React 19 + TypeScript + Vite。`src/launch/`：HTMLAudioElement 时间轴播放器、Media Session、localStorage 的 Liked/Recent、睡眠定时、分享落地页。 |
| Flutter 客户端 | `app/` | — | iOS / Android。`just_audio` + `audio_session` + `audio_service`；Riverpod 的 `TimelineController`；负责 Now Playing 的 `RadioAudioHandler`。 |
| 媒体服务 | `media-worker/` | `3310` | 默认 CDN-only：内部只读 `/media/v1/cdn/*` 与健康检查，供控制面的 `/tracks/:file` 代理使用。`LEGACY_RUNTIME_ENABLED=true` 只是已退役语音/混音/生成栈的显式开发开关，生产会拒绝启用。 |

播放链路：`bootstrap.json` -> `GET /v1/config` -> `GET /v1/station/now` -> `audio_path` 指向的 CDN URL -> `just_audio`（App）或 `HTMLAudioElement`（Web）播放 `m4a`。客户端用经 RTT 校正的服务端时钟计算直播偏移并对齐播放位置。Flutter 客户端把当前曲目与最多两首可播的 `upcoming_tracks` 装入同一个原生队列，每 15 秒轮询发现排期变化时替换尚未播放的队尾，并在原生 `currentIndex` 事件上切歌与补齐队尾，不停止播放器；Web 使用曲目元数据并自行预取下一首。重试失败后使用 `/manifests/fallback.json` 上按时钟对齐的 fallback（`Backup playlist`）。launch 播放不经过 WebSocket 房间状态，也不经过 PCM 流。

客户端分工：Flutter 的 `TimelineController` 通过 `TimelineAudioPort`（`JustAudioTimelinePort`）持有时间轴状态机；`audio_session` 是唯一音频焦点持有方；`RadioAudioHandler` 把状态同步到系统媒体界面。Web 的 `useTimelinePlayer` 包装一个 `HTMLAudioElement`，预加载下一首，并在浏览器允许时使用真实的 WebAudio analyser。两端都依据 `GET /v1/config` 的 `radio_playback`、`text_song_request`、`library_browse`、`report_button`、maintenance 与 release gate 显示或隐藏入口。

### Launch HTTP 接口一览

| 方法与路径 | 用途 |
| :--- | :--- |
| `GET /v1/config` | 功能 flags、kill switch、维护状态、版本门槛、模型提供方与服务端时间。带 ETag / TTL 缓存。 |
| `POST /v1/session` | 签发匿名 guest token（Web 用 HttpOnly cookie，App 用 Bearer token）。不存在用户账号。 |
| `GET /v1/station/now` | 当前曲目、`server_time_ms`、`schedule_version`、`offset_sec`、`ends_at_ms`、`next_track`，以及最多两首完整可播的 `upcoming_tracks`（含 `audio_path`、`duration_sec`、`started_at_ms`、`ends_at_ms`）。 |
| `GET /v1/library?q=&limit=&offset=` | 可播且未下架曲库；带查询时按语义相关度排序。 |
| `POST /v1/requests` | 文字点歌（`prompt`）或直接点曲（`track_id`）；返回 `library_match`、`queued` 或 `no_match`，并按实际响应返回队列位置 / ETA。 |
| `GET /v1/requests/:id` | 当前 guest token 自己的点歌状态。 |
| `GET /v1/tracks/:id` | 分享落地页所需的曲目元数据；曲目不在播后链接仍可解析。 |
| `POST /v1/report` | 按原因举报曲目，可附带详情。 |
| `GET /tracks/:file`、`GET /manifests/fallback.json` | 本地音频代理（支持 Range / HEAD）与按时钟对齐的 fallback manifest。 |
| `/internal/v1/launch/*` | 仅运维使用的 flags、下架与状态接口（需要 `X-Internal-Token`）。 |

## 本地运行

前置条件：Node.js >=22.17、pnpm 10.33、PostgreSQL、Python 3.11+ 与 `uv`，以及运行 App 所需的 Flutter。以下命令从仓库根目录执行，先进入 `products/ai-radio/`。

```bash
cd products/ai-radio
pnpm install
cp service/.env.example service/.env
createdb ai_radio
pnpm -C service run mikroorm:migration:up
pnpm -C service run seed

cd media-worker
cp .env.example .env
uv venv && source .venv/bin/activate
uv pip install -r requirements.txt
cd ..

./scripts/dev.sh   # service :3300, media-worker :3310, web :3320
```

打开 http://127.0.0.1:3320，点击 `Start listening`。`./scripts/dev.sh` 会启动 NestJS 服务、Python 媒体服务与 Vite 开发服务器。也可以分别运行 `pnpm -C service run dev`、`pnpm -C web run dev` 以及下面的 Flutter 命令。

Flutter App：

```bash
cd products/ai-radio/app
flutter pub get
flutter run
```

Debug 默认指向 `127.0.0.1`：bootstrap 为 `http://127.0.0.1:3320/bootstrap.json`，API 与 CDN 为 `http://127.0.0.1:3300`，Web origin 为 `http://127.0.0.1:3320`。在 Android 真机或模拟器上，先执行 `adb reverse tcp:3300 tcp:3300` 与 `adb reverse tcp:3320 tcp:3320`。可用 `--dart-define` 覆盖 `AI_RADIO_BOOTSTRAP_URL`、`AI_RADIO_API_ORIGIN`、`AI_RADIO_CDN_ORIGIN`、`AI_RADIO_WEB_ORIGIN`，以更换 bootstrap 或内置 fallback 的环境。

本地播放需要可用的曲目及其 CDN `.m4a` 文件位于 `media-worker/data/` 下；该数据目录被 gitignore，新克隆的仓库不包含生成的曲库。导入与 CDN 准备脚本位于 `scripts/launch/`（`import-ace-catalog.mjs`、`prepare-cdn-audio.sh`）。默认 launch 播放链路不需要 MOSS 或 ACE 推理服务。

媒体服务默认只启用 CDN-only 运行时，不启动 MOSS、混音器、ACE worker 或文本模型会话。生产环境要求 `INTERNAL_TOKEN` 与 `GUEST_TOKEN_SECRET` 均非空、非公开默认值且至少 32 字符，否则服务拒绝启动。部署在可信反向代理后时，用跳数或 IP/CIDR 列表显式设置 `TRUST_PROXY`；默认不信任转发头。

## 生产 origin

| 用途 | URL |
| :--- | :--- |
| Web / 分享落地页 | `https://radio.lodejs.org` |
| API | `https://radio-api.lodejs.org` |
| CDN | `https://radio-cdn.lodejs.org` |
| Bootstrap | `https://radio.lodejs.org/bootstrap.json` |
| 隐私政策 / 条款 | `https://radio.lodejs.org/privacy` / `https://radio.lodejs.org/terms` |
| 支持邮箱 | `radio-support@lodejs.org` |

这些是 `web/public/bootstrap.json`、Vite 构建期 bootstrap 注入（`web/vite.config.ts`）、`app/lib/src/core/launch/launch_bootstrap.dart` 与 `service/.env.example` 中的 release 默认值。`web/src/launch/bootstrap.ts` 推导合法的同源内置形状（本地回环开发使用本机 API/CDN 端口）；release 页面通过构建期注入取得生产 origin。本仓库快照不能证明这些地址的部署、DNS 或 TLS 已生效。

## 测试与验证边界

```bash
pnpm -r typecheck
pnpm -r test
pnpm -r build
cd app && flutter analyze && flutter test
```

`pnpm -r` 覆盖 `service` 与 `web`；相关脚本存在于根目录、service 与 web 的 `package.json`。`flutter test integration_test/launch_e2e_test.dart -d <device-id>` 会在完成上述 `adb reverse` 后，对本地栈运行 launch 端到端流程。

截至 2026-12-19，该仓库快照通过 `flutter analyze --no-pub`（无问题）、`flutter test --no-pub`（256 passed）、Web 测试（21 个测试文件 / 197 项）和 Web typecheck，service 测试（19 suites / 228 tests），media-worker 测试（100 passed / 37 subtests）；当日 Android 与 iOS 模拟器构建成功。当日内部设备记录（不随仓库分发）显示 Android Pixel 8 上的系统媒体键、后台播放与睡眠定时路径已检查，iOS 模拟器回归通过；这些仅是该快照的观测值，不代表其他机器也通过。仍需人工验证的项目包括实体 iPhone 锁屏控件、真实扬声器声音、有线或蓝牙媒体键、来电 / 路由切换打断、真实 15/30/60 分钟到期，以及生产托管、R2、DNS 与商店提交。客户端文案已说明人声（如有）为合成，且没有麦克风录音权限或插件。

## 文档

- [文档索引](./docs/README.md)
- [产品需求](./docs/product/prd.md) · [交互规范](./docs/product/interaction-spec.md) · [内容与政策](./docs/product/content-and-policy.md)
- [移动端文档](./docs/mobile/README.md) · [视觉系统](./docs/design/midnight-fm-visual-system.md)
- [Flutter App README](./app/README.md)

## 源码地图

| 范围 | 文件 |
| :--- | :--- |
| App launch | `app/lib/src/app/launch_radio_app.dart`、`app/lib/src/features/launch/`、`app/lib/src/core/launch/` |
| App 音频 | `app/lib/src/core/launch/timeline_controller.dart`、`app/lib/src/core/launch/just_audio_timeline_port.dart`、`app/lib/src/core/audio/radio_audio_handler.dart` |
| Web launch | `web/src/launch/LaunchApp.tsx`、`useTimelinePlayer.ts`、`api.ts`、`flags.ts`、`localLibrary.ts`、`mediaSession.ts` |
| Service launch | `service/src/modules/launch/`、`service/src/migrations/` |
| 内置封面 | `app/assets/images/media_art_lamp.jpg`、`media_art_city.jpg`、`media_art_forest.jpg` |
