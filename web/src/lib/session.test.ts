import { describe, expect, it } from 'vitest';
import { formatDuration, getClientSessionId } from './session';

describe('session helpers', () => {
  it('persists a stable UUID client session id across calls', () => {
    const first = getClientSessionId();
    const second = getClientSessionId();
    expect(first).toBeTruthy();
    expect(second).toBe(first);
  });

  it('formats durations cleanly', () => {
    expect(formatDuration(0)).toBe('0:00');
    expect(formatDuration(130)).toBe('2:10');
    expect(formatDuration(null)).toBe('--:--');
  });
});
