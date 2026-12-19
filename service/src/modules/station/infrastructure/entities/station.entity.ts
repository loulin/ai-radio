import { Check, Entity, PrimaryKey, Property, Unique } from '@mikro-orm/decorators/legacy';
import {
  DEFAULT_MAX_STORAGE_BYTES_STRING,
  DEFAULT_MAX_TRACKS,
} from '../../../../common/catalog-limits';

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

  @Property({ fieldName: 'default_duration_sec', type: 'integer', default: 210 })
  @Check({ expression: 'default_duration_sec between 15 and 300' })
  defaultDurationSec = 210;

  @Property({ fieldName: 'max_tracks', type: 'integer', default: DEFAULT_MAX_TRACKS })
  @Check({ expression: 'max_tracks > 0' })
  maxTracks = DEFAULT_MAX_TRACKS;

  @Property({
    fieldName: 'max_storage_bytes',
    type: 'bigint',
    default: DEFAULT_MAX_STORAGE_BYTES_STRING,
  })
  @Check({ expression: 'max_storage_bytes > 0' })
  maxStorageBytes = DEFAULT_MAX_STORAGE_BYTES_STRING;

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}
