import type { RequestSourceType } from '../modules/queue/infrastructure/entities/song-request.entity';
import { computeSpecHash } from './domain.types';
import {
  resolveRegenerateLyrics,
  resolveTrackCopy,
  type TrackCopyWorkerReport,
  type TrackCopyWarningCode,
} from './track-copy';

const REQUEST_LYRICS = '  听众写的歌词  ';
const REQUEST_LYRICS_NORMALIZED = '听众写的歌词';
const WORKER_LYRICS = '  模型生成的歌词  ';
const WORKER_LYRICS_NORMALIZED = '模型生成的歌词';

const SOURCE_TYPES: RequestSourceType[] = ['voice', 'text', 'regenerate', 'autofill'];
const LANGUAGES = ['zh', 'instrumental'];
const USER_LYRICS_OPTIONS = [null, REQUEST_LYRICS];

const WORKER_SHAPES: Record<string, TrackCopyWorkerReport> = {
  'no worker copy': { lyrics: null, lyricsSource: null },
  'llm lyrics': { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
  'lyrics without source': { lyrics: WORKER_LYRICS, lyricsSource: null },
  'lyrics claiming user source': { lyrics: WORKER_LYRICS, lyricsSource: 'user' },
  'lyrics claiming no source': { lyrics: WORKER_LYRICS, lyricsSource: 'none' },
  'llm source without lyrics': { lyrics: '   ', lyricsSource: 'llm' },
};

interface MatrixCase {
  label: string;
  request: { lyrics: string | null; sourceType: RequestSourceType; language: string };
  worker: TrackCopyWorkerReport;
  expectedLyrics: string | null;
  expectedLyricsSource: 'user' | 'llm' | 'none';
  expectedWarnings: TrackCopyWarningCode[];
}

function buildMatrixCases(): MatrixCase[] {
  const cases: MatrixCase[] = [];
  for (const sourceType of SOURCE_TYPES) {
    for (const language of LANGUAGES) {
      for (const userLyrics of USER_LYRICS_OPTIONS) {
        for (const [shapeName, worker] of Object.entries(WORKER_SHAPES)) {
          const workerHasLyrics = Boolean(worker.lyrics?.trim());
          let expectedLyrics: string | null = null;
          let expectedLyricsSource: 'user' | 'llm' | 'none' = 'none';
          const expectedWarnings: TrackCopyWarningCode[] = [];

          if (userLyrics !== null) {
            expectedLyrics = REQUEST_LYRICS;
            expectedLyricsSource = 'user';
            if (workerHasLyrics && worker.lyrics?.trim() !== REQUEST_LYRICS_NORMALIZED) {
              expectedWarnings.push('user_lyrics_override');
            }
          } else if (sourceType === 'autofill' || language === 'instrumental') {
            if (workerHasLyrics) {
              expectedWarnings.push(
                sourceType === 'autofill'
                  ? 'autofill_lyrics_blocked'
                  : 'instrumental_lyrics_blocked',
              );
            }
          } else if (shapeName === 'llm lyrics') {
            expectedLyrics = WORKER_LYRICS_NORMALIZED;
            expectedLyricsSource = 'llm';
          } else if (workerHasLyrics) {
            expectedWarnings.push('worker_lyrics_source_conflict');
          } else if (worker.lyricsSource === 'llm' || worker.lyricsSource === 'user') {
            expectedWarnings.push('worker_lyrics_source_without_content');
          }

          cases.push({
            label: `${sourceType}/${language}/${userLyrics === null ? 'no-user-lyrics' : 'user-lyrics'}/${shapeName}`,
            request: { lyrics: userLyrics, sourceType, language },
            worker,
            expectedLyrics,
            expectedLyricsSource,
            expectedWarnings,
          });
        }
      }
    }
  }
  return cases;
}

describe('resolveTrackCopy decision matrix', () => {
  it.each(buildMatrixCases())(
    '$label',
    ({ request, worker, expectedLyrics, expectedLyricsSource, expectedWarnings }) => {
      const resolved = resolveTrackCopy({ request, worker });
      expect(resolved.lyrics).toBe(expectedLyrics);
      expect(resolved.lyricsSource).toBe(expectedLyricsSource);
      expect(resolved.warnings).toEqual(expectedWarnings);
      // Provenance can never claim a lyric that is not persisted, or persist one
      // without a non-none source.
      if (resolved.lyricsSource === 'none') expect(resolved.lyrics).toBeNull();
      if (resolved.lyrics !== null) expect(resolved.lyricsSource).not.toBe('none');
    },
  );
});

describe('resolveTrackCopy conflicts and precedence', () => {
  it('prefers listener lyrics over worker-generated lyrics', () => {
    const resolved = resolveTrackCopy({
      request: { lyrics: REQUEST_LYRICS, sourceType: 'voice', language: 'zh' },
      worker: { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
    });
    expect(resolved.lyrics).toBe(REQUEST_LYRICS);
    expect(resolved.lyricsSource).toBe('user');
    expect(resolved.warnings).toContain('user_lyrics_override');
  });

  it('keeps user lyrics even when source_type is autofill or language is instrumental', () => {
    for (const request of [
      { lyrics: REQUEST_LYRICS, sourceType: 'autofill' as const, language: 'zh' },
      { lyrics: REQUEST_LYRICS, sourceType: 'text' as const, language: 'instrumental' },
    ]) {
      const resolved = resolveTrackCopy({
        request,
        worker: { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
      });
      expect(resolved.lyrics).toBe(REQUEST_LYRICS);
      expect(resolved.lyricsSource).toBe('user');
    }
  });

  it('discards worker lyrics that claim a source other than llm', () => {
    for (const lyricsSource of ['user', 'none', null, 'unknown']) {
      const resolved = resolveTrackCopy({
        request: { lyrics: null, sourceType: 'text', language: 'zh' },
        worker: { lyrics: WORKER_LYRICS, lyricsSource },
      });
      expect(resolved.lyrics).toBeNull();
      expect(resolved.lyricsSource).toBe('none');
      expect(resolved.warnings).toEqual(['worker_lyrics_source_conflict']);
    }
  });

  it('discards an llm source when the worker supplied no lyrics', () => {
    const resolved = resolveTrackCopy({
      request: { lyrics: null, sourceType: 'voice', language: 'zh' },
      worker: { lyrics: '   ', lyricsSource: 'llm' },
    });
    expect(resolved.lyrics).toBeNull();
    expect(resolved.lyricsSource).toBe('none');
    expect(resolved.warnings).toEqual(['worker_lyrics_source_without_content']);
  });

  it('treats whitespace-only request lyrics as absent', () => {
    const resolved = resolveTrackCopy({
      request: { lyrics: '   ', sourceType: 'voice', language: 'zh' },
      worker: { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
    });
    expect(resolved.lyrics).toBe(WORKER_LYRICS_NORMALIZED);
    expect(resolved.lyricsSource).toBe('llm');
    expect(resolved.warnings).toEqual([]);
  });

  it('normalizes the instrumental language check case-insensitively', () => {
    const resolved = resolveTrackCopy({
      request: { lyrics: null, sourceType: 'voice', language: ' Instrumental ' },
      worker: { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
    });
    expect(resolved.lyrics).toBeNull();
    expect(resolved.lyricsSource).toBe('none');
    expect(resolved.warnings).toEqual(['instrumental_lyrics_blocked']);
  });

  it('accepts only allowed title_source values and leaves it optional', () => {
    const request = { lyrics: null, sourceType: 'voice' as const, language: 'zh' };
    const llm = resolveTrackCopy({
      request,
      worker: { titleSource: 'llm', lyricsSource: 'llm', lyrics: WORKER_LYRICS },
    });
    const fallback = resolveTrackCopy({
      request,
      worker: { titleSource: 'fallback', lyricsSource: 'llm', lyrics: WORKER_LYRICS },
    });
    const userTitle = resolveTrackCopy({
      request,
      worker: { titleSource: 'user', lyricsSource: 'llm', lyrics: WORKER_LYRICS },
    });
    const unknown = resolveTrackCopy({
      request,
      worker: { titleSource: 'model-imposter', lyricsSource: 'llm', lyrics: WORKER_LYRICS },
    });
    expect(llm.titleSource).toBe('llm');
    expect(fallback.titleSource).toBe('fallback');
    expect(userTitle.titleSource).toBe('user');
    expect(unknown.titleSource).toBeNull();
    expect(unknown.lyricsSource).toBe('llm');
    expect(resolveTrackCopy({ request, worker: {} }).titleSource).toBeNull();
  });
});

describe('spec hash follows the resolved final lyrics', () => {
  const base = {
    stationId: 'st-1',
    prompt: '雨夜城市民谣',
    vocalStyle: '女声',
    language: 'zh',
    targetDurationSec: 60,
  };

  it('hashes generated lyrics even though the request had no lyrics', () => {
    const resolved = resolveTrackCopy({
      request: { lyrics: null, sourceType: 'voice', language: 'zh' },
      worker: { lyrics: WORKER_LYRICS, lyricsSource: 'llm' },
    });
    const withGeneratedLyrics = computeSpecHash({ ...base, lyrics: resolved.lyrics });
    const withoutLyrics = computeSpecHash({ ...base, lyrics: null });
    const differentGeneratedLyrics = computeSpecHash({ ...base, lyrics: '另一段生成歌词' });

    expect(withGeneratedLyrics).toHaveLength(64);
    expect(withGeneratedLyrics).not.toBe(withoutLyrics);
    expect(withGeneratedLyrics).not.toBe(differentGeneratedLyrics);
  });

  it('is stable for identical final lyrics and normalized whitespace/case', () => {
    expect(computeSpecHash({ ...base, lyrics: 'Hello   World' })).toBe(
      computeSpecHash({ ...base, lyrics: ' hello world ' }),
    );
  });

  it('includes explicit bpm and musical key while legacy hashes stay stable', () => {
    const legacy = computeSpecHash(base);
    expect(computeSpecHash({ ...base, bpm: null, musicalKey: null })).toBe(legacy);
    expect(computeSpecHash({ ...base, bpm: 120 })).not.toBe(legacy);
    expect(computeSpecHash({ ...base, musicalKey: 'C Major' })).toBe(
      computeSpecHash({ ...base, musicalKey: ' c major ' }),
    );
    expect(computeSpecHash({ ...base, musicalKey: 'C Major' })).not.toBe(legacy);
  });
});

describe('resolveRegenerateLyrics', () => {
  it('re-submits lyrics recorded as user-authored', () => {
    expect(
      resolveRegenerateLyrics({
        lyrics: '听众歌词',
        generationParamsJson: { lyrics_source: 'user' },
      }),
    ).toBe('听众歌词');
  });

  it('does not reclassify generated or none-source lyrics as user lyrics', () => {
    expect(
      resolveRegenerateLyrics({
        lyrics: '模型歌词',
        generationParamsJson: { lyrics_source: 'llm' },
      }),
    ).toBeNull();
    expect(
      resolveRegenerateLyrics({
        lyrics: '遗留的异常歌词',
        generationParamsJson: { lyrics_source: 'none' },
      }),
    ).toBeNull();
  });

  it('treats missing lyrics_source as legacy user lyrics', () => {
    expect(resolveRegenerateLyrics({ lyrics: '旧歌词', generationParamsJson: {} })).toBe('旧歌词');
    expect(resolveRegenerateLyrics({ lyrics: '旧歌词', generationParamsJson: null })).toBe('旧歌词');
    expect(resolveRegenerateLyrics({ lyrics: '旧歌词' })).toBe('旧歌词');
    expect(
      resolveRegenerateLyrics({ lyrics: '旧歌词', generationParamsJson: { lyrics_source: null } }),
    ).toBe('旧歌词');
  });

  it('does not carry lyrics when the source field has an unexpected value', () => {
    expect(
      resolveRegenerateLyrics({
        lyrics: '来源不明歌词',
        generationParamsJson: { lyrics_source: 'mystery' },
      }),
    ).toBeNull();
  });

  it('returns null for empty or whitespace-only track lyrics', () => {
    expect(
      resolveRegenerateLyrics({ lyrics: '   ', generationParamsJson: { lyrics_source: 'user' } }),
    ).toBeNull();
    expect(resolveRegenerateLyrics({ lyrics: null, generationParamsJson: {} })).toBeNull();
  });
});
