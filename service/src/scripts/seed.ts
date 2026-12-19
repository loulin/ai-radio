import 'reflect-metadata';
import { MikroORM } from '@mikro-orm/postgresql';
import { buildMikroOrmConfig } from '../database/mikro-orm.config';
import { StationEntity } from '../modules/station/infrastructure/entities/station.entity';
import { RoomEntity } from '../modules/station/infrastructure/entities/room.entity';
import {
  DEFAULT_MAX_STORAGE_BYTES_STRING,
  DEFAULT_MAX_TRACKS,
} from '../common/catalog-limits';

async function seed(): Promise<void> {
  const orm = await MikroORM.init(buildMikroOrmConfig());
  const em = orm.em.fork();

  let station = await em.findOne(StationEntity, { slug: 'midnight-fm' });
  if (!station) {
    station = em.create(StationEntity, {
      slug: 'midnight-fm',
      name: 'Midnight FM',
      djPersona:
        '你是暖暖，Midnight FM 的 24 小时 AI 电台主播。性格温暖自然、懂音乐、话不多但有共鸣，点歌时先确认排位和预计等待时间并询问听众想等新歌还是先听旧歌。',
      djVoice: '6c3152b1-1d4f-4e49-ade3-09f447712fec', // 暖暖
      musicDnaJson: {
        genres: ['city-folk', 'lo-fi', 'indie-pop', 'synthwave'],
        mood: 'late-night-warm',
      },
      defaultBpm: 92,
      defaultKey: 'C minor',
      defaultDurationSec: 210,
      maxTracks: DEFAULT_MAX_TRACKS,
      maxStorageBytes: DEFAULT_MAX_STORAGE_BYTES_STRING,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    em.persist(station);
  }

  let room = await em.findOne(RoomEntity, { slug: 'main' });
  if (!room) {
    room = em.create(RoomEntity, {
      station,
      slug: 'main',
      name: '深夜主频道 · Midnight FM',
      mode: 'public',
      playbackState: 'idle',
      lastActiveAt: new Date(),
      version: 1,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    em.persist(room);
  }

  await em.flush();
  await orm.close();
  console.log('Seeded default station (midnight-fm) and public room (main).');
}

void seed();
