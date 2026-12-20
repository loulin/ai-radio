#!/usr/bin/env bash
# Midnight FM containerized development lifecycle helper.
#
#   ./scripts/container.sh up        build + start postgres, CDN worker, service, web
#   ./scripts/container.sh verify    health + bootstrap/config/now/audio + seed rows
#   ./scripts/container.sh logs      follow logs
#   ./scripts/container.sh ps        container status
#   ./scripts/container.sh config    render compose with secrets redacted
#   ./scripts/container.sh down      stop containers (keep the DB volume)
#   ./scripts/container.sh reset     stop and delete the DB volume, then up
#
# Required secrets (pass through the environment, never commit them):
#   AI_RADIO_INTERNAL_TOKEN       shared by service and CDN worker
#   AI_RADIO_GUEST_TOKEN_SECRET   HMAC key for anonymous guest passes
#
# Host ports default to 13300 (control plane), 13310 (CDN worker),
# 13320 (web) and 55433 (postgres), away from host-run defaults.
# Override AI_RADIO_SERVICE_PORT / AI_RADIO_WEB_PORT / AI_RADIO_MEDIA_WORKER_PORT /
# AI_RADIO_POSTGRES_PORT. PUBLIC_* origins and ALLOWED_WEB_ORIGINS are derived
# from those ports unless explicitly supplied.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
COMPOSE_FILE="${PRODUCT_DIR}/infra/compose/ai-radio.dev.yml"

SERVICE_PORT="${AI_RADIO_SERVICE_PORT:-13300}"
WEB_PORT="${AI_RADIO_WEB_PORT:-13320}"
MEDIA_WORKER_PORT="${AI_RADIO_MEDIA_WORKER_PORT:-13310}"
POSTGRES_PORT="${AI_RADIO_POSTGRES_PORT:-55433}"
POSTGRES_USER="${AI_RADIO_POSTGRES_USER:-postgres}"
POSTGRES_DB="${AI_RADIO_POSTGRES_DB:-ai_radio}"

export AI_RADIO_SERVICE_PORT="${SERVICE_PORT}"
export AI_RADIO_WEB_PORT="${WEB_PORT}"
export AI_RADIO_MEDIA_WORKER_PORT="${MEDIA_WORKER_PORT}"
export AI_RADIO_POSTGRES_PORT="${POSTGRES_PORT}"
export AI_RADIO_PUBLIC_API_ORIGIN="${AI_RADIO_PUBLIC_API_ORIGIN:-http://127.0.0.1:${SERVICE_PORT}}"
export AI_RADIO_PUBLIC_CDN_ORIGIN="${AI_RADIO_PUBLIC_CDN_ORIGIN:-http://127.0.0.1:${SERVICE_PORT}}"
export AI_RADIO_PUBLIC_WEB_ORIGIN="${AI_RADIO_PUBLIC_WEB_ORIGIN:-http://127.0.0.1:${WEB_PORT}}"
export AI_RADIO_ALLOWED_WEB_ORIGINS="${AI_RADIO_ALLOWED_WEB_ORIGINS:-${AI_RADIO_PUBLIC_WEB_ORIGIN}}"

require_secrets() {
  : "${AI_RADIO_INTERNAL_TOKEN:?Set AI_RADIO_INTERNAL_TOKEN to a shared random secret before using the container stack}"
  : "${AI_RADIO_GUEST_TOKEN_SECRET:?Set AI_RADIO_GUEST_TOKEN_SECRET to a random secret before using the container stack}"
  if [[ "${AI_RADIO_INTERNAL_TOKEN}" == "ai-radio-local-internal-token" ||
        "${AI_RADIO_INTERNAL_TOKEN}" == "change-me-local-internal-token" ||
        "${AI_RADIO_GUEST_TOKEN_SECRET}" == "ai-radio-local-guest-token-dev-secret" ||
        "${#AI_RADIO_INTERNAL_TOKEN}" -lt 32 || "${#AI_RADIO_GUEST_TOKEN_SECRET}" -lt 32 ]]; then
    echo "[fail] container secrets must be non-default and at least 32 characters" >&2
    return 1
  fi
}

compose() {
  require_secrets
  docker compose -f "${COMPOSE_FILE}" "$@"
}

wait_for_http() {
  local url="$1"
  local label="$2"
  local attempts="${3:-60}"
  local i
  for ((i = 1; i <= attempts; i++)); do
    if curl -fsS -o /dev/null --max-time 3 "$url" 2>/dev/null; then
      echo "[ok] ${label}: ${url}"
      return 0
    fi
    sleep 2
  done
  echo "[fail] ${label} did not become ready: ${url}" >&2
  return 1
}

verify_launch_http() {
  # Only public origins and the worker health URL are passed. Never pass secrets
  # on a command line where ps/logs could capture them.
  python3 - "${AI_RADIO_PUBLIC_API_ORIGIN}" "${AI_RADIO_PUBLIC_WEB_ORIGIN}" \
    "${AI_RADIO_PUBLIC_CDN_ORIGIN}" "http://127.0.0.1:${MEDIA_WORKER_PORT}/media/v1/health" <<'PY'
import json
import sys
import urllib.error
import urllib.request

api_origin, web_origin, cdn_origin, worker_health = (value.rstrip('/') for value in sys.argv[1:5])

def fetch(url, headers=None, timeout=10):
    request = urllib.request.Request(url, headers=headers or {})
    return urllib.request.urlopen(request, timeout=timeout)

def fetch_json(url, headers=None):
    with fetch(url, headers) as response:
        if response.status != 200:
            raise RuntimeError(f'{url}: expected HTTP 200, got {response.status}')
        return json.load(response)

worker = fetch_json(f'{worker_health}')
if worker.get('status') != 'ok' or worker.get('mode') != 'cdn_only':
    raise SystemExit(f"[fail] worker is not in CDN-only mode: {worker!r}")
if worker.get('legacy_runtime_enabled') is not False or worker.get('active_mixers') != 0 or worker.get('moss_ready') is not False:
    raise SystemExit(f"[fail] legacy runtime state is active: {worker!r}")
print(f'[ok] worker health: CDN-only, no mixers/MOSS/ACE ({worker_health})')

bootstrap = fetch_json(f'{web_origin}/bootstrap.json')
expected_origins = {'api_origin': api_origin, 'cdn_origin': cdn_origin, 'web_origin': web_origin}
for key, expected in expected_origins.items():
    actual = str(bootstrap.get(key, '')).rstrip('/')
    if actual != expected:
        raise SystemExit(f'[fail] bootstrap.{key}={actual!r}, expected {expected!r}')
if bootstrap.get('schema_version') != 1:
    raise SystemExit('[fail] bootstrap schema_version is not 1')
print(f'[ok] bootstrap origins: api={api_origin} cdn={cdn_origin} web={web_origin}')

config = fetch_json(f'{api_origin}/v1/config')
if config.get('schema_version') != 1 or not isinstance(config.get('flags'), dict):
    raise SystemExit('[fail] /v1/config response shape is invalid')
if not isinstance(config.get('flags_version'), int) or not isinstance(config.get('ttl_sec'), int) or config['ttl_sec'] <= 0:
    raise SystemExit('[fail] /v1/config flags_version/ttl_sec is invalid')
if config['flags'].get('radio_playback', {}).get('enabled') is not True:
    raise SystemExit('[fail] radio_playback is disabled in the checked stack')
print(f"[ok] /v1/config: flags_version={config['flags_version']}, ttl_sec={config['ttl_sec']}")

try:
    now = fetch_json(f'{api_origin}/v1/station/now')
except urllib.error.HTTPError as exc:
    detail = exc.read().decode('utf-8', 'replace')
    if exc.code == 503 and 'NO_LIBRARY_TRACKS' in detail:
        raise SystemExit('[fail] /v1/station/now has no playable tracks in this compose database; health/config alone is not a usable station') from exc
    raise SystemExit(f'[fail] /v1/station/now returned HTTP {exc.code}: {detail[:300]}') from exc
if now.get('schema_version') != 1:
    raise SystemExit('[fail] /v1/station/now schema_version is not 1')
track = now.get('track') or {}
audio_path = track.get('audio_path') if isinstance(track, dict) else None
if not isinstance(audio_path, str) or not audio_path.startswith('/tracks/'):
    raise SystemExit(f'[fail] /v1/station/now has no usable track.audio_path: {audio_path!r}')
print(f"[ok] /v1/station/now: track={track.get('id')} audio_path={audio_path}")

audio_url = f"{cdn_origin}/{audio_path.lstrip('/')}"
try:
    with fetch(audio_url, {'Range': 'bytes=0-1023'}, timeout=15) as response:
        payload = response.read(1025)
        if response.status not in (200, 206):
            raise SystemExit(f'[fail] audio expected HTTP 200/206, got {response.status}: {audio_url}')
        if not payload or len(payload) > 1024:
            raise SystemExit(f'[fail] audio Range response has unexpected size {len(payload)}: {audio_url}')
        print(f'[ok] audio: HTTP {response.status}, {len(payload)} bytes, {response.headers.get("Content-Type")}')
except urllib.error.HTTPError as exc:
    raise SystemExit(f'[fail] audio fetch returned HTTP {exc.code}: {audio_url}') from exc
PY
}

cmd="${1:-up}"
shift || true

case "$cmd" in
  up)
    echo "[container] starting Midnight FM stack (service :${SERVICE_PORT}, CDN worker :${MEDIA_WORKER_PORT}, web :${WEB_PORT})"
    compose up -d --build --remove-orphans "$@"
    echo ""
    echo "  Web console:      http://127.0.0.1:${WEB_PORT}"
    echo "  Launch station:   ${AI_RADIO_PUBLIC_API_ORIGIN}/v1/station/now"
    echo "  Config:           ${AI_RADIO_PUBLIC_API_ORIGIN}/v1/config"
    echo "  CDN worker:       http://127.0.0.1:${MEDIA_WORKER_PORT}/media/v1/health (CDN-only)"
    echo "  PostgreSQL:       127.0.0.1:${POSTGRES_PORT} (user ${POSTGRES_USER}, db ${POSTGRES_DB})"
    echo ""
    echo "  Next: ./scripts/container.sh verify"
    ;;
  verify)
    compose config --quiet
    wait_for_http "http://127.0.0.1:${MEDIA_WORKER_PORT}/media/v1/health" "CDN worker health"
    wait_for_http "http://127.0.0.1:${SERVICE_PORT}/health" "control plane /health"
    wait_for_http "http://127.0.0.1:${WEB_PORT}/" "web dev server /"
    verify_launch_http
    echo "[check] postgres seed rows"
    compose exec -T postgres psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -tAc \
      "select 'station:' || slug from stations union all select 'room:' || slug from rooms order by 1;"
    echo "[check] applied migrations"
    compose exec -T postgres psql -U "${POSTGRES_USER}" -d "${POSTGRES_DB}" -tAc \
      "select name from mikro_orm_migrations order by id;"
    ;;
  down)
    compose down "$@"
    ;;
  reset)
    compose down -v --remove-orphans "$@"
    exec "${BASH_SOURCE[0]}" up
    ;;
  logs)
    compose logs -f --tail=200 "$@"
    ;;
  ps)
    compose ps "$@"
    ;;
  config)
    # Resolved compose contains the injected secrets; redact them before stdout.
    compose config "$@" | python3 -c 'import os, sys; data = sys.stdin.read(); secrets = [os.environ.get("AI_RADIO_INTERNAL_TOKEN", ""), os.environ.get("AI_RADIO_GUEST_TOKEN_SECRET", "")]; [data := data.replace(value, "\u003credacted\u003e") for value in sorted((v for v in secrets if v), key=len, reverse=True)]; sys.stdout.write(data)'
    ;;
  *)
    compose "$cmd" "$@"
    ;;
esac
