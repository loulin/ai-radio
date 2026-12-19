import { Ref } from '@mikro-orm/core';
import { Check, Entity, Index, ManyToOne, PrimaryKey, Property, Unique } from '@mikro-orm/decorators/legacy';
import { StationEntity } from './station.entity';
import { TrackEntity } from '../../../catalog/infrastructure/entities/track.entity';

export type RoomMode = 'public' | 'private';
export type PlaybackState = 'idle' | 'playing' | 'dj_holding' | 'paused';

@Entity({ tableName: 'rooms' })
@Index({
  name: 'idx_rooms_owner_private',
  properties: ['ownerSessionId'],
  where: "mode = 'private'",
})
export class RoomEntity {
  @PrimaryKey({ type: 'uuid', defaultRaw: 'gen_random_uuid()' })
  id!: string;

  @ManyToOne(() => StationEntity, { fieldName: 'station_id', deleteRule: 'restrict', foreignKeyName: 'rooms_station_id_fkey', ref: true })
  station!: Ref<StationEntity>;

  @Property({ type: 'string', length: 64 })
  @Unique({ name: 'rooms_slug_key' })
  slug!: string;

  @Property({ type: 'string', length: 120 })
  name!: string;

  @Property({ type: 'string', length: 16, default: 'public' })
  @Check({ expression: "mode in ('public', 'private')" })
  mode: RoomMode = 'public';

  @Property({ fieldName: 'owner_session_id', type: 'string', length: 64, nullable: true })
  ownerSessionId?: string | null;

  @Property({ fieldName: 'settings_json', type: 'jsonb', defaultRaw: "'{}'::jsonb" })
  settingsJson: Record<string, unknown> = {};

  @Property({ fieldName: 'last_active_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  lastActiveAt: Date = new Date();

  @Property({ fieldName: 'playback_state', type: 'string', length: 24, default: 'idle' })
  @Check({ expression: "playback_state in ('idle', 'playing', 'dj_holding', 'paused')" })
  playbackState: PlaybackState = 'idle';

  @ManyToOne(() => TrackEntity, { fieldName: 'current_track_id', nullable: true, deleteRule: 'set null', foreignKeyName: 'rooms_current_track_id_fkey', ref: true })
  currentTrack?: Ref<TrackEntity> | null;

  @Property({ fieldName: 'current_play_queue_item_id', type: 'uuid', nullable: true })
  currentPlayQueueItemId?: string | null;

  @Property({ fieldName: 'playback_started_at', type: 'timestamptz', nullable: true })
  playbackStartedAt?: Date | null;

  @Property({ fieldName: 'paused_at', type: 'timestamptz', nullable: true })
  pausedAt?: Date | null;

  @Property({ fieldName: 'mic_holder_session_id', type: 'string', length: 64, nullable: true })
  micHolderSessionId?: string | null;

  @Property({ fieldName: 'mic_lease_token', type: 'string', length: 128, nullable: true })
  micLeaseToken?: string | null;

  @Property({ fieldName: 'mic_lease_expires_at', type: 'timestamptz', nullable: true })
  micLeaseExpiresAt?: Date | null;

  @Property({ type: 'integer', default: 1 })
  version = 1;

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}
