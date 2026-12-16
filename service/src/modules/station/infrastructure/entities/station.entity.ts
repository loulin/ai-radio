import { Check, Entity, PrimaryKey, Property, Unique } from '@mikro-orm/decorators/legacy';

@Entity({ tableName: 'stations' })
export class StationEntity {
  @PrimaryKey({ type: 'uuid', defaultRaw: 'gen_random_uuid()' })
  id!: string;

  @Property({ type: 'string', length: 64 })
  @Unique({ name: 'stations_slug_key' })
  slug!: string;

  @Property({ type: 'string', length: 120 })
  name!: string;

  @Property({ fieldName: 'dj_persona', type: 'text' })
  djPersona!: string;

  @Property({ fieldName: 'dj_voice', type: 'string', length: 64 })
  djVoice!: string;

  @Property({ fieldName: 'music_dna_json', type: 'jsonb', defaultRaw: "'{}'::jsonb" })
  musicDnaJson: Record<string, unknown> = {};

  @Property({ fieldName: 'default_bpm', type: 'integer', default: 92 })
  @Check({ expression: 'default_bpm between 40 and 220' })
  defaultBpm = 92;

  @Property({ fieldName: 'default_key', type: 'string', length: 24, default: 'C minor' })
  defaultKey = 'C minor';

  @Property({ fieldName: 'default_duration_sec', type: 'integer', default: 60 })
  @Check({ expression: 'default_duration_sec between 15 and 300' })
  defaultDurationSec = 60;

  @Property({ fieldName: 'max_tracks', type: 'integer', default: 100 })
  @Check({ expression: 'max_tracks > 0' })
  maxTracks = 100;

  @Property({ fieldName: 'max_storage_bytes', type: 'bigint', default: '1073741824' })
  @Check({ expression: 'max_storage_bytes > 0' })
  maxStorageBytes = '1073741824';

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}
