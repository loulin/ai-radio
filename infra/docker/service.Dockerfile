# AI Radio control plane (NestJS) container image.
#
# Build context: this repository root, which is also the pnpm workspace root
# (pnpm-workspace.yaml + pnpm-lock.yaml):
#
#   docker compose -f infra/compose/ai-radio.dev.yml build service
#
# The image installs only the @ai-radio/service dependency graph from the product
# lockfile, compiles the NestJS sources, and starts migrations + seed before the
# HTTP server (see service-entrypoint.sh). No .env file is copied into the image.
#
# Builds use the Docker Engine's built-in Dockerfile frontend; no external
# docker/dockerfile image is resolved, so builds do not depend on Docker Hub.

FROM node:24-bookworm-slim AS build

WORKDIR /workspace

# pnpm is pinned to the version declared by the root package.json packageManager field.
RUN npm install --global pnpm@10.33.0 \
  && pnpm --version

# Keep the whole workspace owned by the unprivileged node user (uid/gid 1000).
RUN chown node:node /workspace
USER node

# Workspace metadata first so dependency install stays cacheable.
COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY --chown=node:node service/package.json service/package.json

# Frozen-lockfile, workspace-filtered install: only the control-plane graph.
RUN pnpm install --filter @ai-radio/service... --frozen-lockfile --ignore-scripts

# Sources and per-package build configuration.
COPY --chown=node:node service/package.json service/nest-cli.json service/tsconfig.json service/
COPY --chown=node:node service/src service/src

# Purge anything carried in from the host, then compile.
RUN rm -rf service/dist \
  && pnpm --filter @ai-radio/service build


FROM node:24-bookworm-slim AS runtime

WORKDIR /workspace

ENV NODE_ENV=production \
    PORT=3300 \
    AUTOFILL_ENABLED=false \
    AI_RADIO_LEGACY_ROOM_API_ENABLED=false \
    AI_RADIO_LEGACY_AUTODJ_ENABLED=false

RUN npm install --global pnpm@10.33.0 \
  && pnpm --version

COPY --from=build --chown=node:node /workspace /workspace
COPY --chown=node:node infra/docker/service-entrypoint.sh /usr/local/bin/ai-radio-service-entrypoint
RUN chmod 0755 /usr/local/bin/ai-radio-service-entrypoint

WORKDIR /workspace/service
USER node

EXPOSE 3300

# /health is served by the NestJS HealthController once the app (and MikroORM) is up.
HEALTHCHECK --interval=5s --timeout=3s --start-period=45s --retries=12 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || 3300) + '/health').then((r) => { if (!r.ok) process.exit(1); }).catch(() => process.exit(1));"

ENTRYPOINT ["ai-radio-service-entrypoint"]
CMD ["node", "dist/main.js"]
