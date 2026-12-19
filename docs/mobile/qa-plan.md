# Midnight FM Flutter App QA 计划

本文件定义移动端 v1 的质量门槛、测试分层、状态矩阵与验收口径。测试结果属于单次执行产物，只写会话回复，不提交到仓库。

## 1. 质量门槛

- `flutter analyze`：0 errors / 0 warnings（允许的 lint 例外需在代码中说明）。
- `flutter test`：全部通过；包含模型、状态机、Widget 与 Golden 测试。
- Golden 基线覆盖 5 个主屏幕 + 至少 4 个关键异常态，基准 393×852、devicePixelRatio 1。
- iOS Simulator 与 Android Emulator 至少各启动一次，五屏与主流程可操作。
- 真机音频验证：开始收听 1.5 秒内出声、连续 3 分钟无爆音/断流；断网恢复后可继续。
- 公开安全：直播页与连麦页明确标注「AI 主播」；点歌前说明内容会进入公开歌单；连麦授权前说明语音用途与敏感信息边界。
- 无 P0 缺陷未关闭；P1 有明确说明与规避。

## 2. 测试分层

| 层 | 工具 | 覆盖 |
| :--- | :--- | :--- |
| 单元 | `flutter_test` + 纯 Dart | 模型解析、时长/曲目号/ETA 格式化、状态 reduce、错误映射 |
| Widget | `flutter_test` + `ProviderScope` overrides | 页面结构、按钮状态、交互回调、无网络下有清晰状态 |
| Golden | `matchesGoldenFile` | 五屏在基准尺寸上的视觉；深/纸表面的对比度；文本放大 |
| 集成（可自动化）| Flutter integration_test / 驱动脚本 + 运行中的 `service`/`media-worker` | 真 REST/WS、播放流、点歌、连麦租约 |
| 手工真机 | iOS / Android | 权限、音频焦点、后台上限、网络切换、设备差异 |

不依赖真实 MOSS/ACE 生成；使用已运行的本地控制面夹具或 mock server。测试音可用现成 available 的音轨或本地 mock 音频流。

## 3. 单元测试清单

### 3.1 模型与格式

- `RoomSnapshotDto.fromJson`：完整响应、可选 current/next 为 null、缺字段/null 数组、未知扩展字段、非法枚举、数字字符串兼容。
- `TrackDto.fromJson`：保留 `track_no` 与 `created_at/last_played_at`；`audio_status` 三种枚举；`duration_sec` 数值。
- `SongRequestDto`：position/eta nullable；所有 status 枚举；未知 source_type 拒绝或显式处理（按实现定义）。
- 空 transcript 不覆盖最近有效字幕。
- `formatDuration(83)` → `01:23`，`formatTrackNo(104)` → `#104`，ETA 文案 0/42/130 秒。

### 3.2 状态 reduce

- 初始 REST 快照 + 随后 WS snapshot 的版本优先级（旧 version 不覆盖）。
- `playback.changed` 重置 elapsed 到 0；新 track 后 `next_track` 更新。
- `queue.updated` 替换两个队列但不影响当前曲目。
- `dj.status_changed` 状态机；空 transcript 不覆盖。
- `room.mic_changed` 反映占用/过期。
- 本地秒表：playing 时 elapsed 每秒 +1，paused 时不加，到 duration 封顶；ETA 不减到负；重连后重校准。
- 重连：backoff 递增、成功后先 refresh、dispose 不广播旧事件。

### 3.3 API 与错误

- 所有请求带 `X-Client-Session-Id`；点歌请求带 `Idempotency-Key`；重复点击只发生一个提交。
- `RadioApiException` 将已知 code 映射为用户文案；HTTP 500/超时/未解析 JSON 走未知错误，不抛到页面。
- 401/404/409 等状态不打断当前播放；只在动作处提示。
- release 配置下 `AppConfig` 拒绝 HTTP endpoint；debug 默认地址不受影响。
- `playCached` 成功、`regenerateTrack` 成功、pin 返回后 state 更新。

### 3.4 音频与麦克风

- `PcmRingBuffer`：160ms 预缓冲、650ms 上限、丢弃旧数据到约 180ms、按 20ms 帧输出、退出 clear。
- 有 symbol 缺失时不推进游标；不因为空缓冲区 panic。
- `AudioController`：not listening → start；buffering → listening；stop 后没有漏帧；调用不重复 start。
- `MicController`：权限拒绝不 acquire；acquire 409 映射占用；成功 → onMic 90s 倒计时；到期自动 release；手动 pop 释放；网络错误清理。
- 采集 48k→16k 分块每帧 ≤640 字节，余量进下一帧；增益 0/1/2 与裁剪边界。

## 4. 页面状态矩阵

每个格子至少有一个 Widget 或 Golden 用例，标 ★ 的必须真机/集成验证。

| 屏幕 | 状态 | 断言 |
| :--- | :--- | :--- |
| 直播 | loading / 正常播放 / 未开始收听 / 本地暂停 ★ | 大标题、时间、主键语义、在线点 |
| 直播 | 无 current / dj_holding / stationPaused | 空态不崩，仍可操作暖区 |
| 直播 | reconnecting / offline | 旧信息保留；提示不挡操作 |
| 直播 | 收藏成功 / SKIP_COOLDOWN | 图标与提示回滚正确 |
| 点歌 | 空输入 / 有效输入 / 高级展开 | 主按钮 disabled/enabled；字段存在；公开歌单提示可见 |
| 点歌 | submitting / queued / cache_hit | 点击一次只发一次；排位、ETA、等待策略显示 |
| 点歌 | 活跃请求已存在 / API 失败 | 行内错误；不清空输入 |
| 连麦 | idle / 权限拒绝 / 占用 / acquiring | 按钮禁用、AI 身份与语音用途说明可见 |
| 连麦 | onMic -> listening/thinking/speaking | 状态与字幕随 djState；倒计时；无字幕不伪装成播报 |
| 连麦 | 到期 / 手动结束 / 系统返回 | release 被调用；恢复直播页 |
| 歌单 | 两个队列有内容 / 空队列 / 长列表滚动 | 序号与数据一致，仅本人操作显示 |
| 歌单 | 等新歌 / 先听旧曲切换 | 请求 payload 正确；失败回滚 |
| 歌单 | 取消 queued / REQUEST_NOT_CANCELLABLE | 行移除 / 行内提示 |
| 曲库 | 首屏加载 / 有数据 / 空结果 / 错误 | 计数、行内容、空态 |
| 曲库 | 搜索去抖 / 筛选 / 翻页 | 请求参数与 offset 正确、乱序响应不覆盖 |
| 曲库 | 播放 / pin / 已归档重制 | 调对应 API，更新列表与提示 |

## 5. Golden 与视觉验收

- 已建立的视觉基线位于 `app/test/visual/goldens/`（`main_screens_golden_test.dart`，393×852，真实字体 + 生成背景）：`01_on_air_playing`、`02_request_empty`、`03_live_listening`、`04_queue_has_items`、`05_library_default`。更新命令：`flutter test --update-goldens test/visual`。
- 扩展状态必须覆盖：`request_expanded`、`library_empty`、`offline_banner`。
- 视口：393×852；补充 360×800 至少主屏不 overflow。使用测试字体或已逐字的本地字体；避免不同机器字体 version 引发的 Golden 差异，把字体提交到 `assets/fonts` 并锁定。
- 检查项：标题/正文层级、细线、安全边距、背景 scrim 后文字对比度、橙色使用范围、无投影/卡片堆。
- 动态内容用固定 fixture，不含真实用户名或随机 UUID；截图不含个人数据。

## 6. 集成与真机场景

### 6.1 主链路

1. 在运行中的服务（`./scripts/container.sh up -d`）打开 App；GET state 和 WS 收到快照；listener_count 显示。
2. 点「开始收听」→ listen WS 连接 → 音频出现；点暂停后静音、继续后恢复；切 Tab 不中断。
3. 点歌输入并提交 → 接口返回 queued → 歌单出现对应 prompt/排位/ETA；等待策略切换可用；另一匿名会话不显示操作。
4. 点连麦 → 授予权限 → 租约 → 播报状态与字幕更新 → 结束释放；第二客户端此时不能抢麦。
5. 曲库搜索/筛选/翻页；`available` 播放，`evicted` 重新制作；pin 在刷新后仍在。
6. 点播放任务的生成完成后，当前播放切换到新歌，DJ 报幕和字幕出现。

### 6.2 网络与生命周期

- 飞行模式 → 重连中 → 恢复后无需重启 App；state 校准；音频恢复。
- 切后台 10 秒再回来 → 状态刷新；连麦按文档释放（不占麦）。
- 来电/其他音频抢占 → 本机暂停而非乱播；用户点按恢复。
- 从后台返回 App 时刷新状态；v1 不承诺锁屏元数据或 Android 后台持续播放。

### 6.3 平台权限

- 首次连麦请求麦克风权限；拒绝后说明与再次尝试；永久拒绝后去系统设置。
- iOS 静音开关/音频会话；耳机拔出；Android 无前台服务通知，后台播放不在 v1 验收范围。

## 7. 性能与稳定性

- 首次可交互目标 < 2s（本地 mock 网络）；无快照时显示 loading 不白屏。
- 100 条曲库滚动 60fps；按页加载，不一次性解码全部图像。
- 音频连续播放 10 分钟无增长内存；ring buffer 稳定在目标区间。
- 空闲时每秒重建的控件仅时间文本；大列表使用 sliver/list builder。
- 日志中无 token、完整 prompt/歌词与敏感环境变量。

## 8. 缺陷分级与完成定义

- **P0**：无法收听/开始、连麦不释放占用、点歌重复提交、数据错位导致错误曲目、崩溃、隐私泄漏。
- **P1**：主流程可绕过但体验明显受损（重连需重启、状态不同步、文字溢出）。
- **P2**：视觉细微偏差、非关键文案、性能轻微下降。

验收通过条件：P0=0；自动化命令通过；关键 Golden 经人工确认；至少一个 iOS 与一个 Android 环境完成主链路；未验证项（例如未接入真实 MOSS 或未测的机型）在交付回复中明确记录，不能写成已验证。
