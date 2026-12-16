import {
  computeQueueEtas,
  computeSpecHash,
  updateThroughputEwma,
} from './domain.types';

describe('domain pure calculations', () => {
  it('computes stable SHA-256 spec_hash with normalization and 15s duration bucketing', () => {
    const h1 = computeSpecHash({
      stationId: 'st-1',
      prompt: '  雨夜城市民谣   女声 ',
      vocalStyle: 'Female Soft',
      language: 'ZH',
      targetDurationSec: 58,
    });
    const h2 = computeSpecHash({
      stationId: 'st-1',
      prompt: '雨夜城市民谣 女声',
      vocalStyle: 'female soft',
      language: 'zh',
      targetDurationSec: 62,
    });
    expect(h1).toHaveLength(64);
    expect(h1).toBe(h2);
  });

  it('updates throughput ratio with EWMA (0.7 old + 0.3 actual)', () => {
    const next = updateThroughputEwma(2.0, 60, 20); // actual = 3.0x
    expect(next).toBe(2.3);
  });

  it('computes cumulative ETAs across queued songs with overhead', () => {
    const etas = computeQueueEtas({
      runningRemainingSec: 15,
      throughputRatio: 2.0,
      overheadSec: 5,
      queuedDurationsSec: [60, 90],
    });
    // 1st: 15 + (60/2 + 5) = 50
    // 2nd: 50 + (90/2 + 5) = 100
    expect(etas).toEqual([50, 100]);
  });
});
