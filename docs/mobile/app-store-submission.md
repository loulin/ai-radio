# Midnight FM — App Store 提交核对

本文是 `products/ai-radio/app` 的 iOS 提交流程规范，面向 App Store Connect 中的 1.0.0 (1) 构建。它补充 [PRD](../product/prd.md)、[交互规范](../product/interaction-spec.md) 与 [内容与政策](../product/content-and-policy.md)，并与 [App Store Compliance Playbook](https://github.com/mjmirza/app-store-compliance) 的提审前检查方法对齐。**代码扫描为 CLEAR 不等于获 App Review 批准**；账号、商店字段、真机录制和线上服务必须由发布者逐项确认。

## 1. 商品与构建身份

| 项目 | 提交值 | 事实来源 |
| :--- | :--- | :--- |
| App 名 | `Midnight FM`（11 字符） | `ios/Runner/Info.plist` · `CFBundleDisplayName` |
| Bundle ID | `com.midnightfm.aiRadio` | `ios/Runner.xcodeproj/project.pbxproj` |
| 版本 | `1.0.0 (1)` | `app/pubspec.yaml`、`core/launch/launch_bootstrap.dart` |
| 最低 iOS | 15.0 | `ios/Podfile`、`project.pbxproj` |
| 设备 | 仅 iPhone，竖屏 | `TARGETED_DEVICE_FAMILY = 1`、`Info.plist`、`main.dart` |
| 类别 | Music，免费 | 产品定义；App Store Connect 填写 |
| 后台能力 | 音频播放（`UIBackgroundModes = audio`） | `ios/Runner/Info.plist`；没有其他后台模式 |
| 加密声明 | 仅使用 Apple 平台提供的标准 HTTPS / 本地安全存储；`ITSAppUsesNonExemptEncryption = false` | `ios/Runner/Info.plist` |
| 网站 / 支持 | `https://radio.lodejs.org`、支持邮箱 `radio-support@lodejs.org` | `launch_bootstrap.dart`、`web/public/bootstrap.json` |
| 生产 API / CDN | `https://radio-api.lodejs.org`、`https://radio-cdn.lodejs.org` | `launch_bootstrap.dart`、`web/public/bootstrap.json` |

本版本没有 iPad 版：`TARGETED_DEVICE_FAMILY` 为 1，`Info.plist` 不再声明 iPad 方向。提审只准备当前 App Store Connect 要求的 iPhone 截图集；截图必须从提交的构建拍摄，不能使用仓库里任何旧版 golden。若以后重新支持 iPad，必须同时补 iPad 布局验证与 iPad 截图。

## 2. 运行时事实（用于填写商店问卷）

- **没有账号、登录、邮箱或付费。** 听歌不需要身份；Liked / Recent 仅保存在本设备。文字点歌或举报时，服务端可签发一个不含姓名邮箱的 30 天匿名 guest pass；iOS 存在 Keychain。它不是用户账号。
- **提交的文字**：点歌文本最多 300 字符；举报原因和可选详情最多 1,000 字符。它们会发送到自有控制面并用于选歌、排播、展示结果或审核。请求公开广播前在 Request 画面直接告知用户不要填写个人信息。
- **技术侧数据**：服务端用当天的带密钥 IP 哈希做频控，并保留普通请求日志（路径、时间、IP、User-Agent、错误）用于安全和诊断。raw IP 不作为频控键保存。
- **没有广告、跨 App 追踪或 analytics SDK。** 无 App Tracking Transparency 提示；`NSPrivacyTracking = false`，`NSPrivacyTrackingDomains` 为空。
- **没有第三方账号登录、没有 App 内购买 / 订阅**，也没有恢复购买入口。
- **没有麦克风 / 位置 / 相机 / 联系人 / 健康权限。** `voice_call_in` 与 `ai_dj_live_voice` 不在发布入口；发布依赖不含 `record`、`flutter_pcm_sound`、`web_socket_channel`。不要为了“保险”添加 `NSMicrophoneUsageDescription`：用途声明必须对应真实功能。
- **AI 范围**：音乐、可能存在的合成人声与 caption 为 AI 生成；页面、法律页和分享落地均披露。默认 `live_song_generation.enabled=false`，文字请求只匹配已生成的曲库，不向第三方 AI 服务发送个人数据。没有人类主播或实时人工连麦。
- **UGC 防护**：文字输入有服务端词表过滤与每日限额；每个 On Air / Library 曲目可从 overflow 菜单 `Report this track` / `Report`，举报进入自有审核队列，并有内部下架能力。没有用户可见个人主页、评论或可屏蔽的其他用户。
- **Transcript not applicable**：没有视频、播客或用户上传音频；没有登录或受地区限制的功能。

### 2.1 `PrivacyInfo.xcprivacy` 与 App Privacy 答案

`ios/Runner/PrivacyInfo.xcprivacy` 和 App Store Connect 的 App Privacy 必须表达同一套事实：

| App Store Connect 数据类型 | 是否关联到用户 | 是否用于追踪 | 目的 | 本项目对应数据 |
| :--- | :--- | :--- | :--- | :--- |
| Identifiers → User ID | 是 | 否 | App Functionality | 30 天匿名 guest pass 的 `token_id`；请求、举报可与它关联 |
| User Content → Other User Content | 是 | 否 | App Functionality | 点歌文字、举报原因与可选详情 |
| Other Data Types → Other Data Types | 否 | 否 | App Functionality | 当天带密钥 IP 哈希、普通安全和诊断请求日志 |

**Data Used to Track You：None。** 不要把 analytics、广告或第三方登录填写为已使用；当前发布依赖没有这些 SDK。若发布后接入分析、崩溃上报、监控或第三方 AI，必须同时更新政策、`PrivacyInfo.xcprivacy`、App Privacy 与提交说明，再重新检查。App Privacy 中“已收集”的判断覆盖为了自身功能而传出的数据；Liked / Recent 从未离开设备，不计为收集。

`PrivacyInfo.xcprivacy` 的 required-reason API 部分保留 `UserDefaults` 的 `CA92.1`（应用容器内设置与状态）。其余平台 / 插件的 required-reason 声明由各自签名的 manifest 随构建带入。提审前用当前构建检查 `Runner.app` 内的 manifest 总和，而不是只看仓库根目录某个文件。

### 2.2 年龄分级与 GDPR / 地区声明

1. 在 App Store Connect 回答最新一版年龄分级问卷（当前评分档位为 13+ / 16+ / 18+），如实填写歌词、性暗示、暴力、脏话、恐怖、用户生成文字等实际内容。产品声明仅面向 18 岁以上成人；脚注、Terms 的 `Eligibility` 和 Privacy 的 `18+ only` 必须与最终选择一致。仅页脚声明不等于身份验证。
2. 本版本未实现年龄验证、年龄信号 API 或儿童模式，不应在问卷或审核备注中宣称已有限龄机制。
3. 若在欧盟 / 英国销售，检查 DSA Trader 状态、AI 交互告知与 AI 生成内容的可读标识；App Store Connect 中的 Trader 声明未完成会使应用在相关地区不可售。
4. 若扩展至美国有 App Store Accountability Act 的州或要求年龄信号的地区，先实现并验证相应的年龄范围 API，再在上架地区开放。

### 2.3 加密与 App Store Connect 审核字段

- Export Compliance：`Info.plist` 的 `ITSAppUsesNonExemptEncryption=false` 对当前仅标准 HTTPS / 系统安全存储的事实有效。任何自研或第三方非豁免加密都必须重新评估，并准备合规文档。
- App Review Contact：填带国家码的国际格式电话和可用邮箱。
- Support URL / Privacy Policy URL：使用公开可达的 HTTPS URL。隐私政策必须同时能从 App 内打开；当前由 Welcome、On Air、Request、Settings 的 `Privacy Policy` 入口进入全屏本地全文。`Terms of Use` 同理。
- App Store Connect 的 Content Rights 问题按实际内容来源回答；不声称拥有不属于项目的素材。
- App Review Notes 使用下方六段结构；外部链接、演示录制和说明文件里不要放 token、私钥或密码。

## 3. App Review Notes 草案

把下面内容复制到 App Review Information；所有 `[...]` 在提交前必须删除或填完。视频要上传到审核者可访问的位置。

```text
1. SCREEN RECORDING
Demo video URL: [...]
The recording is captured from the submitted build on a physical iPhone. It shows:
- Launch → Start listening → On Air playback, read-only progress and pause/resume
- Request → enter a short song idea → Send request → real result
- Library → Songbook search and Request; Liked / Recent
- On Air → More options → Report this track → reason and optional details → Submit
- Settings → Privacy Policy → back → Terms of Use → Support email
No sign-in, purchase, camera, microphone, or location prompt exists in this app.

2. APP PURPOSE
Problem it solves: Midnight FM is a single shared late-night station of AI-generated music; there is no playlist, account, or live human host to manage.
Value it provides: It gives adult listeners a one-tap queue-free radio experience, with text song requests and device-local liked/recent history.
Runtime scope: live song generation is disabled; a request matches the existing AI-generated library. The whole app is a single radio station.

3. ACCESS INSTRUCTIONS AND TEST CREDENTIALS
No account, sign-in, demo credentials, subscription, or region gate is required.
1. Launch the app and tap Start listening.
2. On Air plays the current live timeline. Pause stops this device only; Play rejoins the live station.
3. Request: enter a short song idea (max 300 characters) and tap Send request.
4. Library: search Songbook, request a song, or view Liked / Recent.
5. On Air: More options → Report this track to reach moderation.
6. Settings → Privacy Policy / Terms of Use; Support opens the published support email.

4. EXTERNAL SERVICES
- First-party NestJS control plane: station timeline, song requests, reports and guest pass.
- First-party static media delivery: audio files and fallback playlist.
- No third-party login, payment, advertising, tracking or analytics SDK. No runtime third-party AI API receives user data.
[Add the hosting/CDN provider details actually used in production before submitting.]

5. REGIONAL DIFFERENCES
This build has the same features in every region. [If localization or regional availability changes before submission, replace this sentence with the exact differences.]

6. REGULATED INDUSTRY DOCUMENTATION
Not applicable. Midnight FM is an entertainment radio app and does not provide health, financial, legal, gambling, or insurance services.
```

## 4. 上传前的不可省略人工门禁

- [ ] 开发者计划、协议和付费状态有效；App 已在 App Store Connect 创建，价格、分类、联系人和地区设置完成。
- [ ] `https://radio.lodejs.org`、`/privacy`、`/terms`、`/bootstrap.json`、`https://radio-api.lodejs.org/v1/config` 与 CDN 音频 URL 从公网 HTTPS 可达；在 App Review 期间保持在线。不能用 localhost、过期缓存或 `APP_STORE_GUARD_OK` 掩盖失败。
- [ ] 用发布配置构建 `Runner.app`；确认 `Info.plist` 内的 `ITSAppUsesNonExemptEncryption=false` 与打包后的 effective plist 一致。检查签名后的 `.app` 中同时带 `PrivacyInfo.xcprivacy` 及 Flutter / 插件的 manifest；用当前构建执行 manifest 校验器。
- [ ] 在物理 iPhone 的发布构建上完整走一遍：首次安装 → Welcome → 播放（含锁屏 / 后台）→ 暂停与播放回直播 → Request → Library → Report → Settings / Privacy / Terms / Support。确认真实听感、锁屏控制、来电 / 路由中断、睡眠定时到期与网络恢复没有被模拟器结果替代。
- [ ] 用该构建在当前要求的 iPhone 截图尺寸上拍摄截图与审核录制：展示使用中的界面，不拍启动页、登录页、设备边框外景或旧版。应用仅支持 iPhone，无需 iPad 截图。
- [ ] App Privacy、年龄分级、出口合规、内容版权、审核联系人电话（含国家码）与 Support URL 已如实填写；将上面的六段 Review Notes 完整填入并验证所有链接。
- [ ] 把本次人工验证结果写入 `products/ai-radio/app/.app-review-readiness.json`（日期、构建号、七项 `pass` / `fail` / `n/a` 与理由），再跑守卫。任何 `fail` 都是阻断；没有填写不等于通过。
- [ ] 版本切换时同步 `pubspec.yaml` 的版本、`launchAppVersion`，以及设置页显示的构建号；不要把旧测试数字或旧商店字段带进新提交。

## 5. 本地 / CI 提交门禁命令

```bash
cd products/ai-radio/app
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build ios --release --no-codesign

git clone --depth=1 https://github.com/mjmirza/app-store-compliance /tmp/app-store-compliance
bash /tmp/app-store-compliance/agent-os/hooks/app-store-compliance-guard.sh "$PWD"
python3 /tmp/app-store-compliance/scripts/validate-privacy-manifest.py ios/Runner/PrivacyInfo.xcprivacy
```

守卫退出码：`0` 只表示代码快照没有 critical 扫描发现；`2` 表示有阻断项（包括 readiness 里的 `fail`）；`1` 表示没有找到可扫描工程。不要把 `APP_STORE_GUARD_OK` 当作修复。要得到可提交的 CLEAR，必须同时完成该其中的人工核查、真实构建和公网服务验证。

## 6. 仍需发布者提供的外部证据

仓库不能证明 App Store Connect 账号状态、实际 App Privacy 问卷已提交、年龄分级已选、审核联系人电话、服务已部署或真机已通过。若线上 URL 无法建立 TLS / HTTPS、生产构建无法启动或审核员无法到达公开支持页面，应停止上传并修复服务，再填写 readiness；不要以代码扫描结果替代这些事实。
