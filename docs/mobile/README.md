# Midnight FM Flutter App 文档

本目录是 Midnight FM 移动端（Flutter）的产品设计、架构、技术方案与质量基线。App 源码位于 `app/`，与 Web 客户端共用同一控制面和媒体面。

## 文档导航

| 文档 | 内容 |
| :--- | :--- |
| [架构设计](./architecture.md) | 客户端分层、状态所有权、REST/WS 数据流、音频与麦克风链路、失败处理与安全边界 |
| [技术方案与交付计划](./technical-plan.md) | 技术选型、工程结构、接口快照、模块约定、里程碑与风险 |
| [UI 设计规范](./ui-spec.md) | Warm Signal 视觉系统、颜色/字体/间距 token、五屏规格、文案定稿、无障碍 |
| [UX 规范](./ux-spec.md) | 信息架构、主要流程、状态机、反馈文案、恢复规则 |
| [QA 计划](./qa-plan.md) | 测试分层、状态矩阵、Golden、集成/真机场景、性能与缺陷门槛 |

## v1 范围

- 平台：iOS 与 Android，竖屏手机。
- 入口：唯一公共房间 `main`，无登录，匿名 `client_session_id` 存在本地。
- 五个主界面：直播、点歌、连麦、歌单、曲库；底部四个文字 Tab，连麦为全屏路由。
- 主播：**AI 主播暖暖**。直播页与连麦页在首次交互前明确标注 AI 身份。
- 隐私：点歌内容会进入公开歌单；连麦语音仅用于本次对话。两处均在提交或授权前告知。
- 音频：通过媒体面 WSS 收听 48 kHz PCM16 单声道混音流；连麦通过 16 kHz PCM16 上行。
- 视觉：夜色 / 暖纸两种表面、宋体大标题、细声波线、信号橙；不使用专辑封面和卡片堆叠。
- 验证资产：`app/test/visual/goldens/` 含五屏 393×852 基线；`app/test/app/radio_app_test.dart` 覆盖四 Tab 壳层与生命周期。

## 设计依据

五屏视觉与文案以 [UI 设计规范](./ui-spec.md) 和 [UX 规范](./ux-spec.md) 为准。设计 token 实现于 `app/lib/src/design_system/radio_tokens.dart`；背景资产与许可见 [app/ASSETS.md](../../app/ASSETS.md)。

## 工程命令

```bash
cd products/ai-radio/app
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=AI_RADIO_CONTROL_URL=http://127.0.0.1:3300 \
  --dart-define=AI_RADIO_MEDIA_URL=http://127.0.0.1:3310
```

本地控制面 / 媒体面默认端口为 `3300` / `3310`，与 [容器化开发环境](../development/container-dev.md) 的 Compose 栈一致；Android Emulator 访问宿主机时使用 `10.0.2.2` 替代 `127.0.0.1`。
