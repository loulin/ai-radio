import { Injectable, Logger, NotFoundException } from '@nestjs/common';
import { EntityManager } from '@mikro-orm/postgresql';
import { TrackEntity } from './infrastructure/entities/track.entity';
import { StationEntity } from '../station/infrastructure/entities/station.entity';
import { RoomEntity } from '../station/infrastructure/entities/room.entity';
import { PlayQueueItemEntity } from '../director/infrastructure/entities/play-queue-item.entity';
import { SongRequestEntity } from '../queue/infrastructure/entities/song-request.entity';
import { computeSpecHash, TrackDto } from '../../common/domain.types';
import { MediaWorkerClient } from '../director/infrastructure/media-worker.client';
import {
  resolveGlobalMaxStorageBytes,
  resolveGlobalMaxTracks,
} from '../../common/catalog-limits';
import { filterEvictableTracks } from '../../common/catalog-eviction';

export interface StorageUsageSummary {
  stationTrackCount: number;
  stationStorageBytes: number;
  stationMaxTracks: number;
  stationMaxBytes: number;
  globalTrackCount: number;
  globalStorageBytes: number;
  globalMaxTracks: number;
  globalMaxBytes: number;
  hardCapReached: boolean;
  warningReached: boolean;
}

export function mapTrackToDto(track: TrackEntity): TrackDto {
  return {
    id: track.id,
    track_no: track.trackNo,
    station_id: track.station.id,
    title: track.title,
    caption: track.caption,
    lyrics: track.lyrics ?? null,
    vocal_style: track.vocalStyle ?? null,
    language: track.language,
    tags: track.tags ?? [],
    duration_sec: Number(track.durationSec),
    bpm: track.bpm ?? null,
    musical_key: track.musicalKey ?? null,
    audio_status: track.audioStatus,
    storage_key: track.storageKey ?? null,
    is_pinned: track.isPinned,
    play_count: track.playCount,
    last_played_at: track.lastPlayedAt ? track.lastPlayedAt.toISOString() : null,
    created_at: track.createdAt.toISOString(),
  };
}

@Injectable()
export class TrackCatalogService {
  private readonly logger = new Logger(TrackCatalogService.name);

  constructor(
    private readonly em: EntityManager,
    private readonly mediaClient: MediaWorkerClient,
  ) {}

  async findExactCacheHit(params: {
    stationId: string;
    prompt: string;
    lyrics?: string | null;
    vocalStyle?: string | null;
    language?: string | null;
    targetDurationSec: number;
    bpm?: number | null;
    musicalKey?: string | null;
  }): Promise<TrackEntity | null> {
    const specHash = computeSpecHash(params);
    return this.em.findOne(TrackEntity, {
      station: params.stationId,
      specHash,
      audioStatus: 'available',
    });
  }

  async findSimilarAvailableTracks(params: {
    stationId: string;
    query: string;
    excludeTrackIds?: string[];
    limit?: number;
  }): Promise<TrackEntity[]> {
    const limit = params.limit ?? 3;
    const candidates = await this.em.find(
      TrackEntity,
      {
        station: params.stationId,
        audioStatus: 'available',
      },
      { orderBy: { lastPlayedAt: 'ASC NULLS FIRST', playCount: 'DESC' }, limit: 50 },
    );

    const excluded = new Set(params.excludeTrackIds ?? []);
    const tokens = params.query
      .toLowerCase()
      .split(/[\s,，。、!！?？]+/)
      .filter((t) => t.length >= 2);

    const scored = candidates
      .filter((t) => !excluded.has(t.id))
      .map((t) => {
        const hay = `${t.title} ${t.caption} ${t.vocalStyle ?? ''} ${t.tags.join(' ')}`.toLowerCase();
        let score = 0;
        for (const tok of tokens) {
          if (hay.includes(tok)) score += 3;
        }
        return { track: t, score };
      })
      .sort((a, b) => b.score - a.score);

    const result = scored.slice(0, limit).map((item) => item.track);
    if (result.length > 0) return result;
    return candidates.slice(0, limit);
  }

  async listTracks(params: {
    stationId: string;
    q?: string;
    audioStatus?: 'available' | 'evicted';
    pinned?: boolean;
    limit?: number;
    offset?: number;
  }): Promise<{ items: TrackDto[]; total: number }> {
    const where: Record<string, unknown> = { station: params.stationId };
    if (params.audioStatus) {
      where.audioStatus = params.audioStatus;
    } else {
      where.audioStatus = { $in: ['available', 'evicted'] };
    }
    if (typeof params.pinned === 'boolean') {
      where.isPinned = params.pinned;
    }
    if (params.q && params.q.trim().length > 0) {
      const pattern = `%${params.q.trim()}%`;
      where.$or = [{ title: { $ilike: pattern } }, { caption: { $ilike: pattern } }];
    }

    const [entities, total] = await this.em.findAndCount(TrackEntity, where, {
      orderBy: { createdAt: 'DESC' },
      limit: Math.min(params.limit ?? 100, 100),
      offset: params.offset ?? 0,
    });
    return { items: entities.map(mapTrackToDto), total };
  }

  async setTrackPinned(stationId: string, trackId: string, pinned: boolean): Promise<TrackDto> {
    const track = await this.em.findOne(TrackEntity, { id: trackId, station: stationId });
    if (!track) {
      throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: `Track ${trackId} not found` });
    }
    track.isPinned = pinned;
    await this.em.flush();
    return mapTrackToDto(track);
  }

  async getStorageUsage(station: StationEntity, em: EntityManager = this.em): Promise<StorageUsageSummary> {
    const stationTracks = await em.find(TrackEntity, {
      station: station.id,
      audioStatus: 'available',
    });
    const globalTracks = await em.find(TrackEntity, { audioStatus: 'available' });

    const stationStorageBytes = stationTracks.reduce((sum, t) => sum + Number(t.audioSizeBytes), 0);
    const globalStorageBytes = globalTracks.reduce((sum, t) => sum + Number(t.audioSizeBytes), 0);

    const stationMaxTracks = station.maxTracks;
    const stationMaxBytes = Number(station.maxStorageBytes);
    const globalMaxTracks = resolveGlobalMaxTracks();
    const globalMaxBytes = resolveGlobalMaxStorageBytes();

    const byteRatios = [
      stationStorageBytes / stationMaxBytes,
      globalStorageBytes / globalMaxBytes,
    ];
    const maxByteRatio = Math.max(...byteRatios);
    const trackCapReached =
      stationTracks.length >= stationMaxTracks || globalTracks.length >= globalMaxTracks;

    return {
      stationTrackCount: stationTracks.length,
      stationStorageBytes,
      stationMaxTracks,
      stationMaxBytes,
      globalTrackCount: globalTracks.length,
      globalStorageBytes,
      globalMaxTracks,
      globalMaxBytes,
      warningReached: trackCapReached || maxByteRatio >= 0.85,
      hardCapReached: trackCapReached || maxByteRatio >= 0.95,
    };
  }

  async getProtectedTrackIds(em: EntityManager = this.em): Promise<Set<string>> {
    const protectedIds = new Set<string>();
    const rooms = await em.find(RoomEntity, {});
    for (const room of rooms) {
      if (room.currentTrack) protectedIds.add(room.currentTrack.id);
    }
    const queuedItems = await em.find(PlayQueueItemEntity, {
      status: { $in: ['queued', 'playing'] },
    });
    for (const item of queuedItems) {
      protectedIds.add(item.track.id);
    }
    const activeRequests = await em.find(SongRequestEntity, {
      status: { $in: ['queued', 'generating', 'ready'] },
    });
    for (const req of activeRequests) {
      if (req.resultTrack) protectedIds.add(req.resultTrack.id);
      if (req.matchedTrack) protectedIds.add(req.matchedTrack.id);
    }
    return protectedIds;
  }

  async runEvictionPass(stationId: string, options?: { reserveSlots?: number }): Promise<number> {
    const em = this.em.fork();
    const station = await em.findOne(StationEntity, { id: stationId });
    if (!station) return 0;

    const reserveSlots = Math.max(0, options?.reserveSlots ?? 0);
    const usage = await this.getStorageUsage(station, em);
    const effectiveMaxTracks = Math.min(usage.stationMaxTracks, usage.globalMaxTracks);
    const targetTracks = Math.max(0, effectiveMaxTracks - reserveSlots);
    const targetBytes = Math.floor(usage.stationMaxBytes * 0.85);

    if (usage.stationTrackCount <= targetTracks && usage.stationStorageBytes <= targetBytes) {
      return 0;
    }

    const protectedIds = await this.getProtectedTrackIds(em);
    // Only tracks produced by song generation (linked from song_requests) are
    // evictable. Curated/imported catalog tracks have no generation request and
    // must never be evicted by autofill rotation.
    const generatedRows = await em
      .getConnection()
      .execute<Array<{ result_track_id: string }>>(
        `SELECT DISTINCT "result_track_id" AS result_track_id
         FROM "song_requests"
         WHERE "station_id" = ? AND "result_track_id" IS NOT NULL`,
        [station.id],
      );
    const generatedTrackIds = new Set(generatedRows.map((row) => row.result_track_id));
    const candidates = await em.find(
      TrackEntity,
      {
        station: station.id,
        audioStatus: 'available',
        isPinned: false,
      },
      { orderBy: { trackNo: 'ASC' } },
    );

    const evictable = filterEvictableTracks(candidates, generatedTrackIds, protectedIds);

    let evictedCount = 0;
    let curTracks = usage.stationTrackCount;
    let curBytes = usage.stationStorageBytes;

    for (const track of evictable) {
      if (curTracks <= targetTracks && curBytes <= targetBytes) break;
      const key = track.storageKey;
      const bytes = Number(track.audioSizeBytes);
      if (key) {
        const deleted = await this.mediaClient.deleteAudioAsset(key);
        if (!deleted) {
          this.logger.warn(
            `Skipping eviction for track ${track.id} (track #${track.trackNo}): failed to delete ${key}`,
          );
          continue;
        }
      }
      track.audioStatus = 'evicted';
      track.audioSizeBytes = '0';
      track.evictedAt = new Date();
      curTracks -= 1;
      curBytes = Math.max(0, curBytes - bytes);
      evictedCount += 1;
    }

    if (evictedCount > 0) {
      await em.flush();
    }
    return evictedCount;
  }
}
