import { useCallback, useEffect, useRef, useState } from 'react';
import { radioApi } from '../api/radioApi';
import { useI18n } from '../i18n';

export interface LiveMicController {
  isOnMic: boolean;
  remainingSeconds: number;
  error: string | null;
  micGain: number;
  analyser: AnalyserNode | null;
  setMicGain: (gain: number) => void;
  acquireAndStart: () => Promise<void>;
  releaseAndStop: () => Promise<void>;
}

const DOWN16K_WORKLET = `
class Down16kProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.ratio = sampleRate / 16000;
    this.acc = 0;
    this.out = new Int16Array(320);
    this.n = 0;
  }
  process(inputs) {
    const x = inputs[0]?.[0];
    if (!x) return true;
    for (let i = 0; i < x.length; i++) {
      this.acc += 1;
      if (this.acc >= this.ratio) {
        this.acc -= this.ratio;
        const v = Math.max(-1, Math.min(1, x[i]));
        this.out[this.n++] = v * 32767;
        if (this.n === 320) {
          this.port.postMessage(this.out.buffer.slice(0));
          this.n = 0;
        }
      }
    }
    return true;
  }
}
registerProcessor('down16k', Down16kProcessor);
`;

export function useLiveMic(roomSlug: string): LiveMicController {
  const { t } = useI18n();
  const [isOnMic, setIsOnMic] = useState(false);
  const [remainingSeconds, setRemainingSeconds] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [micGain, setMicGainState] = useState(1);
  const [analyser, setAnalyser] = useState<AnalyserNode | null>(null);

  const wsRef = useRef<WebSocket | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const ctxRef = useRef<AudioContext | null>(null);
  const micGainNodeRef = useRef<GainNode | null>(null);
  const micGainRef = useRef(1);
  const timerRef = useRef<number | null>(null);

  const cleanupMedia = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
    wsRef.current?.close();
    wsRef.current = null;
    streamRef.current?.getTracks().forEach((t) => t.stop());
    streamRef.current = null;
    micGainNodeRef.current = null;
    void ctxRef.current?.close();
    ctxRef.current = null;
    setIsOnMic(false);
    setRemainingSeconds(0);
    setAnalyser(null);
  }, []);

  const releaseAndStop = useCallback(async () => {
    cleanupMedia();
    try {
      await radioApi.releaseMic(roomSlug);
    } catch {
      // ignore release errors
    }
  }, [cleanupMedia, roomSlug]);

  const acquireAndStart = useCallback(async () => {
    setError(null);
    let leaseAcquired = false;
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: true,
          noiseSuppression: true,
          autoGainControl: true,
          channelCount: 1,
        },
      });
      streamRef.current = stream;

      const lease = await radioApi.acquireMic(roomSlug);
      leaseAcquired = true;

      const ctx = new AudioContext({ sampleRate: 48000, latencyHint: 'interactive' });
      ctxRef.current = ctx;
      if (ctx.state !== 'running') {
        await ctx.resume();
      }
      const blobUrl = URL.createObjectURL(
        new Blob([DOWN16K_WORKLET], { type: 'application/javascript' }),
      );
      try {
        await ctx.audioWorklet.addModule(blobUrl);
      } finally {
        URL.revokeObjectURL(blobUrl);
      }

      const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const ws = new WebSocket(
        `${protocol}//${window.location.host}/ws/media/rooms/${encodeURIComponent(roomSlug)}/mic?token=${encodeURIComponent(lease.mic_lease_token)}`,
      );
      wsRef.current = ws;

      const workletNode = new AudioWorkletNode(ctx, 'down16k');
      workletNode.port.onmessage = (evt: MessageEvent<ArrayBuffer>) => {
        if (ws.readyState === WebSocket.OPEN) {
          ws.send(evt.data);
        }
      };
      const micGainNode = ctx.createGain();
      micGainNode.gain.value = micGainRef.current;
      micGainNodeRef.current = micGainNode;
      const source = ctx.createMediaStreamSource(stream);
      source.connect(micGainNode);
      micGainNode.connect(workletNode);

      // A local-only tap drives the voice field on screen; it never returns to
      // the speakers, so the listener does not hear their own microphone loop.
      const inputAnalyser = ctx.createAnalyser();
      inputAnalyser.fftSize = 256;
      inputAnalyser.smoothingTimeConstant = 0.82;
      source.connect(inputAnalyser);
      setAnalyser(inputAnalyser);

      const expiresMs = new Date(lease.expires_at).getTime();
      setIsOnMic(true);
      setRemainingSeconds(Math.max(0, Math.ceil((expiresMs - Date.now()) / 1000)));

      timerRef.current = window.setInterval(() => {
        const rem = Math.max(0, Math.ceil((expiresMs - Date.now()) / 1000));
        setRemainingSeconds(rem);
        if (rem <= 0) {
          void releaseAndStop();
        }
      }, 1000);

      ws.onclose = () => {
        cleanupMedia();
      };
    } catch (err) {
      cleanupMedia();
      if (leaseAcquired) {
        void radioApi.releaseMic(roomSlug).catch(() => {});
      }
      if (err instanceof DOMException && err.name === 'NotAllowedError') {
        setError(t('请先允许浏览器使用麦克风，再试一次连麦'));
      } else {
        setError(err instanceof Error && err.message ? err.message : t('连麦没连上，请检查麦克风后重试'));
      }
    }
  }, [cleanupMedia, releaseAndStop, roomSlug, t]);

  useEffect(() => cleanupMedia, [cleanupMedia]);

  const setMicGain = useCallback((gain: number) => {
    const clamped = Math.max(0, Math.min(2, gain));
    micGainRef.current = clamped;
    setMicGainState(clamped);
    if (micGainNodeRef.current) {
      micGainNodeRef.current.gain.value = clamped;
    }
  }, []);

  return {
    isOnMic,
    remainingSeconds,
    error,
    micGain,
    analyser,
    setMicGain,
    acquireAndStart,
    releaseAndStop,
  };
}
