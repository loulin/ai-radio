import 'reflect-metadata';
import { ValidationPipe } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { AppModule } from './app.module';
import { assertRuntimeSecrets } from './common/runtime-secrets';
import { ProblemDetailsFilter } from './common/problem-details.filter';
import { parseTrustProxySetting } from './common/trust-proxy';

const DEFAULT_ALLOWED_WEB_ORIGINS = [
  'http://127.0.0.1:3320',
  'http://localhost:3320',
  'https://radio.lodejs.org',
];

function resolveAllowedWebOrigins(): Set<string> {
  const raw = process.env.ALLOWED_WEB_ORIGINS;
  const origins = (raw && raw.trim().length > 0 ? raw.split(',') : DEFAULT_ALLOWED_WEB_ORIGINS)
    .map((origin) => origin.trim().replace(/\/+$/, ''))
    .filter((origin) => origin.length > 0);
  return new Set(origins);
}

async function bootstrap(): Promise<void> {
  assertRuntimeSecrets();
  const trustProxy = parseTrustProxySetting();
  const allowedOrigins = resolveAllowedWebOrigins();
  const app = await NestFactory.create(AppModule, {
    cors: {
      // Credentialed CORS for the Web client (cookies). Requests without an
      // Origin header (native App, curl, server-to-server) pass through
      // untouched: the callback only controls response CORS headers.
      origin: (origin: string | undefined, callback: (err: Error | null, allow?: boolean) => void) => {
        if (!origin || allowedOrigins.has(origin)) {
          callback(null, true);
          return;
        }
        callback(null, false);
      },
      credentials: true,
      methods: ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
      allowedHeaders: [
        'Content-Type',
        'Authorization',
        'Idempotency-Key',
        'X-Radio-Client',
        'X-Client-Session-Id',
        'Range',
        'If-None-Match',
        'X-Internal-Token',
      ],
      exposedHeaders: ['Content-Range', 'Accept-Ranges', 'Content-Length', 'ETag', 'Content-Type'],
      maxAge: 86400,
    },
  });
  app.use((req: { path?: string }, res: { setHeader(name: string, value: string): void }, next: () => void) => {
    const path = req.path ?? '';
    if (path.startsWith('/v1/') || path.startsWith('/internal/')) {
      res.setHeader('Cache-Control', 'no-store');
    }
    next();
  });
  app.getHttpAdapter().getInstance().set('trust proxy', trustProxy);
  app.useGlobalPipes(
    new ValidationPipe({
      whitelist: true,
      transform: true,
      forbidUnknownValues: false,
    }),
  );
  app.useGlobalFilters(new ProblemDetailsFilter());

  const port = Number(process.env.PORT ?? 3300);
  await app.listen(port, '0.0.0.0');
}

bootstrap().catch((err: unknown) => {
  console.error('AI Radio service failed to start:', err instanceof Error ? err.message : String(err));
  process.exitCode = 1;
});
