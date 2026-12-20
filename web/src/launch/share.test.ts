import { describe, expect, it, vi } from 'vitest';
import { buildTrackShareUrl, copyTextToClipboard, isTrackUuid, parseShareTrackParam, shareTrackLink } from './share';

const ID = '11111111-1111-4111-8111-111111111111';

describe('share URL helpers', () => {
  it('builds origin + /?track= + uuid and normalizes trailing slashes', () => {
    expect(buildTrackShareUrl('https://radio.lodejs.org', ID)).toBe(`https://radio.lodejs.org/?track=${ID}`);
    expect(buildTrackShareUrl('https://radio.lodejs.org/', ID)).toBe(`https://radio.lodejs.org/?track=${ID}`);
    expect(buildTrackShareUrl('http://127.0.0.1:3320', ID)).toBe(`http://127.0.0.1:3320/?track=${ID}`);
  });

  it('reads the ?track= parameter and validates UUIDs', () => {
    expect(parseShareTrackParam(`?track=${ID}`)).toBe(ID);
    expect(parseShareTrackParam(`?track=${ID.toUpperCase()}`)).toBe(ID);
    expect(buildTrackShareUrl('https://radio.lodejs.org', ID.toUpperCase())).toBe(`https://radio.lodejs.org/?track=${ID}`);
    expect(parseShareTrackParam('?track=%20')).toBeNull();
    expect(parseShareTrackParam('?debug=1')).toBeNull();
    expect(isTrackUuid(ID)).toBe(true);
    expect(isTrackUuid('not-a-uuid')).toBe(false);
    expect(isTrackUuid(` ${ID} `)).toBe(false);
  });
});

describe('shareTrackLink', () => {
  it('uses the native share sheet when present', async () => {
    const share = vi.fn(async () => {});
    const copy = vi.fn(async () => true);
    const outcome = await shareTrackLink({ title: 'Quiet Train', url: 'https://radio.test/?track=1', navigator: { share }, copy });
    expect(outcome).toBe('shared');
    expect(share).toHaveBeenCalledWith(expect.objectContaining({ url: 'https://radio.test/?track=1' }));
    expect(copy).not.toHaveBeenCalled();
  });

  it('treats a dismissed share sheet as cancelled without copying', async () => {
    const share = vi.fn(async () => { throw Object.assign(new Error('dismissed'), { name: 'AbortError' }); });
    const copy = vi.fn(async () => true);
    const outcome = await shareTrackLink({ title: 'Quiet Train', url: 'https://radio.test/?track=1', navigator: { share }, copy });
    expect(outcome).toBe('cancelled');
    expect(copy).not.toHaveBeenCalled();
  });

  it('falls back to copy when share fails or is unavailable', async () => {
    const share = vi.fn(async () => { throw new Error('not supported'); });
    const copy = vi.fn(async () => true);
    await expect(shareTrackLink({ title: 'Quiet Train', url: 'https://radio.test/?track=1', navigator: { share }, copy })).resolves.toBe('copied');
    expect(copy).toHaveBeenCalledWith('https://radio.test/?track=1');

    const clipboard = { writeText: vi.fn(async () => {}) };
    const noShareNavigator = { clipboard };
    await expect(shareTrackLink({ title: 'Quiet Train', url: 'https://radio.test/?track=1', navigator: noShareNavigator })).resolves.toBe('copied');
    expect(clipboard.writeText).toHaveBeenCalledWith('https://radio.test/?track=1');

    const failingCopy = vi.fn(async () => false);
    await expect(shareTrackLink({ title: 'Quiet Train', url: 'https://radio.test/?track=1', navigator: {}, copy: failingCopy })).resolves.toBe('failed');
  });

  it('reports clipboard failure after the legacy path is unavailable', async () => {
    const failingClipboard = { writeText: vi.fn(async () => { throw new Error('denied'); }) };
    await expect(copyTextToClipboard('https://radio.test/?track=1', { clipboard: failingClipboard })).resolves.toBe(false);
  });
});
