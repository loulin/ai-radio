# Midnight FM — AI Radio

[English](./README.md) | [简体中文](./README.zh-CN.md)

> **A 24/7 conversational AI public radio station.**  
> Tune in anytime, request custom songs without breaking the broadcast, or raise your hand to talk live with **Nefer**, your real-time voice DJ.

---

## Why AI Radio?

Most AI music tools make you type a prompt and stare at a loading spinner. **Midnight FM** flips that experience into a live radio station where **conversation, playback, and music generation run independently**:

- **Live Voice DJ (MOSS-Live 1.1)** — Click **Talk Live** to take the mic and talk naturally with Nefer. Ask for a new track, switch moods, replay a favorite, or just chat while a song is being made.
- **Non-Blocking Song Queue** — Song requests enter a fair async queue with live ETA estimates. The radio never goes silent while new tracks render.
- **Wait Your Way** — While your custom song is in the oven, choose to **wait with DJ banter** or **spin a matching track from the library** first.
- **Broadcast-Grade Mixing** — Single-mix-per-room 48 kHz audio stream with smooth track crossfades and automatic `-14 dB` music ducking whenever Nefer or a caller speaks.
- **Always-On Auto DJ** — Every 15 seconds the service keeps one low-priority track buffered for the current time slot (morning folk, afternoon City Pop, sunset synth-pop, late-night Lo-Fi). Auto tracks default to 2 minutes; set `AUTOFILL_ENABLED=false` to turn it off or `AUTOFILL_TARGET_DURATION_SEC` to tune the length.
- **Self-Managing 100-Track Library** — Frequently played and pinned favorites stay ready for instant replay; the rolling cache keeps at most 100 available tracks, archiving the least-played older audio first while keeping the recipe so you can remake it with one click.

---

## Architecture at a Glance

| Component | Path | Port | Responsibility |
| :--- | :--- | :--- | :--- |
| **Control Plane** | `service/` | `:3300` | NestJS + PostgreSQL (MikroORM). Room state, fair song queue, ETA estimation, mic lease locks, and WebSocket broadcasts. |
| **Media & Music Worker** | `media-worker/` | `:3310` | Python FastAPI. MOSS-Live 1.1 voice bridge, 48 kHz real-time mixer & ducking, ACE Music worker (`mock` or `http`), and local audio storage. |
| **Web Console** | `web/` | `:3320` | React 19 + TypeScript + Vite. Live radio player, real-time spectrum visualizer, raise-hand mic, song composer, queue, and library browser. |

---

## Quick Start

### Prerequisites

- **Node.js** & **pnpm**
- **PostgreSQL** (local instance or via the container setup below)
- **Python 3.11+** & **uv**
- *(Optional)* **ffmpeg** for Opus transcoding, and a **MOSS-Live API Key** for live voice DJ features

### 1. Install Node Dependencies

Run all commands below from the repository root:

```bash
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
- `MOSS_API_KEY`: Your MOSS-Live 1.1 key (default DJ voice: **Nefer** `84f41cc8-f60e-4f3b-9d83-e7c0a7823f27`). Leave empty to run in offline standby mode.
- `ACE_BACKEND`: Defaults to `mock` for instant offline testing. To connect a local ACE Music server, set `ACE_BACKEND=http`, `ACE_API_HOST=127.0.0.1`, and `ACE_API_PORT=23765`.

### 4. Launch All Services

```bash
./scripts/dev.sh
```

To run with a live local ACE Music backend:

```bash
ACE_BACKEND=http ACE_API_PORT=23765 ./scripts/dev.sh
```

Open `localhost:3320` in your browser, click **Tune In**, request your first song, or click **Talk Live** to chat with Nefer.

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
```

---

## Documentation

- [Documentation Index](./docs/README.md) — PRD, system architecture, data model, and realtime contracts
- [MOSS-Live 1.1 Integration](./docs/architecture/moss-live-integration.md) — Voice handshake, tool relay, and 60-minute session rotation
- [Containerized Development](./docs/development/container-dev.md) — Docker / container workflow and port layout
