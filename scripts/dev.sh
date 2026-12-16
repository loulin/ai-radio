#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "Starting AI Radio (control plane :3300, media-worker :3310, web :3320)..."

(
  cd "$ROOT_DIR/service"
  pnpm run dev
) &
PID_SERVICE=$!

(
  cd "$ROOT_DIR/media-worker"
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
