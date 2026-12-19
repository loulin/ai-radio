import { describe, expect, it } from 'vitest';
import { displayTrackTitle } from './trackTitle';

describe('displayTrackTitle', () => {
  it('prefers the generated short title over the full caption prompt', () => {
    expect(
      displayTrackTitle({
        title: '拨正那面镜面',
        caption: '温暖复古爵士流行，咖啡馆窗边的松弛午后节奏（木质温暖编曲 #15:01）',
      }),
    ).toBe('拨正那面镜面');
  });

  it('never falls back to caption when title is present but whitespace', () => {
    expect(displayTrackTitle({ title: '  ', caption: 'legacy prompt' })).toBe('legacy prompt');
    expect(displayTrackTitle({ title: null, caption: '  ' })).toBe('');
  });
});
