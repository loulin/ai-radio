import { Ref } from '@mikro-orm/core';
import { Check, Entity, Index, ManyToOne, PrimaryKey, Property } from '@mikro-orm/decorators/legacy';
import { RoomEntity } from '../../../station/infrastructure/entities/room.entity';
import { TrackEntity } from '../../../catalog/infrastructure/entities/track.entity';
import { SongRequestEntity } from '../../../queue/infrastructure/entities/song-request.entity';

export type PlayQueueItemType = 'requested' | 'cached_fallback' | 'replay' | 'autofill';
export type PlayQueueItemStatus = 'queued' | 'playing' | 'played' | 'skipped';

@Entity({ tableName: 'play_queue_items' })
@Index({
  name: 'idx_play_queue_room_active',
  properties: ['room', 'position'],
  columns: [{ name: 'room_id' }, { name: 'position', sort: 'ASC' }],
  where: "status in ('queued', 'playing')",
})
export class PlayQueueItemEntity {
  @PrimaryKey({ type: 'uuid', defaultRaw: 'gen_random_uuid()' })
  id!: string;

  @ManyToOne(() => RoomEntity, { fieldName: 'room_id', deleteRule: 'cascade', foreignKeyName: 'play_queue_items_room_id_fkey', ref: true })
  room!: Ref<RoomEntity>;

  @ManyToOne(() => TrackEntity, { fieldName: 'track_id', deleteRule: 'restrict', foreignKeyName: 'play_queue_items_track_id_fkey', ref: true })
  track!: Ref<TrackEntity>;

  @ManyToOne(() => SongRequestEntity, { fieldName: 'song_request_id', nullable: true, deleteRule: 'set null', foreignKeyName: 'play_queue_items_song_request_id_fkey', ref: true })
  songRequest?: Ref<SongRequestEntity> | null;

  @Property({ fieldName: 'item_type', type: 'string', length: 24 })
  @Check({ expression: "item_type in ('requested', 'cached_fallback', 'replay', 'autofill')" })
  itemType!: PlayQueueItemType;

  @Property({ type: 'string', length: 24, default: 'queued' })
  @Check({ expression: "status in ('queued', 'playing', 'played', 'skipped')" })
  status: PlayQueueItemStatus = 'queued';

  @Property({ type: 'bigint' })
  position!: string;

  @Property({ fieldName: 'enqueued_by_session_id', type: 'string', length: 64, nullable: true })
  enqueuedBySessionId?: string | null;

  @Property({ fieldName: 'started_at', type: 'timestamptz', nullable: true })
  startedAt?: Date | null;

  @Property({ fieldName: 'ended_at', type: 'timestamptz', nullable: true })
  endedAt?: Date | null;

  @Property({ fieldName: 'created_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  createdAt: Date = new Date();
}