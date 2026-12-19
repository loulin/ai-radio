import { useEffect, useRef } from 'react';

interface SignalWaveProps {
  analyser: AnalyserNode | null;
  active: boolean;
  variant?: 'broadcast' | 'voice';
  className?: string;
}

const SAMPLE_COUNT = 220;
const BAND_COUNT = 48;

function readBand(levels: Float32Array, position: number): number {
  const index = Math.max(0, Math.min(BAND_COUNT - 1, position * (BAND_COUNT - 1)));
  const left = Math.floor(index);
  const right = Math.min(BAND_COUNT - 1, left + 1);
  const mix = index - left;
  return levels[left] * (1 - mix) + levels[right] * mix;
}

/**
 * The only recurring motion in Midnight FM: a single live signal line.
 * Real frequency data shapes the envelope; a quiet, deterministic current
 * keeps the line breathing when the room is between sounds.
 */
export function SignalWave({
  analyser,
  active,
  variant = 'broadcast',
  className = '',
}: SignalWaveProps) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const levels = new Float32Array(BAND_COUNT).fill(0.08);
    const frequencyData = analyser ? new Uint8Array(analyser.frequencyBinCount) : null;
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    let frame = 0;
    let mounted = true;

    const resize = (): number => {
      const rect = canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2.5);
      const width = Math.max(280, Math.round(rect.width * dpr));
      const height = Math.max(96, Math.round(rect.height * dpr));
      if (canvas.width !== width || canvas.height !== height) {
        canvas.width = width;
        canvas.height = height;
      }
      return dpr;
    };

    const draw = (now: number) => {
      if (!mounted) return;
      const dpr = resize();
      const width = canvas.width;
      const height = canvas.height;
      const time = reduceMotion ? 0 : now / 1000;
      ctx.clearRect(0, 0, width, height);

      if (analyser && frequencyData && active) {
        analyser.getByteFrequencyData(frequencyData);
      }

      for (let i = 0; i < BAND_COUNT; i += 1) {
        let target: number;
        if (active && analyser && frequencyData) {
          // Low and mid frequencies carry the warmth; the top octave is held
          // back so the line never turns into a bright, technical equaliser.
          const sourceIndex = Math.min(
            frequencyData.length - 1,
            Math.floor(Math.pow(i / (BAND_COUNT - 1), 1.55) * frequencyData.length * 0.68),
          );
          const shaped = Math.pow(frequencyData[sourceIndex] / 255, 1.18);
          target = variant === 'voice' ? shaped : 0.22 + shaped * 0.78;
        } else if (active) {
          target =
            variant === 'voice'
              ? 0.06 + 0.035 * Math.sin(i * 0.71 + time * 0.8)
              : 0.22 + 0.065 * Math.sin(i * 0.71 + time * 0.8);
        } else {
          target = 0.035;
        }
        levels[i] += (target - levels[i]) * (active ? 0.12 : 0.08);
      }

      const center = height * 0.52;
      const reach = height * (variant === 'voice' ? 0.42 : 0.39);
      const upper: number[] = [];
      const lower: number[] = [];

      let meanLevel = 0;
      let peakLevel = 0;
      for (const level of levels) {
        meanLevel += level;
        peakLevel = Math.max(peakLevel, level);
      }
      meanLevel /= BAND_COUNT;
      // A voice usually sits in the low bins, so let its overall presence shape
      // the whole line while spectral detail adds movement along it. Without
      // this, one loud syllable becomes a single heavy lobe at the left edge.
      const overallLevel = Math.min(1, meanLevel + (peakLevel - meanLevel) * 0.55);

      for (let i = 0; i < SAMPLE_COUNT; i += 1) {
        const u = i / (SAMPLE_COUNT - 1);
        const taper = Math.pow(Math.max(0, Math.sin(Math.PI * u)), 0.78);
        const localDetail = (readBand(levels, u) - meanLevel) * 0.55;
        const energy = Math.max(0, Math.min(1, overallLevel + localDetail));
        const drift = 0.058 * Math.sin(u * 8.8 + time * 0.42);
        const breath = 1 + 0.08 * Math.sin(u * 5.1 - time * 0.55);
        const base = variant === 'voice' ? 0.1 : 0.25;
        const envelope = taper * (base + energy * 0.86 + drift) * breath;
        const waveShape =
          Math.sin(u * Math.PI * 17 + time * 1.08) * 0.61 +
          Math.sin(u * Math.PI * 29 - time * 0.66 + 1.2) * 0.26 +
          Math.sin(u * Math.PI * 7 + time * 0.3) * 0.13;
        const asymmetry = 0.077 * Math.sin(u * 13 + time * 0.9);
        const amplitude = reach * Math.max(0, envelope) * (0.7 + waveShape * 0.28);
        upper.push(center - amplitude * (1 + asymmetry));
        lower.push(center + amplitude * (0.9 - asymmetry * 0.35));
      }

      const wash = ctx.createLinearGradient(0, 0, width, 0);
      wash.addColorStop(0, 'rgba(196, 122, 85, 0)');
      wash.addColorStop(0.18, 'rgba(196, 122, 85, 0.11)');
      wash.addColorStop(0.5, 'rgba(233, 225, 211, 0.075)');
      wash.addColorStop(0.84, 'rgba(196, 122, 85, 0.1)');
      wash.addColorStop(1, 'rgba(196, 122, 85, 0)');

      ctx.beginPath();
      upper.forEach((point, index) => {
        if (index === 0) ctx.moveTo((index / (SAMPLE_COUNT - 1)) * width, point);
        else ctx.lineTo((index / (SAMPLE_COUNT - 1)) * width, point);
      });
      for (let i = SAMPLE_COUNT - 1; i >= 0; i -= 1) {
        ctx.lineTo((i / (SAMPLE_COUNT - 1)) * width, lower[i]);
      }
      ctx.closePath();
      ctx.fillStyle = wash;
      ctx.fill();

      const signal = ctx.createLinearGradient(0, 0, width, 0);
      signal.addColorStop(0, 'rgba(196, 122, 85, 0)');
      signal.addColorStop(0.17, 'rgba(196, 122, 85, 0.56)');
      signal.addColorStop(0.5, variant === 'voice' ? 'rgba(233, 225, 211, 0.96)' : 'rgba(233, 225, 211, 0.9)');
      signal.addColorStop(0.86, 'rgba(196, 122, 85, 0.68)');
      signal.addColorStop(1, 'rgba(196, 122, 85, 0)');

      ctx.lineJoin = 'round';
      ctx.lineCap = 'round';
      ctx.strokeStyle = signal;
      ctx.lineWidth = (variant === 'voice' ? 1.7 : 1.4) * dpr;
      ctx.beginPath();
      upper.forEach((point, index) => {
        const x = (index / (SAMPLE_COUNT - 1)) * width;
        if (index === 0) ctx.moveTo(x, point);
        else ctx.lineTo(x, point);
      });
      ctx.stroke();

      const ghost = ctx.createLinearGradient(0, 0, width, 0);
      ghost.addColorStop(0, 'rgba(233, 225, 211, 0)');
      ghost.addColorStop(0.25, 'rgba(233, 225, 211, 0.23)');
      ghost.addColorStop(0.62, 'rgba(233, 225, 211, 0.13)');
      ghost.addColorStop(1, 'rgba(233, 225, 211, 0)');
      ctx.strokeStyle = ghost;
      ctx.lineWidth = 1 * dpr;
      ctx.beginPath();
      lower.forEach((point, index) => {
        const x = (index / (SAMPLE_COUNT - 1)) * width;
        if (index === 0) ctx.moveTo(x, point);
        else ctx.lineTo(x, point);
      });
      ctx.stroke();

      if (!reduceMotion) frame = window.requestAnimationFrame(draw);
    };

    const observer = new ResizeObserver(() => {
      if (reduceMotion) draw(performance.now());
    });
    observer.observe(canvas);
    frame = window.requestAnimationFrame(draw);

    return () => {
      mounted = false;
      window.cancelAnimationFrame(frame);
      observer.disconnect();
    };
  }, [active, analyser, variant]);

  return (
    <canvas
      ref={canvasRef}
      className={`signal-wave ${className}`.trim()}
      aria-hidden="true"
      role="presentation"
    />
  );
}
