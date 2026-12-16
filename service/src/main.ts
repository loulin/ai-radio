import 'reflect-metadata';
import { ValidationPipe } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import type { Server as HttpServer } from 'node:http';
import { AppModule } from './app.module';
import { ProblemDetailsFilter } from './common/problem-details.filter';
import { RoomRealtimeGateway } from './modules/realtime/room-realtime.gateway';

async function bootstrap(): Promise<void> {
  const app = await NestFactory.create(AppModule, { cors: true });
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

  const httpServer = app.getHttpServer() as HttpServer;
  const realtime = app.get(RoomRealtimeGateway);
  realtime.attach(httpServer);
}

void bootstrap();
