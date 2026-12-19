import { useCallback, useEffect, useRef, useState } from 'react';
import { radioApi } from '../api/radioApi';
import { useI18n, type MessageKey } from '../i18n';
import type { DjState, PlayQueueItemDto, RoomSnapshotDto, SongRequestDto, TrackDto } from '../types/radio';

interface WsEnvelope {
  event: string;
  room_id: string;
  version: number;
  timestamp: string;
  payload: Record<string, unknown>;
}

export interface RoomSocketState {
  snapshot: RoomSnapshotDto | null;
  connectionStatus: 'connecting' | 'connected' | 'reconnecting';
  djState: DjState;
  djTranscript: string;
  error: string | null;
  refresh: () => Promise<void>;
}

export function useRoomSocket(roomSlug: string): RoomSocketState {
  const { t } = useI18n();
  const [snapshot, setSnapshot] = useState<RoomSnapshotDto | null>(null);
  const [connectionStatus, setConnectionStatus] = useState<'connecting' | 'connected' | 'reconnecting'>(
    'connecting',
  );
  const [djState, setDjState] = useState<DjState>('idle');
  const [djTranscript, setDjTranscript] = useState<string>('');
  const [errorKey, setErrorKey] = useState<MessageKey | null>(null);

  const hasWsSnapshotRef = useRef(false);
  const lastTickAtRef = useRef<number>(Date.now());

  const refresh = useCallback(async (): Promise<void> => {
    try {
      const snap = await radioApi.getState(roomSlug);
      setSnapshot((prev) => {
        if (hasWsSnapshotRef.current && prev && prev.version > snap.version) {
          return prev;
        }
        lastTickAtRef.current = Date.now();
        return snap;
      });
      setErrorKey(null);
    } catch {
      setErrorKey('电台信号暂时断开，正在努力重连…');
    }
  }, [roomSlug]);

  useEffect(() => {
    hasWsSnapshotRef.current = false;
    void refresh();

    let ws: WebSocket | null = null;
    let disposed = false;
    let retryTimer: number | null = null;
    let backoffMs = 1000;

    const connect = () => {
      if (disposed) return;
      const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const url = `${protocol}//${window.location.host}/ws/rooms/${encodeURIComponent(roomSlug)}`;
      ws = new WebSocket(url);

      ws.onopen = () => {
        backoffMs = 1000;
        setConnectionStatus('connected');
      };

      ws.onmessage = (evt) => {
        try {
          const msg = JSON.parse(String(evt.data)) as WsEnvelope;
          if (msg.event === 'room.snapshot' || msg.event === 'room.state') {
            hasWsSnapshotRef.current = true;
            lastTickAtRef.current = Date.now();
            setSnapshot(msg.payload as unknown as RoomSnapshotDto);
          } else if (msg.event === 'playback.changed') {
            lastTickAtRef.current = Date.now();
            setSnapshot((prev) =>
              prev
                ? {
                    ...prev,
                    version: msg.version,
                    playback_state: msg.payload.playback_state as RoomSnapshotDto['playback_state'],
                    current_track: (msg.payload.current_track as TrackDto | null) ?? null,
                    playback_started_at: (msg.payload.started_at as string | null) ?? null,
                    elapsed_seconds: 0,
                    next_track: (msg.payload.next_track as TrackDto | null) ?? null,
                  }
                : prev,
            );
          } else if (msg.event === 'queue.updated') {
            lastTickAtRef.current = Date.now();
            setSnapshot((prev) =>
              prev
                ? {
                    ...prev,
                    version: msg.version,
                    play_queue: (msg.payload.play_queue as PlayQueueItemDto[]) ?? prev.play_queue,
                    generation_queue:
                      (msg.payload.generation_queue as SongRequestDto[]) ?? prev.generation_queue,
                  }
                : prev,
            );
          } else if (msg.event === 'room.mic_changed') {
            setSnapshot((prev) =>
              prev
                ? {
                    ...prev,
                    version: msg.version,
                    mic: {
                      holder_session_id: (msg.payload.mic_holder_session_id as string | null) ?? null,
                      expires_at: (msg.payload.expires_at as string | null) ?? null,
                    },
                  }
                : prev,
            );
          } else if (msg.event === 'dj.status_changed') {
            const nextState = (msg.payload.dj_state as DjState) ?? 'idle';
            const transcript = typeof msg.payload.transcript === 'string' ? msg.payload.transcript : '';
            setDjState(nextState);
            if (transcript) setDjTranscript(transcript);
          }
        } catch {
          // ignore malformed event
        }
      };

      ws.onclose = () => {
        if (disposed) return;
        setConnectionStatus('reconnecting');
        retryTimer = window.setTimeout(connect, backoffMs);
        backoffMs = Math.min(10000, backoffMs * 1.5);
      };
    };

    connect();

    // Wall-clock delta tick so background tab throttling does not drift elapsed/ETA
    const tick = window.setInterval(() => {
      const now = Date.now();
      const deltaSec = Math.floor((now - lastTickAtRef.current) / 1000);
      if (deltaSec <= 0) return;
      lastTickAtRef.current += deltaSec * 1000;

      setSnapshot((prev) => {
        if (!prev) return prev;
        const nextElapsed =
          prev.playback_state === 'playing' && prev.current_track
            ? Math.min(prev.current_track.duration_sec, prev.elapsed_seconds + deltaSec)
            : prev.elapsed_seconds;
        const nextGen = prev.generation_queue.map((req) => ({
          ...req,
          eta_seconds: req.eta_seconds !== null ? Math.max(0, req.eta_seconds - deltaSec) : null,
        }));
        return { ...prev, elapsed_seconds: nextElapsed, generation_queue: nextGen };
      });
    }, 1000);

    return () => {
      disposed = true;
      window.clearInterval(tick);
      if (retryTimer !== null) window.clearTimeout(retryTimer);
      ws?.close();
    };
  }, [refresh, roomSlug]);

  return {
    snapshot,
    connectionStatus,
    djState,
    djTranscript,
    error: errorKey ? t(errorKey) : null,
    refresh,
  };
}
