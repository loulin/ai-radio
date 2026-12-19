# Midnight FM — Flutter App

Midnight FM 的 iOS / Android 客户端。界面遵循 [UI 设计规范](../docs/mobile/ui-spec.md) 中的「Warm Signal / 暖频」设计系统：夜色与暖纸两种表面、宋体大标题、1px 声波线和信号橙。

## 工程位置

- 源码：`products/ai-radio/app/`
- 平台：iOS、Android；竖屏
- 房间：唯一公共房间 `main`
- Android applicationId / namespace：`com.midnightfm.ai_radio`
- iOS bundle identifier：`com.midnightfm.aiRadio`
- 设计、架构与 QA 文档：[docs/mobile/README.md](../docs/mobile/README.md)

## 运行

```bash
cd products/ai-radio/app
flutter pub get
flutter run
```

Debug 默认地址：iOS 模拟器为 `http://127.0.0.1:3300`（控制面）与 `:3310`（媒体面）；Android Emulator 为 `http://10.0.2.2:3300` / `:3310`。真机或其他网络环境通过编译期参数覆盖：

```bash
flutter run \
  --dart-define=AI_RADIO_CONTROL_URL=http://<LAN_IP>:3300 \
  --dart-define=AI_RADIO_MEDIA_URL=http://<LAN_IP>:3310 \
  --dart-define=AI_RADIO_ROOM_SLUG=main
```

Android 真机也可通过 `adb reverse tcp:3300 tcp:3300` 与 `adb reverse tcp:3310 tcp:3310` 转发到宿主机，再将地址设为 `http://127.0.0.1:3300` / `:3310`。

生产构建必须使用 HTTPS / WSS；Debug 的明文 HTTP 仅用于本地开发。

## 构建与测试

```bash
flutter analyze
flutter test
flutter build apk --debug
flutter build ios --simulator --no-codesign
```

仓库不包含发布签名材料。Android release 需在本地或 CI 注入 keystore；iOS 真机需在 Xcode 设置自己的 `DEVELOPMENT_TEAM`。

## 目录

```text
lib/main.dart                  入口
lib/src/app/                   应用壳、配置
lib/src/core/                  models / api / realtime / room / audio / mic / session / format
lib/src/design_system/         token、字体、背景、通用组件
lib/src/features/              shell / on_air / request / live / queue / library
assets/fonts/                  OFL 字体及 license
assets/images/                 五屏氛围背景
test/                          单元、Widget、Golden 与壳层集成测试
```

## 资源与许可

字体、背景和 Golden 的来源说明见 [ASSETS.md](./ASSETS.md)。Noto Serif SC、Noto Sans SC 与 Inter 采用 SIL Open Font License 1.1，license 文本随 `assets/fonts/OFL-*.txt`。

自动化测试覆盖状态流、组件与 393×852 视觉基线；设备音频输出、麦克风权限、音频焦点和后台行为需要在真实设备上人工验证。
