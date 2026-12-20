#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "Starting Midnight FM (control plane :3300, CDN-only media worker :3310, web :3320)..."

(
  cd "$ROOT_DIR/service"
  # Lean launch is library-only. Keep the legacy director's implicit
  # autofill generation loop off unless a developer explicitly opts in.
  AUTOFILL_ENABLED="${AUTOFILL_ENABLED:-false}" \
  AI_RADIO_LEGACY_ROOM_API_ENABLED="${AI_RADIO_LEGACY_ROOM_API_ENABLED:-false}" \
  AI_RADIO_LEGACY_AUTODJ_ENABLED="${AI_RADIO_LEGACY_AUTODJ_ENABLED:-false}" \
    pnpm run dev
) &
PID_SERVICE=$!

(
  cd "$ROOT_DIR/media-worker"
  # Default is the read-only CDN runtime. The full MOSS/mixer/ACE worker is
  # legacy-only and requires both an explicit opt-in and a non-production env.
  LEGACY_RUNTIME_ENABLED="${AI_RADIO_LEGACY_MEDIA_RUNTIME_ENABLED:-false}" \
    uvicorn app.main:app --host 127.0.0.1 --port "${MEDIA_PORT:-3310}" --reload
) &
PID_MEDIA=$!

(
  cd "$ROOT_DIR/web"
  pnpm run dev
) &
PID_WEB=$!

trap 'kill "$PID_SERVICE" "$PID_MEDIA" "$PID_WEB" 2>/dev/null || true' INT TERM EXIT
wait
