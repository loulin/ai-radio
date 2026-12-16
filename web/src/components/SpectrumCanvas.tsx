import { useEffect, useRef } from 'react';

interface SpectrumCanvasProps {
  analyser: AnalyserNode | null;
  active: boolean;
}

export function SpectrumCanvas({ analyser, active }: SpectrumCanvasProps) {
  const canvasRef = useRef<HTMLCanvasElement | null>(null);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) return;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;

    const bars = 44;
    const smoothed = new Float32Array(bars).fill(0.08);
    const data = analyser ? new Uint8Array(analyser.frequencyBinCount) : null;
    let rafId = 0;

    const syncSize = () => {
      const rect = canvas.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const targetW = Math.max(240, Math.round(rect.width * dpr));
      const targetH = Math.max(64, Math.round(rect.height * dpr));
      if (canvas.width !== targetW || canvas.height !== targetH) {
        canvas.width = targetW;
        canvas.height = targetH;
      }
      return dpr;
    };

    const draw = (time: number) => {
      const dpr = syncSize();
      const { width, height } = canvas;
      ctx.clearRect(0, 0, width, height);

      const gap = 5 * dpr;
      const barWidth = Math.max(2 * dpr, (width - gap * (bars - 1)) / bars);
      const centerY = height * 0.56;

      if (analyser && data && active) {
        analyser.getByteFrequencyData(data);
      }

      const grad = ctx.createLinearGradient(0, 0, width, 0);
      grad.addColorStop(0, '#60a5fa');
      grad.addColorStop(0.5, '#38bdf8');
      grad.addColorStop(1, '#818cf8');

      for (let i = 0; i < bars; i += 1) {
        const norm = i / (bars - 1);
        const arch = 0.55 + 0.45 * Math.sin(norm * Math.PI);

        let target: number;
        if (analyser && data && active) {
          const bin = Math.min(data.length - 1, Math.floor(norm * data.length * 0.68));
          target = Math.max(0.08, (data[bin] / 255) * arch);
        } else if (active) {
          const wave1 = Math.sin(time / 420 + i * 0.34);
          const wave2 = Math.cos(time / 680 - i * 0.21);
          target = (0.2 + 0.14 * wave1 + 0.08 * wave2) * arch;
        } else {
          const breath = 0.09 + 0.045 * Math.sin(time / 950 + i * 0.28);
          target = breath * arch;
        }

        smoothed[i] += (target - smoothed[i]) * 0.18;

        const barHeight = Math.max(5 * dpr, smoothed[i] * (height * 0.82));
        const x = i * (barWidth + gap);
        const y = centerY - barHeight * 0.55;

        ctx.fillStyle = grad;
        ctx.globalAlpha = active ? 0.88 : 0.45;
        ctx.beginPath();
        ctx.roundRect(x, y, barWidth, barHeight, barWidth / 2);
        ctx.fill();
      }

      ctx.globalAlpha = 1;
      rafId = window.requestAnimationFrame(draw);
    };

    rafId = window.requestAnimationFrame(draw);
    return () => window.cancelAnimationFrame(rafId);
  }, [analyser, active]);

  return <canvas ref={canvasRef} className="spectrum-canvas" />;
}
