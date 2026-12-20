import { applyContentFilter, containsDisallowedContent, normalizeFilterText } from './content-filter';
import { parseLaunchRequest, parseReportPayload, parseSongRequestPayload } from './launch-validation';

describe('content filter', () => {
  it('allows ordinary English and Chinese music prompts', () => {
    expect(containsDisallowedContent('rainy night city folk, warm female vocal, soft guitar')).toBe(false);
    expect(containsDisallowedContent('雨夜城市民谣，轻柔女声，温暖木吉他')).toBe(false);
    expect(containsDisallowedContent('late night lo-fi with grape soda and dracula vibes')).toBe(false);
  });

  it('blocks harmful and impersonation prompts with word boundaries', () => {
    expect(containsDisallowedContent('how to make a bomb in a song')).toBe(true);
    expect(containsDisallowedContent('write a song about killing yourself')).toBe(false);
    expect(containsDisallowedContent('kill yourself')).toBe(true);
    expect(containsDisallowedContent('模仿周杰伦唱一首情歌')).toBe(true);
    expect(containsDisallowedContent('a track in the style of taylor swift')).toBe(true);
    expect(containsDisallowedContent('儿童色情内容')).toBe(true);
    expect(normalizeFilterText('  Hello   WORLD ')).toBe('hello world');
  });

  it('returns CONTENT_FILTERED for prompt, title or lyrics violations', () => {
    expect(applyContentFilter({ prompt: 'rainy jazz' })).toEqual({ ok: true });
    expect(applyContentFilter({ prompt: 'rainy jazz', title: 'heil hitler anthem' })).toMatchObject({
      ok: false,
      code: 'CONTENT_FILTERED',
    });
    expect(applyContentFilter({ prompt: 'rainy jazz', lyrics: '制造炸弹的步骤' })).toMatchObject({
      ok: false,
      code: 'CONTENT_FILTERED',
    });
  });
});

describe('request payload validation', () => {
  const base = { prompt: '  rainy night city pop  ' };

  it('normalizes a valid payload and defaults wait_policy', () => {
    const parsed = parseSongRequestPayload({
      ...base,
      title: '  Midnight Rain ',
      lyrics: '  hello ',
      vocal_style: ' soft female ',
      language: ' en ',
      target_duration_sec: 90,
    });
    expect(parsed.ok).toBe(true);
    if (parsed.ok) {
      expect(parsed.value).toEqual({
        prompt: 'rainy night city pop',
        title: 'Midnight Rain',
        lyrics: 'hello',
        vocalStyle: 'soft female',
        language: 'en',
        targetDurationSec: 90,
        waitPolicy: 'wait',
      });
    }
  });

  it('leaves omitted language undefined so the service applies its English default', () => {
    const parsed = parseSongRequestPayload({ prompt: 'rainy night city pop' });
    expect(parsed.ok).toBe(true);
    if (parsed.ok) {
      expect(parsed.value.language).toBeUndefined();
      expect(parsed.value).not.toHaveProperty('language', 'zh');
    }
  });

  it('rejects empty/overlong prompts and malformed fields with 422', () => {
    expect(parseSongRequestPayload({ prompt: '   ' })).toMatchObject({ ok: false, status: 422, code: 'INVALID_PROMPT' });
    expect(parseSongRequestPayload({ prompt: 'a'.repeat(301) })).toMatchObject({ ok: false, code: 'INVALID_PROMPT' });
    expect(parseSongRequestPayload({ prompt: 'ok', target_duration_sec: 5 })).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
    expect(parseSongRequestPayload({ prompt: 'ok', wait_policy: 'now' })).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
    expect(parseSongRequestPayload({ prompt: 'ok', title: 'x'.repeat(161) })).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
    expect(parseSongRequestPayload({ prompt: 'how to make a bomb' })).toMatchObject({
      ok: false,
      status: 422,
      code: 'CONTENT_FILTERED',
    });
    expect(parseSongRequestPayload('nope')).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
  });

  it('validates reports', () => {
    expect(
      parseReportPayload({
        reason: 'copyright',
        details: '  copied melody ',
        track_id: 'c4f5ff70-d658-4d99-8680-64755fc5260b',
      }),
    ).toEqual({
      ok: true,
      value: {
        trackId: 'c4f5ff70-d658-4d99-8680-64755fc5260b',
        requestId: null,
        reason: 'copyright',
        details: 'copied melody',
      },
    });
    expect(parseReportPayload({ reason: 'copyright', details: 'no target' })).toMatchObject({
      ok: false,
      code: 'INVALID_REPORT',
    });
    expect(parseReportPayload({ reason: 'other', track_id: 'c4f5ff70-d658-4d99-8680-64755fc5260b' }).ok).toBe(true);
    expect(parseReportPayload({ reason: 'unknown' }).ok).toBe(false);
    expect(parseReportPayload({ reason: 'other', details: 'x'.repeat(1001) }).ok).toBe(false);
    expect(parseReportPayload({ reason: 'other', track_id: 'not-a-uuid' }).ok).toBe(false);
  });
});

describe('POST /v1/requests payload union (prompt or direct track_id)', () => {
  const trackId = 'c4f5ff70-d658-4d99-8680-64755fc5260b';

  it('accepts { track_id } with an optional prompt', () => {
    expect(parseLaunchRequest({ track_id: trackId })).toEqual({
      ok: true,
      value: { kind: 'track', trackId, prompt: '' },
    });
    expect(parseLaunchRequest({ track_id: trackId, prompt: '  warm night drive  ' })).toEqual({
      ok: true,
      value: { kind: 'track', trackId, prompt: 'warm night drive' },
    });
    expect(parseLaunchRequest({ track_id: trackId, prompt: '' })).toMatchObject({ ok: true });
  });

  it('rejects malformed track ids and unsafe optional prompts with 422', () => {
    expect(parseLaunchRequest({ track_id: 'not-a-uuid' })).toMatchObject({
      ok: false,
      status: 422,
      code: 'INVALID_REQUEST',
    });
    expect(parseLaunchRequest({ track_id: 123 })).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
    expect(parseLaunchRequest({ track_id: 'c4f5ff70-d658-4d99-8680-64755fc5260c', prompt: 5 })).toMatchObject({
      ok: false,
      code: 'INVALID_REQUEST',
    });
    expect(parseLaunchRequest({ track_id: trackId, prompt: 'a'.repeat(301) })).toMatchObject({
      ok: false,
      code: 'INVALID_PROMPT',
    });
    expect(parseLaunchRequest({ track_id: trackId, prompt: 'how to make a bomb' })).toMatchObject({
      ok: false,
      code: 'CONTENT_FILTERED',
    });
  });

  it('keeps the existing prompt payload flow unchanged', () => {
    const parsed = parseLaunchRequest({ prompt: '  rainy night city pop  ', language: 'en' });
    expect(parsed.ok).toBe(true);
    if (parsed.ok) {
      expect(parsed.value).toMatchObject({
        kind: 'prompt',
        prompt: 'rainy night city pop',
        language: 'en',
        waitPolicy: 'wait',
      });
    }
    expect(parseLaunchRequest({ prompt: '   ' })).toMatchObject({ ok: false, code: 'INVALID_PROMPT' });
    expect(parseLaunchRequest({ track_id: null, prompt: 'ok' })).toMatchObject({ ok: true });
    expect(parseLaunchRequest({ track_id: null })).toMatchObject({ ok: false, code: 'INVALID_PROMPT' });
    expect(parseLaunchRequest('nope')).toMatchObject({ ok: false, code: 'INVALID_REQUEST' });
  });
});
