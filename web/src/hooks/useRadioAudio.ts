import { useCallback, useEffect, useRef, useState } from 'react';

export interface RadioAudioController {
  isListening: boolean;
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
    if (shouldListenRef.current) return;
    shouldListenRef.current = true;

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

    if (ctxRef.current.state !== 'running') {
      await ctxRef.current.resume();
    }

    openStream();
    setIsListening(true);
  }, [muted, openStream, volume]);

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
      void ctxRef.current?.close();
    };
  }, []);

  return { isListening, volume, muted, analyser, startListening, stopListening, setVolume, toggleMute };
}
