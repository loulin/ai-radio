import { Injectable, Logger, OnModuleDestroy, OnModuleInit } from '@nestjs/common';
import { LaunchDbService } from './launch-db.service';
import { LaunchTimelineService } from './launch-timeline.service';
import { RadioDirectorService } from '../director/radio-director.service';

/**
 * Bridges generated-song completion from the existing director into the launch
 * virtual timeline: a completed launch request becomes the next scheduled track.
 */
@Injectable()
export class LaunchHooksService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(LaunchHooksService.name);

  constructor(
    private readonly director: RadioDirectorService,
    private readonly db: LaunchDbService,
    private readonly timeline: LaunchTimelineService,
  ) {}

  onModuleInit(): void {
    this.director.setSongRequestLifecycleHook({
      onCompleted: async (event) => {
        const rows = await this.db.query<{ id: string }>(
          `SELECT "id" FROM launch_requests
           WHERE "song_request_id" = $1 AND "outcome" = 'queued' AND "status" IN ('queued', 'generating')
           ORDER BY "created_at" DESC LIMIT 1`,
          [event.requestId],
        );
        if (rows.length === 0) return; // legacy/director request, not a launch request
        const result = await this.timeline.scheduleGeneratedTrack({
          requestId: rows[0].id,
          songRequestId: event.requestId,
          trackId: event.trackId,
        });
        this.logger.log(
          `Scheduled generated track ${event.trackId} for launch request ${rows[0].id} (schedule_version=${String(result.scheduleVersion)})`,
        );
      },
      onFailed: async (event) => {
        await this.timeline.markGeneratedRequestFailed(event.requestId);
      },
    });
  }

  onModuleDestroy(): void {
    this.director.setSongRequestLifecycleHook(null);
  }
}
