#!/usr/bin/env bash
# AI Radio containerized development lifecycle helper.
#
#   ./scripts/container.sh up        build + start postgres, service, web
#   ./scripts/container.sh verify    wait for health, check seed rows
#   ./scripts/container.sh logs      follow logs
#   ./scripts/container.sh ps        container status
#   ./scripts/container.sh config    render the resolved compose file
#   ./scripts/container.sh down      stop containers (keep the DB volume)
#   ./scripts/container.sh reset     stop and delete the DB volume, then up
#
# Host ports default to 13300 (control plane), 13320 (web) and 55433 (postgres) so
# they do not collide with host-run dev services or other Postgres containers.
# Override with AI_RADIO_SERVICE_PORT / AI_RADIO_WEB_PORT / AI_RADIO_POSTGRES_PORT.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
COMPOSE_FILE="${PRODUCT_DIR}/infra/compose/ai-radio.dev.yml"

SERVICE_PORT="${AI_RADIO_SERVICE_PORT:-13300}"
WEB_PORT="${AI_RADIO_WEB_PORT:-13320}"
POSTGRES_PORT="${AI_RADIO_POSTGRES_PORT:-55433}"
POSTGRES_USER="${AI_RADIO_POSTGRES_USER:-postgres}"
POSTGRES_DB="${AI_RADIO_POSTGRES_DB:-ai_radio}"

compose() {
  docker compose -f "$COMPOSE_FILE" "$@"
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

cmd="${1:-up}"
shift || true

case "$cmd" in
  up)
    echo "[container] starting AI Radio stack (service :${SERVICE_PORT}, web :${WEB_PORT})"
    compose up -d --build --remove-orphans "$@"
    echo ""
    echo "  Web console:      http://127.0.0.1:${WEB_PORT}"
    echo "  Control plane:    http://127.0.0.1:${SERVICE_PORT}/health"
    echo "  Room state:       http://127.0.0.1:${SERVICE_PORT}/api/v1/rooms/main/state"
    echo "  PostgreSQL:       127.0.0.1:${POSTGRES_PORT} (user ${POSTGRES_USER}, db ${POSTGRES_DB})"
    echo "  Media worker:     expected on the host at 127.0.0.1:${AI_RADIO_MEDIA_WORKER_PORT:-3310}"
    echo ""
    echo "  Next: ./scripts/container.sh verify"
    ;;
  verify)
    wait_for_http "http://127.0.0.1:${SERVICE_PORT}/health" "control plane /health"
    wait_for_http "http://127.0.0.1:${WEB_PORT}/" "web dev server /"
    echo "[check] postgres seed rows"
    compose exec -T postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc \
      "select 'station:' || slug from stations union all select 'room:' || slug from rooms order by 1;"
    echo "[check] applied migrations"
    compose exec -T postgres psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -tAc \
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
    compose config "$@"
    ;;
  *)
    compose "$cmd" "$@"
    ;;
esac
