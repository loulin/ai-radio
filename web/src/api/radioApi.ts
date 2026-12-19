import { getClientSessionId } from '../lib/session';
import type {
  CreatePrivateRoomResponse,
  CreateSongRequestResponse,
  MicAcquireResponse,
  PersonaPreset,
  ProblemDetailsError,
  RoomSettingsPatch,
  RoomSnapshotDto,
  TrackDto,
  WaitPolicy,
} from '../types/radio';

export class RadioApiError extends Error {
  readonly status: number;
  readonly code?: string;

  constructor(problem: ProblemDetailsError) {
    super(problem.detail || problem.title);
    this.name = 'RadioApiError';
    this.status = problem.status;
    this.code = problem.code;
  }
}

async function requestJson<T>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = new Headers(init.headers);
  headers.set('X-Client-Session-Id', getClientSessionId());
  if (init.body && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json');
  }

  const res = await fetch(path, { ...init, headers });
  if (!res.ok) {
    let problem: ProblemDetailsError = {
      type: `urn:ai-radio:http:${res.status}`,
      title: res.statusText || 'Request Failed',
      status: res.status,
      detail: `HTTP ${res.status}`,
    };
    try {
      const data = (await res.json()) as Partial<ProblemDetailsError>;
      problem = {
        ...problem,
        ...data,
        status: data.status ?? res.status,
      };
    } catch {
      // ignore json parse failure
    }
    throw new RadioApiError(problem);
  }
  return (await res.json()) as T;
}

export const radioApi = {
  getState(roomSlug: string): Promise<RoomSnapshotDto> {
    return requestJson<RoomSnapshotDto>(`/api/v1/rooms/${encodeURIComponent(roomSlug)}/state`);
  },

  submitSongRequest(
    roomSlug: string,
    payload: {
      prompt: string;
      lyrics?: string;
      vocal_style?: string;
      language?: string;
      target_duration_sec?: number;
      wait_policy?: WaitPolicy;
    },
  ): Promise<CreateSongRequestResponse> {
    return requestJson<CreateSongRequestResponse>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/requests`,
      {
        method: 'POST',
        body: JSON.stringify(payload),
      },
    );
  },

  setWaitPolicy(
    roomSlug: string,
    requestId: string,
    waitPolicy: WaitPolicy,
    fallbackTrackId?: string,
  ): Promise<{ fallback_track: TrackDto | null }> {
    return requestJson<{ fallback_track: TrackDto | null }>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/requests/${encodeURIComponent(requestId)}/wait-policy`,
      {
        method: 'PATCH',
        body: JSON.stringify({
          wait_policy: waitPolicy,
          ...(fallbackTrackId ? { fallback_track_id: fallbackTrackId } : {}),
        }),
      },
    );
  },

  cancelRequest(roomSlug: string, requestId: string): Promise<{ ok: boolean }> {
    return requestJson<{ ok: boolean }>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/requests/${encodeURIComponent(requestId)}`,
      { method: 'DELETE' },
    );
  },

  listTracks(
    roomSlug: string,
    params?: {
      q?: string;
      audioStatus?: 'available' | 'evicted';
      limit?: number;
      offset?: number;
    },
  ): Promise<{ items: TrackDto[]; total: number }> {
    const qs = new URLSearchParams();
    if (params?.q) qs.set('q', params.q);
    if (params?.audioStatus) qs.set('audio_status', params.audioStatus);
    if (params?.limit !== undefined) qs.set('limit', String(params.limit));
    if (params?.offset !== undefined) qs.set('offset', String(params.offset));
    const suffix = qs.toString() ? `?${qs.toString()}` : '';
    return requestJson<{ items: TrackDto[]; total: number }>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/tracks${suffix}`,
    );
  },

  playCached(roomSlug: string, trackId: string): Promise<{ track: TrackDto; inserted_as: string }> {
    return requestJson<{ track: TrackDto; inserted_as: string }>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/play-cached`,
      {
        method: 'POST',
        body: JSON.stringify({ track_id: trackId }),
      },
    );
  },

  regenerateTrack(roomSlug: string, trackId: string): Promise<CreateSongRequestResponse> {
    return requestJson<CreateSongRequestResponse>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/tracks/${encodeURIComponent(trackId)}/regenerate`,
      { method: 'POST' },
    );
  },

  setTrackPinned(roomSlug: string, trackId: string, isPinned: boolean): Promise<TrackDto> {
    return requestJson<TrackDto>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/tracks/${encodeURIComponent(trackId)}/pin`,
      {
        method: 'PATCH',
        body: JSON.stringify({ is_pinned: isPinned }),
      },
    );
  },

  skip(roomSlug: string): Promise<RoomSnapshotDto> {
    return requestJson<RoomSnapshotDto>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/playback/skip`,
      { method: 'POST' },
    );
  },

  pause(roomSlug: string): Promise<RoomSnapshotDto> {
    return requestJson<RoomSnapshotDto>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/playback/pause`,
      { method: 'POST' },
    );
  },

  resume(roomSlug: string): Promise<RoomSnapshotDto> {
    return requestJson<RoomSnapshotDto>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/playback/resume`,
      { method: 'POST' },
    );
  },

  acquireMic(roomSlug: string): Promise<MicAcquireResponse> {
    return requestJson<MicAcquireResponse>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/mic/acquire`,
      { method: 'POST' },
    );
  },

  releaseMic(roomSlug: string): Promise<{ ok: boolean }> {
    return requestJson<{ ok: boolean }>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/mic/release`,
      { method: 'POST' },
    );
  },

  createOrGetPrivateRoom(payload?: {
    name?: string;
    persona_preset?: PersonaPreset;
    dj_voice?: string;
  }): Promise<CreatePrivateRoomResponse> {
    return requestJson<CreatePrivateRoomResponse>('/api/v1/private-rooms', {
      method: 'POST',
      body: JSON.stringify(payload ?? {}),
    });
  },

  updateRoomSettings(roomSlug: string, patch: RoomSettingsPatch): Promise<RoomSnapshotDto> {
    return requestJson<RoomSnapshotDto>(
      `/api/v1/rooms/${encodeURIComponent(roomSlug)}/settings`,
      {
        method: 'PATCH',
        body: JSON.stringify(patch),
      },
    );
  },

  deletePrivateRoom(roomSlug: string): Promise<{ ok: boolean }> {
    return requestJson<{ ok: boolean }>(`/api/v1/rooms/${encodeURIComponent(roomSlug)}`, {
      method: 'DELETE',
    });
  },
};
