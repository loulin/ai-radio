jest.mock('@nestjs/common', () => {
  class HttpException extends Error {
    constructor(private readonly response: unknown, private readonly status: number) {
      super('HttpException');
    }
    getStatus(): number {
      return this.status;
    }
    getResponse(): unknown {
      return this.response;
    }
  }
  class NotFoundException extends HttpException {
    constructor(response: unknown) {
      super(response, 404);
    }
  }
  class ServiceUnavailableException extends HttpException {
    constructor(response: unknown) {
      super(response, 503);
    }
  }
  const decorator = () => () => undefined;
  class Logger {
    log(): void {}
    warn(): void {}
    error(): void {}
  }
  return { Injectable: decorator, Logger, NotFoundException, ServiceUnavailableException };
});
jest.mock('./launch-config.service', () => ({ LaunchConfigService: class {} }));
jest.mock('./launch-db.service', () => ({
  LaunchDbService: class {},
  acquireLaunchLock: async () => undefined,
}));
import { LaunchTimelineService } from './launch-timeline.service';

const TRACK_ID = 'c4f5ff70-d658-4d99-8680-64755fc5260b';

function setup() {
  const queries: Array<{ text: string; params: unknown[] }> = [];
  const client = {
    async query(text: string, params: unknown[] = []) {
      queries.push({ text: text.replace(/\s+/g, ' ').trim(), params });
      if (text.includes('SELECT "id" FROM tracks WHERE')) return { rows: [{ id: TRACK_ID }] };
      return { rows: [] };
    },
  };
  const db = {
    async withTransaction<T>(fn: (c: typeof client) => Promise<T>): Promise<T> {
      return fn(client);
    },
  };
  const timeline = new LaunchTimelineService(db as never, {} as never);
  const reschedule = jest.fn().mockResolvedValue({ scheduleVersion: 8 });
  (timeline as unknown as { rescheduleFutureLocked: typeof reschedule }).rescheduleFutureLocked = reschedule;
  return { timeline, queries, reschedule };
}

describe('LaunchTimelineService takedown', () => {
  it('removes a taken-down current segment before atomically rebuilding from now', async () => {
    const { timeline, queries, reschedule } = setup();
    const result = await timeline.takeDown({
      trackId: TRACK_ID,
      action: 'take_down',
      reason: 'policy',
      nowMs: 5_000,
    });
    expect(result).toMatchObject({ takenDown: true, scheduleVersion: 8 });
    expect(queries.some((q) => q.text.startsWith('INSERT INTO launch_track_takedowns'))).toBe(true);
    expect(queries.some((q) => q.text === 'DELETE FROM launch_upcoming WHERE "track_id" = $1')).toBe(true);
    const currentDelete = queries.find((q) => q.text.startsWith('DELETE FROM launch_schedule_segments'));
    expect(currentDelete?.text).toContain('"started_at_ms" <= $2 AND "ends_at_ms" > $2');
    expect(currentDelete?.params).toEqual([TRACK_ID, 5_000]);
    expect(reschedule).toHaveBeenCalledTimes(1);
  });

  it('restore only removes the takedown and reschedules normally', async () => {
    const { timeline, queries } = setup();
    await timeline.takeDown({ trackId: TRACK_ID, action: 'restore', nowMs: 5_000 });
    expect(queries.some((q) => q.text === 'DELETE FROM launch_track_takedowns WHERE "track_id" = $1')).toBe(true);
    expect(queries.some((q) => q.text.startsWith('DELETE FROM launch_schedule_segments'))).toBe(false);
  });
});

describe('LaunchTimelineService getNow upcoming queue', () => {
  it('includes playable audio_path and duration_sec on next_track and upcoming_tracks', async () => {
    const NEXT_ID = '22222222-2222-4222-8222-222222222222';
    const THIRD_ID = '33333333-3333-4333-8333-333333333333';
    const client = {
      async query(text: string) {
        if (text.includes('FROM launch_schedule_state')) {
          return { rows: [{ schedule_version: 12 }] };
        }
        if (text.includes('s.started_at_ms <= $1 AND s.ends_at_ms > $1')) {
          return {
            rows: [
              {
                id: 'seg-1',
                track_id: TRACK_ID,
                launch_upcoming_id: null,
                started_at_ms: 100_000,
                ends_at_ms: 300_000,
                duration_ms: 200_000,
                schedule_version: 12,
                track_no: 1,
                title: 'Current Song',
                caption: 'Current caption',
                duration_sec: 200,
              },
            ],
          };
        }
        if (text.includes('LIMIT $2')) {
          return {
            rows: [
              {
                id: 'seg-2',
                track_id: NEXT_ID,
                launch_upcoming_id: null,
                started_at_ms: 300_000,
                ends_at_ms: 480_000,
                duration_ms: 180_000,
                schedule_version: 12,
                track_no: 2,
                title: 'Next Song',
                caption: 'Next caption',
                duration_sec: 180,
              },
              {
                id: 'seg-3',
                track_id: THIRD_ID,
                launch_upcoming_id: null,
                started_at_ms: 480_000,
                ends_at_ms: 630_000,
                duration_ms: 150_000,
                schedule_version: 12,
                track_no: 3,
                title: 'Third Song',
                caption: 'Third caption',
                duration_sec: 150,
              },
            ],
          };
        }
        if (text.includes('count(*)::int AS count')) {
          return { rows: [{ count: 8 }] };
        }
        return { rows: [] };
      },
    };
    const db = {
      async withReadSnapshot<T>(fn: (c: typeof client) => Promise<T>): Promise<T> {
        return fn(client);
      },
    };
    const config = {
      async getEffective() {
        return {
          runtime: {
            maintenance: { enabled: false, message: '' },
            flags: { radio_playback: { enabled: true } },
          },
        };
      },
    };
    const timeline = new LaunchTimelineService(db as never, config as never);
    const now = await timeline.getNow(150_000);

    expect(now.next_track_id).toBe(NEXT_ID);
    expect(now.next_track).toEqual({
      id: NEXT_ID,
      track_no: 2,
      title: 'Next Song',
      caption: 'Next caption',
      duration_sec: 180,
      is_ai_generated: true,
      audio_path: `/tracks/${NEXT_ID}.m4a`,
      audio_path_opus: `/tracks/${NEXT_ID}.opus`,
      started_at_ms: 300_000,
      ends_at_ms: 480_000,
    });
    expect(now.upcoming_tracks).toHaveLength(2);
    expect(now.upcoming_tracks[1]).toMatchObject({
      id: THIRD_ID,
      title: 'Third Song',
      duration_sec: 150,
      audio_path: `/tracks/${THIRD_ID}.m4a`,
    });
  });
});
