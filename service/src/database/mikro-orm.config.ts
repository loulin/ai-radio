import { NotFoundException } from '@nestjs/common';
import { defineConfig, PostgreSqlDriver } from '@mikro-orm/postgresql';
import { Migrator } from '@mikro-orm/migrations';
import { ReflectMetadataProvider } from '@mikro-orm/decorators/legacy';
import path from 'node:path';
import { StationEntity } from '../modules/station/infrastructure/entities/station.entity';
import { RoomEntity } from '../modules/station/infrastructure/entities/room.entity';
import { TrackEntity } from '../modules/catalog/infrastructure/entities/track.entity';
import { SongRequestEntity } from '../modules/queue/infrastructure/entities/song-request.entity';
import { PlayQueueItemEntity } from '../modules/director/infrastructure/entities/play-queue-item.entity';
import { WorkerMetricEntity } from '../modules/queue/infrastructure/entities/worker-metric.entity';

export const AI_RADIO_ENTITIES = [
  StationEntity,
  RoomEntity,
  TrackEntity,
  SongRequestEntity,
  PlayQueueItemEntity,
  WorkerMetricEntity,
];

export function buildMikroOrmConfig() {
  return defineConfig({
    driver: PostgreSqlDriver,
    host: process.env.POSTGRES_HOST ?? '127.0.0.1',
    port: Number(process.env.POSTGRES_PORT ?? 5432),
    user: process.env.POSTGRES_USER ?? 'postgres',
    password: process.env.POSTGRES_PASSWORD ?? 'postgres',
    dbName: process.env.POSTGRES_DB ?? 'ai_radio',
    entities: AI_RADIO_ENTITIES,
    metadataProvider: ReflectMetadataProvider,
    // This service intentionally uses a process-wide EntityManager (matching the
    // previous Nest adapter's default singleton scope); MikroORM 7 requires an
    // explicit opt-in for global-context operations.
    allowGlobalContext: true,
    findOneOrFailHandler: (entityName) =>
      new NotFoundException({ code: 'ENTITY_NOT_FOUND', message: `${entityName} not found` }),
    extensions: [Migrator],
    migrations: {
      path: path.join(__dirname, '../migrations'),
      pathTs: path.join(__dirname, '../migrations'),
      glob: '!(*.d).{js,ts}',
      transactional: true,
      allOrNothing: true,
      // Keep one snapshot for the logical schema instead of one per database name, so
      // `migration:check` behaves the same against the main DB and throwaway databases.
      snapshotName: '.snapshot-ai_radio',
    },
    debug: process.env.NODE_ENV === 'development' && process.env.SQL_DEBUG === '1',
  });
}

export default buildMikroOrmConfig();
