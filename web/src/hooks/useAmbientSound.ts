import { useEffect, useRef } from 'react';
import type { AmbientSoundPreset } from '../types/radio';

interface AmbientNodes {
  ctx: AudioContext;
  source: AudioBufferSourceNode;
  masterGain: GainNode;
  lfo?: OscillatorNode;
}

function createNoiseBuffer(ctx: AudioContext, seconds: number, color: 'white' | 'pink' | 'brown'): AudioBuffer {
  const length = Math.floor(ctx.sampleRate * seconds);
  const buffer = ctx.createBuffer(1, length, ctx.sampleRate);
  const data = buffer.getChannelData(0);

  if (color === 'white') {
    for (let i = 0; i < length; i++) {
      data[i] = (Math.random() * 2 - 1) * 0.35;
    }
    return buffer;
  }

  if (color === 'pink') {
    let b0 = 0;
    let b1 = 0;
    let b2 = 0;
    let b3 = 0;
    let b4 = 0;
    let b5 = 0;
    let b6 = 0;
    for (let i = 0; i < length; i++) {
      const white = Math.random() * 2 - 1;
      b0 = 0.99886 * b0 + white * 0.0555179;
      b1 = 0.99332 * b1 + white * 0.0750759;
      b2 = 0.96900 * b2 + white * 0.1538520;
      b3 = 0.86650 * b3 + white * 0.3104856;
      b4 = 0.55000 * b4 + white * 0.5329522;
      b5 = -0.7616 * b5 - white * 0.0168980;
      data[i] = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362) * 0.06;
      b6 = white * 0.115926;
    }
    return buffer;
  }

  // Brown noise for deep rumble (train / cozy cafe bed)
  let lastOut = 0;
  for (let i = 0; i < length; i++) {
    const white = Math.random() * 2 - 1;
    lastOut = (lastOut + 0.02 * white) / 1.02;
    data[i] = lastOut * 2.4;
  }
  return buffer;
}

/**
 * Zero-server-cost procedural ambient sound layer using Web Audio API.
 * Runs locally in the browser only when a private room has an active preset.
 */
export function useAmbientSound(
  preset: AmbientSoundPreset,
  volume: number,
  active: boolean,
): void {
  const nodesRef = useRef<AmbientNodes | null>(null);

  useEffect(() => {
    const teardown = () => {
      const current = nodesRef.current;
      nodesRef.current = null;
      if (!current) return;
      try {
        current.lfo?.stop();
        current.source.stop();
      } catch {
        // ignore already stopped
      }
      void current.ctx.close().catch(() => undefined);
    };

    if (!active || preset === 'none') {
      teardown();
      return;
    }

    const AudioCtx = window.AudioContext || (window as unknown as { webkitAudioContext: typeof AudioContext }).webkitAudioContext;
    if (!AudioCtx) return;

    const ctx = new AudioCtx();
    const color = preset === 'train' ? 'brown' : preset === 'white_noise' ? 'white' : 'pink';
    const source = ctx.createBufferSource();
    source.buffer = createNoiseBuffer(ctx, 4, color);
    source.loop = true;

    const filter = ctx.createBiquadFilter();
    const masterGain = ctx.createGain();
    const targetGain = Math.max(0, Math.min(1, volume)) * 0.28;
    masterGain.gain.setValueAtTime(0.0001, ctx.currentTime);
    masterGain.gain.exponentialRampToValueAtTime(Math.max(0.0001, targetGain), ctx.currentTime + 0.4);

    let lfo: OscillatorNode | undefined;
    if (preset === 'rain') {
      filter.type = 'bandpass';
      filter.frequency.value = 1150;
      filter.Q.value = 0.65;
    } else if (preset === 'cafe') {
      filter.type = 'lowpass';
      filter.frequency.value = 650;
      filter.Q.value = 0.8;
    } else if (preset === 'train') {
      filter.type = 'lowpass';
      filter.frequency.value = 260;
      filter.Q.value = 1.2;
      lfo = ctx.createOscillator();
      const lfoGain = ctx.createGain();
      lfo.frequency.value = 1.8;
      lfoGain.gain.value = 45;
      lfo.connect(lfoGain);
      lfoGain.connect(filter.frequency);
      lfo.start();
    } else {
      filter.type = 'lowpass';
      filter.frequency.value = 2200;
      filter.Q.value = 0.5;
    }

    source.connect(filter);
    filter.connect(masterGain);
    masterGain.connect(ctx.destination);
    source.start();

    nodesRef.current = { ctx, source, masterGain, lfo };
    return teardown;
  }, [active, preset]);

  useEffect(() => {
    const current = nodesRef.current;
    if (!current) return;
    const targetGain = Math.max(0, Math.min(1, volume)) * 0.28;
    current.masterGain.gain.setTargetAtTime(targetGain, current.ctx.currentTime, 0.12);
  }, [volume]);
}
