# Midnight FM iOS Release & App Store Media Pipeline

This document describes the reproducible iOS signing, TestFlight delivery, and App Store media generation workflow for `products/ai-radio/app` (`org.lodejs.radio`).

No signing keys, team IDs, private repository URLs, or personal paths are committed to this repository. All environment-specific values are injected at runtime from **Infisical** (or GitHub Actions Secrets backed by a read-only Infisical machine identity).

---

## 1. Prerequisites

| Tool | Purpose |
| :--- | :--- |
| macOS + full Xcode | `xcodebuild`, `xcrun simctl`, iOS SDK |
| Flutter | Matches `app/pubspec.yaml` Dart SDK constraint |
| Ruby + Bundler | Installs Fastlane via `app/ios/Gemfile` |
| Infisical CLI | Exports signing secrets into `0600` temp files at runtime |
| `asc` CLI | Optional (`brew install asc`); enables `validate` and one-command App Store `publish` / `--submit` |
| `ffmpeg` / `ffprobe` | Required only for `ios-appstore-media.sh` |
| Python 3 + `Pillow`, `numpy` | Required only for `render-appstore-screenshots.py` |

---

## 2. One-Time Setup

### 2.1 Infisical Secret Store

Create a dedicated Infisical project (or secret scope) with environment `prod` and path `/ai-radio/ios` (following `docs/shared/conventions/naming-conventions.md`), containing:

| Key | Required | Description |
| :--- | :--- | :--- |
| `TEAM_ID` | Yes | Apple Developer Team ID |
| `ITC_TEAM_ID` | No | App Store Connect Team ID (defaults to `TEAM_ID`) |
| `ASC_KEY_ID` | Yes | App Store Connect API Key ID |
| `ASC_ISSUER_ID` | Yes | App Store Connect API Issuer ID |
| `ASC_KEY_P8` | Yes | Contents of the `.p8` key (raw PEM or base64-encoded) |
| `MATCH_GIT_URL` | Yes | Private Git repository storing encrypted Fastlane Match certs/profiles |
| `MATCH_PASSWORD` | Yes | Passphrase encrypting the Match repository |
| `ASC_APP_ID` | No | App Store Connect numeric App ID (required for `asc validate` / `release`) |
| `IOS_MATCH_DEPLOY_KEY_B64` | No | Base64-encoded read-only SSH deploy key for cloning the Match repository |
| `MATCH_GIT_BASIC_AUTHORIZATION` | No | HTTPS alternative to the SSH deploy key (`base64("user:token")`) |

For CI, create a **Universal Auth Machine Identity** with read-only access to the `prod` environment only.

### 2.2 App Store Connect & Match Bootstrap

1. Register the iOS Bundle ID `org.lodejs.radio` (via Apple Developer Portal or `POST /v1/bundleIds` on the App Store Connect API).
2. Create the App Store Connect app record (`Midnight FM`, iOS, Bundle ID `org.lodejs.radio`).
3. Bootstrap the encrypted App Store provisioning profile into your Match repository once from a maintainer machine with write access:

```bash
cd products/ai-radio
infisical login --domain="<INFISICAL_DOMAIN>"

INFISICAL_DOMAIN="<INFISICAL_DOMAIN>" \
INFISICAL_PROJECT_ID="<INFISICAL_PROJECT_ID>" \
MATCH_USE_LOCAL_SSH=1 \
./scripts/release/ios-release.sh bootstrap-certs
```

Set `MATCH_USE_LOCAL_SSH=1` only when pushing a new certificate/profile with your local writable SSH key. Routine builds and CI always run Match in `readonly: true` mode.

### 2.3 GitHub Actions Secrets

To enable manual cloud releases via `.github/workflows/ai-radio-ios-release.yml`, configure:

- **Repository secrets** (shared across products):
  - `INFISICAL_DOMAIN` — Infisical API base URL (e.g., `https://app.infisical.com/api` or self-hosted origin)
  - `INFISICAL_PROJECT_ID` — Project ID containing `prod:/ai-radio/ios`
- **GitHub Environment `ai-radio-ios-prod` secrets** (product-scoped):
  - `INFISICAL_CLIENT_ID` — Read-only Universal Auth client ID
  - `INFISICAL_CLIENT_SECRET` — Read-only Universal Auth client secret
  - `ASC_APP_ID` — App Store Connect numeric App ID (required when `submit_review=true`)

---

## 3. Building & Uploading to TestFlight

### Option A: Local Maintainer Release

```bash
cd products/ai-radio

# Verify toolchain and live production HTTPS origins
./scripts/release/ios-release.sh check

# Run analyze/tests, sync Match certs (read-only), and build a signed IPA
INFISICAL_DOMAIN="<INFISICAL_DOMAIN>" \
INFISICAL_PROJECT_ID="<INFISICAL_PROJECT_ID>" \
./scripts/release/ios-release.sh build

# Build and upload directly to TestFlight (internal distribution only)
INFISICAL_DOMAIN="<INFISICAL_DOMAIN>" \
INFISICAL_PROJECT_ID="<INFISICAL_PROJECT_ID>" \
./scripts/release/ios-release.sh beta

# Validate App Store readiness via `asc validate`
INFISICAL_DOMAIN="<INFISICAL_DOMAIN>" \
INFISICAL_PROJECT_ID="<INFISICAL_PROJECT_ID>" \
./scripts/release/ios-release.sh validate

# One-command release: build -> asc validate -> asc publish appstore
# (Add SUBMIT_REVIEW=1 to pass --submit --confirm for App Review submission)
INFISICAL_DOMAIN="<INFISICAL_DOMAIN>" \
INFISICAL_PROJECT_ID="<INFISICAL_PROJECT_ID>" \
SUBMIT_REVIEW=1 \
./scripts/release/ios-release.sh release
```

Supported optional environment variables:
- `BUILD_NAME` / `BUILD_NUMBER` — override `pubspec.yaml` version and build number.
- `INFISICAL_ENV` (default `prod`) / `INFISICAL_PATH` (default `/ai-radio/ios`).
- `SKIP_LIVE_CHECK=1` — skip production HTTPS reachability checks (not recommended for releases).
- `SKIP_TESTS=1` — skip `flutter analyze` and `flutter test` (not recommended for releases).

> **Note:** Fastlane's `update_code_signing_settings` updates signing fields in `app/ios/Runner.xcodeproj/project.pbxproj` during signed builds. Do not commit team-specific signing identifiers to public branches.

### Option B: GitHub Actions (`workflow_dispatch`)

Navigate to **Actions → AI Radio iOS Release → Run workflow**:
- `ref` — branch or tag to build (default `main`)
- `build_name` / `build_number` — optional overrides
- `upload_testflight` — defaults to `false` (builds, checks `PrivacyInfo.xcprivacy` inside the IPA, and uploads the IPA as a 14-day workflow artifact). Set to `true` to upload to TestFlight.
- `submit_review` — defaults to `false`. When `true`, authenticates `asc` with an ephemeral config (`--bypass-keychain`), runs `asc validate`, and executes `asc publish appstore --wait --submit --confirm` to upload, attach, and submit the version for App Review.

The workflow runs on `macos-latest`, creates an ephemeral Keychain, fetches secrets into a `0600` temp directory, and cleans up both in an `if: always()` step.

---

## 4. App Store Screenshots & Preview Videos

All outputs are written under `products/ai-radio/dist/appstore-media/<timestamp>/` (gitignored), with a `latest` symlink pointing to the most recent run.

### 4.1 Capture Raw Media (`ios-appstore-media.sh`)

```bash
cd products/ai-radio

# Automated simulator run (status bar forced to 9:41, full battery/signal)
# Captures native PNGs on [SHOT] markers from integration_test/screenshot_tour_test.dart
# and produces compliant preview + review demo videos.
./scripts/release/ios-appstore-media.sh capture

# Optionally mix a real track into the preview video
./scripts/release/ios-appstore-media.sh capture \
  --audio /path/to/track.m4a \
  --speed 1.6 \
  --duration 28

# Or transcode a raw QuickTime / physical-device recording
./scripts/release/ios-appstore-media.sh transcode /path/to/raw-recording.mov \
  --start 0 --duration 28

# Verify any video against App Store Connect App Preview requirements
./scripts/release/ios-appstore-media.sh verify \
  dist/appstore-media/latest/app_preview_iphone_6.9.mp4
```

Verification checks:
- Resolution `886x1920` (modern iPhone App Preview)
- Duration `15.0–30.0s`
- Constant frame rate `≤ 30 fps`
- Video codec `h264` (`yuv420p`)
- File size `≤ 500 MB`
- Audio `aac`, `44100/48000 Hz`, stereo

### 4.2 Render Editorial Store Screenshots (`render-appstore-screenshots.py`)

Generates a cohesive 5-card `1290×2796` (iPhone 6.7"/6.9") App Store screenshot set alternating between Midnight FM's Night Pine (`#111B18`) and Warm Paper (`#E9DFD2`) surfaces under `<media_dir>/store_screenshots/`:

```bash
cd products/ai-radio
python3 scripts/release/render-appstore-screenshots.py dist/appstore-media/latest
```

### 4.3 Pre-Upload Media Review Checklist

Before uploading media to App Store Connect:
1. Reboot the simulator before capture so the status bar has no back-breadcrumb to another app.
2. Visually inspect every screenshot to confirm `● Live` playback state (not `Tuning in...` spinners) and uncropped headers/bottom navigation.
3. Trim any Home Screen frames or flashes from `app_preview_iphone_6.9.mp4` and `review_demo.mp4`, and listen once in QuickTime to confirm audio levels and fade-in/fade-out.
4. For final App Store submission requirements (privacy labels, age rating, review notes, and compliance), follow [app-store-submission.md](./app-store-submission.md).
