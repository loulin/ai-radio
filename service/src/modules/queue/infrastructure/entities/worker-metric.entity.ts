import { Ref } from '@mikro-orm/core';
import { Check, Entity, ManyToOne, PrimaryKey, Property } from '@mikro-orm/decorators/legacy';
import { SongRequestEntity } from './song-request.entity';

export type WorkerStatus = 'online' | 'busy' | 'offline';

@Entity({ tableName: 'worker_metrics' })
export class WorkerMetricEntity {
  @PrimaryKey({ fieldName: 'worker_id', type: 'string', length: 64 })
  workerId!: string;

  @Property({ fieldName: 'model_name', type: 'string', length: 120 })
  modelName!: string;

  @Property({ type: 'string', length: 24, default: 'online' })
  @Check({ expression: "status in ('online', 'busy', 'offline')" })
  status: WorkerStatus = 'online';

  @Property({
    fieldName: 'throughput_ratio',
    type: 'numeric',
    precision: 6,
    scale: 3,
    default: '2.000',
  })
  @Check({ expression: 'throughput_ratio > 0' })
  throughputRatio = '2.000';

  @ManyToOne(() => SongRequestEntity, {
    fieldName: 'active_request_id',
    nullable: true,
    deleteRule: 'set null',
    foreignKeyName: 'worker_metrics_active_request_id_fkey',
    ref: true,
  })
  activeRequest?: Ref<SongRequestEntity> | null;

  @Property({ fieldName: 'last_heartbeat_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date() })
  lastHeartbeatAt: Date = new Date();

  @Property({ fieldName: 'updated_at', type: 'timestamptz', defaultRaw: 'now()', onCreate: () => new Date(), onUpdate: () => new Date() })
  updatedAt: Date = new Date();
}