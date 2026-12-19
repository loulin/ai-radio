jest.mock('@mikro-orm/decorators/legacy', () => {
  const decorator = () => () => undefined;
  return { Entity: decorator, PrimaryKey: decorator, Property: decorator, Unique: decorator, Check: decorator };
});
import { DEFAULT_MAX_STORAGE_BYTES, DEFAULT_MAX_TRACKS, MIN_SUPPORTED_CATALOG_TRACKS, resolveGlobalMaxStorageBytes, resolveGlobalMaxTracks } from './catalog-limits';
import { filterEvictableTracks } from './catalog-eviction';
import { StationEntity } from '../modules/station/infrastructure/entities/station.entity';

describe('catalog capacity limits (round 3 catalog)', () => {
  it('defaults to at least 600 tracks and 8 GiB station/global capacity', () => {
    expect(MIN_SUPPORTED_CATALOG_TRACKS).toBeGreaterThanOrEqual(600);
    expect(DEFAULT_MAX_TRACKS).toBeGreaterThanOrEqual(600);
    expect(DEFAULT_MAX_STORAGE_BYTES).toBe(8 * 1024 * 1024 * 1024);
    expect(DEFAULT_MAX_STORAGE_BYTES).toBeGreaterThanOrEqual(8 * 1024 * 1024 * 1024);
    expect(resolveGlobalMaxTracks({})).toBe(DEFAULT_MAX_TRACKS);
    expect(resolveGlobalMaxStorageBytes({})).toBe(DEFAULT_MAX_STORAGE_BYTES);
    const station = new StationEntity();
    expect(station.maxTracks).toBe(DEFAULT_MAX_TRACKS);
    expect(station.maxTracks).toBeGreaterThanOrEqual(600);
    expect(station.maxStorageBytes).toBe(String(DEFAULT_MAX_STORAGE_BYTES));
  });

  it('honors positive env overrides and rejects invalid ones', () => {
    expect(resolveGlobalMaxTracks({ GLOBAL_MAX_TRACKS: ' 650 ' })).toBe(650);
    expect(resolveGlobalMaxStorageBytes({ GLOBAL_MAX_STORAGE_BYTES: '9000000000' })).toBe(9000000000);
    expect(resolveGlobalMaxTracks({ GLOBAL_MAX_TRACKS: '' })).toBe(DEFAULT_MAX_TRACKS);
    expect(() => resolveGlobalMaxTracks({ GLOBAL_MAX_TRACKS: '0' })).toThrow(/GLOBAL_MAX_TRACKS/);
    expect(() => resolveGlobalMaxTracks({ GLOBAL_MAX_TRACKS: 'lots' })).toThrow(/GLOBAL_MAX_TRACKS/);
    expect(() => resolveGlobalMaxStorageBytes({ GLOBAL_MAX_STORAGE_BYTES: '-1' })).toThrow(
      /GLOBAL_MAX_STORAGE_BYTES/,
    );
  });
});

describe('eviction safety for curated catalog tracks', () => {
  it('never evicts catalog tracks without generation lineage, even when unpinned and oldest', () => {
    const candidates = [
      { id: 'catalog-1', trackNo: 1 },
      { id: 'catalog-2', trackNo: 2 },
      { id: 'generated-old', trackNo: 3 },
      { id: 'generated-current', trackNo: 4 },
      { id: 'generated-new', trackNo: 5 },
    ];
    const generated = new Set(['generated-old', 'generated-current', 'generated-new']);
    const protectedIds = new Set(['generated-current']);
    expect(filterEvictableTracks(candidates, generated, protectedIds).map((t) => t.id)).toEqual([
      'generated-old',
      'generated-new',
    ]);
    // With no generated tracks in the library, autofill has nothing it may evict.
    const catalogOnly = candidates.filter((t) => t.id.startsWith('catalog-'));
    expect(filterEvictableTracks(catalogOnly, new Set(), new Set())).toEqual([]);
    expect(filterEvictableTracks(catalogOnly, generated, new Set())).toEqual([]);
  });
});
