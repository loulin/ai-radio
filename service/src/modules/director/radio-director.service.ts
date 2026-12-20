import {
  BadRequestException,
  ConflictException,
  ForbiddenException,
  Injectable,
  Logger,
  NotFoundException,
  OnModuleDestroy,
  OnModuleInit,
} from '@nestjs/common';
import { EntityManager, LockMode } from '@mikro-orm/postgresql';
import { randomBytes, randomUUID } from 'node:crypto';
import { RoomEntity } from '../station/infrastructure/entities/room.entity';
import { StationEntity } from '../station/infrastructure/entities/station.entity';
import { TrackEntity } from '../catalog/infrastructure/entities/track.entity';
import {
  PlayQueueItemEntity,
  PlayQueueItemType,
} from './infrastructure/entities/play-queue-item.entity';
import {
  RequestLyricsMode,
  RequestSourceType,
  SongRequestEntity,
  WaitPolicy,
} from '../queue/infrastructure/entities/song-request.entity';
import { WorkerMetricEntity } from '../queue/infrastructure/entities/worker-metric.entity';
import {
  computeQueueEtas,
  computeSpecHash,
  DEFAULT_TRACK_DURATION_SEC,
  MAX_TRACK_DURATION_SEC,
  MIN_TRACK_DURATION_SEC,
  mergeRoomSettings,
  normalizeRoomSettings,
  PersonaPreset,
  PlayQueueItemDto,
  RadioStateBriefDto,
  RoomSettingsDto,
  RoomSettingsPatch,
  RoomSnapshotDto,
  SongRequestDto,
  SOURCE_PRIORITY,
  TrackDto,
  updateThroughputEwma,
} from '../../common/domain.types';
import { mapTrackToDto, TrackCatalogService } from '../catalog/track-catalog.service';
import { MediaCommand, MediaWorkerClient } from './infrastructure/media-worker.client';
import { RoomRealtimeGateway } from '../realtime/room-realtime.gateway';
import { resolveRegenerateLyrics, resolveTrackCopy } from '../../common/track-copy';
import { isLegacyAutoDjEnabled } from '../../common/legacy-runtime';

export interface CreateSongRequestInput {
  roomSlug: string;
  sessionId: string;
  sourceType: RequestSourceType;
  prompt: string;
  lyrics?: string;
  requestedTitle?: string;
  lyricsMode?: RequestLyricsMode;
  targetBpm?: number;
  targetMusicalKey?: string;
  vocalStyle?: string;
  language?: string;
  targetDurationSec?: number;
  waitPolicy?: WaitPolicy;
  idempotencyKey?: string;
}

export interface CreateSongRequestResult {
  outcome: 'cache_hit' | 'queued';
  request?: SongRequestDto;
  reused_track?: TrackDto;
  similar_tracks: TrackDto[];
  radio_state_brief: RadioStateBriefDto;
}

export interface SongRequestLifecycleEvent {
  requestId: string;
  trackId: string;
  stationId: string;
  roomSlug: string;
  sourceType: RequestSourceType;
}

export interface SongRequestLifecycleHook {
  onCompleted?(event: SongRequestLifecycleEvent): Promise<void> | void;
  onFailed?(event: { requestId: string; errorCode: string | null }): Promise<void> | void;
}

interface AutofillPreset {
  prompt: string;
  vocalStyle?: string;
  language: string;
}

const AUTOFILL_TIME_SLOTS: Record<'morning' | 'afternoon' | 'evening' | 'night', AutofillPreset[]> = {
  morning: [
    { prompt: 'Morning breeze acoustic folk on bright, airy guitar with warm cafe ambience', vocalStyle: 'clear female vocal', language: 'en' },
    { prompt: 'Sunlit indie pop with warm electric piano and soft drums', vocalStyle: 'bright male vocal', language: 'en' },
    { prompt: 'Morning sunlight acoustic indie folk, gentle breeze and soft piano', vocalStyle: 'soft female', language: 'en' },
    { prompt: 'Fresh morning lo-fi instrumental with soft Rhodes and birdsong in the breeze', language: 'instrumental' },
  ],
  afternoon: [
    { prompt: 'Afternoon City Pop with groovy bass, clean synths and a sunny city walk', vocalStyle: 'lazy female vocal', language: 'en' },
    { prompt: 'Warm retro jazz pop by a cafe window with a relaxed afternoon groove', vocalStyle: 'warm male vocal', language: 'en' },
    { prompt: 'Warm afternoon neo-soul groove, mellow electric guitar and Rhodes', vocalStyle: 'warm vocal', language: 'en' },
    { prompt: 'Light instrumental study music for a calm afternoon with soft acoustic guitar and delicate piano', language: 'instrumental' },
  ],
  evening: [
    { prompt: 'Sunset city folk with orange skies, a gentle homeward breeze and tender storytelling', vocalStyle: 'gentle female vocal', language: 'en' },
    { prompt: 'Eighties retro synth pop with neon city lights coming on at dusk', vocalStyle: 'magnetic male vocal', language: 'en' },
    { prompt: 'Sunset dream pop with shimmering guitars and warm analog pads', vocalStyle: 'airy female', language: 'en' },
    { prompt: 'Smooth evening R&B with a relaxed beat and silky electric piano', vocalStyle: 'soft female vocal', language: 'en' },
  ],
  night: [
    { prompt: 'Rainy night city folk with soft rain outside, a warm lamp and a tender melody', vocalStyle: 'soft female vocal', language: 'en' },
    { prompt: 'Late night study lo-fi with warm electric piano, vinyl crackle and light rain', language: 'instrumental' },
    { prompt: 'Late night ambient synthwave, soft glowing neon and calm pulse', vocalStyle: 'dreamy vocal', language: 'en' },
    { prompt: 'Late night acoustic guitar ballad with a quiet companionable mood and warm harmonies', vocalStyle: 'low gentle male vocal', language: 'en' },
  ],
};

@Injectable()
export class RadioDirectorService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(RadioDirectorService.name);
  private readonly lastSkipAtByRoom = new Map<string, number>();
  private autofillBootTimer: NodeJS.Timeout | null = null;
  private autofillTimer: NodeJS.Timeout | null = null;
  private autofillRunning = false;
  private songRequestLifecycleHook: SongRequestLifecycleHook | null = null;

  /**
   * Optional launch integration hook. Existing radio flows do not need it;
   * when unset the director behaves exactly as before.
   */
  setSongRequestLifecycleHook(hook: SongRequestLifecycleHook | null): void {
    this.songRequestLifecycleHook = hook;
  }

  constructor(
    private readonly em: EntityManager,
    private readonly catalog: TrackCatalogService,
    private readonly mediaClient: MediaWorkerClient,
    private readonly realtime: RoomRealtimeGateway,
  ) {
    this.realtime.setSnapshotProvider(async (roomSlug) => {
      const forked = this.em.fork();
      const room = await forked.findOne(RoomEntity, { slug: roomSlug }, { populate: ['station', 'currentTrack'] });
      if (!room) return null;
      const snap = await this.buildRoomSnapshot(forked, room);
      return { roomId: room.id, version: room.version, payload: snap };
    });
  }

  onModuleInit(): void {
    if (!isLegacyAutoDjEnabled()) {
      this.logger.log(
        'Legacy Auto-DJ scheduler is disabled; set AI_RADIO_LEGACY_AUTODJ_ENABLED=true explicitly to opt in',
      );
      return;
    }
    const configuredInterval = Number(process.env.AUTOFILL_INTERVAL_MS ?? 15000);
    const intervalMs = Number.isFinite(configuredInterval)
      ? Math.max(5000, configuredInterval)
      : 15000;
    this.autofillBootTimer = setTimeout(() => {
      void this.runAutofillTick();
    }, 2000);
    this.autofillBootTimer.unref?.();
    this.autofillTimer = setInterval(() => {
      void this.runAutofillTick();
    }, intervalMs);
    this.autofillTimer.unref?.();
    this.logger.log(`Auto-DJ scheduler enabled (interval=${intervalMs}ms)`);
  }

  onModuleDestroy(): void {
    if (this.autofillBootTimer) {
      clearTimeout(this.autofillBootTimer);
      this.autofillBootTimer = null;
    }
    if (this.autofillTimer) {
      clearInterval(this.autofillTimer);
      this.autofillTimer = null;
    }
  }

  async runAutofillTick(): Promise<void> {
    if (this.autofillRunning) return;
    this.autofillRunning = true;
    try {
      const forked = this.em.fork();
      const publicRooms = await forked.find(RoomEntity, { mode: 'public' }, { populate: ['station'] });
      for (const room of publicRooms) {
        await this.ensureRoomBroadcastAlive(forked, room);
      }
      await this.checkPrivateRoomSleepTimers(forked);
    } catch (err) {
      this.logger.warn(`Auto-DJ tick skipped: ${err instanceof Error ? err.message : String(err)}`);
    } finally {
      this.autofillRunning = false;
    }
  }

  private async checkPrivateRoomSleepTimers(em: EntityManager): Promise<void> {
    const privateRooms = await em.find(RoomEntity, {
      mode: 'private',
      playbackState: 'playing',
    });
    const now = Date.now();
    for (const room of privateRooms) {
      const settings = normalizeRoomSettings(room.settingsJson);
      if (!settings.sleep_timer_ends_at) continue;
      const endsAt = Date.parse(settings.sleep_timer_ends_at);
      if (!Number.isNaN(endsAt) && endsAt <= now) {
        this.logger.log(`Sleep timer elapsed for private room '${room.slug}'; pausing playback`);
        room.settingsJson = { ...settings, sleep_timer_ends_at: null };
        await em.flush();
        await this.pausePlayback(room.slug);
      }
    }
  }

  private async ensureRoomBroadcastAlive(em: EntityManager, room: RoomEntity): Promise<void> {
    const station = room.station.getEntity();
    const availableCount = await em.count(TrackEntity, {
      station: station.id,
      audioStatus: 'available',
    });

    // 1. If the room is idle (or holding with no listener waiting), immediately start
    //    broadcasting from the station library so listeners always enter a live stream.
    const hasWaitingListener = await em.count(SongRequestEntity, {
      room: room.id,
      status: { $in: ['queued', 'generating'] },
      waitPolicy: 'wait',
      sourceType: { $ne: 'autofill' },
    });
    if (
      availableCount > 0 &&
      (room.playbackState === 'idle' || (room.playbackState === 'dj_holding' && hasWaitingListener === 0))
    ) {
      this.logger.log(`Auto-starting broadcast for public room '${room.slug}' from cached library`);
      await this.advanceRoomPlayback(room.slug, false);
    }

    // 2. Keep at least 1 upcoming fresh AI track buffered ahead of the live broadcast
    //    whenever no generation task is currently running. Listener requests always
    //    take higher priority (voice=100, text=90, regenerate=80 vs autofill=10).
    const activeGenCount = await em.count(SongRequestEntity, {
      room: room.id,
      status: { $in: ['queued', 'generating'] },
    });
    const queuedPlayCount = await em.count(PlayQueueItemEntity, {
      room: room.id,
      status: 'queued',
    });
    if (activeGenCount > 0 || queuedPlayCount >= 1) {
      return;
    }

    // Avoid hammering ACE when a recent autofill generation failed (for example
    // because the provider queue was temporarily full). Listener requests are
    // unaffected; they still go through their normal priority path.
    const recentAutofillFailure = await em.findOne(SongRequestEntity, {
      room: room.id,
      sourceType: 'autofill',
      status: 'failed',
      updatedAt: { $gte: new Date(Date.now() - 60_000) },
    });
    if (recentAutofillFailure) {
      return;
    }

    const spec = await this.pickNextAutofillSpec(em, room, station);
    const configuredDuration = Number(
      process.env.AUTOFILL_TARGET_DURATION_SEC ?? DEFAULT_TRACK_DURATION_SEC,
    );
    const autofillDuration = Number.isFinite(configuredDuration)
      ? Math.min(
          MAX_TRACK_DURATION_SEC,
          Math.max(MIN_TRACK_DURATION_SEC, Math.round(configuredDuration)),
        )
      : DEFAULT_TRACK_DURATION_SEC;
    try {
      const queued = await this.submitSongRequest({
        roomSlug: room.slug,
        sessionId: 'system:auto-dj',
        sourceType: 'autofill',
        prompt: spec.prompt,
        vocalStyle: spec.vocalStyle,
        language: spec.language,
        targetDurationSec: autofillDuration,
        waitPolicy: 'wait',
      });
      if (queued.outcome === 'cache_hit') {
        this.logger.warn(`Auto-DJ prompt hit the cache instead of queueing: ${spec.prompt}`);
        return;
      }
      this.logger.log(`Auto-DJ queued fresh track for room '${room.slug}': ${spec.prompt}`);
    } catch (err) {
      this.logger.warn(
        `Auto-DJ failed to queue track for room '${room.slug}': ${err instanceof Error ? err.message : String(err)}`,
      );
    }
  }

  private async pickNextAutofillSpec(
    em: EntityManager,
    room: RoomEntity,
    station: StationEntity,
  ): Promise<AutofillPreset> {
    const hour = new Date().getHours();
    const slot: keyof typeof AUTOFILL_TIME_SLOTS =
      hour >= 6 && hour < 12
        ? 'morning'
        : hour >= 12 && hour < 18
          ? 'afternoon'
          : hour >= 18 && hour < 22
            ? 'evening'
            : 'night';

    const recentReqs = await em.find(
      SongRequestEntity,
      { room: room.id },
      { orderBy: { createdAt: 'DESC' }, limit: 12 },
    );
    // Check the whole available library, not just the latest page: a prompt
    // whose original request fell out of the recent window would otherwise be
    // selected again and hit the old cache forever (no new request is created).
    const availableTracks = await em.find(
      TrackEntity,
      { station: station.id, audioStatus: 'available' },
      { fields: ['caption'] },
    );
    const usedPrompts = new Set<string>([
      ...recentReqs.map((r) => r.prompt.trim()),
      ...availableTracks.map((t) => t.caption.trim()),
    ]);
    const wasUsed = (prompt: string): boolean => {
      for (const used of usedPrompts) {
        if (
          used === prompt ||
          used.startsWith(`${prompt}（`) ||
          used.startsWith(`${prompt} (`)
        ) {
          return true;
        }
      }
      return false;
    };

    const candidates = AUTOFILL_TIME_SLOTS[slot];
    const fresh = candidates.find((c) => !wasUsed(c.prompt));
    if (fresh) return fresh;

    // All presets in this time slot were used recently; pick one with a gentle variation
    // so its specHash is fresh and ACE Music creates a new composition.
    const base = candidates[Math.floor(Math.random() * candidates.length)];
    const moods = ['Faint Light Version', 'Warm Wooden Arrangement', 'Airy Reverb Mood', 'Slow Relaxed Groove', 'Midnight Live Feel'];
    const tag = moods[Math.floor(Math.random() * moods.length)];
    const suffix = `${tag} #${new Date().toISOString().slice(11, 16)}`;
    return {
      ...base,
      prompt: `${base.prompt} (${suffix})`,
    };
  }

  async createOrGetPrivateRoom(params: {
    sessionId: string;
    name?: string;
    stationSlug?: string;
    personaPreset?: PersonaPreset;
    djVoice?: string | null;
  }): Promise<{ room: RoomSnapshotDto; created: boolean }> {
    const existing = await this.em.findOne(
      RoomEntity,
      { mode: 'private', ownerSessionId: params.sessionId },
      { populate: ['station', 'currentTrack'] },
    );

    if (existing) {
      existing.lastActiveAt = new Date();
      await this.em.flush();
      const normalized = normalizeRoomSettings(existing.settingsJson);
      await this.mediaClient.sendRoomCommand(existing.slug, {
        type: 'update_audio_settings',
        settings: normalized,
      });
      if (existing.playbackState === 'idle') {
        await this.startPrivateRoomFromSharedCatalog(existing.slug);
      } else if (existing.playbackState === 'playing' && existing.currentTrack?.isInitialized()) {
        const currentTrack = existing.currentTrack.getEntity();
        if (currentTrack.storageKey) {
          // Rehydrate a mixer after a media-worker restart. play_track is a
          // no-op when the same track is still playing (restart=false).
          await this.mediaClient.sendRoomCommand(existing.slug, {
            type: 'play_track',
            storage_key: currentTrack.storageKey,
            track_id: currentTrack.id,
            title: currentTrack.title,
            crossfade_ms: 0,
            restart: false,
          });
        }
      }
      const snap = await this.getRoomSnapshotBySlug(existing.slug);
      return { room: snap, created: false };
    }

    let station = params.stationSlug
      ? await this.em.findOne(StationEntity, { slug: params.stationSlug })
      : null;
    if (!station) {
      const publicRoom = await this.em.findOne(
        RoomEntity,
        { mode: 'public' },
        { populate: ['station'], orderBy: { createdAt: 'ASC' } },
      );
      station = publicRoom?.station.getEntity() ?? (await this.em.findOne(StationEntity, {}));
    }
    if (!station) {
      throw new NotFoundException({
        code: 'STATION_NOT_FOUND',
        message: 'No base station available to create a private room',
      });
    }

    const slug = `priv-${randomBytes(4).toString('hex')}`;
    const initialSettings = mergeRoomSettings(undefined, {
      persona_preset: params.personaPreset,
      dj_voice: params.djVoice,
    });
    const roomName = (params.name ?? '').trim() || '我的私人电台';
    const created = this.em.create(RoomEntity, {
      station: this.em.getReference(StationEntity, station.id, { wrapped: true }),
      slug,
      name: roomName,
      mode: 'private',
      ownerSessionId: params.sessionId,
      settingsJson: { ...initialSettings },
      lastActiveAt: new Date(),
      playbackState: 'idle',
      version: 1,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    this.em.persist(created);
    await this.em.flush();

    const settingsResult = await this.mediaClient.sendRoomCommandWithStatus(created.slug, {
      type: 'update_audio_settings',
      settings: initialSettings,
    });
    if (!settingsResult.ok && settingsResult.status === 429) {
      this.em.remove(created);
      await this.em.flush();
      throw new ConflictException({
        code: 'PRIVATE_ROOM_LIMIT_REACHED',
        message: 'Maximum active private rooms reached; close another room and try again.',
      });
    }
    await this.startPrivateRoomFromSharedCatalog(created.slug);

    const snap = await this.getRoomSnapshotBySlug(created.slug);
    return { room: snap, created: true };
  }

  private async startPrivateRoomFromSharedCatalog(roomSlug: string): Promise<void> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug });
    if (!room) return;
    const availableCount = await this.em.count(TrackEntity, {
      station: room.station.id,
      audioStatus: 'available',
    });
    if (availableCount > 0) {
      await this.advanceRoomPlayback(roomSlug, false);
    }
  }

  async updateRoomSettings(params: {
    roomSlug: string;
    sessionId: string;
    patch: RoomSettingsPatch;
    bypassOwnerCheck?: boolean;
  }): Promise<RoomSnapshotDto> {
    let nextSettings!: RoomSettingsDto;

    await this.em.transactional(async (tx) => {
      const room = await tx.findOne(
        RoomEntity,
        { slug: params.roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      if (!room) {
        throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${params.roomSlug}' not found` });
      }
      if (room.mode !== 'private') {
        throw new ForbiddenException({
          code: 'PUBLIC_ROOM_SETTINGS_FORBIDDEN',
          message: 'Audio and persona settings can only be modified on private rooms',
        });
      }
      if (!params.bypassOwnerCheck && room.ownerSessionId && room.ownerSessionId !== params.sessionId) {
        throw new ForbiddenException({
          code: 'NOT_ROOM_OWNER',
          message: 'Only the private room owner can modify room settings',
        });
      }
      nextSettings = mergeRoomSettings(room.settingsJson, params.patch);
      room.settingsJson = { ...nextSettings };
      room.lastActiveAt = new Date();
      room.version += 1;
      await tx.flush();
    });

    await this.mediaClient.sendRoomCommand(params.roomSlug, {
      type: 'update_audio_settings',
      settings: nextSettings,
    });
    const snap = await this.getRoomSnapshotBySlug(params.roomSlug);
    this.broadcastRoomState(params.roomSlug, snap);
    return snap;
  }

  async adjustPrivateVolume(params: {
    roomSlug: string;
    sessionId: string;
    target: 'music' | 'dj';
    level?: number;
    delta?: number;
    bypassOwnerCheck?: boolean;
  }): Promise<RoomSnapshotDto> {
    const room = await this.em.findOne(RoomEntity, { slug: params.roomSlug });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${params.roomSlug}' not found` });
    }
    const current = normalizeRoomSettings(room.settingsJson);
    const currentValue = params.target === 'music' ? current.music_volume : current.dj_volume;
    let nextValue = currentValue;
    if (typeof params.level === 'number' && Number.isFinite(params.level)) {
      nextValue = params.level > 1 ? params.level / 100 : params.level;
    } else if (typeof params.delta === 'number' && Number.isFinite(params.delta)) {
      const normalizedDelta = Math.abs(params.delta) > 1 ? params.delta / 100 : params.delta;
      nextValue = currentValue + normalizedDelta;
    }
    const patch: RoomSettingsPatch =
      params.target === 'music' ? { music_volume: nextValue } : { dj_volume: nextValue };
    return this.updateRoomSettings({
      roomSlug: params.roomSlug,
      sessionId: params.sessionId,
      patch,
      bypassOwnerCheck: params.bypassOwnerCheck,
    });
  }

  async deletePrivateRoom(roomSlug: string, sessionId: string): Promise<void> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${roomSlug}' not found` });
    }
    if (room.mode !== 'private') {
      throw new ForbiddenException({
        code: 'CANNOT_DELETE_PUBLIC_ROOM',
        message: 'Public rooms cannot be deleted',
      });
    }
    if (room.ownerSessionId && room.ownerSessionId !== sessionId) {
      throw new ForbiddenException({
        code: 'NOT_ROOM_OWNER',
        message: 'Only the private room owner can delete this room',
      });
    }
    await this.mediaClient.sendRoomCommand(roomSlug, { type: 'close_room' });
    this.em.remove(room);
    await this.em.flush();
  }

  async getRoomSnapshotBySlug(roomSlug: string): Promise<RoomSnapshotDto> {
    const room = await this.em.findOne(
      RoomEntity,
      { slug: roomSlug },
      { populate: ['station', 'currentTrack'] },
    );
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${roomSlug}' not found` });
    }
    return this.buildRoomSnapshot(this.em, room);
  }

  async getRadioStateBrief(roomSlug: string): Promise<RadioStateBriefDto> {
    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    const remaining =
      snap.current_track !== null
        ? Math.max(0, Math.round(snap.current_track.duration_sec - snap.elapsed_seconds))
        : null;
    return {
      playback_state: snap.playback_state,
      current_track_title: snap.current_track?.title ?? null,
      current_track_remaining_sec: remaining,
      next_track_title: snap.next_track?.title ?? null,
      generation_queue_length: snap.generation_queue.length,
      next_eta_seconds: snap.generation_queue[0]?.eta_seconds ?? null,
    };
  }

  async submitSongRequest(input: CreateSongRequestInput): Promise<CreateSongRequestResult> {
    const room = await this.em.findOne(
      RoomEntity,
      { slug: input.roomSlug },
      { populate: ['station', 'currentTrack'] },
    );
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${input.roomSlug}' not found` });
    }
    const station = room.station.getEntity();
    const targetDuration = input.targetDurationSec ?? station.defaultDurationSec;
    const language = input.language ?? 'en';
    const prompt = input.prompt.trim();
    if (!prompt) {
      throw new BadRequestException({
        code: 'MISSING_PROMPT',
        message: 'A non-empty song description is required',
      });
    }
    const providedLyrics = input.lyrics?.trim() || null;
    const requestedTitle = input.requestedTitle?.trim().replace(/\s+/g, ' ') || null;
    if (requestedTitle && requestedTitle.length > 160) {
      throw new BadRequestException({
        code: 'REQUESTED_TITLE_TOO_LONG',
        message: 'A requested song title must be at most 160 characters',
      });
    }
    const lyricsMode: RequestLyricsMode = input.lyricsMode ?? 'default';
    if (!['default', 'generate', 'none'].includes(lyricsMode)) {
      throw new BadRequestException({
        code: 'INVALID_LYRICS_MODE',
        message: 'lyrics_mode must be one of default, generate, none',
      });
    }
    const targetBpm = input.targetBpm ?? null;
    if (targetBpm !== null && (!Number.isInteger(targetBpm) || targetBpm < 40 || targetBpm > 220)) {
      throw new BadRequestException({
        code: 'INVALID_TARGET_BPM',
        message: 'bpm must be an integer between 40 and 220',
      });
    }
    const targetMusicalKey = input.targetMusicalKey?.trim() || null;
    if (targetMusicalKey && targetMusicalKey.length > 64) {
      throw new BadRequestException({
        code: 'TARGET_MUSICAL_KEY_TOO_LONG',
        message: 'A requested musical key must be at most 64 characters',
      });
    }

    // 1. Exact cache hit check. A listener-chosen title or an explicit request
    //    for freshly generated lyrics must not reuse an older distinct identity.
    const exactHit =
      !requestedTitle && !(lyricsMode === 'generate' && !providedLyrics)
        ? await this.catalog.findExactCacheHit({
            stationId: station.id,
            prompt,
            lyrics: providedLyrics,
            vocalStyle: input.vocalStyle,
            language,
            targetDurationSec: targetDuration,
            bpm: targetBpm,
            musicalKey: targetMusicalKey,
          })
        : null;

    if (exactHit) {
      await this.enqueueTrackAndMaybeStart(room.slug, exactHit.id, 'replay', input.sessionId, null);
      return {
        outcome: 'cache_hit',
        reused_track: mapTrackToDto(exactHit),
        similar_tracks: [],
        radio_state_brief: await this.getRadioStateBrief(room.slug),
      };
    }

    // 2. Storage guard: reclaim 1 slot before admitting new work when at the
    // station/global cap (default 1000 tracks), so generated tracks roll over without evicting the curated catalog.
    let usage = await this.catalog.getStorageUsage(station);
    if (usage.warningReached) {
      await this.catalog.runEvictionPass(station.id, { reserveSlots: 1 });
      usage = await this.catalog.getStorageUsage(station);
    }
    if (usage.hardCapReached) {
      throw new ConflictException({
        code: 'STORAGE_HARD_CAP_REACHED',
        message: 'Audio storage capacity reached hard limit; please unpin or play cached tracks.',
      });
    }

    const recentIds = await this.getRecentlyPlayedTrackIds(room.id, 5);
    const similarEntities = await this.catalog.findSimilarAvailableTracks({
      stationId: station.id,
      query: `${prompt} ${input.vocalStyle ?? ''}`,
      excludeTrackIds: recentIds,
      limit: 3,
    });

    const txResult = await this.em.transactional(async (tx) => {
      const lockedRoom = await tx.findOneOrFail(
        RoomEntity,
        { id: room.id },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );

      if (input.idempotencyKey) {
        const existing = await tx.findOne(SongRequestEntity, {
          idempotencyKey: input.idempotencyKey,
        });
        if (existing) {
          return { req: existing, deduplicated: true };
        }
      }

      if (input.sourceType !== 'autofill') {
        const activeForSession = await tx.findOne(SongRequestEntity, {
          room: lockedRoom.id,
          requesterSessionId: input.sessionId,
          status: { $in: ['queued', 'generating'] },
          sourceType: { $in: ['voice', 'text', 'regenerate'] },
        });
        if (activeForSession) {
          throw new ConflictException({
            code: 'SESSION_ACTIVE_REQUEST_LIMIT',
            message: 'Each listener session may hold at most 1 active song request at a time.',
          });
        }
      }

      const req = tx.create(SongRequestEntity, {
        room: lockedRoom,
        station: tx.getReference(StationEntity, station.id, { wrapped: true }),
        requesterSessionId: input.sessionId,
        sourceType: input.sourceType,
        prompt,
        lyrics: providedLyrics,
        requestedTitle,
        lyricsMode,
        targetBpm,
        targetMusicalKey,
        vocalStyle: input.vocalStyle?.trim() || null,
        language,
        targetDurationSec: targetDuration,
        waitPolicy: input.waitPolicy ?? 'wait',
        status: 'queued',
        priority: SOURCE_PRIORITY[input.sourceType],
        attemptCount: 0,
        maxAttempts: 2,
        idempotencyKey: input.idempotencyKey ?? null,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      tx.persist(req);
      lockedRoom.version += 1;
      await tx.flush();
      await this.recomputeQueueEtas(tx);
      return { req, deduplicated: false };
    });

    if (txResult.deduplicated) {
      const snap = await this.getRoomSnapshotBySlug(room.slug);
      const dto =
        snap.generation_queue.find((r) => r.id === txResult.req.id) ??
        this.mapRequestToDto(txResult.req, null);
      return {
        outcome: 'queued',
        request: dto,
        similar_tracks: [],
        radio_state_brief: await this.getRadioStateBrief(room.slug),
      };
    }

    const created = txResult.req;
    if (input.waitPolicy === 'old_first' && similarEntities[0]) {
      await this.enqueueTrackAndMaybeStart(
        room.slug,
        similarEntities[0].id,
        'cached_fallback',
        input.sessionId,
        null,
      );
    }

    const updatedSnap = await this.getRoomSnapshotBySlug(room.slug);
    this.broadcastQueueUpdate(room.slug, updatedSnap);
    const dto =
      updatedSnap.generation_queue.find((r) => r.id === created.id) ?? this.mapRequestToDto(created, null);

    return {
      outcome: 'queued',
      request: dto,
      similar_tracks: similarEntities.map(mapTrackToDto),
      radio_state_brief: await this.getRadioStateBrief(room.slug),
    };
  }

  async setWaitPolicy(params: {
    roomSlug: string;
    requestId?: string;
    sessionId: string;
    policy: WaitPolicy;
    fallbackTrackId?: string;
  }): Promise<{ request: SongRequestDto; fallback_track: TrackDto | null }> {
    const room = await this.em.findOne(RoomEntity, { slug: params.roomSlug }, { populate: ['station'] });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${params.roomSlug}' not found` });
    }
    let req: SongRequestEntity | null = null;
    if (params.requestId) {
      req = await this.em.findOne(SongRequestEntity, { id: params.requestId, room: room.id });
    } else {
      req = await this.em.findOne(
        SongRequestEntity,
        {
          room: room.id,
          requesterSessionId: params.sessionId,
          status: { $in: ['queued', 'generating'] },
        },
        { orderBy: { createdAt: 'DESC' } },
      );
      if (!req) {
        req = await this.em.findOne(
          SongRequestEntity,
          { room: room.id, status: { $in: ['queued', 'generating'] } },
          { orderBy: { createdAt: 'DESC' } },
        );
      }
    }
    if (!req) {
      throw new NotFoundException({ code: 'REQUEST_NOT_FOUND', message: 'Song request not found' });
    }
    req.waitPolicy = params.policy;
    await this.em.flush();

    let fallbackTrack: TrackEntity | null = null;
    if (params.policy === 'old_first') {
      if (params.fallbackTrackId) {
        fallbackTrack = await this.em.findOne(TrackEntity, {
          id: params.fallbackTrackId,
          station: room.station.id,
          audioStatus: 'available',
        });
      }
      if (!fallbackTrack) {
        const recentIds = await this.getRecentlyPlayedTrackIds(room.id, 5);
        const candidates = await this.catalog.findSimilarAvailableTracks({
          stationId: room.station.id,
          query: `${req.prompt} ${req.vocalStyle ?? ''}`,
          excludeTrackIds: recentIds,
          limit: 1,
        });
        fallbackTrack = candidates[0] ?? null;
      }
      if (fallbackTrack) {
        await this.enqueueTrackAndMaybeStart(
          room.slug,
          fallbackTrack.id,
          'cached_fallback',
          params.sessionId,
          null,
        );
      }
    }

    const snap = await this.getRoomSnapshotBySlug(room.slug);
    this.broadcastQueueUpdate(room.slug, snap);
    const dto = snap.generation_queue.find((r) => r.id === req.id) ?? this.mapRequestToDto(req, null);
    return {
      request: dto,
      fallback_track: fallbackTrack ? mapTrackToDto(fallbackTrack) : null,
    };
  }

  async cancelQueuedRequest(roomSlug: string, requestId: string, sessionId: string): Promise<void> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${roomSlug}' not found` });
    }
    await this.em.transactional(async (tx) => {
      const lockedRoom = await tx.findOneOrFail(
        RoomEntity,
        { id: room.id },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      const req = await tx.findOne(SongRequestEntity, { id: requestId, room: room.id });
      if (!req) {
        throw new NotFoundException({ code: 'REQUEST_NOT_FOUND', message: 'Song request not found' });
      }
      if (req.requesterSessionId !== sessionId) {
        throw new ConflictException({
          code: 'NOT_REQUEST_OWNER',
          message: 'Only the originating session can cancel this request',
        });
      }
      if (req.status !== 'queued') {
        throw new ConflictException({
          code: 'REQUEST_NOT_CANCELLABLE',
          message: `Cannot cancel request in status '${req.status}'`,
        });
      }
      req.status = 'cancelled';
      lockedRoom.version += 1;
      await tx.flush();
      await this.recomputeQueueEtas(tx);
    });

    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    this.broadcastQueueUpdate(roomSlug, snap);
  }

  async playCachedTrack(params: {
    roomSlug: string;
    sessionId: string;
    trackId?: string;
    query?: string;
  }): Promise<{ track: TrackDto; inserted_as: 'playing' | 'next' }> {
    const room = await this.em.findOne(RoomEntity, { slug: params.roomSlug }, { populate: ['station'] });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${params.roomSlug}' not found` });
    }
    let track: TrackEntity | null = null;
    if (params.trackId) {
      track = await this.em.findOne(TrackEntity, {
        id: params.trackId,
        station: room.station.id,
        audioStatus: 'available',
      });
    } else if (params.query) {
      const found = await this.catalog.findSimilarAvailableTracks({
        stationId: room.station.id,
        query: params.query,
        limit: 1,
      });
      track = found[0] ?? null;
    } else {
      throw new BadRequestException({
        code: 'MISSING_TRACK_SELECTOR',
        message: 'Provide either track_id or query',
      });
    }

    if (!track) {
      throw new NotFoundException({
        code: 'CACHED_TRACK_NOT_FOUND',
        message: 'No matching available cached track found',
      });
    }

    const startedImmediately = await this.enqueueTrackAndMaybeStart(
      room.slug,
      track.id,
      'replay',
      params.sessionId,
      null,
    );
    return {
      track: mapTrackToDto(track),
      inserted_as: startedImmediately ? 'playing' : 'next',
    };
  }

  async regenerateEvictedTrack(
    roomSlug: string,
    trackId: string,
    sessionId: string,
  ): Promise<CreateSongRequestResult> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug }, { populate: ['station'] });
    if (!room) {
      throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: `Room '${roomSlug}' not found` });
    }
    const track = await this.em.findOne(TrackEntity, { id: trackId, station: room.station.id });
    if (!track) {
      throw new NotFoundException({ code: 'TRACK_NOT_FOUND', message: 'Track not found' });
    }
    return this.submitSongRequest({
      roomSlug,
      sessionId,
      sourceType: 'regenerate',
      prompt: track.caption,
      lyrics: resolveRegenerateLyrics({
        lyrics: track.lyrics,
        generationParamsJson: track.generationParamsJson,
      }) ?? undefined,
      vocalStyle: track.vocalStyle ?? undefined,
      language: track.language,
      targetDurationSec: Math.round(Number(track.durationSec)),
      waitPolicy: 'wait',
    });
  }

  async skipTrack(roomSlug: string): Promise<RoomSnapshotDto> {
    const now = Date.now();
    const last = this.lastSkipAtByRoom.get(roomSlug) ?? 0;
    if (now - last < 5000) {
      throw new ConflictException({
        code: 'SKIP_COOLDOWN',
        message: 'Skip track is cooling down (minimum 5s interval)',
      });
    }
    this.lastSkipAtByRoom.set(roomSlug, now);
    return this.advanceRoomPlayback(roomSlug, true);
  }

  async pausePlayback(roomSlug: string): Promise<RoomSnapshotDto> {
    await this.em.transactional(async (tx) => {
      const room = await tx.findOne(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      if (!room) throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: 'Room not found' });
      if (room.playbackState !== 'paused') {
        room.pausedAt = new Date();
      }
      room.playbackState = 'paused';
      room.version += 1;
      await tx.flush();
    });
    await this.mediaClient.sendRoomCommand(roomSlug, { type: 'pause' });
    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    this.broadcastPlaybackChange(roomSlug, snap);
    return snap;
  }

  async resumePlayback(roomSlug: string): Promise<RoomSnapshotDto> {
    await this.em.transactional(async (tx) => {
      const room = await tx.findOne(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      if (!room) throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: 'Room not found' });
      if (room.playbackState === 'paused' && room.pausedAt && room.playbackStartedAt) {
        room.playbackStartedAt = new Date(
          room.playbackStartedAt.getTime() + (Date.now() - room.pausedAt.getTime()),
        );
      }
      room.pausedAt = null;
      room.playbackState = room.currentTrack ? 'playing' : 'dj_holding';
      room.version += 1;
      await tx.flush();
    });
    await this.mediaClient.sendRoomCommand(roomSlug, { type: 'resume' });
    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    this.broadcastPlaybackChange(roomSlug, snap);
    return snap;
  }

  async acquireMicLease(
    roomSlug: string,
    sessionId: string,
  ): Promise<{ mic_lease_token: string; expires_at: string; room_id: string }> {
    const result = await this.em.transactional(async (tx) => {
      const room = await tx.findOne(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      if (!room) throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: 'Room not found' });
      if (room.mode === 'private' && room.ownerSessionId && room.ownerSessionId !== sessionId) {
        throw new ForbiddenException({
          code: 'NOT_ROOM_OWNER',
          message: 'Only the private room owner can use the microphone',
        });
      }
      room.lastActiveAt = new Date();
      const now = new Date();
      const occupied =
        room.micHolderSessionId !== null &&
        room.micHolderSessionId !== undefined &&
        room.micHolderSessionId !== sessionId &&
        room.micLeaseExpiresAt !== null &&
        room.micLeaseExpiresAt !== undefined &&
        room.micLeaseExpiresAt.getTime() > now.getTime();
      if (occupied) {
        throw new ConflictException({
          code: 'MIC_OCCUPIED',
          message: 'Another listener currently holds the microphone',
        });
      }
      const token = randomUUID();
      const expiresAt = new Date(now.getTime() + 90 * 1000);
      room.micHolderSessionId = sessionId;
      room.micLeaseToken = token;
      room.micLeaseExpiresAt = expiresAt;
      room.version += 1;
      await tx.flush();
      return { token, expiresAt, roomId: room.id, version: room.version };
    });

    this.realtime.broadcast(roomSlug, {
      event: 'room.mic_changed',
      room_id: result.roomId,
      version: result.version,
      timestamp: new Date().toISOString(),
      payload: {
        mic_holder_session_id: sessionId,
        expires_at: result.expiresAt.toISOString(),
      },
    });
    return {
      mic_lease_token: result.token,
      expires_at: result.expiresAt.toISOString(),
      room_id: result.roomId,
    };
  }

  async releaseMicLease(roomSlug: string, sessionId: string): Promise<void> {
    const updated = await this.em.transactional(async (tx) => {
      const room = await tx.findOne(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      if (!room) throw new NotFoundException({ code: 'ROOM_NOT_FOUND', message: 'Room not found' });
      if (room.micHolderSessionId && room.micHolderSessionId !== sessionId) {
        return null;
      }
      room.micHolderSessionId = null;
      room.micLeaseToken = null;
      room.micLeaseExpiresAt = null;
      room.version += 1;
      await tx.flush();
      return { roomId: room.id, version: room.version };
    });

    if (updated) {
      this.realtime.broadcast(roomSlug, {
        event: 'room.mic_changed',
        room_id: updated.roomId,
        version: updated.version,
        timestamp: new Date().toISOString(),
        payload: {
          mic_holder_session_id: null,
          expires_at: null,
        },
      });
    }
  }

  async verifyMicLease(
    roomSlug: string,
    token: string,
  ): Promise<{ valid: boolean; session_id: string | null; room_id: string | null }> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug });
    if (!room || !room.micLeaseToken || room.micLeaseToken !== token) {
      return { valid: false, session_id: null, room_id: room?.id ?? null };
    }
    if (!room.micLeaseExpiresAt || room.micLeaseExpiresAt.getTime() <= Date.now()) {
      return { valid: false, session_id: null, room_id: room.id };
    }
    return { valid: true, session_id: room.micHolderSessionId ?? null, room_id: room.id };
  }

  // ---- Worker & Mixer Internal Lifecycle ----

  async recordWorkerHeartbeat(params: {
    workerId: string;
    modelName: string;
    status: 'online' | 'busy' | 'offline';
    activeRequestId?: string | null;
  }): Promise<void> {
    let metric = await this.em.findOne(WorkerMetricEntity, { workerId: params.workerId });
    if (!metric) {
      metric = this.em.create(WorkerMetricEntity, {
        workerId: params.workerId,
        modelName: params.modelName,
        status: params.status,
        throughputRatio: '2.000',
        lastHeartbeatAt: new Date(),
        updatedAt: new Date(),
      });
      this.em.persist(metric);
    } else {
      metric.modelName = params.modelName;
      metric.status = params.status;
      metric.lastHeartbeatAt = new Date();
    }
    if (params.activeRequestId) {
      const req = await this.em.findOne(SongRequestEntity, { id: params.activeRequestId });
      if (req && req.status === 'generating' && req.workerId === params.workerId) {
        req.leaseExpiresAt = new Date(Date.now() + 60 * 1000);
      }
    }
    await this.em.flush();
  }

  async leaseNextRequest(workerId: string): Promise<{
    id: string;
    room_id: string;
    station_id: string;
    source_type: RequestSourceType;
    prompt: string;
    lyrics: string | null;
    vocal_style: string | null;
    language: string;
    target_duration_sec: number;
    requested_title: string | null;
    lyrics_mode: RequestLyricsMode;
    target_bpm: number | null;
    target_musical_key: string | null;
    recent_titles: string[];
  } | null> {
    // Reclaim expired leases first
    await this.reclaimExpiredLeases();

    const leased = await this.em.transactional(async (tx) => {
      const rows = await tx.getConnection().execute<Array<{ id: string }>>(
        `
        SELECT id FROM song_requests
        WHERE status = 'queued'
        ORDER BY priority DESC, created_at ASC
        FOR UPDATE SKIP LOCKED
        LIMIT 1
        `,
      );
      if (rows.length === 0) return null;
      const req = await tx.findOneOrFail(SongRequestEntity, { id: rows[0].id });
      req.status = 'generating';
      req.workerId = workerId;
      req.attemptCount += 1;
      req.leaseExpiresAt = new Date(Date.now() + 60 * 1000);
      req.generationStartedAt = new Date();
      const recentTracks = await tx.find(
        TrackEntity,
        { station: req.station.id },
        {
          fields: ['title'],
          // Station-scoped; trackNo deterministically breaks equal createdAt values.
          orderBy: { createdAt: 'DESC', trackNo: 'DESC' },
          limit: 20,
        },
      );
      await tx.flush();
      return {
        id: req.id,
        room_id: req.room.id,
        station_id: req.station.id,
        source_type: req.sourceType,
        prompt: req.prompt,
        lyrics: req.lyrics ?? null,
        vocal_style: req.vocalStyle ?? null,
        language: req.language,
        target_duration_sec: req.targetDurationSec,
        requested_title: req.requestedTitle ?? null,
        lyrics_mode: req.lyricsMode ?? 'default',
        target_bpm: req.targetBpm ?? null,
        target_musical_key: req.targetMusicalKey ?? null,
        recent_titles: recentTracks.map((t) => t.title),
      };
    });

    if (leased) {
      const room = await this.em.findOne(RoomEntity, { id: leased.room_id });
      if (room) {
        const snap = await this.getRoomSnapshotBySlug(room.slug);
        this.broadcastQueueUpdate(room.slug, snap);
      }
    }
    return leased;
  }

  async completeSongRequest(params: {
    requestId: string;
    workerId: string;
    title: string;
    storageKey: string;
    audioCodec: string;
    audioSizeBytes: number;
    actualDurationSec: number;
    generationWallSec: number;
    seed?: number | null;
    bpm?: number | null;
    musicalKey?: string | null;
    tags?: string[];
    lyrics?: string | null;
    titleSource?: 'llm' | 'fallback' | 'user' | null;
    lyricsSource?: 'user' | 'llm' | 'none' | null;
  }): Promise<void> {
    const completed = await this.em.transactional(async (tx) => {
      const req = await tx.findOne(
        SongRequestEntity,
        { id: params.requestId },
        { populate: ['room', 'station'] },
      );
      if (!req) {
        throw new NotFoundException({ code: 'REQUEST_NOT_FOUND', message: 'Song request not found' });
      }
      const station = req.station.getEntity();
      const room = req.room.getEntity();

      // Completion is retried by a worker when the control plane returned 5xx
      // after the transaction committed. Never create a second track for the
      // same request in that case.
      if (req.resultTrack && ['ready', 'playing', 'played'].includes(req.status)) {
        const existing = await tx.findOne(TrackEntity, { id: req.resultTrack.id });
        if (existing) {
          return {
            roomSlug: room.slug,
            stationId: station.id,
            trackId: existing.id,
            trackTitle: existing.title,
            sourceType: req.sourceType,
            alreadyCompleted: true,
          };
        }
      }

      const resolvedCopy = resolveTrackCopy({
        request: {
          lyrics: req.lyrics,
          sourceType: req.sourceType,
          language: req.language,
        },
        worker: {
          lyrics: params.lyrics,
          lyricsSource: params.lyricsSource,
          titleSource: params.titleSource,
        },
      });
      for (const warning of resolvedCopy.warnings) {
        this.logger.warn(`Song request ${req.id}: ${warning}`);
      }
      const finalLyrics = resolvedCopy.lyrics;
      const finalTitle = req.requestedTitle?.trim() || params.title;
      const titleSource = req.requestedTitle?.trim() ? 'user' : resolvedCopy.titleSource;
      // Cache identity uses the final lyrics, not the request input. A prompt-only
      // request therefore intentionally misses a cache entry holding LLM lyrics.
      const specHash = computeSpecHash({
        stationId: station.id,
        prompt: req.prompt,
        lyrics: finalLyrics,
        vocalStyle: req.vocalStyle,
        language: req.language,
        targetDurationSec: req.targetDurationSec,
        bpm: req.targetBpm ?? null,
        musicalKey: req.targetMusicalKey ?? null,
      });

      const numberRows = await tx.getConnection().execute<Array<{ nextval: string }>>(
        `select nextval('tracks_track_no_seq') as nextval`,
      );
      const track = tx.create(TrackEntity, {
        trackNo: Number(numberRows[0].nextval),
        station: tx.getReference(StationEntity, station.id, { wrapped: true }),
        specHash,
        title: finalTitle,
        caption: req.prompt,
        lyrics: finalLyrics,
        vocalStyle: req.vocalStyle ?? null,
        language: req.language,
        tags: params.tags ?? [],
        durationSec: params.actualDurationSec.toFixed(2),
        bpm: params.bpm ?? station.defaultBpm,
        musicalKey: params.musicalKey ?? station.defaultKey,
        seed: params.seed !== undefined && params.seed !== null ? String(params.seed) : null,
        generationParamsJson: {
          prompt: req.prompt,
          vocal_style: req.vocalStyle,
          language: req.language,
          target_duration_sec: req.targetDurationSec,
          ...(req.requestedTitle ? { requested_title: req.requestedTitle } : {}),
          ...(req.lyricsMode !== 'default' ? { lyrics_mode: req.lyricsMode } : {}),
          ...(req.targetBpm !== null && req.targetBpm !== undefined ? { target_bpm: req.targetBpm } : {}),
          ...(req.targetMusicalKey ? { target_musical_key: req.targetMusicalKey } : {}),
          ...(titleSource ? { title_source: titleSource } : {}),
          lyrics_source: resolvedCopy.lyricsSource,
        },
        storageDriver: 'local',
        storageKey: params.storageKey,
        audioCodec: params.audioCodec,
        audioSizeBytes: String(params.audioSizeBytes),
        audioStatus: 'available',
        isPinned: false,
        playCount: 0,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      tx.persist(track);

      // TrackEntity.id is generated by PostgreSQL; flush before referring to it.
      await tx.flush();

      req.status = 'ready';
      req.resultTrack = tx.getReference(TrackEntity, track.id, { wrapped: true });
      req.etaSeconds = 0;
      req.leaseExpiresAt = null;
      req.generationStartedAt = null;

      // Update EWMA throughput
      const metric = await tx.findOne(WorkerMetricEntity, { workerId: params.workerId });
      if (metric) {
        const nextRatio = updateThroughputEwma(
          Number(metric.throughputRatio),
          params.actualDurationSec,
          params.generationWallSec,
        );
        metric.throughputRatio = nextRatio.toFixed(3);
        metric.status = 'online';
        metric.activeRequest = null;
        metric.lastHeartbeatAt = new Date();
      }

      await tx.flush();
      await this.recomputeQueueEtas(tx);
      return {
        roomSlug: room.slug,
        stationId: station.id,
        trackId: track.id,
        trackTitle: track.title,
        sourceType: req.sourceType,
        alreadyCompleted: false,
      };
    });

    if (completed.alreadyCompleted) {
      return;
    }

    // Launch timeline hook: a generated launch request is scheduled next in the
    // virtual timeline. Failures never block legacy queueing/completion.
    if (this.songRequestLifecycleHook?.onCompleted) {
      try {
        await this.songRequestLifecycleHook.onCompleted({
          requestId: params.requestId,
          trackId: completed.trackId,
          stationId: completed.stationId,
          roomSlug: completed.roomSlug,
          sourceType: completed.sourceType,
        });
      } catch (err) {
        this.logger.error('Song request completion hook failed', err);
      }
    }

    // Enqueue newly generated track into PlayQueue and auto-start if room is idle/dj_holding
    const startedNow = await this.enqueueTrackAndMaybeStart(
      completed.roomSlug,
      completed.trackId,
      completed.sourceType === 'autofill' ? 'autofill' : 'requested',
      null,
      params.requestId,
    );

    // Notify DJ only for listener requests queued behind another track
    if (!startedNow && completed.sourceType !== 'autofill') {
      await this.mediaClient.sendRoomCommand(completed.roomSlug, {
        type: 'force_dj_announce',
        kind: 'track_ready',
        instructions: `【电台事件】点歌《${completed.trackTitle}》已经制作完成并加入播放队列，用一句自然简短的电台话术告诉听众。`,
      });
    }

    // Trigger asynchronous eviction check using an isolated EntityManager fork
    void this.catalog.runEvictionPass(completed.stationId).catch((err) => {
      this.logger.error('Eviction pass failed', err);
    });
  }

  async failSongRequest(params: {
    requestId: string;
    workerId: string;
    errorCode: string;
    retryable: boolean;
  }): Promise<void> {
    let roomSlug: string | null = null;
    let finalStatus: SongRequestEntity['status'] | null = null;
    let finalErrorCode: string | null = null;
    await this.em.transactional(async (tx) => {
      const req = await tx.findOne(
        SongRequestEntity,
        { id: params.requestId },
        { populate: ['room'] },
      );
      if (!req) return;
      roomSlug = req.room.getEntity().slug;
      req.errorCode = params.errorCode;
      req.leaseExpiresAt = null;
      req.generationStartedAt = null;
      req.workerId = null;
      if (params.retryable && req.attemptCount < req.maxAttempts) {
        req.status = 'queued';
      } else {
        req.status = 'failed';
      }
      finalStatus = req.status;
      finalErrorCode = req.errorCode ?? null;
      await tx.flush();
      await this.recomputeQueueEtas(tx);
    });
    if (finalStatus === 'failed' && this.songRequestLifecycleHook?.onFailed) {
      try {
        await this.songRequestLifecycleHook.onFailed({
          requestId: params.requestId,
          errorCode: finalErrorCode,
        });
      } catch (err) {
        this.logger.error('Song request failure hook failed', err);
      }
    }
    if (roomSlug) {
      const snap = await this.getRoomSnapshotBySlug(roomSlug);
      this.broadcastQueueUpdate(roomSlug, snap);
    }
  }

  async handleMixerEvent(params: {
    roomSlug: string;
    event: 'track_nearly_ended' | 'track_ended' | 'dj_speech_state';
    djState?: 'idle' | 'listening' | 'thinking' | 'speaking';
    transcript?: string;
  }): Promise<void> {
    const room = await this.em.findOne(RoomEntity, { slug: params.roomSlug });
    if (!room) return;

    if (params.event === 'dj_speech_state') {
      this.realtime.broadcast(room.slug, {
        event: 'dj.status_changed',
        room_id: room.id,
        version: room.version,
        timestamp: new Date().toISOString(),
        payload: {
          dj_state: params.djState ?? 'idle',
          transcript: params.transcript ?? '',
        },
      });
      return;
    }

    if (params.event === 'track_ended') {
      await this.advanceRoomPlayback(room.slug, false);
    }
  }

  // ---- Internal Helpers ----

  private async enqueueTrackAndMaybeStart(
    roomSlug: string,
    trackId: string,
    itemType: PlayQueueItemType,
    sessionId: string | null,
    songRequestId: string | null,
  ): Promise<boolean> {
    let mediaCmd: MediaCommand | null = null;
    let startedItemId: string | null = null;
    let startedNow = false;

    await this.em.transactional(async (tx) => {
      const room = await tx.findOneOrFail(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );
      const track = await tx.findOneOrFail(TrackEntity, { id: trackId });
      const existing = await tx.find(
        PlayQueueItemEntity,
        { room: room.id, status: { $in: ['queued', 'playing'] } },
        { orderBy: { position: 'DESC' }, limit: 1 },
      );
      const nextPos = existing.length > 0 ? BigInt(existing[0].position) + 1n : 1n;

      const shouldStartNow = room.playbackState === 'idle' || room.playbackState === 'dj_holding';
      const itemId = randomUUID();
      const item = tx.create(PlayQueueItemEntity, {
        id: itemId,
        room,
        track,
        songRequest: songRequestId ? tx.getReference(SongRequestEntity, songRequestId, { wrapped: true }) : null,
        itemType,
        status: shouldStartNow ? 'playing' : 'queued',
        position: nextPos.toString(),
        enqueuedBySessionId: sessionId,
        startedAt: shouldStartNow ? new Date() : null,
        createdAt: new Date(),
      });
      tx.persist(item);

      if (shouldStartNow && track.storageKey) {
        room.playbackState = 'playing';
        room.currentTrack = tx.getReference(TrackEntity, track.id, { wrapped: true });
        room.currentPlayQueueItemId = itemId;
        room.playbackStartedAt = new Date();
        room.pausedAt = null;
        track.playCount += 1;
        track.lastPlayedAt = new Date();
        if (songRequestId) {
          const req = await tx.findOne(SongRequestEntity, { id: songRequestId });
          if (req) req.status = 'playing';
        }
        startedNow = true;
        startedItemId = itemId;
        mediaCmd = {
          type: 'play_track',
          storage_key: track.storageKey,
          track_id: track.id,
          title: track.title,
          crossfade_ms: 2500,
          restart: itemType === 'replay',
        };
      }
      room.version += 1;
      await tx.flush();
    });

    if (mediaCmd) {
      const sent = await this.mediaClient.sendRoomCommand(roomSlug, mediaCmd);
      if (!sent && startedItemId) {
        this.logger.warn(`Media worker unreachable for room '${roomSlug}'; reverting started item to queued.`);
        startedNow = false;
        await this.em.transactional(async (tx) => {
          const room = await tx.findOne(RoomEntity, { slug: roomSlug }, { lockMode: LockMode.PESSIMISTIC_WRITE });
          if (room && room.currentPlayQueueItemId === startedItemId) {
            room.playbackState = 'dj_holding';
            room.currentTrack = null;
            room.currentPlayQueueItemId = null;
            room.playbackStartedAt = null;
            room.version += 1;
          }
          const item = await tx.findOne(PlayQueueItemEntity, { id: startedItemId });
          if (item && item.status === 'playing') {
            item.status = 'queued';
            item.startedAt = null;
          }
          await tx.flush();
        });
      }
    }
    await this.preloadNextTrack(roomSlug);
    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    if (startedNow) {
      this.broadcastPlaybackChange(roomSlug, snap);
    }
    this.broadcastQueueUpdate(roomSlug, snap);
    return startedNow;
  }

  private async preloadNextTrack(roomSlug: string): Promise<void> {
    const room = await this.em.findOne(RoomEntity, { slug: roomSlug });
    if (!room) return;
    const nextItem = await this.em.findOne(
      PlayQueueItemEntity,
      { room: room.id, status: 'queued' },
      { orderBy: { position: 'ASC' }, populate: ['track'] },
    );
    const nextTrack = nextItem?.track.getEntity();
    if (nextTrack?.storageKey) {
      await this.mediaClient.sendRoomCommand(roomSlug, {
        type: 'preload_track',
        storage_key: nextTrack.storageKey,
        track_id: nextTrack.id,
      });
      return;
    }

    // Keep the 24h autofill path gapless too: preload what the fallback
    // selector will choose when the current track ends.
    const currentTrackId = room.currentTrack?.id;
    const fallback = await this.em.findOne(
      TrackEntity,
      {
        station: room.station.id,
        audioStatus: 'available',
        ...(currentTrackId ? { id: { $ne: currentTrackId } } : {}),
      },
      { orderBy: { createdAt: 'DESC' } },
    );
    if (fallback?.storageKey) {
      await this.mediaClient.sendRoomCommand(roomSlug, {
        type: 'preload_track',
        storage_key: fallback.storageKey,
        track_id: fallback.id,
      });
    }
  }

  private async advanceRoomPlayback(roomSlug: string, skipped: boolean): Promise<RoomSnapshotDto> {
    let mediaCmd: MediaCommand | null = null;

    await this.em.transactional(async (tx) => {
      const room = await tx.findOneOrFail(
        RoomEntity,
        { slug: roomSlug },
        { lockMode: LockMode.PESSIMISTIC_WRITE },
      );

      // Mark current playing item completed/skipped
      if (room.currentPlayQueueItemId) {
        const curItem = await tx.findOne(PlayQueueItemEntity, { id: room.currentPlayQueueItemId });
        if (curItem) {
          curItem.status = skipped ? 'skipped' : 'played';
          curItem.endedAt = new Date();
          if (curItem.songRequest) {
            const req = await tx.findOne(SongRequestEntity, { id: curItem.songRequest.id });
            if (req && req.status === 'playing') req.status = 'played';
          }
        }
      }

      // Pick next queued item
      const nextItem = await tx.findOne(
        PlayQueueItemEntity,
        { room: room.id, status: 'queued' },
        { orderBy: { position: 'ASC' }, populate: ['track'] },
      );

      if (nextItem) {
        const nextTrack = nextItem.track.getEntity();
        nextItem.status = 'playing';
        nextItem.startedAt = new Date();
        room.playbackState = 'playing';
        room.currentTrack = tx.getReference(TrackEntity, nextTrack.id, { wrapped: true });
        room.currentPlayQueueItemId = nextItem.id;
        room.playbackStartedAt = new Date();
        room.pausedAt = null;
        nextTrack.playCount += 1;
        nextTrack.lastPlayedAt = new Date();
        if (nextItem.songRequest) {
          const req = await tx.findOne(SongRequestEntity, { id: nextItem.songRequest.id });
          if (req) req.status = 'playing';
        }
        if (nextTrack.storageKey) {
          mediaCmd = {
            type: 'play_track',
            storage_key: nextTrack.storageKey,
            track_id: nextTrack.id,
            title: nextTrack.title,
            crossfade_ms: skipped ? 500 : 2500,
          };
        }
      } else {
        // Check if there is a waiting listener SongRequest with wait_policy='wait'
        const waitingReq = await tx.findOne(SongRequestEntity, {
          room: room.id,
          status: { $in: ['queued', 'generating'] },
          waitPolicy: 'wait',
          sourceType: { $ne: 'autofill' },
        });

        if (waitingReq) {
          room.playbackState = 'dj_holding';
          room.currentTrack = null;
          room.currentPlayQueueItemId = null;
          room.playbackStartedAt = null;
          room.pausedAt = null;
          mediaCmd = {
            type: 'force_dj_announce',
            kind: 'dj_holding',
            instructions: `【电台事件】上一首歌已播完，点歌「${waitingReq.prompt}」还在制作中（预计 ${waitingReq.etaSeconds ?? 30} 秒）。请用轻松自然的电台 DJ 风格聊几句撑场。`,
          };
        } else {
          // 24h radio fallback: prefer the newest generated track so listeners
          // joining without a live generation still hear the latest music.
          const currentTrackId = room.currentTrack?.id;
          const fallback = await tx.findOne(
            TrackEntity,
            {
              station: room.station.id,
              audioStatus: 'available',
              ...(currentTrackId ? { id: { $ne: currentTrackId } } : {}),
            },
            { orderBy: { createdAt: 'DESC' } },
          );
          if (fallback && fallback.storageKey) {
            const autoItemId = randomUUID();
            const autoItem = tx.create(PlayQueueItemEntity, {
              id: autoItemId,
              room,
              track: fallback,
              itemType: 'autofill',
              status: 'playing',
              position: String(Date.now()),
              startedAt: new Date(),
              createdAt: new Date(),
            });
            tx.persist(autoItem);
            room.playbackState = 'playing';
            room.currentTrack = tx.getReference(TrackEntity, fallback.id, { wrapped: true });
            room.currentPlayQueueItemId = autoItemId;
            room.playbackStartedAt = new Date();
            room.pausedAt = null;
            fallback.playCount += 1;
            fallback.lastPlayedAt = new Date();
            mediaCmd = {
              type: 'play_track',
              storage_key: fallback.storageKey,
              track_id: fallback.id,
              title: fallback.title,
              crossfade_ms: 2500,
            };
          } else {
            room.playbackState = 'dj_holding';
            room.currentTrack = null;
            room.currentPlayQueueItemId = null;
            room.playbackStartedAt = null;
            room.pausedAt = null;
          }
        }
      }
      room.version += 1;
      await tx.flush();
    });

    if (mediaCmd) {
      await this.mediaClient.sendRoomCommand(roomSlug, mediaCmd);
    }
    await this.preloadNextTrack(roomSlug);
    const snap = await this.getRoomSnapshotBySlug(roomSlug);
    this.broadcastPlaybackChange(roomSlug, snap);
    this.broadcastQueueUpdate(roomSlug, snap);
    return snap;
  }

  private async reclaimExpiredLeases(): Promise<void> {
    const expired = await this.em.find(SongRequestEntity, {
      status: 'generating',
      leaseExpiresAt: { $lt: new Date() },
    });
    for (const req of expired) {
      req.workerId = null;
      req.leaseExpiresAt = null;
      req.generationStartedAt = null;
      req.status = req.attemptCount < req.maxAttempts ? 'queued' : 'failed';
      if (req.status === 'failed') req.errorCode = 'LEASE_TIMEOUT';
    }
    if (expired.length > 0) {
      await this.em.flush();
    }
  }

  private async recomputeQueueEtas(tx: EntityManager): Promise<void> {
    const workers = await tx.find(WorkerMetricEntity, { status: { $in: ['online', 'busy'] } });
    const throughput =
      workers.length > 0
        ? workers.reduce((sum, w) => sum + Number(w.throughputRatio), 0) / workers.length
        : 2.0;

    const active = await tx.find(
      SongRequestEntity,
      { status: { $in: ['generating', 'queued'] } },
      { orderBy: { priority: 'DESC', createdAt: 'ASC' } },
    );

    const running = active.filter((r) => r.status === 'generating');
    const queued = active.filter((r) => r.status === 'queued');

    let runningRemaining = 0;
    for (const r of running) {
      const estTotal = r.targetDurationSec / Math.max(0.2, throughput) + 5;
      const startedAt = r.generationStartedAt ?? r.updatedAt;
      const elapsed = Math.max(0, (Date.now() - startedAt.getTime()) / 1000);
      const rem = Math.max(3, Math.ceil(estTotal - elapsed));
      r.etaSeconds = rem;
      runningRemaining = Math.max(runningRemaining, rem);
    }

    const queuedEtas = computeQueueEtas({
      runningRemainingSec: runningRemaining,
      throughputRatio: throughput,
      queuedDurationsSec: queued.map((q) => q.targetDurationSec),
    });

    queued.forEach((q, idx) => {
      q.etaSeconds = queuedEtas[idx] ?? 30;
    });
    await tx.flush();
  }

  private async getRecentlyPlayedTrackIds(roomId: string, limit: number): Promise<string[]> {
    const items = await this.em.find(
      PlayQueueItemEntity,
      { room: roomId, status: { $in: ['playing', 'played'] } },
      { orderBy: { createdAt: 'DESC' }, limit },
    );
    return items.map((i) => i.track.id);
  }

  private async buildRoomSnapshot(em: EntityManager, room: RoomEntity): Promise<RoomSnapshotDto> {
    const station = room.station.isInitialized()
      ? room.station.getEntity()
      : await em.findOneOrFail(StationEntity, { id: room.station.id });

    let currentTrack: TrackDto | null = null;
    let currentItemType: PlayQueueItemType | null = null;
    if (room.currentTrack) {
      const t = room.currentTrack.isInitialized()
        ? room.currentTrack.getEntity()
        : await em.findOne(TrackEntity, { id: room.currentTrack.id });
      if (t) currentTrack = mapTrackToDto(t);
    }
    if (room.currentPlayQueueItemId) {
      const currentItem = await em.findOne(
        PlayQueueItemEntity,
        { id: room.currentPlayQueueItemId },
        { fields: ['itemType'] },
      );
      currentItemType = currentItem?.itemType ?? null;
    }

    const queueEntities = await em.find(
      PlayQueueItemEntity,
      { room: room.id, status: 'queued' },
      { orderBy: { position: 'ASC' }, populate: ['track'] },
    );
    const playQueue: PlayQueueItemDto[] = queueEntities.map((q) => ({
      id: q.id,
      track: mapTrackToDto(q.track.getEntity()),
      song_request_id: q.songRequest?.id ?? null,
      item_type: q.itemType,
      status: q.status,
      position: Number(q.position),
      enqueued_by_session_id: q.enqueuedBySessionId ?? null,
    }));

    const genEntities = await em.find(
      SongRequestEntity,
      { room: room.id, status: { $in: ['generating', 'queued'] } },
      { orderBy: { priority: 'DESC', createdAt: 'ASC' } },
    );
    const generationQueue: SongRequestDto[] = genEntities.map((r, idx) =>
      this.mapRequestToDto(r, idx + 1),
    );

    const elapsedReference =
      room.playbackState === 'paused' && room.pausedAt ? room.pausedAt.getTime() : Date.now();
    const elapsedSeconds =
      (room.playbackState === 'playing' || room.playbackState === 'paused') && room.playbackStartedAt
        ? Math.max(0, Math.floor((elapsedReference - room.playbackStartedAt.getTime()) / 1000))
        : 0;

    const micActive =
      room.micHolderSessionId &&
      room.micLeaseExpiresAt &&
      room.micLeaseExpiresAt.getTime() > Date.now();

    return {
      id: room.id,
      slug: room.slug,
      name: room.name,
      mode: room.mode,
      owner_session_id: room.ownerSessionId ?? null,
      settings: normalizeRoomSettings(room.settingsJson),
      version: room.version,
      station: {
        id: station.id,
        slug: station.slug,
        name: station.name,
        dj_persona: station.djPersona,
        dj_voice: station.djVoice,
        default_bpm: station.defaultBpm,
        default_key: station.defaultKey,
        default_duration_sec: station.defaultDurationSec,
      },
      playback_state: room.playbackState,
      current_track: currentTrack,
      current_item_type: currentItemType,
      playback_started_at: room.playbackStartedAt ? room.playbackStartedAt.toISOString() : null,
      elapsed_seconds: elapsedSeconds,
      next_track: playQueue[0]?.track ?? null,
      play_queue: playQueue,
      generation_queue: generationQueue,
      mic: {
        holder_session_id: micActive ? room.micHolderSessionId ?? null : null,
        expires_at: micActive && room.micLeaseExpiresAt ? room.micLeaseExpiresAt.toISOString() : null,
      },
      listener_count: this.realtime.getListenerCount(room.slug),
    };
  }

  private mapRequestToDto(req: SongRequestEntity, position: number | null): SongRequestDto {
    return {
      id: req.id,
      room_id: req.room.id,
      requester_session_id: req.requesterSessionId,
      source_type: req.sourceType,
      prompt: req.prompt,
      lyrics: req.lyrics ?? null,
      requested_title: req.requestedTitle ?? null,
      lyrics_mode: req.lyricsMode ?? 'default',
      target_bpm: req.targetBpm ?? null,
      target_musical_key: req.targetMusicalKey ?? null,
      vocal_style: req.vocalStyle ?? null,
      language: req.language,
      target_duration_sec: req.targetDurationSec,
      wait_policy: req.waitPolicy,
      status: req.status,
      priority: req.priority,
      queue_position: position,
      eta_seconds: req.etaSeconds ?? null,
      result_track_id: req.resultTrack?.id ?? null,
      created_at: req.createdAt.toISOString(),
    };
  }

  private broadcastPlaybackChange(roomSlug: string, snap: RoomSnapshotDto): void {
    this.realtime.broadcast(roomSlug, {
      event: 'playback.changed',
      room_id: snap.id,
      version: snap.version,
      timestamp: new Date().toISOString(),
      payload: {
        playback_state: snap.playback_state,
        current_track: snap.current_track,
        started_at: snap.playback_started_at,
        next_track: snap.next_track,
      },
    });
  }

  private broadcastRoomState(roomSlug: string, snap: RoomSnapshotDto): void {
    this.realtime.broadcast(roomSlug, {
      event: 'room.state',
      room_id: snap.id,
      version: snap.version,
      timestamp: new Date().toISOString(),
      payload: snap,
    });
  }

  private broadcastQueueUpdate(roomSlug: string, snap: RoomSnapshotDto): void {
    this.realtime.broadcast(roomSlug, {
      event: 'queue.updated',
      room_id: snap.id,
      version: snap.version,
      timestamp: new Date().toISOString(),
      payload: {
        play_queue: snap.play_queue,
        generation_queue: snap.generation_queue,
      },
    });
  }
}
