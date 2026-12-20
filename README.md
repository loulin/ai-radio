# Midnight FM

[English](./README.md) | [简体中文](./README.zh-CN.md)

**AI-generated late-night live radio — one shared, strictly live station.**

**Status: current lean-launch product, 2026-12-19.** This README describes only the mounted launch product: `app/lib/src/app/launch_radio_app.dart`, `web/src/launch/`, and `service/src/modules/launch`. The older conversational AI host, PCM broadcast and private-room design is not current; it is kept only as a historical appendix in [docs/README.md](./docs/README.md).

## What the lean launch is

Midnight FM is a single shared radio station whose clock-driven schedule plays AI-generated tracks. There is no account: no sign-in, name or email. Listening needs no token; write actions use a server-issued anonymous guest token for rate limits. The product UI is available in ten languages (English by default); binding legal texts remain in English with a localized notice.

| Area | Current behaviour |
| :--- | :--- |
| Entry | One `Start listening` action. The 18+ note lives in the legal/footer, not in a blocking checkbox. |
| On Air | Shows the current track, caption, read-only live progress, `Up next`, play/pause, mute, like, share and a `More options` menu. This is a Flutter tab and the Web main stage. |
| Strict live | Progress is display-only: no seek, scrub, skip or next-track play. Pause stops this device only. `Play` (including a system media control) fetches a fresh `GET /v1/station/now` and rejoins the current live point; the UI says `Play rejoins the live station.` |
| Request | Text request form. The default path is library-first: a match returns `library_match` and is scheduled after the current track. If no acceptable match remains, the response is `no_match` plus up to three requestable `similar_tracks`. Library rows use `Request` as their primary action. |
| Library | Flutter tabs are `Songbook`, `Liked` and `Recent`; the Web drawer uses `Browse`, `Liked` and `Recent`. Search calls `GET /v1/library?q=` and ranks title, caption, tags, vocal style and language (controlled vocabulary plus synonyms; no embedding model). Liked and Recent stay on this device. Recent is newest-first, deduplicated and capped at 20; it is recorded after 5 seconds of continuous playback in Flutter and 3 seconds in Web. |
| Sleep timer | `15`, `30` or `60` minutes, or cancel. The last 30 seconds fade to silence, then playback pauses and stays paused. A later manual `Play` rejoins live and restores volume. |
| Share | Share the current or requested track as `https://radio.lodejs.org/?track=<uuid>`. The landing calls `GET /v1/tracks/:id`; it still resolves after the track has left the air and offers a live listen action. |
| System media | Flutter uses `audio_service` for the Android notification / iOS Now Playing surface, with remote play/pause, caption and artwork (one of three bundled `media_art_*.jpg` images selected deterministically from the track id). Web uses Media Session metadata plus play/pause/stop handlers. Neither exposes seek or skip. |
| Report | `Report this track` opens from On Air More options and from each Library row More options. Reasons, optional details, rate limits and operator takedown via the internal launch API are in place. |

Exact launch labels include `On Air`, `Request`, `Library`, `Songbook`, `Browse`, `Liked`, `Recent`, `Start listening`, `AI-generated music`, `Pause`, `Play`, `Up next`, `More options`, `Save to Liked`, `Remove from Liked`, `Share this track`, `Sleep timer` and `Report this track`.

### Not in the current lean launch

| Excluded from launch | State |
| :--- | :--- |
| AI host 暖暖, MOSS-Live 1.1, two-way voice / 连麦 | Not enabled. `voice_call_in.enabled` and `ai_dj_live_voice.enabled` are false in the default config; there is no launch entry point. |
| PCM stream, 48 kHz mix, ducking, WebSocket room playback | Replaced by an HTTP timeline and ordinary audio files (`m4a`). The retired public room REST and WebSocket routes are not mounted. Launch clients use `/v1`; the authenticated internal worker bridge remains only for explicitly enabled generation. |
| Private rooms / room switching | `private_room.enabled=false`; the launch uses one shared station. |
| Separate generation-queue screen and wait-policy selection | Not in the launch UI. Live generation is disabled by default (`live_song_generation.enabled=false`); a `queued` request status exists for deployments that explicitly enable it. |
| Old five-screen app / four-state Web | The mounted clients are `LaunchShell` (three tabs) and the lean Web launch app (On Air stage plus Request and Library drawers). Legacy screens remain in the tree but are unmounted. |
| Multi-language UI / RTL | Ten launch locales: `en`, `zh-CN`, `ja`, `ko`, `es`, `fr`, `de`, `pt`, `ru`, `ar` (Arabic is RTL). Settings offers a native-name language picker; the choice persists locally and can be set with `?lang=`. Legal body text stays English with a localized notice. |
| Browser WebGPU generation, paid subscription, cloud live relay, official ACE API | Flags default to false. |
| Account, cross-device sync, listener count | Not implemented in the launch; no fake numbers. |
| Store links | The update gate shows a store button only when `PUBLIC_IOS_STORE_URL` / `PUBLIC_ANDROID_STORE_URL` is a non-empty HTTPS URL. Defaults are empty. |

## Architecture at a glance

| Component | Path | Local port | Current role |
| :--- | :--- | :--- | :--- |
| Control plane | `service/` | `3300` | NestJS + PostgreSQL/MikroORM. Launch API under `/v1`; persisted virtual timeline; flags, guest token, requests, reports and takedown; local CDN proxy and fallback manifest. |
| Web client | `web/` | `3320` | React 19 + TypeScript + Vite. `src/launch/`: HTMLAudioElement timeline player, Media Session, localStorage Liked/Recent, sleep timer, share landing. |
| Flutter client | `app/` | — | iOS/Android. `just_audio` + `audio_session` + `audio_service`; Riverpod `TimelineController`; `RadioAudioHandler` for Now Playing. |
| Media worker | `media-worker/` | `3310` | CDN-only by default: internal read-only `/media/v1/cdn/*` and health, used by the control plane `/tracks/:file` proxy. `LEGACY_RUNTIME_ENABLED=true` is an explicit development opt-in for the retired voice/mixer/generation stack; production rejects it. |

Playback path: `bootstrap.json` -> `GET /v1/config` -> `GET /v1/station/now` -> the CDN URL from `audio_path` -> `m4a` played by `just_audio` (app) or an `HTMLAudioElement` (Web). Clients use an RTT-corrected server clock and seek once to the calculated live offset. Flutter loads the current item plus up to two playable `upcoming_tracks` into one native queue, replaces the unplayed tail on 15-second polls when the schedule changes, and advances on native `currentIndex` events without stopping the player; Web uses the track metadata and its own next-track prefetch. After retries fail clients use the clock-aligned fallback manifest at `/manifests/fallback.json` (`Backup playlist`). No WebSocket room state and no PCM stream participate in launch playback.

Client implementation split: the Flutter `TimelineController` owns the timeline state machine over a `TimelineAudioPort` (`JustAudioTimelinePort`), while `audio_session` is the single audio-focus owner and `RadioAudioHandler` mirrors state to the system media surface. Web `useTimelinePlayer` wraps one `HTMLAudioElement`, preloads the next track, and uses a real WebAudio analyser when the browser provides one. Both clients use `GET /v1/config` for `radio_playback`, `text_song_request`, `library_browse`, `report_button`, maintenance and release gates; disabled entries are hidden.

### Launch HTTP surface

| Method and path | Purpose |
| :--- | :--- |
| `GET /v1/config` | Feature flags, kill switches, maintenance, release gate, model provider and server time. ETag/TTL cached. |
| `POST /v1/session` | Issue an anonymous guest token (Web: HttpOnly cookie; app: Bearer token). No user account exists. |
| `GET /v1/station/now` | Current track, `server_time_ms`, `schedule_version`, `offset_sec`, `ends_at_ms`, `next_track`, and up to two playable `upcoming_tracks` with `audio_path`, `duration_sec`, `started_at_ms`, `ends_at_ms`. |
| `GET /v1/library?q=&limit=&offset=` | Available, non-taken-down library with semantic ranking for a query. |
| `POST /v1/requests` | Text request (`prompt`) or direct track request (`track_id`); returns `library_match`, `queued` or `no_match`, with real queue position / ETA fields where available. |
| `GET /v1/requests/:id` | Status of the calling guest token's request. |
| `GET /v1/tracks/:id` | Share-landing track metadata; available to links even after the track is no longer on air. |
| `POST /v1/report` | Report a track by reason, with optional details. |
| `GET /tracks/:file`, `GET /manifests/fallback.json` | Local audio proxy (Range/HEAD) and the clock-aligned fallback manifest. |
| `/internal/v1/launch/*` | Operator-only flags, takedown and status (requires `X-Internal-Token`). |

## Run locally

Prerequisites: Node.js >=22.17, pnpm 10.33, PostgreSQL, Python 3.11+ and `uv`, and Flutter for the app. Commands below run from the repository root and enter `products/ai-radio/` first.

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

Open http://127.0.0.1:3320 and press `Start listening`. `./scripts/dev.sh` starts the NestJS service, the Python media worker and the Vite dev server. `pnpm -C service run dev`, `pnpm -C web run dev` and the Flutter command below can also be run separately.

Flutter app:

```bash
cd products/ai-radio/app
flutter pub get
flutter run
```

Debug defaults target `127.0.0.1`: bootstrap `http://127.0.0.1:3320/bootstrap.json`, API and CDN `http://127.0.0.1:3300`, web origin `http://127.0.0.1:3320`. On an Android device or emulator run `adb reverse tcp:3300 tcp:3300` and `adb reverse tcp:3320 tcp:3320` first. The bootstrap/fallback environment can be overridden with `--dart-define` values `AI_RADIO_BOOTSTRAP_URL`, `AI_RADIO_API_ORIGIN`, `AI_RADIO_CDN_ORIGIN` and `AI_RADIO_WEB_ORIGIN`.

Local playback needs available tracks and their CDN `.m4a` files under `media-worker/data/`; that data directory is gitignored and a fresh clone does not contain the generated catalogue. The import and CDN preparation tooling is in `scripts/launch/` (`import-ace-catalog.mjs`, `prepare-cdn-audio.sh`). No MOSS or ACE inference service is needed for the default launch path.

The default media-worker runtime starts no MOSS, mixer, ACE-worker or text-model sessions. Production requires non-default `INTERNAL_TOKEN` and `GUEST_TOKEN_SECRET` values of at least 32 characters and refuses to start otherwise. When deployed behind a trusted reverse proxy, set `TRUST_PROXY` to an explicit hop count or IP/CIDR list; it is untrusted by default.

## Production origins

| Use | URL |
| :--- | :--- |
| Web / share landing | `https://radio.lodejs.org` |
| API | `https://radio-api.lodejs.org` |
| CDN | `https://radio-cdn.lodejs.org` |
| Bootstrap | `https://radio.lodejs.org/bootstrap.json` |
| Privacy / Terms | `https://radio.lodejs.org/privacy` / `https://radio.lodejs.org/terms` |
| Support | `radio-support@lodejs.org` |

These are the release defaults in `web/public/bootstrap.json`, the Vite build-time bootstrap injection (`web/vite.config.ts`), `app/lib/src/core/launch/launch_bootstrap.dart` and `service/.env.example`. `web/src/launch/bootstrap.ts` derives a valid same-origin builtin shape (loopback development uses the local API/CDN port); release pages receive the production origins through the build-time injection. This repository snapshot does not prove that hosting, DNS or TLS for these URLs is deployed.

## Tests and verification boundary

```bash
pnpm -r typecheck
pnpm -r test
pnpm -r build
cd app && flutter analyze && flutter test
```

`pnpm -r` covers `service` and `web`; scripts exist in the root, service and web `package.json`. `flutter test integration_test/launch_e2e_test.dart -d <device-id>` exercises the launch flow against the local stack after the `adb reverse` commands above.

As of 2026-12-19, the repository snapshot passed `flutter analyze --no-pub` (clean), `flutter test --no-pub` (256 passed), web tests (21 files / 197 tests) and web typecheck, service tests (19 suites / 228 tests), and media-worker tests (100 passed / 37 subtests). Android and iOS simulator builds succeeded in the same-day snapshot. Same-day internal device records (not distributed with the repository) report Android Pixel 8 checks for system media keys, background playback and the sleep-timer path, plus an iOS simulator regression pass; these are observations for that snapshot, not a claim about other machines. Still manual-only: physical iPhone lock-screen controls, real speaker sound, wired or Bluetooth media keys, call/route interruptions, a real 15/30/60 minute expiry, and production hosting, R2, DNS and store submission. The app declares synthetic vocals and no live human hosts, and ships no microphone-recording permission or plugin.

## Documentation

- [Documentation index](./docs/README.md)
- [Product requirements](./docs/product/prd.md) · [Interaction spec](./docs/product/interaction-spec.md) · [Content and policy](./docs/product/content-and-policy.md)
- [Mobile docs](./docs/mobile/README.md) · [Visual system](./docs/design/midnight-fm-visual-system.md)
- [Flutter app README](./app/README.md)

## Source map

| Area | Files |
| :--- | :--- |
| App launch | `app/lib/src/app/launch_radio_app.dart`, `app/lib/src/features/launch/`, `app/lib/src/core/launch/` |
| App audio | `app/lib/src/core/launch/timeline_controller.dart`, `app/lib/src/core/launch/just_audio_timeline_port.dart`, `app/lib/src/core/audio/radio_audio_handler.dart` |
| Web launch | `web/src/launch/LaunchApp.tsx`, `useTimelinePlayer.ts`, `api.ts`, `flags.ts`, `localLibrary.ts`, `mediaSession.ts` |
| Service launch | `service/src/modules/launch/`, `service/src/migrations/` |
| Bundled artwork | `app/assets/images/media_art_lamp.jpg`, `media_art_city.jpg`, `media_art_forest.jpg` |
