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

export interface RadioAudioOptions {
  /** Auto-tuning is opt-in for surfaces that open on a quiet welcome screen. */
  autoStart?: boolean;
}

const SOURCE_SAMPLE_RATE = 48000;

/**
 * Continuous ring-buffer AudioWorklet processor.
 *
 * Eliminates the 50 Hz boundary tremolo / resampler edge ringing caused by
 * scheduling 50 individual 20 ms AudioBufferSourceNodes per second.
 */
const WORKLET_PROCESSOR_CODE = `
class PcmStreamPlayerProcessor extends AudioWorkletProcessor {
  constructor() {
    super();
    this.sourceRate = ${SOURCE_SAMPLE_RATE};
    this.ratio = this.sourceRate / sampleRate;
    this.capacity = this.sourceRate * 3; // 3 seconds ring buffer
    this.ring = new Float32Array(this.capacity);
    this.writePos = 0;
    this.readPos = 0;
    this.buffered = 0;
    this.frac = 0;
    this.prebufferSamples = Math.round(this.sourceRate * 0.16); // 160 ms jitter buffer
    this.maxBufferSamples = Math.round(this.sourceRate * 0.65); // trim if > 650 ms behind
    this.targetAfterTrim = Math.round(this.sourceRate * 0.18);
    this.playing = false;
    this.fadeGain = 0;

    this.port.onmessage = (event) => {
      const msg = event.data;
      if (!msg) return;
      if (msg.type === 'reset') {
        this.writePos = 0;
        this.readPos = 0;
        this.buffered = 0;
        this.frac = 0;
        this.playing = false;
        this.fadeGain = 0;
        return;
      }
      if (msg.type === 'pcm' && msg.samples) {
        const samples = msg.samples;
        const len = samples.length;
        for (let i = 0; i < len; i++) {
          this.ring[this.writePos] = samples[i];
          this.writePos++;
          if (this.writePos >= this.capacity) this.writePos = 0;
        }
        this.buffered += len;
        if (this.buffered > this.maxBufferSamples) {
          const drop = this.buffered - this.targetAfterTrim;
          this.readPos = (this.readPos + drop) % this.capacity;
          this.buffered -= drop;
          this.frac = 0;
        }
      }
    };
  }

  process(_inputs, outputs) {
    const out = outputs[0]?.[0];
    if (!out) return true;

    if (!this.playing) {
      if (this.buffered >= this.prebufferSamples) {
        this.playing = true;
        this.fadeGain = 0;
      } else {
        out.fill(0);
        return true;
      }
    }

    const fadeStep = 1 / 240; // ~5 ms smooth fade-in to prevent clicks

    if (Math.abs(this.ratio - 1.0) < 1e-6) {
      // Fast 1:1 path (48 kHz AudioContext)
      for (let i = 0; i < out.length; i++) {
        if (this.buffered <= 0) {
          this.playing = false;
          out.fill(0, i);
          break;
        }
        let s = this.ring[this.readPos];
        this.readPos++;
        if (this.readPos >= this.capacity) this.readPos = 0;
        this.buffered--;
        if (this.fadeGain < 1) {
          this.fadeGain = Math.min(1, this.fadeGain + fadeStep);
          s *= this.fadeGain;
        }
        out[i] = s;
      }
    } else {
      // Continuous linear resampling path for 44.1 kHz / 96 kHz hardware DACs
      for (let i = 0; i < out.length; i++) {
        if (this.buffered < 2) {
          this.playing = false;
          out.fill(0, i);
          break;
        }
        const idx0 = this.readPos;
        const idx1 = idx0 + 1 >= this.capacity ? 0 : idx0 + 1;
        let s = this.ring[idx0] + (this.ring[idx1] - this.ring[idx0]) * this.frac;
        if (this.fadeGain < 1) {
          this.fadeGain = Math.min(1, this.fadeGain + fadeStep);
          s *= this.fadeGain;
        }
        out[i] = s;

        this.frac += this.ratio;
        const advance = Math.floor(this.frac);
        if (advance > 0) {
          this.frac -= advance;
          const step = Math.min(advance, this.buffered);
          this.readPos = (this.readPos + step) % this.capacity;
          this.buffered -= step;
        }
      }
    }

    return true;
  }
}

registerProcessor('pcm-stream-player', PcmStreamPlayerProcessor);
`;

export function useRadioAudio(
  roomSlug: string,
  { autoStart = true }: RadioAudioOptions = {},
): RadioAudioController {
  const [isListening, setIsListening] = useState(false);
  const [needsUnlock, setNeedsUnlock] = useState(false);
  const [volume, setVolumeState] = useState(0.85);
  const [muted, setMuted] = useState(false);
  const [analyser, setAnalyser] = useState<AnalyserNode | null>(null);

  const volumeRef = useRef(volume);
  const mutedRef = useRef(muted);
  volumeRef.current = volume;
  mutedRef.current = muted;

  const ctxRef = useRef<AudioContext | null>(null);
  const gainRef = useRef<GainNode | null>(null);
  const workletRef = useRef<AudioWorkletNode | null>(null);
  const workletInitRef = useRef<Promise<void> | null>(null);
  const wsRef = useRef<WebSocket | null>(null);
  const shouldListenRef = useRef<boolean>(false);
  const retryTimerRef = useRef<number | null>(null);
  const sessionGenRef = useRef<number>(0);

  // Fallback state when AudioWorklet is unavailable (e.g. non-secure HTTP remote origin)
  const fallbackNextTimeRef = useRef<number>(0);
  const fallbackPendingRef = useRef<Float32Array[]>([]);
  const fallbackPendingSamplesRef = useRef<number>(0);

  const clearRetry = () => {
    if (retryTimerRef.current !== null) {
      window.clearTimeout(retryTimerRef.current);
      retryTimerRef.current = null;
    }
  };

  const teardownAudio = useCallback(() => {
    sessionGenRef.current += 1;
    shouldListenRef.current = false;
    clearRetry();
    if (wsRef.current) {
      wsRef.current.onclose = null;
      wsRef.current.onmessage = null;
      wsRef.current.close();
      wsRef.current = null;
    }
    workletRef.current?.disconnect();
    workletRef.current = null;
    workletInitRef.current = null;
    fallbackPendingRef.current = [];
    fallbackPendingSamplesRef.current = 0;
    void ctxRef.current?.close();
    ctxRef.current = null;
    gainRef.current = null;
    setAnalyser(null);
    setIsListening(false);
    setNeedsUnlock(false);
  }, []);

  const stopListening = useCallback(() => {
    teardownAudio();
  }, [teardownAudio]);

  const flushFallbackChunk = useCallback(() => {
    const ctx = ctxRef.current;
    const gain = gainRef.current;
    const total = fallbackPendingSamplesRef.current;
    if (!ctx || !gain || total === 0) return;

    const merged = new Float32Array(total);
    let offset = 0;
    for (const chunk of fallbackPendingRef.current) {
      merged.set(chunk, offset);
      offset += chunk.length;
    }
    fallbackPendingRef.current = [];
    fallbackPendingSamplesRef.current = 0;

    const buffer = ctx.createBuffer(1, merged.length, SOURCE_SAMPLE_RATE);
    buffer.copyToChannel(merged, 0);
    const src = ctx.createBufferSource();
    src.buffer = buffer;
    src.connect(gain);

    const now = ctx.currentTime;
    if (fallbackNextTimeRef.current < now + 0.02) {
      fallbackNextTimeRef.current = now + 0.16;
    } else if (fallbackNextTimeRef.current > now + 0.65) {
      // Drop this chunk instead of rewinding nextTimeRef over already-playing audio
      return;
    }
    src.start(fallbackNextTimeRef.current);
    fallbackNextTimeRef.current += buffer.duration;
  }, []);

  const openStream = useCallback(
    (gen: number) => {
      if (!shouldListenRef.current || sessionGenRef.current !== gen || !ctxRef.current) return;

      // Ensure at most one WebSocket is open at any time
      if (wsRef.current) {
        wsRef.current.onclose = null;
        wsRef.current.onmessage = null;
        wsRef.current.close();
        wsRef.current = null;
      }

      const protocol = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
      const ws = new WebSocket(
        `${protocol}//${window.location.host}/ws/media/rooms/${encodeURIComponent(roomSlug)}/listen`,
      );
      ws.binaryType = 'arraybuffer';
      workletRef.current?.port.postMessage({ type: 'reset' });
      fallbackPendingRef.current = [];
      fallbackPendingSamplesRef.current = 0;
      fallbackNextTimeRef.current = ctxRef.current.currentTime + 0.16;

      ws.onmessage = (evt) => {
        if (sessionGenRef.current !== gen) return;
        const ctx = ctxRef.current;
        if (!ctx || !(evt.data instanceof ArrayBuffer)) return;
        if (ctx.state !== 'running') return;

        const pcm16 = new Int16Array(evt.data);
        if (pcm16.length === 0) return;

        const float32 = new Float32Array(pcm16.length);
        for (let i = 0; i < pcm16.length; i += 1) {
          float32[i] = pcm16[i] / 32768;
        }

        const worklet = workletRef.current;
        if (worklet) {
          worklet.port.postMessage({ type: 'pcm', samples: float32 }, [float32.buffer]);
        } else {
          // Coalesce into ~100 ms blocks (4800 samples) to reduce chunk boundaries
          fallbackPendingRef.current.push(float32);
          fallbackPendingSamplesRef.current += float32.length;
          if (fallbackPendingSamplesRef.current >= 4800) {
            flushFallbackChunk();
          }
        }
      };

      ws.onclose = () => {
        if (!shouldListenRef.current || sessionGenRef.current !== gen) {
          return;
        }
        clearRetry();
        retryTimerRef.current = window.setTimeout(() => {
          openStream(gen);
        }, 1500);
      };

      wsRef.current = ws;
    },
    [flushFallbackChunk, roomSlug],
  );

  const startListening = useCallback(async () => {
    const gen = ctxRef.current ? sessionGenRef.current : ++sessionGenRef.current;

    if (!ctxRef.current) {
      const ctx = new AudioContext({ sampleRate: SOURCE_SAMPLE_RATE, latencyHint: 'playback' });
      const gain = ctx.createGain();
      gain.gain.value = mutedRef.current ? 0 : volumeRef.current;
      const node = ctx.createAnalyser();
      node.fftSize = 256;
      node.smoothingTimeConstant = 0.78;
      gain.connect(node);
      node.connect(ctx.destination);

      ctxRef.current = ctx;
      gainRef.current = gain;
      setAnalyser(node);

      if (ctx.audioWorklet) {
        workletInitRef.current = (async () => {
          try {
            const blob = new Blob([WORKLET_PROCESSOR_CODE], { type: 'application/javascript' });
            const url = URL.createObjectURL(blob);
            try {
              await ctx.audioWorklet.addModule(url);
            } finally {
              URL.revokeObjectURL(url);
            }
            if (sessionGenRef.current !== gen || ctxRef.current !== ctx) return;
            const worklet = new AudioWorkletNode(ctx, 'pcm-stream-player', {
              numberOfInputs: 0,
              numberOfOutputs: 1,
              outputChannelCount: [1],
            });
            worklet.connect(gain);
            workletRef.current = worklet;
          } catch {
            // Fall back to coalesced AudioBufferSourceNode playback
            if (sessionGenRef.current === gen && ctxRef.current === ctx) {
              workletRef.current = null;
            }
          }
        })();
      }
    }

    // A second call can arrive while the worklet module is still loading (for
    // example the user clicks the unlock button during mount). Wait for the same
    // initialization instead of opening the stream against the fallback path and
    // then starting the worklet on top of it.
    if (workletInitRef.current) {
      await workletInitRef.current;
    }

    if (sessionGenRef.current !== gen || !ctxRef.current) return;

    if (ctxRef.current.state !== 'running') {
      try {
        await ctxRef.current.resume();
      } catch {
        // Browser autoplay policy blocked audio until user gesture
      }
    }

    if (sessionGenRef.current !== gen || !ctxRef.current) return;

    if (!shouldListenRef.current) {
      shouldListenRef.current = true;
      openStream(gen);
    }

    const running = ctxRef.current.state === 'running';
    setIsListening(running);
    setNeedsUnlock(!running);
  }, [openStream]);

  // The welcome state keeps the frequency silent until the listener explicitly
  // turns the dial. Existing callers can still opt into the previous auto-start.
  // When autoStart is on, a room switch also tears down and re-tunes the stream.
  useEffect(() => {
    if (autoStart) void startListening();
    return () => {
      teardownAudio();
    };
  }, [autoStart, startListening, teardownAudio]);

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

  const setVolume = useCallback((v: number) => {
    const clamped = Math.max(0, Math.min(1, v));
    setVolumeState(clamped);
    if (gainRef.current && !mutedRef.current) {
      gainRef.current.gain.value = clamped;
    }
  }, []);

  const toggleMute = useCallback(() => {
    setMuted((prev) => {
      const next = !prev;
      if (gainRef.current) {
        gainRef.current.gain.value = next ? 0 : volumeRef.current;
      }
      return next;
    });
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
