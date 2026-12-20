/// <reference path="../modules/launch/pg.d.ts" />
/**
 * Export lean-launch static artifacts for production R2/Pages:
 *   bootstrap.json, manifests/fallback.json, manifests/catalog.json,
 *   and (with --copy-audio) tracks/<id>.m4a
 *
 * Reads the authoritative Postgres library/timeline and local AAC/Opus files.
 * Does not call any external API and does not upload anything.
 *
 * Usage (local DB):
 *   POSTGRES_PORT=55433 POSTGRES_PASSWORD=ai-radio-local-dev \
 *     pnpm -C service run launch:export -- --out-dir ../dist/launch-export --copy-audio
 */
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { copyFile, mkdir, writeFile, stat } from 'node:fs/promises';
import path from 'node:path';
import { Pool } from 'pg';
import { parseStoredRuntimeConfig, type MaintenanceConfig } from '../modules/launch/launch-config';
import { buildEligibleFallbackCycle } from '../modules/launch/launch-timeline-pure';
import { audioPathForTrack, type LaunchFallbackTrack } from '../modules/launch/launch.types';

interface CliOptions {
  outDir: string;
  copyAudio: boolean;
  cdnDir: string;
  opusDir: string;
  apiOrigin: string;
  cdnOrigin: string;
  webOrigin: string;
  privacyUrl: string;
  termsUrl: string;
  supportEmail: string;
  minSupportedVersion: string;
  latestVersion: string;
  production: boolean;
  help: boolean;
}

interface TrackRecord {
  id: string;
  track_no: number;
  title: string;
  caption: string;
  lyrics: string | null;
  vocal_style: string | null;
  language: string;
  tags: string[];
  duration_sec: number;
  play_count: number;
  is_pinned: boolean;
  created_at: Date | string;
}

interface SegmentRecord {
  track_id: string;
  title: string;
  caption: string;
  duration_sec: number;
  started_at_ms: string | number;
  ends_at_ms: string | number;
}

function findProductRoot(startDir: string): string {
  let current = path.resolve(startDir);
  for (let depth = 0; depth < 8; depth += 1) {
    if (existsSync(path.join(current, 'media-worker')) && existsSync(path.join(current, 'service'))) {
      return current;
    }
    const parent = path.dirname(current);
    if (parent === current) break;
    current = parent;
  }
  return path.resolve(startDir, '../../..');
}

const PRODUCT_ROOT = findProductRoot(__dirname);

function envString(name: string, fallback: string): string {
  const raw = process.env[name];
  return raw !== undefined && raw.trim().length > 0 ? raw.trim() : fallback;
}

function defaultOptions(): CliOptions {
  const webOrigin = envString('PUBLIC_WEB_ORIGIN', 'https://radio.lodejs.org');
  return {
    outDir: path.join(PRODUCT_ROOT, 'dist', 'launch-export'),
    copyAudio: false,
    cdnDir: path.join(PRODUCT_ROOT, 'media-worker', 'data', 'cdn', 'tracks'),
    opusDir: path.join(PRODUCT_ROOT, 'media-worker', 'data', 'audio', 'tracks'),
    apiOrigin: envString('PUBLIC_API_ORIGIN', 'https://radio-api.lodejs.org'),
    cdnOrigin: envString('PUBLIC_CDN_ORIGIN', 'https://radio-cdn.lodejs.org'),
    webOrigin,
    privacyUrl: envString('PUBLIC_PRIVACY_URL', `${webOrigin.replace(/\/+$/, '')}/privacy`),
    termsUrl: envString('PUBLIC_TERMS_URL', `${webOrigin.replace(/\/+$/, '')}/terms`),
    supportEmail: envString('PUBLIC_SUPPORT_EMAIL', 'radio-support@lodejs.org'),
    minSupportedVersion: envString('PUBLIC_MIN_SUPPORTED_VERSION', '1.0.0'),
    latestVersion: envString('PUBLIC_LATEST_VERSION', '1.0.0'),
    production: false,
    help: false,
  };
}

function printHelp(): void {
  console.log(`Usage: pnpm -C service run launch:export -- [options]

Options:
  --out-dir <dir>            Output directory (default: <product>/dist/launch-export)
  --copy-audio               Copy/transcode tracks/<id>.m4a into the output directory
  --cdn-dir <dir>            Local m4a directory (default: media-worker/data/cdn/tracks)
  --opus-dir <dir>           Local Opus directory for fallback transcode (default: media-worker/data/audio/tracks)
  --api-origin <url>         PUBLIC_API_ORIGIN (default https://radio-api.lodejs.org)
  --cdn-origin <url>         PUBLIC_CDN_ORIGIN (default https://radio-cdn.lodejs.org)
  --web-origin <url>         PUBLIC_WEB_ORIGIN (default https://radio.lodejs.org)
  --privacy-url <url>        PUBLIC_PRIVACY_URL
  --terms-url <url>          PUBLIC_TERMS_URL
  --support-email <email>    PUBLIC_SUPPORT_EMAIL
  --min-version <semver>     min_supported_version (default 1.0.0)
  --latest-version <semver>  latest_version (default 1.0.0)
  --production               Enforce HTTPS on all public origins/legal URLs
  --help                     Show this help

Database env: POSTGRES_HOST, POSTGRES_PORT, POSTGRES_USER, POSTGRES_PASSWORD, POSTGRES_DB (same as the service).
No network calls are made and no credentials are uploaded.`);
}

function parseCli(argv: string[]): CliOptions {
  const options = defaultOptions();
  const takeValue = (index: number, name: string): string => {
    const value = argv[index + 1];
    if (!value || value.startsWith('--')) throw new Error(`${name} requires a value`);
    return value;
  };
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    switch (arg) {
      case '--':
        break; // pnpm forwards the argument separator literally
      case '--out-dir':
        options.outDir = path.resolve(takeValue(i, arg));
        i += 1;
        break;
      case '--copy-audio':
        options.copyAudio = true;
        break;
      case '--cdn-dir':
        options.cdnDir = path.resolve(takeValue(i, arg));
        i += 1;
        break;
      case '--opus-dir':
        options.opusDir = path.resolve(takeValue(i, arg));
        i += 1;
        break;
      case '--api-origin':
        options.apiOrigin = takeValue(i, arg);
        i += 1;
        break;
      case '--cdn-origin':
        options.cdnOrigin = takeValue(i, arg);
        i += 1;
        break;
      case '--web-origin':
        options.webOrigin = takeValue(i, arg);
        i += 1;
        break;
      case '--privacy-url':
        options.privacyUrl = takeValue(i, arg);
        i += 1;
        break;
      case '--terms-url':
        options.termsUrl = takeValue(i, arg);
        i += 1;
        break;
      case '--support-email':
        options.supportEmail = takeValue(i, arg);
        i += 1;
        break;
      case '--min-version':
        options.minSupportedVersion = takeValue(i, arg);
        i += 1;
        break;
      case '--latest-version':
        options.latestVersion = takeValue(i, arg);
        i += 1;
        break;
      case '--production':
        options.production = true;
        break;
      case '--help':
      case '-h':
        options.help = true;
        break;
      default:
        throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return options;
}

function validateUrl(name: string, value: string, requireHttps: boolean): string {
  let parsed: URL;
  try {
    parsed = new URL(value);
  } catch {
    throw new Error(`${name} must be an absolute URL with scheme, got '${value}'`);
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
    throw new Error(`${name} must use http:// or https://, got '${value}'`);
  }
  if (requireHttps && parsed.protocol !== 'https:') {
    throw new Error(`${name} must be HTTPS in production mode, got '${value}'`);
  }
  return value.replace(/\/+$/, '');
}

async function readJsonFile(filePath: string): Promise<Record<string, unknown> | null> {
  try {
    const raw = await stat(filePath);
    if (!raw.isFile()) return null;
    const text = await import('node:fs/promises').then((fs) => fs.readFile(filePath, 'utf8'));
    const parsed: unknown = JSON.parse(text);
    return typeof parsed === 'object' && parsed !== null && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

async function main(): Promise<void> {
  const options = parseCli(process.argv.slice(2));
  if (options.help) {
    printHelp();
    return;
  }
  const requireHttps = options.production;
  const apiOrigin = validateUrl('api_origin', options.apiOrigin, requireHttps);
  const cdnOrigin = validateUrl('cdn_origin', options.cdnOrigin, requireHttps);
  const webOrigin = validateUrl('web_origin', options.webOrigin, requireHttps);
  const privacyUrl = validateUrl('privacy_url', options.privacyUrl, requireHttps);
  const termsUrl = validateUrl('terms_url', options.termsUrl, requireHttps);
  const fallbackPlaylistUrl = validateUrl(
    'fallback_playlist_url',
    `${cdnOrigin}/manifests/fallback.json`,
    requireHttps,
  );

  const pool = new Pool({
    host: process.env.POSTGRES_HOST ?? '127.0.0.1',
    port: Number(process.env.POSTGRES_PORT ?? 5432),
    user: process.env.POSTGRES_USER ?? 'postgres',
    password: process.env.POSTGRES_PASSWORD ?? 'postgres',
    database: process.env.POSTGRES_DB ?? 'ai_radio',
    max: 2,
  });

  try {
    const nowMs = Date.now();
    const nowIso = new Date(nowMs).toISOString();

    let maintenance: MaintenanceConfig = { enabled: false, message: '' };
    try {
      const runtimeRes = await pool.query<{ config_json: unknown }>(
        'SELECT "config_json" FROM launch_runtime_config WHERE "id" = 1',
      );
      if (runtimeRes.rows.length > 0) {
        maintenance = parseStoredRuntimeConfig(runtimeRes.rows[0].config_json).maintenance;
      }
    } catch {
      console.warn('warning: launch_runtime_config unavailable; exporting maintenance disabled');
    }

    const tracksRes = await pool.query<TrackRecord>(
      `SELECT t.id, t.track_no, t.title, t.caption, t.lyrics, t.vocal_style, t.language, t.tags,
              t.duration_sec::float8 AS duration_sec, t.play_count, t.is_pinned, t.created_at
       FROM tracks t
       LEFT JOIN launch_track_takedowns k ON k.track_id = t.id
       WHERE t.audio_status = 'available' AND k.track_id IS NULL
       ORDER BY t.track_no ASC, t.id ASC`,
    );
    const tracks = tracksRes.rows.map((row) => ({
      ...row,
      duration_sec: Number(row.duration_sec),
      tags: row.tags ?? [],
      play_count: Number(row.play_count ?? 0),
      is_pinned: row.is_pinned === true,
    }));
    if (tracks.length === 0) {
      throw new Error('No available library tracks found; run migrations/seed or check the database.');
    }

    let scheduleVersion = 1;
    let current: SegmentRecord | null = null;
    let future: SegmentRecord[] = [];
    try {
      const stateRes = await pool.query<{ schedule_version: number }>(
        'SELECT "schedule_version" FROM launch_schedule_state WHERE "id" = 1',
      );
      if (stateRes.rows.length > 0) scheduleVersion = Number(stateRes.rows[0].schedule_version);
      const segmentSelect = `SELECT s.track_id, t.title, t.caption, t.duration_sec::float8 AS duration_sec,
                                    s.started_at_ms, s.ends_at_ms
                             FROM launch_schedule_segments s
                             JOIN tracks t ON t.id = s.track_id
                             LEFT JOIN launch_track_takedowns k ON k.track_id = s.track_id`;
      const currentRes = await pool.query<SegmentRecord>(
        `${segmentSelect}
         WHERE s.started_at_ms <= $1 AND s.ends_at_ms > $1
           AND k.track_id IS NULL AND t.audio_status = 'available'
         ORDER BY s.started_at_ms DESC LIMIT 1`,
        [nowMs],
      );
      current = currentRes.rows[0] ?? null;
      if (current) {
        const futureRes = await pool.query<SegmentRecord>(
          `${segmentSelect}
           WHERE s.started_at_ms >= $1
             AND k.track_id IS NULL AND t.audio_status = 'available'
           ORDER BY s.started_at_ms ASC`,
          [Number(current.ends_at_ms)],
        );
        future = futureRes.rows;
      }
    } catch {
      console.warn('warning: launch timeline tables unavailable; exporting a fresh fallback cycle');
    }

    const meta = new Map<string, { id: string; title: string; caption: string; duration_sec: number }>();
    const eligibleTrackIds = new Set<string>();
    for (const track of tracks) {
      eligibleTrackIds.add(track.id);
      meta.set(track.id, {
        id: track.id,
        title: track.title,
        caption: track.caption,
        duration_sec: track.duration_sec,
      });
    }
    // Metadata was populated from the eligible library query only. Do not
    // re-add current/future segments here: a stale/taken-down segment id must
    // not re-enter fallback.json or shift the cycle cursor.
    const cycleIds = buildEligibleFallbackCycle({
      currentTrackId: current ? current.track_id : null,
      futureTrackIds: future.map((segment) => segment.track_id),
      rotationTrackIds: tracks.map((track) => track.id),
      eligibleTrackIds,
    });
    const fallbackTracks: LaunchFallbackTrack[] = cycleIds
      .map((id) => meta.get(id))
      .filter((track): track is { id: string; title: string; caption: string; duration_sec: number } => track !== undefined)
      .map((track) => ({
        id: track.id,
        title: track.title,
        caption: track.caption,
        duration_sec: track.duration_sec,
        is_ai_generated: true,
        audio_path: audioPathForTrack(track.id, 'm4a'),
      }));

    const fallback = {
      schema_version: 1,
      schedule_version: scheduleVersion,
      generated_at: nowIso,
      epoch_ms: current ? Number(current.started_at_ms) : nowMs,
      gap_ms: 0,
      tracks: fallbackTracks,
    };

    const bootstrap = {
      schema_version: 1,
      api_origin: apiOrigin,
      cdn_origin: cdnOrigin,
      web_origin: webOrigin,
      legal: {
        privacy_url: privacyUrl,
        terms_url: termsUrl,
        support_email: options.supportEmail,
      },
      min_supported_version: options.minSupportedVersion,
      latest_version: options.latestVersion,
      maintenance: { enabled: maintenance.enabled, message: maintenance.message },
      fallback_playlist_url: fallbackPlaylistUrl,
      updated_at: nowIso,
    };

    const catalog = {
      schema_version: 1,
      generated_at: nowIso,
      schedule_version: scheduleVersion,
      count: tracks.length,
      tracks: tracks.map((track) => ({
        id: track.id,
        track_no: Number(track.track_no),
        title: track.title,
        caption: track.caption,
        tags: track.tags,
        language: track.language,
        vocal_style: track.vocal_style,
        duration_sec: track.duration_sec,
        play_count: track.play_count,
        is_pinned: track.is_pinned,
        audio_path: audioPathForTrack(track.id, 'm4a'),
        audio_path_opus: audioPathForTrack(track.id, 'opus'),
        is_ai_generated: true,
      })),
    };

    await mkdir(path.join(options.outDir, 'manifests'), { recursive: true });
    const writeJson = async (relativePath: string, value: unknown): Promise<void> => {
      await writeFile(path.join(options.outDir, relativePath), `${JSON.stringify(value, null, 2)}\n`, 'utf8');
    };
    await writeJson('bootstrap.json', bootstrap);
    await writeJson('manifests/fallback.json', fallback);
    await writeJson('manifests/catalog.json', catalog);

    let copied = 0;
    let transcoded = 0;
    const missing: string[] = [];
    if (options.copyAudio) {
      const tracksOutDir = path.join(options.outDir, 'tracks');
      await mkdir(tracksOutDir, { recursive: true });
      for (const track of tracks) {
        const target = path.join(tracksOutDir, `${track.id}.m4a`);
        const cdnSource = path.join(options.cdnDir, `${track.id}.m4a`);
        if (existsSync(cdnSource)) {
          await copyFile(cdnSource, target);
          copied += 1;
          continue;
        }
        const opusCandidates = [
          path.join(options.opusDir, track.id),
          path.join(options.opusDir, `${track.id}.opus`),
        ];
        const opusSource = opusCandidates.find((candidate) => existsSync(candidate));
        if (opusSource) {
          const result = spawnSync(
            'ffmpeg',
            [
              '-hide_banner',
              '-loglevel',
              'error',
              '-y',
              '-i',
              opusSource,
              '-vn',
              '-map_metadata',
              '-1',
              '-c:a',
              'aac',
              '-b:a',
              '128k',
              '-movflags',
              '+faststart',
              target,
            ],
            { stdio: 'inherit' },
          );
          if (result.status === 0) {
            transcoded += 1;
            continue;
          }
          console.warn(`warning: ffmpeg transcode failed for track ${track.id}`);
        }
        missing.push(track.id);
      }
    }

    console.log(`Exported launch artifacts to ${options.outDir}`);
    console.log(`  bootstrap.json: ${apiOrigin} / ${cdnOrigin} / ${webOrigin}`);
    console.log(`  manifests/fallback.json: ${fallback.tracks.length} tracks (epoch_ms=${fallback.epoch_ms}, schedule_version=${scheduleVersion})`);
    console.log(`  manifests/catalog.json: ${catalog.count} library tracks`);
    if (options.copyAudio) {
      console.log(`  tracks/: ${copied} copied from CDN, ${transcoded} transcoded from Opus, ${missing.length} missing`);
      if (missing.length > 0) {
        console.warn(`warning: missing AAC audio for ${missing.length} track(s): ${missing.join(', ')}`);
        process.exitCode = 1;
      }
    } else {
      console.log('  tracks/: skipped (pass --copy-audio to copy/transcode AAC files)');
    }
  } finally {
    await pool.end();
  }
}

void main().catch((err: unknown) => {
  console.error(`export failed: ${err instanceof Error ? err.message : String(err)}`);
  process.exitCode = 1;
});
