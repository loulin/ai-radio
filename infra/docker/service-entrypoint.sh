#!/usr/bin/env bash
# AI Radio control-plane container entrypoint.
#
# Applies MikroORM migrations and seeds the default station/room before starting
# the NestJS server. Both steps are idempotent (migrations are tracked in
# mikro_orm_migrations, the seed looks rows up by slug first) and can be skipped
# with AI_RADIO_RUN_MIGRATIONS=0 / AI_RADIO_RUN_SEED=0.
set -euo pipefail

cd /workspace/service

echo "[ai-radio-service] postgres target: ${POSTGRES_HOST:-127.0.0.1}:${POSTGRES_PORT:-5432}/${POSTGRES_DB:-ai_radio}"

if [[ "${AI_RADIO_RUN_MIGRATIONS:-1}" != "0" ]]; then
  echo "[ai-radio-service] applying MikroORM migrations"
  pnpm run --silent mikroorm:migration:up
fi

if [[ "${AI_RADIO_RUN_SEED:-1}" != "0" ]]; then
  echo "[ai-radio-service] seeding default station and room"
  pnpm run --silent seed
fi

echo "[ai-radio-service] starting NestJS control plane on :${PORT:-3300}"
exec "$@"
