import { Ref } from '@mikro-orm/core';
import { Check, Entity, Index, ManyToOne, PrimaryKey, Property } from '@mikro-orm/decorators/legacy';
import { StationEntity } from '../../../station/infrastructure/entities/station.entity';

export type StorageDriver = 'local' | 's3';
export type TrackAudioStatus = 'pending' | 'available' | 'evicted';

@Entity({ tableName: 'tracks' })
@Index({
  name: 'idx_tracks_station_spec_hash',
  properties: ['station', 'specHash'],
  where: "audio_status = 'available'",
})
@Index({
  name: 'idx_tracks_eviction_order',
  properties: ['station', 'isPinned', 'playCount', 'lastPlayedAt'],
  columns: [
    { name: 'station_id' },
    { name: 'is_pinned' },
    { name: 'play_count', sort: 'ASC' },
    { name: 'last_played_at', sort: 'ASC', nulls: 'FIRST' },
  ],
  where: "audio_status = 'available'",
})
@Index({
  name: 'idx_tracks_caption_trgm',
  expression: 'create index "idx_tracks_caption_trgm" on "tracks" using gin ("caption" gin_trgm_ops)',
})
export class TrackEntity {
  @PrimaryKey({ type: 'uuid', defaultRaw: 'gen_random_uuid()' })
  id!: string;

  @Property({ fieldName: 'track_no', type: 'integer' })
  trackNo!: number;

  @ManyToOne(() => StationEntity, { fieldName: 'station_id', deleteRule: 'restrict', foreignKeyName: 'tracks_station_id_fkey', ref: true })
  station!: Ref<StationEntity>;

  @Property({ fieldName: 'spec_hash', type: 'string', columnType: 'char(64)' })
  specHash!: string;

  @Property({ type: 'string', length: 160 })
  title!: string;

  @Property({ type: 'text' })
  caption!: string;

  @Property({ type: 'text', nullable: true })
  lyrics?: string | null;

  @Property({ fieldName: 'vocal_style', type: 'string', length: 120, nullable: true })
  vocalStyle?: string | null;

  @Property({ type: 'string', length: 32, default: 'en' })
  language = 'en';

  @Property({ type: 'text[]', columnType: 'text[]', defaultRaw: 'ARRAY[]::text[]' })
  tags: string[] = [];

  @Property({ fieldName: 'duration_sec', type: 'numeric', precision: 8, scale: 2 })
  @Check({ expression: 'duration_sec > 0' })
  durationSec!: string;

  @Property({ type: 'integer', nullable: true })
  @Check({ expression: 'bpm between 40 and 220' })
  bpm?: number | null;

  @Property({ fieldName: 'musical_key', type: 'string', length: 24, nullable: true })
  musicalKey?: string | null;

  @Property({ type: 'bigint', nullable: true })
  seed?: string | null;

  @Property({ fieldName: 'generation_params_json', type: 'jsonb', defaultRaw: "'{}'::jsonb" })
  generationParamsJson: Record<string, unknown> = {};

  @Property({ fieldName: 'storage_driver', type: 'string', length: 24, default: 'local' })
  @Check({ expression: "storage_driver in ('local', 's3')" })
  storageDriver: StorageDriver = 'local';

  @Property({ fieldName: 'storage_key', type: 'string', length: 255, nullable: true })
  storageKey?: string | null;

  @Property({ fieldName: 'audio_codec', type: 'string', length: 24, default: 'opus' })
  audioCodec = 'opus';

  @Property({ fieldName: 'audio_size_bytes', type: 'bigint', default: '0' })
  @Check({ expression: 'audio_size_bytes >= 0' })
  audioSizeBytes = '0';

  @Property({ fieldName: 'audio_status', type: 'string', length: 24, default: 'pending' })
  @Check({ expression: "audio_status in ('pending', 'available', 'evicted')" })
  audioStatus: TrackAudioStatus = 'pending';

  @Property({ fieldName: 'is_pinned', type: 'boolean', default: false })
  isPinned = false;

  @Property({ fieldName: 'play_count', type: 'integer', default: 0 })
  @Check({ expression: 'play_count >= 0' })
  playCount = 0;

  @Property({ fieldName: 'last_played_at', type: 'timestamptz', nullable: true })
  lastPlayedAt?: Date | null;

  @Property({ fieldName: 'evicted_at', type: 'timestamptz', nullable: true })
  evictedAt?: Date | null;

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}
