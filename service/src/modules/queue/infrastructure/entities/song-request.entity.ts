import { Ref } from '@mikro-orm/core';
import { Check, Entity, Index, ManyToOne, PrimaryKey, Property, Unique } from '@mikro-orm/decorators/legacy';
import { RoomEntity } from '../../../station/infrastructure/entities/room.entity';
import { StationEntity } from '../../../station/infrastructure/entities/station.entity';
import { TrackEntity } from '../../../catalog/infrastructure/entities/track.entity';

export type RequestSourceType = 'voice' | 'text' | 'regenerate' | 'autofill';
export type WaitPolicy = 'wait' | 'old_first';
export type RequestLyricsMode = 'default' | 'generate' | 'none';
export type SongRequestStatus =
  | 'queued'
  | 'generating'
  | 'ready'
  | 'playing'
  | 'played'
  | 'cancelled'
  | 'failed';

@Entity({ tableName: 'song_requests' })
@Index({
  name: 'idx_song_requests_queue_order',
  properties: ['status', 'priority', 'createdAt'],
  columns: [
    { name: 'status' },
    { name: 'priority', sort: 'DESC' },
    { name: 'created_at', sort: 'ASC' },
  ],
  where: "status in ('queued', 'generating')",
})
@Unique({
  name: 'uq_song_requests_one_active_per_session',
  properties: ['room', 'requesterSessionId'],
  where: "status in ('queued', 'generating') and source_type in ('voice', 'text', 'regenerate')",
})
export class SongRequestEntity {
  @PrimaryKey({ type: 'uuid', defaultRaw: 'gen_random_uuid()' })
  id!: string;

  @ManyToOne(() => RoomEntity, { fieldName: 'room_id', deleteRule: 'cascade', foreignKeyName: 'song_requests_room_id_fkey', ref: true })
  room!: Ref<RoomEntity>;

  @ManyToOne(() => StationEntity, { fieldName: 'station_id', deleteRule: 'restrict', foreignKeyName: 'song_requests_station_id_fkey', ref: true })
  station!: Ref<StationEntity>;

  @Property({ fieldName: 'requester_session_id', type: 'string', length: 64 })
  requesterSessionId!: string;

  @Property({ fieldName: 'source_type', type: 'string', length: 24 })
  @Check({ expression: "source_type in ('voice', 'text', 'regenerate', 'autofill')" })
  sourceType!: RequestSourceType;

  @Property({ type: 'text' })
  prompt!: string;

  @Property({ type: 'text', nullable: true })
  lyrics?: string | null;

  @Property({ fieldName: 'requested_title', type: 'string', length: 160, nullable: true })
  requestedTitle?: string | null;

  @Property({ fieldName: 'lyrics_mode', type: 'string', length: 16, default: 'default' })
  @Check({ expression: "lyrics_mode in ('default', 'generate', 'none')" })
  lyricsMode: RequestLyricsMode = 'default';

  @Property({ fieldName: 'target_bpm', type: 'integer', nullable: true })
  @Check({ expression: 'target_bpm is null or (target_bpm between 40 and 220)' })
  targetBpm?: number | null;

  @Property({ fieldName: 'target_musical_key', type: 'string', length: 64, nullable: true })
  targetMusicalKey?: string | null;

  @Property({ fieldName: 'vocal_style', type: 'string', length: 120, nullable: true })
  vocalStyle?: string | null;

  @Property({ type: 'string', length: 32, default: 'en' })
  language = 'en';

  @Property({ fieldName: 'target_duration_sec', type: 'integer', default: 210 })
  @Check({ expression: 'target_duration_sec between 15 and 300' })
  targetDurationSec = 210;

  @Property({ fieldName: 'wait_policy', type: 'string', length: 16, default: 'wait' })
  @Check({ expression: "wait_policy in ('wait', 'old_first')" })
  waitPolicy: WaitPolicy = 'wait';

  @Property({ type: 'string', length: 24, default: 'queued' })
  @Check({
    expression:
      "status in ('queued', 'generating', 'ready', 'playing', 'played', 'cancelled', 'failed')",
  })
  status: SongRequestStatus = 'queued';

  @Property({ type: 'integer', default: 100 })
  priority = 100;

  @Property({ fieldName: 'eta_seconds', type: 'integer', nullable: true })
  @Check({ expression: 'eta_seconds >= 0' })
  etaSeconds?: number | null;

  @ManyToOne(() => TrackEntity, { fieldName: 'matched_track_id', nullable: true, deleteRule: 'set null', foreignKeyName: 'song_requests_matched_track_id_fkey', ref: true })
  matchedTrack?: Ref<TrackEntity> | null;

  @ManyToOne(() => TrackEntity, { fieldName: 'result_track_id', nullable: true, deleteRule: 'set null', foreignKeyName: 'song_requests_result_track_id_fkey', ref: true })
  resultTrack?: Ref<TrackEntity> | null;

  @Property({ fieldName: 'worker_id', type: 'string', length: 64, nullable: true })
  workerId?: string | null;

  @Property({ fieldName: 'lease_expires_at', type: 'timestamptz', nullable: true })
  leaseExpiresAt?: Date | null;

  @Property({ fieldName: 'generation_started_at', type: 'timestamptz', nullable: true })
  generationStartedAt?: Date | null;

  @Property({ fieldName: 'attempt_count', type: 'integer', default: 0 })
  @Check({ expression: 'attempt_count >= 0' })
  attemptCount = 0;

  @Property({ fieldName: 'max_attempts', type: 'integer', default: 2 })
  @Check({ expression: 'max_attempts > 0' })
  maxAttempts = 2;

  @Property({ fieldName: 'error_code', type: 'string', length: 64, nullable: true })
  errorCode?: string | null;

  @Property({ fieldName: 'idempotency_key', type: 'string', length: 128, nullable: true })
  @Unique({ name: 'song_requests_idempotency_key_key' })
  idempotencyKey?: string | null;

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}
