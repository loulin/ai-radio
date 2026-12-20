import { defineConfig, type Plugin } from 'vitest/config';
import react from '@vitejs/plugin-react';
import type { IncomingMessage, ServerResponse } from 'node:http';

const apiHost = process.env.VITE_CONTROL_HOST ?? '127.0.0.1';
const apiPort = process.env.VITE_CONTROL_PORT ?? '3300';
const mediaHost = process.env.VITE_MEDIA_HOST ?? '127.0.0.1';
const mediaPort = process.env.VITE_MEDIA_PORT ?? '3310';

const controlHttp = `http://${apiHost}:${apiPort}`;
const controlWs = `ws://${apiHost}:${apiPort}`;
const mediaHttp = `http://${mediaHost}:${mediaPort}`;
const mediaWs = `ws://${mediaHost}:${mediaPort}`;

function trimOrigin(value: string): string {
  return value.replace(/\/+$/, '');
}

/** Local launch bootstrap for Vite dev + preview. Production uses public/bootstrap.json. */
export function devBootstrapConfig(): {
  schema_version: 1;
  api_origin: string;
  cdn_origin: string;
  web_origin: string;
  legal: { privacy_url: string; terms_url: string; support_email: string };
  min_supported_version: string;
  latest_version: string;
  maintenance: { enabled: boolean; message: string };
  fallback_playlist_url: string;
  updated_at: string;
} {
  const apiOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_API_ORIGIN ?? 'http://127.0.0.1:3300');
  const cdnOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_CDN_ORIGIN ?? 'http://127.0.0.1:3300');
  const webOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_WEB_ORIGIN ?? 'http://127.0.0.1:3320');
  return {
    schema_version: 1,
    api_origin: apiOrigin,
    cdn_origin: cdnOrigin,
    web_origin: webOrigin,
    legal: {
      privacy_url: `${webOrigin}/privacy`,
      terms_url: `${webOrigin}/terms`,
      support_email: process.env.AI_RADIO_SUPPORT_EMAIL ?? 'radio-support@lodejs.org',
    },
    min_supported_version: '1.0.0',
    latest_version: '1.0.0',
    maintenance: { enabled: false, message: '' },
    fallback_playlist_url: `${cdnOrigin}/manifests/fallback.json`,
    updated_at: '2026-12-19T00:00:00Z',
  };
}

/** Builtin fallback compiled into production bundles; all values come from the build environment. */
export function productionBootstrapConfig(): ReturnType<typeof devBootstrapConfig> {
  const apiOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_API_ORIGIN ?? 'https://radio-api.lodejs.org');
  const cdnOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_CDN_ORIGIN ?? 'https://radio-cdn.lodejs.org');
  const webOrigin = trimOrigin(process.env.AI_RADIO_PUBLIC_WEB_ORIGIN ?? 'https://radio.lodejs.org');
  return {
    schema_version: 1,
    api_origin: apiOrigin,
    cdn_origin: cdnOrigin,
    web_origin: webOrigin,
    legal: {
      privacy_url: `${webOrigin}/privacy`,
      terms_url: `${webOrigin}/terms`,
      support_email: process.env.AI_RADIO_SUPPORT_EMAIL ?? 'radio-support@lodejs.org',
    },
    min_supported_version: '1.0.0',
    latest_version: '1.0.0',
    maintenance: { enabled: false, message: '' },
    fallback_playlist_url: `${cdnOrigin}/manifests/fallback.json`,
    updated_at: '2026-12-19T00:00:00Z',
  };
}

function bootstrapHandler(req: IncomingMessage, res: ServerResponse, next: () => void): void {
  const pathname = (req.url ?? '').split('?')[0];
  if (pathname !== '/bootstrap.json') {
    next();
    return;
  }
  const body = JSON.stringify(devBootstrapConfig());
  res.statusCode = 200;
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('Content-Length', Buffer.byteLength(body));
  if (req.method === 'HEAD') res.end();
  else res.end(body);
}

function launchBootstrapPlugin(): Plugin {
  return {
    name: 'ai-radio-launch-bootstrap',
    configureServer(server) {
      server.middlewares.use((req, res, next) => bootstrapHandler(req, res, next));
    },
    configurePreviewServer(server) {
      server.middlewares.use((req, res, next) => bootstrapHandler(req, res, next));
    },
  };
}

export default defineConfig(({ command }) => ({
  plugins: [react(), launchBootstrapPlugin()],
  define: {
    __LAUNCH_BUILTIN_BOOTSTRAP__: JSON.stringify(command === 'serve' ? devBootstrapConfig() : productionBootstrapConfig()),
  },
  server: {
    host: '127.0.0.1',
    port: 3320,
    strictPort: true,
    proxy: {
      '/api': { target: controlHttp, changeOrigin: true },
      '/ws/rooms': { target: controlWs, ws: true },
      '/stream': { target: mediaHttp, changeOrigin: true },
      '/ws/media': { target: mediaWs, ws: true },
      '/v1': { target: controlHttp, changeOrigin: true },
      '/tracks': { target: controlHttp, changeOrigin: true },
      '/manifests': { target: controlHttp, changeOrigin: true },
    },
  },
  preview: {
    host: '127.0.0.1',
    port: 3320,
    strictPort: true,
  },
  test: {
    environment: 'jsdom',
  },
}));
