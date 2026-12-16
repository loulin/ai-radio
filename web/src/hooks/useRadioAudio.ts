import { useCallback, useEffect, useRef, useState } from 'react';

export interface RadioAudioController {
  isListening: boolean;
  needsUnlock: boolean;
  volume: number;
  muted: boolean;
  analyser: AnalyserNode | null;
  startListening: () => Promise<void>;
  stopListening: () => void;
  setVolume: (v: number) => void;
  toggleMute: () => void;
}

export function useRadioAudio(roomSlug: string): RadioAudioController {
  const [isListening, setIsListening] = useState(false);
  const [needsUnlock, setNeedsUnlock] = useState(false);
  const [volume, setVolumeState] = useState(0.85);
  const [muted, setMuted] = useState(false);
  const [analyser, setAnalyser] = useState<AnalyserNode | null>(null);

  const ctxRef = useRef<AudioContext | null>(null);
  const gainRef = useRef<GainNode | null>(null);
  const wsRef = useRef<WebSocket | null>(null);
  const nextTimeRef = useRef<number>(0);
  const shouldListenRef = useRef<boolean>(false);
  const retryTimerRef = useRef<number | null>(null);

  const clearRetry = () => {
    if (retryTimerRef.current !== null) {
      window.clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    }
  };

  const stopListening = useCallback(() => {
    shouldListenRef.current = false;
    clearRetry();
    wsRef.current?.close();
    wsRef.current = null;
    void ctxRef.current?.close();
    ctxRef.current = null;
    gainRef.current = null;
    setAnalyser(null);
    setIsListening(false);
    setNeedsUnlock(false);
  }, []);

  const openStream = useCallback(() => {
    if (!shouldListenRef.current || !ctxRef.current) return;
    const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
    const ws = new WebSocket(
      `${protocol}//${window.location.host}/ws/media/rooms/${encodeURIComponent(roomSlug)}/listen`,
    );
    ws.binaryType = 'arraybuffer';
    nextTimeRef.current = ctxRef.current.currentTime + 0.08;

    ws.onmessage = (evt) => {
      const ctx = ctxRef.current;
      const gain = gainRef.current;
      if (!ctx || !gain || !(evt.data instanceof ArrayBuffer)) return;
      if (ctx.state !== 'running') return;

      const pcm16 = new Int16Array(evt.data);
      if (pcm16.length === 0) return;

      const buffer = ctx.createBuffer(1, pcm16.length, 48000);
      const channel = buffer.getChannelData(0);
      for (let i = 0; i < pcm16.length; i += 1) {
        channel[i] = pcm16[i] / 32768;
      }
      const src = ctx.createBufferSource();
      src.buffer = buffer;
      src.connect(gain);

      const now = ctx.currentTime;
      if (nextTimeRef.current < now || nextTimeRef.current > now + 0.4) {
        nextTimeRef.current = now + 0.08;
      }
      src.start(nextTimeRef.current);
      nextTimeRef.current += buffer.duration;
    };

    ws.onclose = () => {
      if (!shouldListenRef.current) {
        setIsListening(false);
        return;
      }
      clearRetry();
      retryTimerRef.current = window.setTimeout(() => {
        openStream();
      }, 1500);
    };

    wsRef.current = ws;
  }, [roomSlug]);

  const startListening = useCallback(async () => {
    if (ctxRef.current?.state === 'closed') {
      ctxRef.current = null;
      gainRef.current = null;
    }

    if (!ctxRef.current) {
      const ctx = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
      const gain = ctx.createGain();
      gain.gain.value = muted ? 0 : volume;
      const node = ctx.createAnalyser();
      node.fftSize = 256;
      node.smoothingTimeConstant = 0.78;
      gain.connect(node);
      node.connect(ctx.destination);
      ctxRef.current = ctx;
      gainRef.current = gain;
      setAnalyser(node);
    }

    // Subscribe even while the AudioContext is suspended. Frames are dropped
    // until it runs, but the shared stream connection is already live.
    if (!shouldListenRef.current) {
      shouldListenRef.current = true;
      openStream();
    }

    if (ctxRef.current.state !== 'running') {
      setNeedsUnlock(true);
      try {
        await ctxRef.current.resume();
      } catch {
        // Browser autoplay policy blocked audio until user gesture
      }
    }

    const current = ctxRef.current;
    if (!current) return;
    const running = current.state === 'running';
    setIsListening(running);
    setNeedsUnlock(!running);
  }, [muted, openStream, volume]);

  // Attempt to auto-tune into the shared live broadcast on mount.
  // If browser autoplay policy suspends AudioContext, seamlessly unlock on first click/tap.
  useEffect(() => {
    void startListening();
    // Run once: subsequent volume/mute changes must not re-open a stream the
    // listener explicitly stopped.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (!needsUnlock) return;
    const unlock = () => {
      void startListening();
    };
    window.addEventListener('pointerdown', unlock, { once: true });
    window.addEventListener('keydown', unlock, { once: true });
    return () => {
      window.removeEventListener('pointerdown', unlock);
      window.removeEventListener('keydown', unlock);
    };
  }, [needsUnlock, startListening]);

  const setVolume = useCallback(
    (v: number) => {
      const clamped = Math.max(0, Math.min(1, v));
      setVolumeState(clamped);
      if (gainRef.current && !muted) {
        gainRef.current.gain.value = clamped;
      }
    },
    [muted],
  );

  const toggleMute = useCallback(() => {
    setMuted((prev) => {
      const next = !prev;
      if (gainRef.current) {
        gainRef.current.gain.value = next ? 0 : volume;
      }
      return next;
    });
  }, [volume]);

  useEffect(() => {
    return () => {
      shouldListenRef.current = false;
      clearRetry();
      wsRef.current?.close();
      const ctx = ctxRef.current;
      ctxRef.current = null;
      gainRef.current = null;
      void ctx?.close();
    };
  }, []);

  return {
    isListening,
    needsUnlock,
    volume,
    muted,
    analyser,
    startListening,
    stopListening,
    setVolume,
    toggleMute,
  };
}
