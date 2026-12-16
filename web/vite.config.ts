import { defineConfig } from 'vitest/config';
import react from '@vitejs/plugin-react';

const apiHost = process.env.VITE_CONTROL_HOST ?? '127.0.0.1';
const apiPort = process.env.VITE_CONTROL_PORT ?? '3300';
const mediaHost = process.env.VITE_MEDIA_HOST ?? '127.0.0.1';
const mediaPort = process.env.VITE_MEDIA_PORT ?? '3310';

const controlHttp = `http://${apiHost}:${apiPort}`;
const controlWs = `ws://${apiHost}:${apiPort}`;
const mediaHttp = `http://${mediaHost}:${mediaPort}`;
const mediaWs = `ws://${mediaHost}:${mediaPort}`;

export default defineConfig({
  plugins: [react()],
  server: {
    port: 3320,
    proxy: {
      '/api': { target: controlHttp, changeOrigin: true },
      '/ws/rooms': { target: controlWs, ws: true },
      '/stream': { target: mediaHttp, changeOrigin: true },
      '/ws/media': { target: mediaWs, ws: true },
    },
  },
  test: {
    environment: 'jsdom',
  },
});
