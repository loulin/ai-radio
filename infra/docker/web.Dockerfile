# AI Radio web console image (React 19 + Vite dev server, container port 3320).
#
# Build context: this repository root, same product-local pnpm workspace as the
# service image:
#
#   docker compose -f infra/compose/ai-radio.dev.yml build web
#
# This image is a development server, not a static production bundle: Vite reads
# VITE_CONTROL_HOST/PORT and VITE_MEDIA_HOST/PORT from the environment and proxies
# /api, /ws/rooms to the control-plane container and /stream, /ws/media to the
# media worker on the host. No .env file is copied into the image.
#
# Builds use the Docker Engine's built-in Dockerfile frontend; no external
# docker/dockerfile image is resolved, so builds do not depend on Docker Hub.

FROM node:24-bookworm-slim AS runtime

WORKDIR /workspace

# PORT/HOST are informational; Vite is started with explicit --host/--port flags.
ENV NODE_ENV=development \
    PORT=3320 \
    HOST=0.0.0.0

RUN npm install --global pnpm@10.33.0 \
  && pnpm --version \
  && chown node:node /workspace
USER node

COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml ./
COPY --chown=node:node web/package.json web/package.json

RUN pnpm install --filter @ai-radio/web... --frozen-lockfile --ignore-scripts

COPY --chown=node:node web/package.json web/index.html web/tsconfig.json web/vite.config.ts web/
COPY --chown=node:node web/src web/src
COPY --chown=node:node web/public web/public

WORKDIR /workspace/web

EXPOSE 3320

# Vite dev server answers / with the index.html shell.
HEALTHCHECK --interval=5s --timeout=3s --start-period=20s --retries=12 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || 3320) + '/').then((r) => { if (!r.ok) process.exit(1); }).catch(() => process.exit(1));"

CMD ["pnpm", "exec", "vite", "--host", "0.0.0.0", "--port", "3320", "--strictPort"]
