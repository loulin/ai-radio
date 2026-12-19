# Midnight FM — AI Radio

[English](./README.md) | [简体中文](./README.zh-CN.md)

> **A 24/7 conversational AI public radio station.**  
> Tune in anytime, request custom songs without breaking the broadcast, or raise your hand to speak with **Nuannuan**, the station's AI host.

---

## Why AI Radio?

Most AI music tools make you type a prompt and stare at a loading spinner. **Midnight FM** flips that experience into a live radio station where **conversation, playback, and music generation run independently**:

- **AI Voice Host (MOSS-Live 1.1)** — In **Talk Live**, speak with Nuannuan, the station's AI host. Ask for a new track, switch moods, replay a favorite, or chat while a song is being made.
- **Non-Blocking Song Queue** — Song requests enter a fair async queue with live ETA estimates. The radio never goes silent while new tracks render.
- **Wait Your Way** — While your custom song is in the oven, choose to **wait with DJ banter** or **spin a matching track from the library** first.
- **Broadcast-Grade Mixing** — Single-mix-per-room 48 kHz audio stream. Tracks play to their natural ending, then leave a configurable `TRACK_GAP_MS` breathing gap (default `2000ms`) before the next track; manual skips still use a quick fade, and Nuannuan or a caller automatically ducks the music by `-14 dB`.
- **Always-On Auto DJ** — Every 15 seconds the service keeps one low-priority track buffered for the current time slot (morning folk, afternoon City Pop, sunset synth-pop, late-night Lo-Fi). Tracks default to a typical 3 minutes 30 seconds; set `AUTOFILL_ENABLED=false` to turn it off or `AUTOFILL_TARGET_DURATION_SEC` to tune the length (15–300 seconds).
- **Self-Managing Library** — Pinned favorites and active playback stay protected. The default limits are 1,000 available tracks and 8 GiB; when space is needed, the service reclaims generated tracks first. Curated and imported catalog tracks are not auto-evicted.

---

## Architecture at a Glance

| Component | Path | Port | Responsibility |
| :--- | :--- | :--- | :--- |
| **Control Plane** | `service/` | `:3300` | NestJS + PostgreSQL (MikroORM). Room state, fair song queue, ETA estimation, mic lease locks, and WebSocket broadcasts. |
| **Media & Music Worker** | `media-worker/` | `:3310` | Python FastAPI. MOSS-Live 1.1 voice bridge, 48 kHz real-time mixer & ducking, ACE Music worker (`mock` or `http`), and local audio storage. |
| **Web Console** | `web/` | `:3320` | React 19 + TypeScript + Vite. A four-state cinematic night room — Welcome, On Air, Voice, Discover — with a frosted glass drawer for requests, library, queue, stations and sound field settings. Interface copy is available in ten languages, including RTL Arabic. |
| **Mobile App** | `app/` | — | Flutter (iOS / Android). Five screens: on air, request, live, queue, library; PCM playback and microphone uplink. See [mobile docs](./docs/mobile/README.md). |

---

## Quick Start

### Prerequisites

- **Node.js** & **pnpm**
- **PostgreSQL** (local instance or via the container setup below)
- **Python 3.11+** & **uv**
- *(Optional)* **Flutter 3.44+** for the mobile app
- *(Optional)* **ffmpeg** for Opus transcoding, and a **MOSS-Live API Key** for live voice features

### 1. Install Node Dependencies

From the repository root, enter the product directory. All following commands run from `products/ai-radio/`:

```bash
cd products/ai-radio
pnpm install --ignore-scripts
```

### 2. Initialize PostgreSQL & Seed the Default Station

```bash
cp service/.env.example service/.env
createdb ai_radio
pnpm -C service run mikroorm:migration:up
pnpm -C service run mikroorm:migration:check
pnpm -C service run seed
```

### 3. Set Up the Python Media Worker

```bash
cd media-worker
cp .env.example .env
uv venv && source .venv/bin/activate
uv pip install -r requirements.txt
cd ..
```

Open `media-worker/.env` and configure:
- `MOSS_API_KEY`: Your MOSS-Live 1.1 key (default DJ voice: **Nuannuan / 暖暖** `6c3152b1-1d4f-4e49-ade3-09f447712fec`). Leave empty to run in offline standby mode.
- `ACE_BACKEND`: Defaults to `mock` for instant offline testing. To connect a local ACE Music server, set `ACE_BACKEND=http`, `ACE_API_HOST=127.0.0.1`, and `ACE_API_PORT=23765`.

### 4. Launch All Services

```bash
./scripts/dev.sh
```

To run with a live local ACE Music backend:

```bash
ACE_BACKEND=http ACE_API_PORT=23765 ./scripts/dev.sh
```

Open `localhost:3320` in your browser, click **Tune In**, request your first song, or click **Talk Live** to chat with Nuannuan.

---

## Local Music Files

Playable audio lives under `media-worker/data/audio/`. Each track's `storage_key` is relative to that directory:

```text
media-worker/data/audio/tracks/<station-id>/<audio-id>.opus
```

List every available track with its stable number and local path:

```bash
curl -s 'http://127.0.0.1:3300/api/v1/rooms/main/tracks?limit=100' \
  | jq -r '.items[] | select(.audio_status == "available") | "#\(.track_no)\t\(.caption)\tmedia-worker/data/audio/\(.storage_key)"'
```

`track_no` is assigned in creation order and never changes. Archived tracks keep their metadata and number, but their audio file has been removed.

Use the download button on the current-track card, queue, or an available library row to save the Ogg Opus file as `<number> - <caption>.opus`.

---

## Containerized Development

Run PostgreSQL, the NestJS Control Plane, and the Web Console in containers while keeping the Media Worker and ACE Music inference on the host machine (for local GPU/audio access):

```bash
./scripts/container.sh up        # Default ports: 13300 / 13320 / 55433
./scripts/container.sh verify
./scripts/container.sh down      # Preserves database volume
```

To override ports and match the standard local ports:

```bash
AI_RADIO_SERVICE_PORT=3300 AI_RADIO_WEB_PORT=3320 \
  ./scripts/container.sh up
```

See [Containerized Development Guide](./docs/development/container-dev.md) for topology, images, and troubleshooting.

---

## Testing & Verification

```bash
# Control Plane (NestJS)
pnpm -C service run typecheck
pnpm -C service run test

# Web Console (React + Vite)
pnpm -C web run typecheck
pnpm -C web run test
pnpm -C web run build

# Media & ACE Worker (Python)
pytest media-worker/tests

# Mobile App (Flutter, optional)
cd app
flutter pub get
flutter analyze
flutter test
```

---

## Documentation

- [Documentation Index](./docs/README.md) — PRD, system architecture, data model, and realtime contracts
- [MOSS-Live 1.1 Integration](./docs/architecture/moss-live-integration.md) — Voice handshake, tool relay, and 60-minute session rotation
- [Mobile App](./docs/mobile/README.md) — Flutter architecture, UI/UX specifications, and test baselines
- [Containerized Development](./docs/development/container-dev.md) — Docker / container workflow and port layout
